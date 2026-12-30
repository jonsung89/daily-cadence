import CoreGraphics
import Metal
import RealityKit
import UIKit

/// Small pictures of things to build, drawn from the same shapes as on the
/// island.
@MainActor
final class IslandPictures {
    static let shared = IslandPictures()

    private struct Key: Hashable {
        var item: IslandItem, tint: String, seed: Int
    }

    private var known: [Key: UIImage] = [:]
    private var busy: Task<UIImage?, Never>?
    private lazy var stage = Stage()

    /// A picture made earlier, without waiting.
    func ready(_ item: IslandItem, tint: String, seed: Int) -> UIImage? { known[Key(item: item, tint: tint, seed: seed)] }

    func picture(_ item: IslandItem, tint: String, seed: Int) async -> UIImage? {
        let key = Key(item: item, tint: tint, seed: seed)
        if let made = known[key] { return made }
        // One at a time: they share a stage.
        let before = busy
        let task = Task { () -> UIImage? in
            _ = await before?.value
            if let made = self.known[key] { return made }
            guard !Task.isCancelled, let image = await self.stage?.draw(item, tint: tint, seed: seed) else { return nil }
            if self.known.count > 120 { self.known = [:] }
            self.known[key] = image
            return image
        }
        busy = task
        return await task.value
    }

    private final class Stage {
        static let side = 300
        let renderer: RealityRenderer
        let palette = IslandPalette()
        let root = Entity(), camera = PerspectiveCamera()
        let texture: MTLTexture
        let queue: MTLCommandQueue

        init?() {
            guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let renderer = try? RealityRenderer() else { return nil }
            let format = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: Self.side, height: Self.side, mipmapped: false)
            format.usage = [.renderTarget, .shaderRead]
            format.storageMode = .shared
            guard let texture = device.makeTexture(descriptor: format) else { return nil }
            (self.renderer, self.queue, self.texture) = (renderer, queue, texture)
            camera.camera.fieldOfViewInDegrees = 24
            renderer.entities.append(root)
            root.addChild(camera)
            renderer.activeCamera = camera
            renderer.cameraSettings.colorBackground = .color(CGColor(red: 0, green: 0, blue: 0, alpha: 0))
            renderer.cameraSettings.antialiasing = .multisample4X
            let sun = DirectionalLight()
            sun.light.intensity = 3300
            sun.light.color = UIColor(red: 1, green: 0.96, blue: 0.88, alpha: 1)
            sun.look(at: .zero, from: [4, 7, 6], relativeTo: nil)
            root.addChild(sun)
        }

        func draw(_ item: IslandItem, tint: String, seed: Int) async -> UIImage? {
            let mesh = await Task.detached(priority: .userInitiated) { Self.meshes(item, tint: tint, seed: seed) }.value
            if renderer.lighting.resource == nil {
                renderer.lighting.resource = await IslandLight.surroundings(above: IslandColor("#eaf4fb"), below: IslandColor("#d8cdb4"))
                renderer.lighting.intensityExponent = 1
            }
            _ = palette.column(IslandPaint("#ffffff"))
            let holder = Entity()
            defer { holder.removeFromParent() }
            for (shape, isGlass) in [(mesh.solid, false), (mesh.glass, true)] {
                guard let resource = shape.resource(palette) else { continue }
                palette.update()
                guard let color = palette.texture else { return nil }
                let sampler = MTLSamplerDescriptor()
                var material = PhysicallyBasedMaterial()
                material.baseColor = .init(tint: .white, texture: .init(color, sampler: .init(sampler)))
                material.roughness = 0.9
                material.metallic = 0.0
                if isGlass { material.blending = .transparent(opacity: 0.45) }
                holder.addChild(ModelEntity(mesh: resource, materials: [material]))
            }
            root.addChild(holder)

            // Fits the whole thing, seen a little from above.
            let bounds = mesh.solid.bounds, middle = (bounds.min + bounds.max) / 2, size = bounds.max - bounds.min
            let reach = max(0.3, simd_length(size) / 2), distance = reach / tan(12 * Float.pi / 180) * 0.98
            let yaw: Float = -0.45, pitch: Float = item == .land || item == .fence || item == .pond ? 0.6 : 0.34
            camera.look(at: middle, from: middle + Vec3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance, relativeTo: nil)

            guard let output = try? RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture)) else { return nil }
            let isDrawn: Bool = await withCheckedContinuation { done in
                do {
                    try renderer.updateAndRender(deltaTime: 0.016, cameraOutput: output, onComplete: { _ in done.resume(returning: true) })
                } catch {
                    done.resume(returning: false)
                }
            }
            return isDrawn ? read() : nil
        }

        private func read() -> UIImage? {
            let side = Self.side
            var pixels = [UInt8](repeating: 0, count: side * side * 4)
            texture.getBytes(&pixels, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
            return IslandImage.make(pixels, width: side, height: side, hasAlpha: true).map { UIImage(cgImage: $0, scale: 3, orientation: .up) }
        }

        nonisolated static func meshes(_ item: IslandItem, tint: String, seed: Int) -> (solid: IslandMesh, glass: IslandMesh) {
            let style = IslandStyle(seed: seed)
            if item == .land {
                var mesh = IslandLand.land(IslandLand.extraPatch)
                for (x, z, size, fruit) in [(-1.3, -1.1, 0.9, "#e58f70"), (1.1, 0.3, 0.7, "#d9553f")] as [(Float, Float, Float, String)] {
                    let tree = IslandTrees.meshes(.init(grown: 1, leaves: "#86b862", fruit: fruit, isBig: false, seed: 71))
                    mesh.add(tree.trunk, at: [x, IslandLand.grass, z], scale: Vec3(repeating: size))
                    mesh.add(tree.crown, at: [x, IslandLand.grass, z] + tree.crownAt * size, scale: Vec3(repeating: size))
                }
                return (mesh, IslandMesh())
            }
            var solid = IslandMesh(), glass = IslandMesh()
            for piece in IslandPieces.pieces(item, tint: tint, style: style) {
                if piece.look == .glass { glass.add(piece.mesh, at: piece.position, turned: piece.turned) } else { solid.add(piece.mesh, at: piece.position, turned: piece.turned) }
            }
            return (solid, glass)
        }
    }
}
