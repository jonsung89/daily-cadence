import Observation
import SwiftUI

/// Keeps the 3D island in step with the saved one, and plays what happens
/// when a task is finished. The Goals tab and the full screen share it.
@Observable
final class IslandStage {
    static let shared = IslandStage()

    /// Made the first time the island is shown.
    @ObservationIgnored private(set) lazy var world = IslandWorld()
    /// Its one view. See `IslandView`.
    @ObservationIgnored private(set) lazy var view = IslandUIView(world: world)
    /// The full screen has it, so the card leaves it alone.
    var isOpen = false
    private(set) var isReady = false
    /// A sheet is up, so new things appear without anyone walking over first.
    var isQuiet = false { didSet { if isQuiet { world.life?.stopWaiting() } } }
    /// An older year being looked at.
    var visiting: Int? { didSet { if visiting != oldValue { sync() } } }
    /// Something shown finished while someone is choosing.
    var preview: IslandScene.Build? { didSet { if preview != oldValue { sync() } } }
    /// A look being tried on.
    var trying: IslandLook? { didSet { if trying != oldValue { sync() } } }

    @ObservationIgnored private var syncing: Task<Void, Never>?
    @ObservationIgnored private var needsAnother = false
    @ObservationIgnored private var shownYear: Int?

    var island: Island? {
        let store = IslandStore.shared
        return visiting.flatMap { year in store.islands.first { $0.year == year } } ?? store.shown
    }

    /// Call when anything that shows on the island may have changed.
    func sync() {
        guard syncing == nil else {
            needsAnother = true
            return
        }
        syncing = Task {
            repeat {
                needsAnother = false
                await catchUp()
            } while needsAnother && !Task.isCancelled
            // After signing out, this belongs to someone else.
            if !Task.isCancelled { syncing = nil }
        }
    }

    private func dressed(_ scene: IslandScene, _ island: Island) -> IslandScene {
        var scene = scene
        scene.sky = Self.sky(for: island)
        if let preview, visiting == nil { scene.build = preview }
        if let trying { scene.look = trying }
        for goal in GoalStore.shared.active {
            switch goal.preset {
            case "run": scene.hobbies.insert(.run)
            case "read", "lang": scene.hobbies.insert(.read)
            case "strong": scene.hobbies.insert(.lift)
            case "calm": scene.hobbies.insert(.stretch)
            default: break
            }
        }
        return scene
    }

    static func sky(for island: Island, now: Date = .now) -> IslandSky {
        #if DEBUG
        if let sky = DevFlags.islandSky { return sky }
        #endif
        return IslandSky(at: now, timeZone: .current, seed: island.seed)
    }

    private func catchUp() async {
        // Theirs may be on its way, and it shouldn't grow out of an empty one.
        guard let island, visiting != nil || !IslandStore.shared.isWaiting else { return }
        let isNewHere = shownYear != island.year
        shownYear = island.year
        let isPlain = preview == nil && trying == nil && visiting == nil
        if isNewHere {
            await world.show(dressed(isPlain ? island.sceneBeforeNew : island.scene, island), animated: false)
            isReady = true
        }
        guard isPlain, island.tasks > island.seen else {
            await world.show(dressed(island.scene, island), animated: isReady && !isNewHere)
            return
        }
        // New tasks: water each goal's tree, then add to what's being built.
        let before = world.scene
        for plot in island.thirsty.prefix(2) {
            if !isQuiet { await world.life?.water(plot) }
            guard !Task.isCancelled else { return }
            var watered = dressed(island.scene, island)
            (watered.built, watered.build) = (before.built, before.build)
            await world.show(watered, animated: true)
        }
        if let build = before.build ?? dressed(island.scene, island).build, !build.isPreview, !isQuiet {
            // Let the cheer finish first.
            try? await Task.sleep(for: .seconds(world.isStill ? 0 : 1.2))
            let part = Float(min(build.needed, build.done + 1)) / Float(max(1, build.needed))
            if !isQuiet, !Task.isCancelled { await world.life?.hammer(build.item, done: part) }
        }
        guard !Task.isCancelled else { return }
        IslandStore.shared.markSeen(island.tasks)
        if let now = self.island { await world.show(dressed(now.scene, now), animated: true) }
    }

    /// Light and weather follow the clock.
    func keepTime() async {
        while !Task.isCancelled {
            if let island, isReady, preview == nil { await world.setSky(Self.sky(for: island)) }
            try? await Task.sleep(for: .seconds(60))
        }
    }

    func forget() {
        syncing?.cancel()
        syncing = nil
        needsAnother = false
        world.life?.stopWaiting()
        (visiting, preview, trying, shownYear, isReady) = (nil, nil, nil, nil, false)
    }
}

extension Island {
    /// What's on it, read out in place of the picture.
    var spoken: String {
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        var parts = [count(treeCount, "tree", "trees"), count(tasks, "flower", "flowers")]
        if !built.isEmpty { parts.append(built.map(\.item.name).formatted(.list(type: .and)).lowercased()) }
        return tasks == 0 && built.isEmpty ? "A cottage, two kittens and a patch of soil." : parts.joined(separator: ", ") + "."
    }
}
