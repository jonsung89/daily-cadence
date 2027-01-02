import RealityKit
import SwiftUI

/// The island in 3D. Give it an `IslandScene` with `show`, call `update` once
/// a frame, and look through `camera`.
///
/// Things are split into parts, each with a value that says what it looks
/// like. Showing a new scene only remakes the parts whose value changed.
@MainActor
final class IslandWorld {
    let root = Entity()
    let camera = IslandCamera()
    let palette = IslandPalette()
    private(set) var scene = IslandScene()
    private(set) var keepsakes = IslandKeepsakes()
    /// The little person. Nil on islands drawn as small pictures.
    private(set) var life: IslandLife?
    private(set) var cats: IslandCats?
    /// Off when someone has asked for less motion.
    var isStill = false
    private(set) var time: Float = 0

    private var parts: [String: Part] = [:]
    private let light = DirectionalLight()
    private let shade = Entity()
    private var lamps: [PointLight] = []
    private var materials = Materials()
    private var weather: IslandWeather?
    private var sea: IslandSea?
    private var smoke: [ModelEntity] = []
    private var showing: Task<Void, Never>?

    /// What's in one part's meshes.
    nonisolated struct Pieces: Sendable {
        var solid = IslandMesh()
        var glow = IslandMesh()
        var glass = IslandMesh()
        /// Still to be built, as a pale shape.
        var ghost = IslandMesh()
        /// Moves in the wind around `swayAt`.
        var sway = IslandMesh()
        var swayAt = Vec3.zero
        /// Turns, for a windmill's sails.
        var wheel = IslandMesh()
        var wheelAt = Vec3.zero
        var flame = IslandMesh()
        var flameAt = Vec3.zero
        /// Just added, so it pops in by itself.
        var fresh = IslandMesh()
        var freshAt = Vec3.zero
    }

    private struct Wanted: Sendable {
        var key: String
        var value: AnyHashableSendable
        var at = Vec3.zero
        var turned = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        var scale = Vec3.one
        var bobs = false
        var isBig = false
        var make: @Sendable () -> Pieces
    }

    nonisolated struct AnyHashableSendable: Hashable, @unchecked Sendable {
        let value: AnyHashable
        init(_ value: some Hashable & Sendable) { self.value = AnyHashable(value) }
    }

    private final class Part {
        var value: AnyHashableSendable
        let root = Entity()
        var sway: Entity?
        var wheel: Entity?
        var flame: Entity?
        /// Windows and lamps.
        var lit: Entity?
        var fresh: Entity?
        var at: Vec3, scale: Vec3
        var bobs = false
        /// Seconds since it appeared or changed. Nil once it has settled.
        var age: Float?
        /// How much it grows when it changes: from nothing, or a small bounce.
        var isNew = true
        let phase: Float

        init(value: AnyHashableSendable, at: Vec3, scale: Vec3) {
            (self.value, self.at, self.scale) = (value, at, scale)
            phase = at.x * 2 + at.z
        }
    }

    struct Materials {
        var solid: any RealityKit.Material = SimpleMaterial()
        var person: any RealityKit.Material = SimpleMaterial()
        var glow = PhysicallyBasedMaterial()
        var glass = PhysicallyBasedMaterial()
        var ghost = UnlitMaterial()
        var cloud = PhysicallyBasedMaterial()
    }

    init(withLife: Bool = true) {
        root.addChild(camera.entity)
        root.addChild(light)
        root.addChild(shade)
        _ = palette.column(IslandPaint("#ffffff", snow: 0))
        palette.update()
        makeMaterials()
        let sea = IslandSea()
        self.sea = sea
        root.addChild(sea.root)
        let weather = IslandWeather()
        self.weather = weather
        root.addChild(weather.root)
        // One lamp for the cottage and one for each thing that's lit at night.
        for _ in 0..<5 {
            let lamp = PointLight()
            lamp.light.color = UIColor(red: 1, green: 0.7, blue: 0.36, alpha: 1)
            lamp.light.attenuationRadius = 4.5
            lamp.isEnabled = false
            root.addChild(lamp)
            lamps.append(lamp)
        }
        for _ in 0..<5 {
            let puff = ModelEntity(mesh: .generateSphere(radius: 0.14), materials: [materials.cloud])
            puff.components.set(OpacityComponent(opacity: 0))
            puff.components.set(ImageBasedLightReceiverComponent(imageBasedLight: shade))
            root.addChild(puff)
            smoke.append(puff)
        }
        if withLife {
            life = IslandLife(world: self)
            cats = IslandCats(world: self)
        }
    }

