import simd

/// Builds someone's little person out of simple shapes, in parts that can
/// move: a body, a head, two arms and two legs.
nonisolated enum IslandPerson {
    /// What they put on for the weather, over their own clothes.
    enum Outfit: Hashable { case usual, rain, snow, sun, swim }

    struct Parts {
        var torso = IslandMesh()
        var head = IslandMesh()
        /// Left, then right.
        var arms: [IslandMesh] = []
        var legs: [IslandMesh] = []
    }

    static let hip: Float = 0.25, shoulder: Float = 0.46, neck: Float = 0.5, hipApart: Float = 0.068

    static func shoulderApart(_ look: IslandLook) -> Float { 0.122 + (width(look) - 1) * 0.11 }
    private static func width(_ look: IslandLook) -> Float { look.shape == .slim ? 0.88 : look.shape == .round ? 1.15 : 1 }

    private static func soft(_ hex: String) -> IslandPaint { IslandPaint(hex, snow: 0) }
    private static func blend(_ a: String, _ b: String, _ t: Float) -> IslandPaint { soft(IslandColor(a).mixed(with: IslandColor(b), t).hex) }

    static func parts(_ look: IslandLook, _ outfit: Outfit) -> Parts {
        var parts = Parts()
        let isDark = IslandColor(look.skin).lightness < 0.4
        let skin = soft(look.skin), top = soft(look.topColor), bottoms = soft(look.bottomsColor), under = soft("#f7efe2"), extra = soft(look.extraColor)
        let dark = soft(isDark ? "#1b1210" : "#3b332e"), rain = soft("#f2c33d"), mitten = soft("#c8553d")
        let wide = width(look), isDress = look.top == .dress, isOveralls = look.top == .overalls
        let sleeve = isOveralls ? under : top, trouser = isOveralls ? top : bottoms

        // Legs and shoes.
        let hasSkirt = isDress || (look.bottoms == .skirt && !isOveralls), hasShorts = look.bottoms == .shorts && !isDress
        for _ in 0..<2 {
            var leg = limb(length: 0.2, 0.046, hasSkirt ? skin : trouser, bare: hasShorts ? skin : nil)
            leg.add(.sphere(0.062, soft(look.shoes), scale: [1, 0.75, 1.45], segments: 14), at: [0, -0.2, 0.025])
            if outfit == .rain {
                leg.add(.cylinder(0.058, 0.055, 0.13, soft("#d9553f")), at: [0, -0.135, 0])
                leg.add(.sphere(0.071, soft("#d9553f"), scale: [1, 0.76, 1.42], segments: 14), at: [0, -0.2, 0.025])
            }
            parts.legs.append(leg)
        }

        // Arms and hands.
        for _ in 0..<2 {
            var arm = limb(length: 0.165, 0.036, sleeve, bare: look.top == .tee || isDress ? skin : nil)
            arm.add(.sphere(0.042, skin, segments: 12), at: [0, -0.165, 0])
            if outfit == .rain {
                arm.add(.cylinder(0.044, 0.05, 0.15, rain), at: [0, -0.07, 0])
                arm.add(.sphere(0.046, rain, segments: 12))
            }
            if outfit == .snow { arm.add(.sphere(0.05, mitten, segments: 12), at: [0, -0.17, 0]) }
            parts.arms.append(arm)
        }

        // The body: a soft coat shape, wider at the hem for a dress.
        var torso = IslandMesh()
        let w: Float = isDress ? 0.2 : 0.145
        let outline: [SIMD2<Float>] = [[0, 0.2], [w * 0.92, 0.2], [w, 0.225], [isDress ? 0.15 : 0.142, 0.34], [0.112, 0.46], [0.07, 0.52], [0, 0.535]]
        torso.add(.lathe(IslandMesh.curve(outline).map { [max(0, $0.x), $0.y] }, isOveralls ? under : top))
        if hasSkirt, !isDress { torso.add(.lathe([[0, 0.17], [0.2, 0.15], [0.185, 0.2], [0.15, 0.27], [0.143, 0.29]], bottoms)) }
        func hoop(_ y: Float, _ r: Float, _ t: Float, _ paint: IslandPaint, flat: Float = 1) {
            torso.add(IslandMesh.torus(r, t, paint, segments: 28, sides: 6).moved(.zero, scale: [1, 1, flat]), at: [0, y, 0], turned: euler(.pi / 2, 0, 0))
        }
        switch look.top {
        case .overalls:
            torso.add(.lathe([[0, 0.195], [0.146, 0.195], [0.152, 0.23], [0.15, 0.335], [0.141, 0.35]], top))
            torso.add(.box(0.15, 0.12, 0.03, top, round: 0.012), at: [0, 0.4, 0.117])
            for s in [-1, 1] as [Float] {
                torso.add(.box(0.028, 0.13, 0.02, top, round: 0.008), at: [s * 0.055, 0.475, 0.085], turned: euler(-0.5, 0, 0))
                torso.add(.sphere(0.013, under, segments: 8), at: [s * 0.055, 0.44, 0.137])
            }
        case .sweater:
            hoop(0.29, 0.146, 0.011, under)
            hoop(0.36, 0.138, 0.011, under)
        case .hoodie:
            torso.add(.torus(0.1, 0.045, top, segments: 26, sides: 10), at: [0, 0.5, -0.035], turned: euler(.pi / 2 - 0.3, 0, 0))
            torso.add(.box(0.15, 0.075, 0.02, blend(look.topColor, "#000000", 0.14), round: 0.01), at: [0, 0.29, 0.138])
            for s in [-1, 1] as [Float] { torso.add(.cylinder(0.006, 0.006, 0.09, under, segments: 6), at: [s * 0.03, 0.43, 0.125]) }
        case .cardigan:
            torso.add(.box(0.05, 0.27, 0.02, under, round: 0.008), at: [0, 0.345, 0.122], turned: euler(-0.12, 0, 0))
            for i in 0..<3 { torso.add(.sphere(0.011, dark, segments: 8), at: [0.035, 0.27 + Float(i) * 0.065, 0.15 - Float(i) * 0.012]) }
        case .stripes:
            for i in 0..<4 { hoop(0.25 + Float(i) * 0.06, [0.147, 0.143, 0.134, 0.12][i], 0.014, under, flat: 0.7) }
        case .tee: torso.add(.sphere(0.03, under, segments: 14), at: [0.05, 0.4, 0.118])
        case .dress: break
        }
        if look.wear == .backpack {
            torso.add(.box(0.2, 0.22, 0.1, extra, round: 0.035), at: [0, 0.37, -0.165])
            torso.add(.box(0.13, 0.09, 0.03, under, round: 0.014), at: [0, 0.33, -0.222])
            for s in [-1, 1] as [Float] {
                torso.add(IslandMesh.torus(0.085, 0.013, extra, arc: 3.4, segments: 18, sides: 6).moved(.zero, scale: [1.35, 1, 1]), at: [s * 0.075, 0.41, 0.02], turned: euler(0, .pi / 2, 0))
            }
        }
        if look.wear == .satchel {
            torso.add(.box(0.13, 0.1, 0.05, extra, round: 0.018), at: [-0.15, 0.245, 0.06], turned: euler(0, -0.7, 0))
            torso.add(.box(0.024, 0.3, 0.012, extra, round: 0.004), at: [-0.03, 0.38, 0.128], turned: euler(-0.14, 0, -0.62))
        }
        if outfit == .rain {
            let r = w + 0.022
            torso.add(.lathe(IslandMesh.curve([[r + 0.02, 0.175], [r + 0.008, 0.26], [0.155, 0.35], [0.13, 0.455], [0.085, 0.53]], count: 20), rain))
            for i in 0..<3 { torso.add(.sphere(0.014, under, segments: 8), at: [0, 0.27 + Float(i) * 0.075, [0.185, 0.163, 0.14][i] + (isDress ? 0.012 : 0)]) }
        }
        torso = torso.moved(.zero, scale: [wide, 1, wide])
        if look.wear == .scarf || outfit == .snow {
            let wool = look.wear == .scarf ? extra : mitten
            torso.add(.torus(0.098, 0.038, wool, segments: 26, sides: 10), at: [0, 0.515, 0.005], turned: euler(.pi / 2, 0, 0))
            torso.add(.box(0.06, 0.17, 0.028, wool, round: 0.012), at: [0.06, 0.42, 0.118], turned: euler(-0.12, 0, 0.12))
        }
        if outfit == .swim {
            for i in 0..<8 {
                torso.add(.torus(0.25, 0.068, i % 2 == 0 ? soft("#e58f70") : under, arc: 0.786, segments: 6, sides: 12), at: [0, 0.35, 0], turned: euler(.pi / 2, 0, Float(i) * 0.7854))
            }
        }
        parts.torso = torso
        parts.head = head(look, outfit, skin: skin, dark: dark, extra: extra, under: under)
        return parts
    }

    private static func limb(length: Float, _ r: Float, _ sleeve: IslandPaint, bare: IslandPaint?) -> IslandMesh {
        var mesh = IslandMesh()
        if let bare {
            mesh.add(.cylinder(r * 0.86, r * 0.9, length, bare), at: [0, -length / 2, 0])
            mesh.add(.cylinder(r * 1.02, r * 1.2, length * 0.5, sleeve), at: [0, -length * 0.25, 0])
        } else {
            mesh.add(.cylinder(r, r * 1.08, length, sleeve), at: [0, -length / 2, 0])
        }
        mesh.add(.sphere(r, sleeve, segments: 12))
        return mesh
    }

    // MARK: Head

    private static func head(_ look: IslandLook, _ outfit: Outfit, skin: IslandPaint, dark: IslandPaint, extra: IslandPaint, under: IslandPaint) -> IslandMesh {
        var head = IslandMesh()
        let light = IslandColor(look.skin).lightness, white = soft("#ffffff"), hair = soft(look.hairColor)
        func arc(_ r: Float, _ t: Float, _ paint: IslandPaint, _ at: Vec3, up: Bool = false) {
            head.add(.torus(r, t, paint, arc: .pi, segments: 14, sides: 6), at: at, turned: euler(0, 0, up ? 0 : .pi))
        }
        func ball(_ r: Float, _ paint: IslandPaint, _ at: Vec3, _ scale: Vec3 = .one, turned: simd_quatf = euler(0, 0, 0)) {
            head.add(.sphere(r, paint, segments: r < 0.03 ? 10 : 16), at: at, turned: turned, scale: scale)
        }
        head.add(.sphere(0.185, skin, scale: [1, 1.02, 0.95], segments: 30), at: [0, 0.185, 0])

        for s in [-1, 1] as [Float] {
            let x = s * 0.066
            ball(0.032, skin, [s * 0.182, 0.18, 0])
            switch look.eyes {
            case .happy: arc(0.021, 0.0068, dark, [x, 0.186, 0.17], up: true)
            case .sleepy: arc(0.021, 0.0068, dark, [x, 0.197, 0.17])
            case .round, .sparkle, .lashes:
                let q: Float = look.eyes == .sparkle ? 1.35 : 1
                ball(0.019 * q, dark, [x, 0.19, 0.166], [0.85, 1.25, 0.6])
                ball(0.0056 * q, white, [x + 0.006, 0.2 + 0.003 * q, 0.178 + 0.002 * q])
                if look.eyes == .sparkle { ball(0.004, white, [x - 0.007, 0.181, 0.18]) }
                if look.eyes == .lashes {
                    for k in [0, 1] as [Float] {
                        head.add(.cylinder(0.0035, 0.0035, 0.024, dark, segments: 5), at: [x + s * (0.017 + k * 0.003), 0.21 - k * 0.013, 0.168], turned: euler(0, 0, s * (-0.7 - k * 0.5)))
                    }
                }
            }
            switch look.cheeks {
            case .none: break
            case .rosy: ball(0.03, blend(look.skin, "#f0574a", light < 0.35 ? 0.42 : 0.4), [s * 0.108, 0.146, 0.137], [1, 0.62, 0.4])
            case .freckles:
                for (a, b) in [(0, 0), (0.022, 0.012), (-0.02, 0.014)] as [(Float, Float)] {
                    ball(0.0062, blend(look.skin, "#6a2f1a", 0.5), [s * 0.1 + a, 0.15 + b, 0.162 - abs(s * 0.1 + a) * 0.1])
                }
            }
        }

        let front: Float = look.beard == .beard ? 0.186 : 0.172, lips = light < 0.4 ? soft("#2a1210") : dark
        switch look.mouth {
        case .smile: arc(0.03, 0.0065, lips, [0, 0.152, front])
        case .cat: for x in [-0.016, 0.016] as [Float] { arc(0.016, 0.0058, lips, [x, 0.156, front + 0.004]) }
        case .tiny: ball(0.011, lips, [0, 0.146, front + 0.002], [1, 1, 0.5])
        case .grin:
            var mouth = IslandMesh()
            mouth.polygon((0...14).map { let a = Float.pi + Float($0) / 14 * .pi; return [cos(a) * 0.036, sin(a) * 0.036, 0] }, soft("#8c2f2a"))
            head.add(mouth, at: [0, 0.152, front + 0.006])
            head.add(.box(0.05, 0.011, 0.004, white, round: 0.002), at: [0, 0.154, front + 0.008])
        }
        if look.beard == .beard { head.add(.dome(0.194, hair, segments: 28, from: 1.78, to: 2.98), at: [0, 0.187, -0.02]) }
        if look.beard != .none { for s in [-1, 1] as [Float] { ball(0.026, hair, [s * 0.024, 0.166, 0.177], [1.15, 0.42, 0.45], turned: euler(0, 0, s * -0.3)) } }

        addHair(look, hair, extra, to: &head, isCovered: outfit == .rain)
        addGlasses(look, dark, to: &head, inSun: outfit == .sun)
        if outfit != .rain { addHat(look, extra, under, to: &head) }
        if outfit == .rain {
            let big = look.hair == .afro, wide = [.curls, .waves, .buns, .pigtails].contains(look.hair)
            head.add(.dome(big ? 0.33 : wide ? 0.262 : 0.232, soft("#f2c33d"), segments: 30, to: 1.72), at: [0, big ? 0.24 : 0.19, big ? -0.09 : -0.025], turned: euler(-0.55, 0, 0))
        }
        if outfit == .snow, [.none, .flower, .bow].contains(look.hat) {
            // Earmuffs.
            let big: Float = look.hair == .afro ? 1.32 : look.hair == .curls ? 1.2 : 1
            head.add(.torus(0.212 * big, 0.011, under, arc: .pi, segments: 24, sides: 6), at: [0, 0.19, -0.01])
            for s in [-1, 1] as [Float] { ball(0.052, soft("#c8553d"), [s * 0.208 * big, 0.185, -0.005]) }
        }
        return head
    }

    private static func addHair(_ look: IslandLook, _ hair: IslandPaint, _ tie: IslandPaint, to head: inout IslandMesh, isCovered: Bool) {
        let style = look.hair
        guard style != .none else { return }
        func puff(_ x: Float, _ y: Float, _ z: Float, _ r: Float, _ tall: Float = 1, _ paint: IslandPaint? = nil, tilt: Float = 0) {
            head.add(.sphere(r, paint ?? hair, scale: [1, tall, 1], segments: 14), at: [x, y, z], turned: euler(0, 0, tilt))
        }
        if style == .scarf {
            head.add(.dome(0.207, hair, segments: 30, to: 1.75), at: [0, 0.185, -0.015], turned: euler(-0.5, 0, 0))
            head.add(.torus(0.118, 0.046, hair, segments: 28, sides: 10), at: [0, -0.022, -0.012], turned: euler(.pi / 2, 0, 0))
            return puff(0, 0.06, -0.1, 0.13, 1.1)
        }
        head.add(.dome(style == .buzz ? 0.191 : 0.2, hair, segments: 30, to: 1.62), at: [0, 0.19, -0.008], turned: euler(-0.42, 0, 0))
        if ![.curls, .afro, .buzz, .locs].contains(style) {
            // The fringe.
            let part: Float = [.bun, .buns, .pigtails].contains(style) ? 0 : style == .pixie ? -0.3 : 0.16
            head.add(.dome(0.203, hair, segments: 30, to: 0.82), at: [0, 0.19, -0.002], turned: euler(0.36, 0, part))
        }
        let sides: [Float] = [-1, 1]
        switch style {
        case .short: puff(0, 0.16, -0.09, 0.135, 0.95)
        case .pixie:
            puff(0, 0.16, -0.09, 0.135, 0.95)
            for i in 0..<4 { puff(-0.1 + Float(i) * 0.06, 0.335 - abs(Float(i) - 1.5) * 0.01, 0.1, 0.042, 0.8, tilt: 0.4) }
        case .bob:
            for s in sides { puff(s * 0.15, 0.12, -0.03, 0.075, 1.5) }
            puff(0, 0.1, -0.11, 0.13, 1.15)
        case .long:
            for s in sides { puff(s * 0.155, 0.05, -0.035, 0.06, 2.4) }
            puff(0, 0, -0.125, 0.12, 2)
        case .waves:
            for s in sides { for i in 0..<4 { puff(s * (0.165 + Float(i % 2) * 0.02), 0.16 - Float(i) * 0.07, -0.03, 0.058) } }
            for i in 0..<4 { puff(i % 2 == 1 ? 0.02 : -0.02, 0.15 - Float(i) * 0.085, -0.13, 0.115 - Float(i) * 0.008, 0.8) }
        case .curls:
            for i in 0..<26 {
                let a = Float(i) * 2.4, u = 1 - Float(i) / 26 * 1.12, r = max(0, 1 - u * u).squareRoot(), z = sin(a) * r
                if u < 0.45, z > 0.25 { continue }
                puff(cos(a) * r * 0.185, 0.2 + u * 0.185, z * 0.18 - 0.01, 0.066)
            }
        case .afro:
            puff(0, 0.27, -0.1, 0.262)
            for i in 0..<46 {
                let a = Float(i) * 2.4, u = 1 - Float(i) / 46 * 1.6, r = max(0, 1 - u * u).squareRoot(), z = sin(a) * r
                if z > 0.45, u < 0.55 { continue }
                puff(cos(a) * r * 0.245, 0.27 + u * 0.245, -0.1 + z * 0.245, 0.05)
            }
        case .locs:
            for i in 0..<15 {
                let a = Float(i - 7) / 7 * 1.95
                head.add(.cylinder(0.026, 0.02, 0.24, hair, segments: 8), at: [sin(a) * 0.185, 0.1, -cos(a) * 0.18 - 0.005], turned: euler(cos(a) * 0.12, 0, sin(a) * 0.14))
                puff(sin(a) * 0.202, -0.02, -cos(a) * 0.196, 0.021)
            }
        case .braids: for s in sides { for i in 0..<4 { puff(s * (0.18 + Float(i) * 0.008), 0.12 - Float(i) * 0.062, -0.01 + Float(i) * 0.012, 0.045 - Float(i) * 0.005) } }
        case .ponytail:
            puff(0, 0.29, -0.2, 0.045, 1, tie)
            puff(0, 0.2, -0.25, 0.072, 1.9)
            puff(0, 0.06, -0.24, 0.05, 1.5)
        case .pigtails:
            for s in sides {
                puff(s * 0.195, 0.2, -0.03, 0.032, 1, tie)
                puff(s * 0.245, 0.13, -0.03, 0.062, 1.45)
                puff(s * 0.25, 0.02, -0.03, 0.04, 1.3)
            }
        case .bun: if !isCovered { puff(0, 0.42, -0.05, 0.085) }
        case .buns: if !isCovered { for s in sides { puff(s * 0.125, 0.36, -0.03, 0.072) } }
        case .buzz, .scarf, .none: break
        }
    }

    private static func addGlasses(_ look: IslandLook, _ dark: IslandPaint, to head: inout IslandMesh, inSun: Bool) {
        if look.glasses == .shades || inSun {
            for s in [-1, 1] as [Float] { head.add(.sphere(0.046, soft("#2b2624"), scale: [1, 0.8, 0.45], segments: 16), at: [s * 0.066, 0.192, 0.168]) }
            head.add(.cylinder(0.008, 0.008, 0.05, dark, segments: 6), at: [0, 0.2, 0.186], turned: euler(0, 0, .pi / 2))
        } else if look.glasses != .none {
            let isSquare = look.glasses == .square
            for s in [-1, 1] as [Float] { head.add(.torus(0.046, 0.0075, dark, segments: isSquare ? 4 : 22, sides: 8), at: [s * 0.066, 0.19, 0.182], turned: euler(0, 0, isSquare ? .pi / 4 : 0)) }
            head.add(.cylinder(0.006, 0.006, 0.04, dark, segments: 6), at: [0, 0.195, 0.187], turned: euler(0, 0, .pi / 2))
        }
    }

    private static func addHat(_ look: IslandLook, _ extra: IslandPaint, _ under: IslandPaint, to head: inout IslandMesh) {
        var hat = IslandMesh()
        switch look.hat {
        case .none: return
        case .straw, .bucket:
            let isStraw = look.hat == .straw, s = isStraw ? soft("#e3c17f") : extra
            hat.add(isStraw ? .cylinder(0.32, 0.33, 0.022, s, segments: 32) : .cylinder(0.19, 0.275, 0.085, s, segments: 30), at: [0, isStraw ? 0.3 : 0.295, -0.02])
            hat.add(.cylinder(isStraw ? 0.15 : 0.165, 0.19, 0.13, s, segments: 28), at: [0, 0.37, -0.02])
            hat.add(.cylinder(0.186, 0.195, 0.035, isStraw ? extra : under, segments: 28), at: [0, 0.325, -0.02])
            hat = hat.moved(.zero, turned: euler(-0.12, 0, 0))
        case .beanie:
            hat.add(.dome(0.212, extra, segments: 30, to: 1.35), at: [0, 0.2, -0.015], turned: euler(-0.35, 0, 0))
            hat.add(.torus(0.203, 0.026, under, segments: 32, sides: 10), at: [0, 0.245, 0.002], turned: euler(.pi / 2 - 0.35, 0, 0))
            hat.add(.sphere(0.05, under, segments: 14), at: [0, 0.425, -0.09])
        case .beret:
            hat.add(.sphere(0.2, extra, segments: 24), at: [0.035, 0.365, -0.02], turned: euler(0, 0, -0.22), scale: [1.05, 0.36, 1])
            hat.add(.cylinder(0.008, 0.01, 0.04, extra, segments: 6), at: [0.05, 0.445, -0.02])
        case .crown:
            hat.add(.torus(0.192, 0.014, soft("#6d9e54"), segments: 34), at: [0, 0.29, -0.01], turned: euler(.pi / 2 - 0.18, 0, 0))
            for i in 0..<11 {
                let a = Float(i) / 11 * 2 * .pi, x = cos(a) * 0.197, z = sin(a) * 0.197, y = 0.292 - z * 0.18
                let petal = [extra, soft("#fff4ec"), soft("#f2c64b")][i % 3]
                for j in 0..<5 {
                    let b = Float(j) * 1.257
                    hat.add(.sphere(0.019, petal, segments: 8), at: [x + cos(b) * 0.021 * abs(sin(a)), y + sin(b) * 0.021, z - 0.01 + cos(b) * 0.021 * cos(a)])
                }
                hat.add(.sphere(0.012, soft("#e6a53a"), segments: 8), at: [x * 1.07, y, z * 1.07 - 0.01])
            }
        case .ears:
            for s in [-1, 1] as [Float] {
                let turn = simd_quatf(angle: s * -0.32, axis: [0, 0, 1]) * simd_quatf(angle: .pi / 4, axis: [0, 1, 0])
                hat.add(.cone(0.068, 0.13, extra, segments: 4), at: [s * 0.115, 0.385, -0.01], turned: turn)
                hat.add(.cone(0.036, 0.08, soft("#f4b6ae"), segments: 4), at: [s * 0.115, 0.377, 0.028], turned: turn)
            }
        case .bow:
            for s in [-1, 1] as [Float] { hat.add(IslandMesh.cone(0.055, 0.09, extra, segments: 14).moved(.zero, scale: [1, 1, 0.5]), at: [0.1 + s * 0.048, 0.352, 0.075], turned: euler(0, 0, s * .pi / 2)) }
            hat.add(.sphere(0.024, extra, segments: 10), at: [0.1, 0.352, 0.08])
        case .flower:
            for i in 0..<5 { hat.add(.sphere(0.032, soft("#fff4ec"), segments: 10), at: [0.15 + cos(Float(i) * 1.257) * 0.035, 0.3 + sin(Float(i) * 1.257) * 0.035, 0.1]) }
            hat.add(.sphere(0.022, soft("#e6a53a"), segments: 10), at: [0.155, 0.3, 0.125])
        }
        // Bigger hats for bigger hair.
        let big: Float = look.hair == .afro ? 1.32 : look.hair == .curls ? 1.2 : 1
        if big > 1, [.beanie, .beret, .straw, .bucket, .crown].contains(look.hat) {
            let tall = 1 + (big - 1) * 0.5
            hat = hat.moved([0, (1 - tall) * 0.3, 0], scale: [big, tall, big])
        }
        head.add(hat)
    }
}
