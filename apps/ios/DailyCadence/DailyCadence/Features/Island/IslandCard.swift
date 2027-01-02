import SwiftUI

/// The island on the Goals tab. It's live: check something off and someone
/// comes to water the tree.
struct IslandCard: View {
    /// Fills a wide screen behind the goals instead of being a card in the list.
    var fillsScreen = false
    /// How much of the right side the goals cover then.
    var coveredSide: Float = 0
    let onOpen: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var isVisible = false
    @State private var width: CGFloat = 0

    var body: some View {
        let stage = IslandStage.shared
        if let island = IslandStore.shared.shown {
            Button(action: onOpen) {
                if fillsScreen { whole(island) } else { card(island) }
            }
            .buttonStyle(.plain)
            // Its place is kept, so what's below doesn't jump.
            .allowsHitTesting(!isWaiting)
            .accessibilityElement(children: .ignore)
            .accessibilityHidden(isWaiting)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("\(island.name) island")
            .accessibilityValue("\(status(island)). \(island.spoken)")
            .onAppear { isVisible = true }
            .onDisappear { isVisible = false }
            .onChange(of: island, initial: true) { if isVisible || !stage.isReady { stage.sync() } }
            .onChange(of: IslandStore.shared.activities) { if isVisible { stage.sync() } }
            .onChange(of: isWaiting) { stage.sync() }
            .onChange(of: isVisible) { if isVisible { show() } }
            .onChange(of: coveredSide) { if isVisible { show() } }
            .onChange(of: stage.isOpen) { if !stage.isOpen { show() } }
            .task(id: isVisible) { if isVisible { await stage.keepTime() } }
        }
    }

    private var isWaiting: Bool { IslandStore.shared.isWaiting }

    private func card(_ island: Island) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // As tall as on a phone at least, and in proportion where it's wider.
            picture
                .frame(height: max(190, width * 0.45))
                .clipped()
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            label(island).padding(12)
        }
        .background(Color.DS.bg2)
        .clipShape(.rect(cornerRadius: 14))
        .contentShape(.rect(cornerRadius: 14))
    }

    /// The whole screen, with the goals floating over its right side.
    private func whole(_ island: Island) -> some View {
        picture
            .ignoresSafeArea()
            .overlay(alignment: .bottomLeading) {
                // On a phone's side it would cover the island, so the name is in
                // the toolbar there.
                if verticalSizeClass != .compact {
                    label(island)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .frame(maxWidth: 300)
                        .glassEffect(.regular.tint(Color.DS.bg2.opacity(0.85)).interactive(), in: .rect(cornerRadius: 20))
                        .padding(16)
                }
            }
            .contentShape(Rectangle())
    }

    private var picture: some View {
        let stage = IslandStage.shared
        return Color(red: 0.55, green: 0.8, blue: 0.86)
            .overlay {
                if isVisible, !stage.isOpen, scenePhase != .background {
                    IslandView(stage: stage, isTouchable: false)
                        .opacity(stage.isReady && !isWaiting ? 1 : 0)
                        .animation(.easeOut(duration: 0.35), value: stage.isReady && !isWaiting)
                }
            }
            .allowsHitTesting(false)
    }

    private func label(_ island: Island) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(island.name) island")
                    .font(.DS.sans(size: 16, weight: .semibold))
                    .foregroundStyle(Color.DS.ink)
                Text(status(island))
                    .font(.DS.sans(size: 13))
                    .foregroundStyle(Color.DS.fg2)
                    .contentTransition(.numericText())
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.DS.fg2)
        }
        .opacity(isWaiting ? 0 : 1)
    }

    private func show() {
        let stage = IslandStage.shared
        guard !stage.isOpen else { return }
        stage.world.camera.covered = 0
        stage.world.camera.coveredSide = fillsScreen ? coveredSide : 0
        stage.world.camera.look(fillsScreen ? .home : .card, animated: false)
        stage.world.life?.isFree = true
        stage.sync()
    }

    private func status(_ island: Island) -> String {
        if IslandStore.shared.nextYear() != nil { return "Your year is ready to look back on" }
        if IslandStore.shared.current == nil {
            if GoalStore.shared.goals.isEmpty && ChallengeStore.shared.challenges.isEmpty { return "Pick a goal or challenge to plant your first tree" }
            return "Your first tree gets planted when you start"
        }
        if !island.hasLook { return "Someone's about to move in" }
        if let build = island.build { return "\(build.item.name), \(island.progress) of \(build.needed)" }
        return "Pick something to build"
    }
}