    private func makeMaterials() {
        guard let texture = palette.texture else { return }
        let sampler = MTLSamplerDescriptor()
        sampler.minFilter = .nearest
        sampler.magFilter = .nearest
        let color = MaterialParameters.Texture(texture, sampler: .init(sampler))
        var solid = PhysicallyBasedMaterial()
        solid.baseColor = .init(tint: .white, texture: color)
        solid.roughness = 0.9
        solid.metallic = 0.0
        solid.specular = 0.25
        materials.solid = solid
        solid.roughness = 0.8
        materials.person = solid
        materials.glow.baseColor = .init(tint: UIColor(red: 1, green: 0.886, blue: 0.627, alpha: 1))
        materials.glow.emissiveColor = .init(color: UIColor(red: 1, green: 0.72, blue: 0.3, alpha: 1))
        materials.glow.roughness = 0.6
        materials.glow.metallic = 0.0
        materials.glass.baseColor = .init(tint: UIColor(red: 0.85, green: 0.945, blue: 0.94, alpha: 1))
        materials.glass.blending = .transparent(opacity: 0.4)
        materials.glass.roughness = 0.2
        materials.glass.metallic = 0.0
        materials.ghost = UnlitMaterial(color: .white)
        materials.ghost.blending = .transparent(opacity: 0.55)
        materials.cloud.baseColor = .init(tint: .white)
        materials.cloud.roughness = 1.0
        materials.cloud.metallic = 0.0
        materials.cloud.emissiveColor = .init(color: UIColor(white: 0.62, alpha: 1))
        materials.cloud.emissiveIntensity = 0.35
    }

    // MARK: Showing a scene

    /// Changes the island to match `scene`. With `animated`, new things pop in.
    func show(_ scene: IslandScene, animated: Bool) async {
        await showing?.value
        let task = Task { await self.change(to: scene, animated: animated) }
        showing = task
        await task.value
    }

    private func change(to next: IslandScene, animated: Bool) async {
        let layout = IslandGarden.layout(next)
        let wanted = Self.wanted(next, layout: layout)
        let changed = wanted.filter { parts[$0.key]?.value != $0.value }
        let made = await withTaskGroup(of: (Int, Pieces).self) { group in
            for (i, part) in changed.enumerated() { group.addTask(priority: .userInitiated) { (i, part.make()) } }
            return await group.reduce(into: [Int: Pieces]()) { $0[$1.0] = $1.1 }
        }
        keepsakes = layout.keepsakes
        scene = next
        life?.consider(next.activities)
        for key in parts.keys where !wanted.contains(where: { $0.key == key }) {
            parts.removeValue(forKey: key)?.root.removeFromParent()
        }
        for (i, want) in changed.enumerated() {
            guard let pieces = made[i] else { continue }
            let old = parts[want.key], part = Part(value: want.value, at: want.at, scale: want.scale)
            part.isNew = old == nil
            part.age = animated && !isStill && !want.isBig ? 0 : nil
            fill(part, with: pieces, turned: want.turned)
            old?.root.removeFromParent()
            root.addChild(part.root)
            parts[want.key] = part
        }
        for want in wanted {
            guard let part = parts[want.key] else { continue }
            (part.at, part.scale, part.bobs) = (want.at, want.scale, want.bobs)
            part.root.orientation = want.turned
            settle(part)
        }
        await sea?.show(islet: next.shows(.bridge), extra: Self.landSize(next))
        await applySky()
        await life?.dress()
        palette.update()
    }

