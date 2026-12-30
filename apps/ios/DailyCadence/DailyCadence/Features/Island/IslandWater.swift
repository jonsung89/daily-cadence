import RealityKit
import SwiftUI

/// The sea: a flat sheet whose corners know how far they are from shore. Two
/// small ramp textures turn that into shallow and deep water and foam.
@MainActor
final class IslandSea {
    let root = Entity()
    private var water: ModelEntity?
    private var foam: ModelEntity?
    private var glints: ModelEntity?
    private var ramp: TextureResource?
    private var foamMaterial = UnlitMaterial(), glintMaterial = UnlitMaterial()
    private var shape: (islet: Bool, extra: Float)?
    private var ink = Float(1)

    init() {
        root.position.y = 0
        if let texture = Self.foamRamp() {
            foamMaterial = UnlitMaterial(applyPostProcessToneMap: false)
            foamMaterial.color = .init(tint: .white, texture: .init(texture, sampler: Self.clamped))
            foamMaterial.blending = .transparent(opacity: .init(scale: 1, texture: .init(texture, sampler: Self.clamped)))
        }
        if let texture = Self.glintTexture() {
            glintMaterial = UnlitMaterial(applyPostProcessToneMap: false)
            glintMaterial.color = .init(tint: .white, texture: .init(texture))
            glintMaterial.blending = .transparent(opacity: .init(scale: 0.3, texture: .init(texture)))
        }
    }

    private static let clamped: MaterialParameters.Texture.Sampler = {
        let sampler = MTLSamplerDescriptor()
        sampler.minFilter = .linear
        sampler.magFilter = .linear
        sampler.sAddressMode = .clampToEdge
        sampler.tAddressMode = .clampToEdge
        return .init(sampler)
    }()

    /// Fits the water to the shore, which moves when land is added.
    func show(islet: Bool, extra: Float) async {
        guard shape?.islet != islet || shape?.extra != extra else { return }
        shape = (islet, extra)
        let sea = await Task.detached(priority: .userInitiated) { IslandLand.sea(islet: islet, extra: extra) }.value
        func entity(_ old: ModelEntity?, _ corners: [SIMD2<Float>], _ indices: [UInt32], _ height: Float, _ material: any RealityKit.Material) -> ModelEntity? {
            var mesh = MeshDescriptor()
            mesh.positions = MeshBuffers.Positions(sea.positions)
            mesh.normals = MeshBuffers.Normals([Vec3](repeating: [0, 1, 0], count: sea.positions.count))
            mesh.textureCoordinates = MeshBuffers.TextureCoordinates(corners)
            mesh.primitives = .triangles(indices)
            guard let resource = try? MeshResource.generate(from: [mesh]) else { return old }
            old?.removeFromParent()
            let model = ModelEntity(mesh: resource, materials: [material])
            model.position.y = height
            model.components.set(DynamicLightShadowComponent(castsShadow: false))
            root.addChild(model)
            return model
        }
        water = entity(water, sea.ramp, sea.indices, 0, waterMaterial)
        glints = entity(glints, sea.waves, sea.indices, 0.012, glintMaterial)
        foam = entity(foam, sea.ramp, sea.foam, 0.02, foamMaterial)
        // See-through layers over the water, always in this order.
        let order = ModelSortGroup(depthPass: nil)
        glints?.components.set(ModelSortGroupComponent(group: order, order: 1))
        foam?.components.set(ModelSortGroupComponent(group: order, order: 2))
    }

    private var waterMaterial: UnlitMaterial {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        if let ramp { material.color = .init(tint: .white, texture: .init(ramp, sampler: Self.clamped)) }
        return material
    }

