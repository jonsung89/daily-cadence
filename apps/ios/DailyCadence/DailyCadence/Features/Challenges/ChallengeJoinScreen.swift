import SwiftUI

struct ChallengeJoinScreen: View {
    let presetId: String
    @Environment(\.challengeNavigator) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type
    @State private var levelIndex = 0
    @State private var showsAbout = false

    var body: some View {
        if let preset = ChallengePreset.find(presetId), let level = preset.levels.first {
            join(preset, level: preset.levels.indices.contains(levelIndex) ? preset.levels[levelIndex] : level)
        } else {
            ChallengeJoinPage(color: .pink) {
                ChallengeJoinHeading(title: "Challenge unavailable")
                Text("Go back to see the challenges you can join.")
            }
        }
    }

    private func join(_ preset: ChallengePreset, level: ChallengePreset.Level) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ChallengeArtStrip(
                    art: ChallengeArt.header(for: preset.id),
                    color: preset.color, columns: 3, height: 98
                )
                .clipShape(.rect(bottomLeadingRadius: 28, bottomTrailingRadius: 28))
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        ChallengeJoinHeading(title: level.name)
                        Text(preset.joinDaysText).foregroundStyle(preset.color.secondary)
                    }
                    if preset.levels.count > 1 { levels(preset) }
                    tasks(level, color: preset.color)
                    if level.id == "hard" { healthLine(preset.color) }
                    if let about = preset.details {
                        Button { showsAbout = true } label: {
                            Text("About \(preset.name)")
                                .font(.DS.sans(size: 15, weight: .semibold))
                                .foregroundStyle(preset.color.accent)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .sheet(isPresented: $showsAbout) { aboutSheet(about, preset: preset) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
            .readableWidth()
        }
        .ignoresSafeArea(.container, edges: .top)
        // The fade under the bar would wash out the pictures.
        .scrollEdgeEffectHidden(true, for: .top)
        .challengeJoinChrome(preset.color)
        .safeAreaBar(edge: .bottom, spacing: 0) {
            ChallengeJoinAction(title: "Next", color: preset.color) {
                navigator.open(.setup(ChallengeJoinDraft.readyMade(preset, level: level, now: .now), isNew: true))
            }
        }
    }

    private func levels(_ preset: ChallengePreset) -> some View {
        let selection = Binding(
            get: { levelIndex },
            set: { newIndex in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { levelIndex = newIndex }
            }
        )
        return Group {
            if type.isAccessibilitySize {
                VStack(spacing: 4) {
                    ForEach(preset.levels.indices, id: \.self) { index in
                        Button { selection.wrappedValue = index } label: {
                            Text(preset.levels[index].title)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .padding(.vertical, 4)
                                .background(index == levelIndex ? preset.color.card : Color.clear, in: .rect(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(index == levelIndex ? .isSelected : [])
                    }
                }
                .padding(4)
                .background(preset.color.tint, in: .rect(cornerRadius: 20))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Level")
            } else {
                Picker("Level", selection: selection) {
                    ForEach(preset.levels.indices, id: \.self) { index in
                        Text(preset.levels[index].title).tag(index)
                    }
                }
                .pickerStyle(.segmented)
                .controlSize(.large)
                .frame(minHeight: 44)
            }
        }
    }

    private func tasks(_ level: ChallengePreset.Level, color: ChallengeColor) -> some View {
        ChallengeJoinCard(color: color) {
            ForEach(level.tasks.indices, id: \.self) { index in
                let task = level.tasks[index]
                VStack(spacing: 0) {
                    ChallengeJoinRow(title: task.name, symbol: task.kind.symbol, value: task.joinAmountText, color: color)
                        .contentTransition(.opacity)
                    ChallengeJoinDivider(color: color)
                }
                .transition(.opacity)
            }
            ChallengeJoinRow(title: "If you miss a day", symbol: "arrow.uturn.backward", value: level.missRule.joinTitle, color: color)
                .contentTransition(.opacity)
        }
    }

    private func healthLine(_ color: ChallengeColor) -> some View {
        Label("Pregnant, injured or have a health condition? Ask your doctor first.", systemImage: "heart")
            .font(.DS.sans(size: 13))
            .foregroundStyle(color.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }

    private func aboutSheet(_ about: ChallengePreset.About, preset: ChallengePreset) -> some View {
        NavigationStack {
            ChallengeJoinPage(color: preset.color) {
                ChallengeJoinHeading(title: "About \(preset.name)")
                ChallengeJoinCard(color: preset.color) {
                    ChallengeJoinRow(title: "Created by", value: about.createdBy, color: preset.color)
                    ChallengeJoinDivider(color: preset.color)
                    ChallengeJoinRow(title: "Days", value: preset.length.formatted(), color: preset.color)
                    ChallengeJoinDivider(color: preset.color)
                    ChallengeJoinRow(title: "Days off", value: about.daysOff, color: preset.color)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your health").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                    Text(about.health).foregroundStyle(preset.color.secondary)
                    Text("The name").fontWeight(.semibold).accessibilityAddTraits(.isHeader).padding(.top, 8)
                    Text(about.trademark).foregroundStyle(preset.color.secondary)
                }
                .padding(.vertical, 8)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showsAbout = false }
                }
            }
        }
    }
}
