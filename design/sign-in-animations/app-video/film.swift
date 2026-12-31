import SwiftUI
import RealityKit

final class IslandStage { static let shared = IslandStage(); lazy var world = IslandWorld(); lazy var view = IslandUIView(world: world) }
struct Harness: App {
    var world: IslandWorld { IslandStage.shared.world }
    var body: some SwiftUI.Scene { WindowGroup { IslandView(stage: IslandStage.shared).ignoresSafeArea().task { await go() }.statusBarHidden() } }
    func arg(_ k: String) -> String? { let a = ProcessInfo.processInfo.arguments; return a.firstIndex(of: "-" + k).map { a[$0 + 1] } }
    func scene(_ t: [Int], _ built: [IslandItem], _ hour: Float) -> IslandScene {
        var s = IslandScene()
        let c = ["#e07a45", "#a98bc4", "#f2c64b", "#e58fa0"]
        s.plots = zip(t, c).map { .init(tasks: $0, flower: $1, fruit: $1) }
        s.order = (0..<(t.max() ?? 0)).flatMap { d in t.indices.filter { d < t[$0] } }
        s.built = built.map { .init(item: $0, tint: $0.usualTint(s.style)) }
        (s.sky.weather, s.sky.season, s.sky.hour) = (.sunny, .spring, hour)
        return s
    }
    func year() async {
        let w = world, all: [IslandItem] = [.fire, .bench, .lights, .birdhouse]
        func say(_ s: String) { print("MARK", s, Date().timeIntervalSince1970, w.time); fflush(stdout) }
        let green = IslandColor("#74ad55"), gold = IslandColor("#e09445"), pale = IslandColor("#93a878")
        func hour(_ o: Float) -> Float {
            if o < 1.1 { return 6.6 }
            if o < 4.6 { let q = o - 1.1; return 6.6 + q * q * 10 / 7 }
            if o < 16.6 { return 24.1 + (o - 4.6) * 10 }
            // Ends in the afternoon, or at dusk for dark mode.
            let late: Float = arg("dusk") != nil ? 0.5 : 0, from = 16.6 + late
            if o < from { return 24.1 + (o - 4.6) * 10 }
            let q = min(o - from, 2.8); return 144.1 + late * 10 + 10 * q - q * q * 10 / 5.6
        }
        func at(_ o: Float) -> (IslandSky, Float, IslandColor, Float) {
            let h = hour(o), day = min(6, Int(h / 24)), x = h / 24
            var k = IslandSky(); k.hour = h - Float(day) * 24
            k.weather = [.sunny, .sunny, .wind, .rain, .snow, .sunny, .sunny][day]
            k.season = [.spring, .summer, .autumn, .autumn, .winter, .winter, .spring][day]
            let snow = smooth(4.2, 4.75, x) * (1 - smooth(6.27, 6.56, x))
            let turned = smooth(2.1, 2.7, x), faded = smooth(4.2, 4.7, x), back = smooth(6.2, 6.5, x)
            let color = green.mixed(with: gold, turned).mixed(with: pale, faded).mixed(with: green, back)
            let amount = (0.25 * smooth(1, 1.6, x) + 0.55 * turned - 0.25 * faded) * (1 - back)
            return (k, snow, color, amount)
        }
        w.camera.look(.welcome, animated: false); w.life?.isFree = true; w.handSet = true
        var s = scene([26, 18, 14, 9], all, 14)
        w.palette.snow = 0; w.palette.leaves = (green, 0)
        await w.show(s, animated: false)
        w.camera.pinchBegan()
        if arg("noon") != nil { return }
        while w.time < 6 { try? await Task.sleep(for: .milliseconds(30)) }
        s.sky = at(0).0; await w.show(s, animated: false)
        // A moment of daylight, to draw the pencil shading from.
        while w.time < 13 { try? await Task.sleep(for: .milliseconds(30)) }
        s.sky.hour = 13; await w.show(s, animated: false)
        while w.time < 13.6 { try? await Task.sleep(for: .milliseconds(30)) }
        s.sky = at(0).0; await w.show(s, animated: false)
        while w.time < 14 { try? await Task.sleep(for: .milliseconds(30)) }
        say("start"); let t0 = w.time; var still = false, free = false
        while true {
            let f = w.time - t0, o = f < 3 ? f : f < 41.5 ? 3 + (f - 3) / 2.5 : 18.4 + f - 41.5
            if o > 24.6 { break }
            let (k, snow, color, amount) = at(o), x = hour(o) / 24
            if x > 3.9, !still { still = true; w.life?.standForPicture() }
            if x > 6.4, !free { free = true; w.life?.isFree = true }
            w.palette.snow = snow; w.palette.leaves = (color, amount)
            if k != s.sky { s.sky = k; await w.show(s, animated: false) }
            try? await Task.sleep(for: .milliseconds(35))
        }
        say("end")
    }
    func grow() async {
        let w = world, close = IslandCamera.View(yaw: -0.1, pitch: 0.2, target: [1.75, 0.8, 0.55], wide: 1.5, tall: 1.6)
        let steps: [([Int], [IslandItem])] = [([0], []), ([1], []), ([2], []), ([4], []), ([6], []), ([8, 1], []), ([11, 3], []), ([14, 6, 1], [.fire]), ([17, 9, 3], [.fire]), ([20, 12, 6, 2], [.fire, .bench]), ([23, 15, 10, 5], [.fire, .bench, .lights]), ([26, 18, 14, 9], [.fire, .bench, .lights, .birdhouse])]
        if let n = arg("stage") {
            w.camera.look(.welcome, animated: false); w.life?.standForPicture()
            let st = steps[Int(n)!]; await w.show(scene(st.0, st.1, Float(arg("hour") ?? "14")!), animated: false); return
        }
        w.camera.look(close, animated: false)
        await w.show(scene(steps[0].0, steps[0].1, 14), animated: false)
        w.life?.standForPicture(); try? await Task.sleep(for: .seconds(1))
        var away: [Entity] = []
        let spots = [w.life!.place] + IslandKitten.allCases.map { w.cats!.spot(of: $0) }
        for c in w.root.children where c !== w.camera.entity { for p in spots where abs(c.position.x - p.x) < 0.12 && abs(c.position.z - p.z) < 0.12 { away.append(c) } }
        print("away", away.count, spots); away.forEach { $0.isEnabled = false }
        try? await Task.sleep(for: .seconds(3))
        for (i, st) in steps.enumerated().dropFirst() {
            let f = Float(i) / Float(steps.count - 1), e = f * f * (3 - 2 * f), b = IslandCamera.View.welcome
            w.camera.look(.init(yaw: -0.1, pitch: close.pitch + (b.pitch - close.pitch) * e, target: close.target + (b.target - close.target) * e, wide: close.wide + (b.wide - close.wide) * e, tall: close.tall + (b.tall - close.tall) * e))
            await w.show(scene(st.0, st.1, 14), animated: true)
            try? await Task.sleep(for: .seconds(1.5))
            if i == 8 { away.forEach { $0.isEnabled = true }; w.life?.isFree = true }
        }
    }
    func go() async {
        if arg("year") != nil { await year(); return }
        if arg("grow") != nil { await grow(); return }
        var s = IslandScene(); s.style = IslandStyle(seed: Int(arg("seed") ?? "1")!)
        let t = (arg("tasks") ?? "0").split(separator: ",").map { Int($0)! }
        let f = ["#e07a45", "#a98bc4", "#f2c64b", "#e58fa0", "#8fb6d6"]
        s.plots = t.enumerated().map { .init(tasks: $0.element, flower: f[$0.offset % 5], fruit: f[$0.offset % 5]) }
        var left = t; while left.contains(where: { $0 > 0 }) { for i in left.indices where left[i] > 0 { left[i] -= 1; s.order.append(i) } }
        if let b = arg("built") { s.built = (b == "all" ? IslandItem.allCases : b.split(separator: ",").compactMap { IslandItem(rawValue: String($0)) }).map { .init(item: $0, tint: $0.usualTint(s.style)) } }
        if let b = arg("build")?.split(separator: ","), let i = IslandItem(rawValue: String(b[0])) { s.build = .init(item: i, tint: i.usualTint(s.style), done: Int(b[1])!, needed: Int(b[2])!) }
        s.sky.hour = Float(arg("hour") ?? "15")!; s.sky.weather = .init(rawValue: arg("weather") ?? "sunny")!; s.sky.season = .init(rawValue: arg("season") ?? "spring")!
        if arg("look") == "surprise" { s.look = .surprise() }
        if let h = arg("hair") { s.look.hair = .init(rawValue: h)! }; if let h = arg("hat") { s.look.hat = .init(rawValue: h)! }; if let h = arg("top") { s.look.top = .init(rawValue: h)! }; if let h = arg("skin") { s.look.skin = IslandLook.skins[Int(h)!] }
        let views: [String: IslandCamera.View] = ["home": .home, "far": .far, "all": .all, "wide": .wide, "person": .person, "card": .card]
        let v = arg("view") ?? "home"
        world.camera.look(views[v] ?? IslandItem(rawValue: v).map { .item($0, hasLand: s.shows(.land)) } ?? .home, animated: false)
        let k0 = Date(); _ = IslandKitten.black.parts; let kp = IslandKitten.tabby.parts; let k1 = Date(); print("kittenparts", k1.timeIntervalSince(k0), "tris", kp.torso.triangles, kp.head.triangles, kp.legs[0].triangles, "paints", Set(kp.torso.paints + kp.head.paints + kp.legs[0].paints + kp.tail.flatMap(\.paints)).count)
        let start = Date(); await world.show(s, animated: false); print("shown", Date().timeIntervalSince(start))
        #if HASLIFE
        if let c = arg("cats") { let l = world.life!, w = world; if arg("stay") != nil { l.standForPicture() }
            for (k, d) in zip(IslandKitten.allCases, c.split(separator: ",")) { if let d = IslandCats.Doing(rawValue: String(d)) { w.cats!.start(d, for: k) } }
            if let f = arg("cam") { let k = IslandKitten(rawValue: Int(f)!)!; world.camera.following = { (w.cats!.spot(of: k), Float(self.arg("near") ?? "0.5")!) } }
            if let sk = arg("skip") { for _ in 0..<Int(Float(sk)! * 30) { w.update(1/30) } } }
        if let a = arg("act") { try? await Task.sleep(for: .seconds(0.5)); let l = world.life!; let act = IslandActivity(rawValue: a)!; l.start(act); let w = world; if arg("follow") != nil { world.camera.following = { (l.place, act.far) } }; if let sk = arg("skip") { for _ in 0..<Int(Float(sk)! * 30) { w.update(1/30) } } }
        #endif
    }
}
Harness.main()