    func paint(_ colors: IslandSky.Colors) {
        let width = 256, height = 32
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            // The top row is close; the bottom row is at the horizon.
            let far = Float(row) / Float(height - 1)
            for column in 0..<width {
                let d = mix(IslandLand.Sea.nearest, IslandLand.Sea.farthest, Float(column) / Float(width - 1))
                let color = colors.shallow.mixed(with: colors.deep, smooth(0, 5.5, d)).mixed(with: colors.bottom, far), at = (row * width + column) * 4
                pixels[at] = UInt8(clamp(color.r) * 255)
                pixels[at + 1] = UInt8(clamp(color.g) * 255)
                pixels[at + 2] = UInt8(clamp(color.b) * 255)
            }
        }
        guard let image = IslandImage.make(pixels, width: width, height: height) else { return }
        let options = TextureResource.CreateOptions(semantic: .color, mipmapsMode: .none)
        if let ramp { try? ramp.replace(withImage: image, options: options) } else { ramp = try? TextureResource(image: image, options: options) }
        water?.model?.materials = [waterMaterial]
        // Foam and glints dim at night.
        ink = 0.35 + 0.65 * clamp(colors.sunStrength / 1.6)
        let tint = UIColor(white: CGFloat(0.55 + 0.45 * ink), alpha: 1)
        foamMaterial.color.tint = tint
        glintMaterial.color.tint = tint
    }

    func update(_ time: Float, isRaining: Bool) {
        // Waves run up the beach and slide back.
        let breath = 0.22 * (0.5 + 0.5 * sin(time * 0.9)) / (IslandLand.Sea.farthest - IslandLand.Sea.nearest)
        foamMaterial.textureCoordinateTransform.offset = [-breath, 0]
        glintMaterial.textureCoordinateTransform.offset = [time * 0.006, sin(time * 0.2) * 0.02]
        glintMaterial.blending = .transparent(opacity: .init(scale: (isRaining ? 0.16 : 0.3) * ink, texture: glintMaterial.color.texture))
        foam?.model?.materials = [foamMaterial]
        glints?.model?.materials = [glintMaterial]
    }

    private static func foamRamp() -> TextureResource? {
        let width = 1024
        var pixels = [UInt8](repeating: 0, count: width * 4 * 4)
        for column in 0..<width {
            let d = mix(IslandLand.Sea.nearest, IslandLand.Sea.farthest, Float(column) / Float(width - 1))
            let close = smooth(0.12, 0.05, abs(d - 0.12)), out = 0.5 * smooth(0.06, 0.02, abs(d - 0.75))
            let value = UInt8(clamp(max(close, out)) * 0.88 * 255)
            for row in 0..<4 { for c in 0..<4 { pixels[(row * width + column) * 4 + c] = value } }
        }
        guard let image = IslandImage.make(pixels, width: width, height: 4, hasAlpha: true) else { return nil }
        return try? TextureResource(image: image, options: .init(semantic: .raw, mipmapsMode: .none))
    }

    /// Short bright dashes that repeat.
    private static func glintTexture() -> TextureResource? {
        let side = 512
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            var random = IslandRandom(41)
            for _ in 0..<34 {
                let x = CGFloat(random.next()) * CGFloat(side), y = CGFloat(random.next()) * CGFloat(side)
                let w = CGFloat(random.next(16...44)), h = CGFloat(random.next(2.5...4.5))
                UIColor(white: 1, alpha: CGFloat(random.next(0.4...1))).setFill()
                for dx in [0, -side] { for dy in [0, -side] {
                    context.cgContext.saveGState()
                    context.cgContext.translateBy(x: x + CGFloat(dx), y: y + CGFloat(dy))
                    context.cgContext.rotate(by: CGFloat(0.18))
                    UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: w, height: h)).fill()
                    context.cgContext.restoreGState()
                } }
            }
        }
        guard let cgImage = image.cgImage else { return nil }
        return try? TextureResource(image: cgImage, options: .init(semantic: .raw))
    }
}

/// The sky, clouds, rain, snow, stars and fireflies.
@MainActor
final class IslandWeather {
    let root = Entity()
    private var dome: ModelEntity?
    private var ramp: TextureResource?
    private var clouds: [ModelEntity] = []
    private var falling: [ModelEntity] = []
    private let stars = Entity()
    private var flies: [ModelEntity] = []
    private var leaves: [ModelEntity] = []
    private var sky = IslandSky()