    private func fill(_ part: Part, with pieces: Pieces, turned: simd_quatf) {
        func add(_ mesh: IslandMesh, _ material: any RealityKit.Material, at: Vec3 = .zero, castsShadow: Bool = true) -> Entity? {
            guard let model = model(mesh, material, turned: turned, castsShadow: castsShadow) else { return nil }
            model.position = at
            part.root.addChild(model)
            return model
        }
        _ = add(pieces.solid, materials.solid)
        part.lit = add(pieces.glow, materials.glow, castsShadow: false)
        _ = add(pieces.glass, materials.glass, castsShadow: false)
        _ = add(pieces.ghost, materials.ghost, castsShadow: false)
        part.sway = add(pieces.sway, materials.solid, at: pieces.swayAt)
        part.wheel = add(pieces.wheel, materials.solid, at: pieces.wheelAt)
        part.flame = add(pieces.flame, materials.glow, at: pieces.flameAt, castsShadow: false)
        part.fresh = add(pieces.fresh, materials.solid, at: pieces.freshAt)
        part.root.position = part.at
        part.root.scale = part.scale
    }

    func model(_ mesh: IslandMesh, _ material: any RealityKit.Material, turned: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), castsShadow: Bool = true) -> ModelEntity? {
        guard let resource = mesh.resource(palette, turned: turned) else { return nil }
        let model = ModelEntity(mesh: resource, materials: [material])
        model.components.set(ImageBasedLightReceiverComponent(imageBasedLight: shade))
        if !castsShadow { model.components.set(DynamicLightShadowComponent(castsShadow: false)) }
        return model
    }

    /// A model painted like the person: soft, with some light of its own.
    func soft(_ mesh: IslandMesh) -> ModelEntity? { model(mesh, materials.person) }
    func glowing(_ mesh: IslandMesh) -> ModelEntity? { model(mesh, materials.glow, castsShadow: false) }
    func glassy(_ mesh: IslandMesh) -> ModelEntity? { model(mesh, materials.glass, castsShadow: false) }

    private static func landSize(_ scene: IslandScene) -> Float {
        if let build = scene.build, build.item == .land, !build.isPreview {
            return build.done == 0 ? 0 : 0.22 + 0.78 * (Float(build.done) / Float(max(1, build.needed))).squareRoot()
        }
        return scene.shows(.land) ? 1 : 0
    }

    // MARK: What's on the island

    private static func wanted(_ scene: IslandScene, layout: IslandGarden.Layout) -> [Wanted] {
        let style = scene.style, y = IslandLand.grass
        var list: [Wanted] = []
        func add(_ key: String, _ value: some Hashable & Sendable, at: Vec3 = .zero, turned: simd_quatf = euler(0, 0, 0), scale: Float = 1, isBig: Bool = false, _ make: @escaping @Sendable () -> Pieces) {
            list.append(Wanted(key: key, value: AnyHashableSendable(value), at: at, turned: turned, scale: Vec3(repeating: scale), isBig: isBig, make: make))
        }
        add("ground", 0, isBig: true) {
            var mesh = IslandLand.land(IslandLand.main)
            for patch in IslandLand.meadow { mesh.add(IslandLand.land(patch), at: [patch.center.x, 0, patch.center.y]) }
            mesh.add(IslandLand.hillMesh(), at: [IslandLand.hill.x, y - 0.02, IslandLand.hill.y])
            return Pieces(solid: mesh)
        }
        let garden = layout.keepsakes.places.filter { !$0.onPier }
        add("scenery", SceneryValue(seed: style.seed, garden: garden), isBig: true) {
            Pieces(solid: IslandLand.scenery(style, excluding: garden))
        }
        add("home", style.seed, at: IslandHome.at, turned: IslandHome.turned, scale: IslandHome.scale, isBig: true) {
            let cottage = IslandHome.cottage(style)
            return Pieces(solid: cottage.solid, glow: cottage.glow)
        }
        add("boat", style.seed, at: IslandHome.boatAt, turned: euler(0, 0.5, 0), isBig: true) { Pieces(solid: IslandHome.boat(style)) }
        for (i, (x, z, s)) in ([(-3.05, -1.9, 0.9), (0.35, -1.75, 0.75), (-0.15, -3.7, 0.8), (2.6, -2.7, 0.8), (-3.9, -0.3, 0.7)] as [(Float, Float, Float)]).enumerated() {
            add("bush\(i)", 0, at: [x, y, z], scale: s, isBig: true) { Pieces(sway: IslandTrees.bush(i + 3)) }
        }

        // One tree for each goal, then one more for every 25 tasks.
        func tree(_ key: String, _ tree: IslandTrees.Tree, at: SIMD2<Float>, turn: Float, scale: Float = 1, bed: Float) {
            let lift = IslandLand.rise(at.x, at.y)
            add(key, tree, at: [at.x, y - 0.02 + lift, at.y], turned: euler(0, turn, 0), scale: tree.scale * scale) {
                let made = IslandTrees.meshes(tree)
                return Pieces(solid: made.trunk, sway: made.crown, swayAt: made.crownAt)
            }
            if bed > 0 { add("bed-" + key, 0, at: [at.x, y, at.y], isBig: true) { Pieces(solid: IslandTrees.bed(bed)) } }
        }
        let leaves = ["#7fb45c", "#6ea35d", "#8cbf62", "#97c06a", "#79b060"]
        for (i, plot) in scene.plots.enumerated() where i < IslandGarden.plots.count || plot.isChallenge {
            let grown = IslandTrees.Tree(grown: IslandTrees.Tree.grown(after: plot.tasks), leaves: plot.isChallenge ? plot.flower : leaves[i % 5], fruit: plot.fruit, isBig: i == 0, seed: i * 7 + 11)
            tree("plot\(i)", grown, at: IslandGarden.plot(i), turn: Float(i) * 1.3 * (i == 0 ? 0 : 1), scale: i < IslandGarden.plots.count ? 1 : 0.42, bed: i >= IslandGarden.plots.count ? 0 : i == 0 ? 1 : 0.62)
        }
        if scene.plots.isEmpty { add("bed-plot0", 0, at: [IslandGarden.plot(0).x, y, IslandGarden.plot(0).y], isBig: true) { Pieces(solid: IslandTrees.bed(1)) } }
        if !layout.keepsakes.places.isEmpty {
            let props = scene.props, places = layout.keepsakes
            add("keepsakes", KeepsakeValue(props: props, places: places, seed: style.seed), at: [0, y, 0], isBig: true) {
                places.pieces(props, style: style)
            }
        }
        for (i, grove) in layout.trees.enumerated() {
            let fruit = scene.plots.indices.contains(grove.plot) ? scene.plots[grove.plot].fruit : "#e07a45"
            let grown = IslandTrees.Tree(grown: min(1, 0.36 + 0.64 * Float(grove.tasks) / 40), leaves: leaves[(grove.plot + i) % 5], fruit: fruit, isBig: false, seed: i * 5 + 31)
            tree("grove\(i)", grown, at: grove.at, turn: Float(i) * 1.9, scale: [0.82, 0.74, 0.86, 0.78, 0.9][i % 5], bed: 0)
        }

        // Flowers: the newest few pop in by themselves, the rest are together.
        let newest = min(3, layout.flowers.count), settled = Array(layout.flowers.dropLast(newest)), colors = scene.plots.map(\.flower)
        @Sendable nonisolated func color(_ plot: Int) -> String { colors.indices.contains(plot) ? colors[plot] : "#f2c64b" }
        var hash = Hasher()
        for f in settled { hash.combine(f); hash.combine(color(f.plot)) }
        add("flowers", hash.finalize(), isBig: true) {
            var mesh = IslandMesh()
            for f in settled { mesh.add(IslandTrees.flower(f, color(f.plot)), at: [f.x, y, f.z]) }
            return Pieces(solid: mesh)
        }
        for (i, f) in layout.flowers.suffix(newest).enumerated() {
            add("flower\(settled.count + i)", "\(color(f.plot))-\(f.tall)-\(f.isBud)-\(f.turn)", at: [f.x, y, f.z]) { Pieces(solid: IslandTrees.flower(f, color(f.plot))) }
        }

        // Everything that's been built, and what's going up now.
        let hasLand = scene.shows(.land)
        for built in scene.built where built.item != .land && built.item != scene.build?.item {
            list.append(thing(built.item, tint: built.tint, style: style, hasLand: hasLand, done: nil))
        }
        if let build = scene.build, build.item != .land {
            list.append(thing(build.item, tint: build.tint, style: style, hasLand: hasLand, done: build.isPreview ? nil : Float(build.done) / Float(max(1, build.needed))))
        }
        if scene.shows(.bridge) {
            add("islet", 0, at: [IslandLand.islet.x, 0, IslandLand.islet.y], isBig: true) { Pieces(solid: IslandLand.land(IslandLand.isletPatch)) }
            tree("islet-tree", IslandTrees.Tree(grown: 0.8, leaves: "#8cbf62", fruit: "#ffffff", isBig: false, seed: 63), at: [9.4, -1.1], turn: 0.4, scale: 0.92, bed: 0)
        }
        let size = landSize(scene)
        if size > 0 {
            list.append(Wanted(key: "land", value: AnyHashableSendable(0), at: [IslandLand.extra.x, 0, IslandLand.extra.y], scale: [size, 0.45 + 0.55 * size, size], isBig: true) {
                Pieces(solid: IslandLand.land(IslandLand.extraPatch).moved(.zero))
            })
        }
        if size == 1 {
            tree("land-tree1", IslandTrees.Tree(grown: 1, leaves: "#86b862", fruit: "#e58f70", isBig: false, seed: 71), at: [-9.0, -1.1], turn: 0.5, scale: 0.84, bed: 0)
            tree("land-tree2", IslandTrees.Tree(grown: 1, leaves: "#86b862", fruit: "#d9553f", isBig: false, seed: 72), at: [-10.0, 2.3], turn: 2, scale: 0.66, bed: 0)
        }
        return list
    }

    private nonisolated struct SceneryValue: Hashable, Sendable {
        var seed: Int
        var garden: [IslandKeepsakes.Place]
    }

    private nonisolated struct KeepsakeValue: Hashable, Sendable {
        var props: IslandProps, places: IslandKeepsakes, seed: Int
    }

    private nonisolated struct ThingValue: Hashable, Sendable {
        var tint: String, seed: Int, shown: Int
    }

    private static func thing(_ item: IslandItem, tint: String, style: IslandStyle, hasLand: Bool, done: Float?) -> Wanted {
        let info = item.info, twist = style.twist(item), pieces = IslandPieces.pieces(item, tint: tint, style: style)
        // With something still going up, the pieces show in step with the tasks.
        let shown = done.map { min(pieces.count, Int((Float(pieces.count) * $0).rounded(.up))) } ?? pieces.count
        let varies = info.room > 0 && !info.isPet
        var want = Wanted(key: "thing-" + item.rawValue, value: AnyHashableSendable(ThingValue(tint: tint, seed: style.seed, shown: done == nil ? -1 : shown)), at: item.spot(hasLand: hasLand)) {
            assemble(pieces, shown: shown, isDone: done == nil, extra: done == nil && info.room >= 0.35 && varies ? (twist.extra, twist.side, info.room) : nil)
        }
        want.turned = euler(0, info.turn + (varies ? twist.turn : 0), 0)
        want.scale = varies ? Vec3(twist.size, twist.size * twist.tall, twist.size) : .one
        want.bobs = info.bobs
        return want
    }

    /// Joins pieces into as few meshes as possible.
    nonisolated static func assemble(_ pieces: [IslandPiece], shown: Int, isDone: Bool, extra: (Int, Float, Float)? = nil) -> Pieces {
        var result = Pieces()
        // The piece the last task added is kept apart, so it can pop in.
        let fresh = isDone ? nil : pieces.prefix(shown).lastIndex { $0.look == .solid && $0.motion == .still }
        for (i, piece) in pieces.enumerated() {
            if i >= shown {
                result.ghost.add(piece.mesh, at: piece.position, turned: piece.turned)
            } else if i == fresh {
                result.fresh = piece.mesh.moved(.zero, turned: piece.turned)
                result.freshAt = piece.position
            } else {
                switch (piece.motion, piece.look) {
                case (.wheel, _): (result.wheel, result.wheelAt) = (piece.mesh, piece.position)
                case (.flame, _): (result.flame, result.flameAt) = (piece.mesh, piece.position)
                case (.still, .solid): result.solid.add(piece.mesh, at: piece.position, turned: piece.turned)
                case (.still, .glass): result.glass.add(piece.mesh, at: piece.position, turned: piece.turned)
                case (.still, .glow): result.glow.add(piece.mesh, at: piece.position, turned: piece.turned)
                }
            }
        }
        if let (kind, side, room) = extra { result.solid.add(IslandPieces.extra(kind), at: [side * room * 0.86, 0, room * 0.45], turned: euler(0, side * 0.3, 0)) }
        return result
    }

    // MARK: Light

    private var drawnSky: IslandSky?

    /// Changes only the light, weather and season.
    func setSky(_ sky: IslandSky) async {
        scene.sky = sky
        life?.consider(scene.activities)
        await applySky()
        await life?.dress()
        palette.update()
    }

    private func applySky() async {
        let sky = scene.sky
        guard sky != drawnSky else { return }
        drawnSky = sky
        let colors = sky.colors
        palette.leaves = sky.leaves
        palette.snow = sky.weather == .snow ? 1 : 0
        light.light.color = colors.sun.ui
        light.light.intensity = colors.sunStrength * 1500
        light.shadow = DirectionalLightComponent.Shadow(maximumDistance: 60, depthBias: 2)
        light.look(at: .zero, from: sky.sunFrom, relativeTo: nil)
        if let resource = await IslandLight.surroundings(above: colors.above, below: colors.below.mixed(with: IslandColor("#e9dcc6"), 0.5 * (1 - sky.night))) {
            shade.components.set(ImageBasedLightComponent(source: .single(resource), intensityExponent: log2(colors.aboveStrength * 1.7)))
        }
        materials.glow.emissiveIntensity = 0.15 + 1.6 * sky.lamps
        materials.cloud.emissiveIntensity = 0.35 * (1 - 0.85 * sky.night)
        materials.cloud.baseColor = .init(tint: sky.weather == .rain ? UIColor(red: 0.76, green: 0.8, blue: 0.83, alpha: 1) : .white)
        for part in parts.values { refreshGlow(part) }
        sea?.paint(colors)
        weather?.show(sky, colors: colors, cloud: materials.cloud, shade: shade)
        lightLamps()
    }

    private func refreshGlow(_ part: Part) {
        for model in [part.lit, part.flame] { (model as? ModelEntity)?.model?.materials = [materials.glow] }
    }

    private func lightLamps() {
        let strength = scene.sky.lamps, y = IslandLand.grass
        var spots = [IslandHome.porch]
        func isUp(_ item: IslandItem) -> Bool { scene.has(item) || scene.build.map { $0.item == item && ($0.isPreview || $0.done * 2 > $0.needed) } == true }
        if isUp(.lights) { spots += [[-1.05, y + 0.95, 1.9], [2.35, y + 0.95, 3.65], [3.6, y + 0.95, 0.3]] }
        if isUp(.fire) { spots.append([-1.6, y + 0.4, 2.5]) }
        for (i, lamp) in lamps.enumerated() {
            lamp.isEnabled = strength > 0.05 && i < spots.count
            if i < spots.count { lamp.position = spots[i] }
            lamp.light.intensity = 9000 * strength
        }
    }

    // MARK: Every frame

    func update(_ dt: Float) {
        let dt = min(dt, 0.05)
        if !isStill { time += dt }
        let wind = isStill ? 0 : scene.sky.wind
        for part in parts.values { move(part, dt, wind) }
        if !isStill {
            for (i, puff) in smoke.enumerated() {
                let q = (time * 0.16 + Float(i) / 5).truncatingRemainder(dividingBy: 1)
                puff.position = IslandHome.chimney + [q * (0.35 + wind * 0.9) + 0.08 * sin(time + Float(i)), q * 1.35, 0]
                puff.scale = Vec3(repeating: 0.45 + q * 1.35)
                puff.components.set(OpacityComponent(opacity: 0.45 * sin(q * .pi)))
            }
        }
        sea?.update(time, isRaining: scene.sky.weather == .rain)
        weather?.update(time, wind: wind)
        life?.update(dt)
        cats?.update(dt)
        camera.update(dt, time: time, isStill: isStill)
        palette.update()
    }

    private func move(_ part: Part, _ dt: Float, _ wind: Float) {
        if let age = part.age {
            let next = age + dt
            part.age = next > 1.1 ? nil : next
            settle(part)
        }
        guard !isStill else { return }
        if let sway = part.sway {
            sway.orientation = euler(sin(time * 0.9 + part.phase) * 0.012 * wind, 0, sin(time * 1.1 + part.phase) * 0.014 * (1 + wind))
        }
        if let wheel = part.wheel { wheel.orientation *= simd_quatf(angle: -dt * (0.35 + wind * 0.6), axis: [0, 0, 1]) }
        if let flame = part.flame { flame.scale = [1, 1 + 0.14 * sin(time * 9) + 0.06 * sin(time * 17), 1] }
        if part.bobs { part.root.position.y = part.at.y + (part.at.y > 1 ? 0.09 : 0.025) * sin(time * 1.1 + part.at.x) }
    }

    /// Where a part is on its way in, or at rest.
    private func settle(_ part: Part) {
        let t = part.age.map { clamp($0 / 0.8) } ?? 1
        // A soft spring: past full size, then back.
        let spring = t >= 1 ? 1 : 1 - exp(-6 * t) * cos(11 * t)
        if let fresh = part.fresh {
            fresh.scale = Vec3(repeating: max(0.001, spring))
            part.root.scale = part.scale
        } else if part.isNew {
            part.root.scale = part.scale * max(0.001, spring)
        } else {
            let squash = t >= 1 ? 0 : exp(-5 * t) * sin(16 * t) * 0.16
            part.root.scale = part.scale * [1 - squash * 0.6, 1 + squash, 1 - squash * 0.6]
        }
        part.root.position = part.at
    }

    /// Makes a part bounce, for a tap.
    func nudge(_ key: String) {
        guard !isStill, let part = parts[key], part.age == nil else { return }
        part.isNew = false
        part.age = 0
    }
}

