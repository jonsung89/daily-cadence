import SwiftUI

/// The island on the Goals tab. It's live: check something off and someone
/// comes to water the tree.
struct IslandCard: View {
    let onOpen: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible = false

    var body: some View {
        let stage = IslandStage.shared
        if let island = IslandStore.shared.current {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 0) {
                    Color(red: 0.55, green: 0.8, blue: 0.86)
                        .overlay {
                            if isVisible, !stage.isOpen, scenePhase != .background {
                                IslandView(stage: stage, isTouchable: false)
                                    .opacity(stage.isReady ? 1 : 0)
                                    .animation(.easeOut(duration: 0.35), value: stage.isReady)
                            }
                        }
                        .frame(height: 190)
                        .clipped()
                        .allowsHitTesting(false)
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
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.DS.fg2)
                    }
                    .padding(12)
                }
                .background(Color.DS.bg2)
                .clipShape(.rect(cornerRadius: 14))
                .contentShape(.rect(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("\(island.name) island")
            .accessibilityValue("\(status(island)). \(island.spoken)")
            .onAppear { isVisible = true }
            .onDisappear { isVisible = false }
            .onChange(of: island, initial: true) { if isVisible || !stage.isReady { stage.sync() } }
            .onChange(of: isVisible) { if isVisible { show() } }
            .onChange(of: stage.isOpen) { if !stage.isOpen { show() } }
            .task(id: isVisible) { if isVisible { await stage.keepTime() } }
        }
    }

    private func show() {
        let stage = IslandStage.shared
        guard !stage.isOpen else { return }
        stage.world.camera.covered = 0
        stage.world.camera.look(.card, animated: false)
        stage.world.life?.isFree = true
        stage.sync()
    }

    private func status(_ island: Island) -> String {
        if IslandStore.shared.nextYear() != nil { return "Your year is ready to look back on" }
        if !island.hasLook { return "Someone's about to move in" }
        if let build = island.build { return "\(build.item.name), \(island.progress) of \(build.needed)" }
        return "Pick something to build"
    }
}