    init() {
        // A ball around everything, seen from inside, painted from the horizon up.
        var mesh = MeshDescriptor(), positions: [Vec3] = [], corners: [SIMD2<Float>] = [], indices: [UInt32] = []
        let rows = 24, columns = 32
        for i in 0...rows {
            let up = -0.4 + (Float.pi / 2 + 0.4) * Float(i) / Float(rows)
            for j in 0...columns {
                let a = Float(j) / Float(columns) * 2 * .pi
                positions.append([cos(a) * cos(up) * 150, sin(up) * 150, sin(a) * cos(up) * 150])
                corners.append([0.5, clamp((sin(up) + 0.05) / 0.35, 0.02, 0.98)])
            }
        }
        for i in 0..<UInt32(rows) { for j in 0..<UInt32(columns) {
            let a = i * UInt32(columns + 1) + j, b = a + 1, c = a + UInt32(columns + 1), d = c + 1
            indices += [a, b, c, b, d, c, a, c, b, b, c, d]
        } }
        mesh.positions = MeshBuffers.Positions(positions)
        mesh.textureCoordinates = MeshBuffers.TextureCoordinates(corners)
        mesh.primitives = .triangles(indices)
        if let resource = try? MeshResource.generate(from: [mesh]) {
            let ball = ModelEntity(mesh: resource, materials: [UnlitMaterial(color: .white)])
            ball.components.set(DynamicLightShadowComponent(castsShadow: false))
            root.addChild(ball)
            dome = ball
        }
        makeStars()
    }

    private static func plain(_ mesh: IslandMesh, _ material: any RealityKit.Material) -> ModelEntity? {
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(mesh.positions)
        descriptor.normals = MeshBuffers.Normals(mesh.normals)
        descriptor.primitives = .triangles(mesh.indices)
        guard let resource = try? MeshResource.generate(from: [descriptor]) else { return nil }
        let model = ModelEntity(mesh: resource, materials: [material])
        model.components.set(DynamicLightShadowComponent(castsShadow: false))
        return model
    }