extension IslandColor {
    var ui: UIColor { UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1) }
}

/// Light from the sky and the ground, as a small picture wrapped around the
/// island.
enum IslandLight {
    private static var known: [String: EnvironmentResource] = [:]

    static func surroundings(above: IslandColor, below: IslandColor) async -> EnvironmentResource? {
        let key = above.hex + below.hex
        if let made = known[key] { return made }
        let width = 64, height = 32
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            let color = below.mixed(with: above, smooth(0.62, 0.38, Float(row) / Float(height - 1)))
            for column in 0..<width {
                let at = (row * width + column) * 4
                pixels[at] = UInt8(clamp(color.r) * 255)
                pixels[at + 1] = UInt8(clamp(color.g) * 255)
                pixels[at + 2] = UInt8(clamp(color.b) * 255)
            }
        }
        guard let image = IslandImage.make(pixels, width: width, height: height), let resource = try? await EnvironmentResource(equirectangular: image) else { return nil }
        if known.count > 6 { known = [:] }
        known[key] = resource
        return resource
    }
}

nonisolated enum IslandImage {
    /// A picture from red, green, blue and alpha bytes.
    static func make(_ pixels: [UInt8], width: Int, height: Int, hasAlpha: Bool = false) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let info: CGImageAlphaInfo = hasAlpha ? .premultipliedLast : .noneSkipLast
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: info.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}