    private static func light(_ color: UIColor, opacity: Float = 1) -> UnlitMaterial {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: color)
        if opacity < 1 { material.blending = .transparent(opacity: .init(floatLiteral: opacity)) }
        material.faceCulling = .none
        return material
    }

    private func makeStars() {
        var random = IslandRandom(12), mesh = IslandMesh()
        for _ in 0..<220 {
            let a = random.next(0...(2 * .pi)), up = random.next(0.06...1.1), s = random.next(0.1...0.26)
            mesh.add(.sphere(s, IslandPaint("#ffffff"), segments: 5), at: Vec3(cos(a) * cos(up), sin(up), sin(a) * cos(up)) * 140)
        }
        if let model = Self.plain(mesh, Self.light(UIColor(red: 0.93, green: 0.95, blue: 1, alpha: 1))) { stars.addChild(model) }
        stars.isEnabled = false
        root.addChild(stars)
    }

    func show(_ sky: IslandSky, colors: IslandSky.Colors, cloud: PhysicallyBasedMaterial, shade: Entity) {
        self.sky = sky
        var pixels = [UInt8](repeating: 255, count: 4 * 128 * 4)
        for row in 0..<128 {
            let color = colors.bottom.mixed(with: colors.top, smooth(0.1, 0.75, 1 - Float(row) / 127))
            for column in 0..<4 {
                let at = (row * 4 + column) * 4
                pixels[at] = UInt8(clamp(color.r) * 255)
                pixels[at + 1] = UInt8(clamp(color.g) * 255)
                pixels[at + 2] = UInt8(clamp(color.b) * 255)
            }
        }
        if let image = IslandImage.make(pixels, width: 4, height: 128) {
            let options = TextureResource.CreateOptions(semantic: .color, mipmapsMode: .none)
            if let ramp { try? ramp.replace(withImage: image, options: options) } else { ramp = try? TextureResource(image: image, options: options) }
            if let ramp {
                var material = UnlitMaterial(applyPostProcessToneMap: false)
                material.color = .init(tint: .white, texture: .init(ramp))
                dome?.model?.materials = [material]
            }
        }

        if clouds.isEmpty, let first = Self.plain(IslandHome.cloud(), cloud) {
            for spot in IslandHome.cloudSpots {
                let copy = first.clone(recursive: true)
                copy.components.set(ImageBasedLightReceiverComponent(imageBasedLight: shade))
                copy.position = [spot.x, spot.y, spot.z]
                copy.scale = Vec3(repeating: spot.w)
                root.addChild(copy)
                clouds.append(copy)
            }
        }
        for one in clouds { one.model?.materials = [cloud] }
        stars.isEnabled = sky.night > 0.8 && sky.weather != .rain && sky.weather != .snow

        falling.forEach { $0.removeFromParent() }
        falling = []
        if sky.weather == .rain || sky.weather == .snow { makeFalling(isSnow: sky.weather == .snow) }
        flies.forEach { $0.removeFromParent() }
        flies = []
        if sky.night > 0.75, sky.season != .winter, sky.weather != .rain {
            for _ in 0..<14 {
                let fly = ModelEntity(mesh: .generateSphere(radius: 0.028), materials: [Self.light(UIColor(red: 1, green: 0.88, blue: 0.5, alpha: 1))])
                root.addChild(fly)
                flies.append(fly)
            }
        }
        leaves.forEach { $0.removeFromParent() }
        leaves = []
        if sky.weather == .wind {
            let color = sky.season == .autumn ? UIColor(red: 0.85, green: 0.53, blue: 0.25, alpha: 1) : UIColor(red: 0.62, green: 0.76, blue: 0.44, alpha: 1)
            var material = PhysicallyBasedMaterial()
            material.baseColor = .init(tint: color)
            material.roughness = 1.0
            material.metallic = 0.0
            material.faceCulling = .none
            if let first = Self.plain(.leaf(width: 0.2, length: 0.28, IslandPaint("#ffffff")), material) {
                for _ in 0..<16 {
                    let copy = first.clone(recursive: true)
                    root.addChild(copy)
                    leaves.append(copy)
                }
            }
        }
    }

    /// A tall block of drops or flakes, twice, so it can slide down forever.
    private func makeFalling(isSnow: Bool) {
        var random = IslandRandom(8)
        for layer in 0..<(isSnow ? 3 : 2) {
            var mesh = IslandMesh()
            for _ in 0..<(isSnow ? 150 : 170) {
                let x = random.next(-12...14), y = random.next(0...10), z = random.next(-10...9)
                if isSnow {
                    mesh.add(.sphere(random.next(0.02...0.042), IslandPaint("#ffffff"), segments: 5), at: [x, y, z])
                } else {
                    mesh.polygon([[x, y, z], [x + 0.014, y, z], [x + 0.05, y + 0.4, z], [x + 0.036, y + 0.4, z]], IslandPaint("#ffffff"))
                }
            }
            var tall = mesh
            tall.add(mesh, at: [0, 10, 0])
            if let model = Self.plain(tall, Self.light(isSnow ? .white : UIColor(red: 0.87, green: 0.94, blue: 1, alpha: 1), opacity: isSnow ? 0.95 : 0.5)) {
                model.name = "\(layer)"
                root.addChild(model)
                falling.append(model)
            }
        }
    }

    func update(_ time: Float, wind: Float) {
        for (i, cloud) in clouds.enumerated() {
            let x = IslandHome.cloudSpots[i].x + time * (0.1 + 0.25 * wind) + 20
            cloud.position.x = x.truncatingRemainder(dividingBy: 40) - 20
        }
        let isSnow = sky.weather == .snow
        for (i, layer) in falling.enumerated() {
            let speed: Float = isSnow ? 0.7 + Float(i) * 0.22 : 9 + Float(i) * 2.5
            let y = -(time * speed + Float(i) * 3).truncatingRemainder(dividingBy: 10)
            layer.position = isSnow ? [sin(time * 0.6 + Float(i) * 2) * 0.5, y, cos(time * 0.5 + Float(i)) * 0.4] : [y * 0.09, y, 0]
        }
        for (i, fly) in flies.enumerated() {
            let n = Float(i), a = n * 2.4
            fly.position = [
                cos(a) * (1 + n * 0.28) + sin(time * 0.4 + n) * 0.7, 1.2 + 0.3 * sin(time * 0.7 + n * 2) + n.truncatingRemainder(dividingBy: 4) * 0.25,
                1 + sin(a) * (0.8 + n * 0.2) + cos(time * 0.35 + n) * 0.6,
            ]
            fly.scale = Vec3(repeating: 0.6 + 0.5 * sin(time * 2 + n * 1.7))
        }
        for (i, leaf) in leaves.enumerated() {
            let n = Float(i), speed = 2.4 + (n * 0.37).truncatingRemainder(dividingBy: 1) * 2
            let x = (n * 1.3 + time * speed).truncatingRemainder(dividingBy: 20) - 9
            leaf.position = [x, 1 + (n * 0.61).truncatingRemainder(dividingBy: 1) * 3.4 + 0.4 * sin(time * 1.6 + n), (n * 0.83).truncatingRemainder(dividingBy: 1) * 8 - 4 + 0.5 * sin(time + n)]
            leaf.orientation = euler(time * 2 + n, time * 1.4, time * 2.6)
        }
    }
}
