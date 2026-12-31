import SwiftUI

/// Ready-made goals, with a field for the user's own at the end. Nothing is
/// picked for them.
struct GoalIdeas: View {
    /// Six ideas to begin with instead of ten, with the field right under them.
    var isShort = false
    var onShowAll: () -> Void = {}
    let onPick: (Goal) -> Void

    @State private var showsAll = false
    @State private var ownName = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let shown = showsAll ? GoalPreset.all : isShort ? GoalPreset.short : Array(GoalPreset.all.prefix(GoalPreset.firstShown))
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2),
                spacing: 8
            ) {
                ForEach(shown) { preset in
                    Button { onPick(preset.makeGoal()) } label: {
                        HStack(spacing: 10) {
                            GoalIcon(symbol: preset.symbol, color: preset.color)
                            Text(preset.name)
                                .font(.DS.sans(size: 14, weight: .semibold))
                                .foregroundStyle(Color.DS.ink)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.94).combined(with: .opacity))
                }
            }
            if isShort { ownField }
            if !showsAll {
                Button("More ideas") {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.16) : .snappy(duration: 0.28)) { showsAll = true }
                    onShowAll()
                }
                .font(.DS.sans(size: 14, weight: .semibold))
                .foregroundStyle(Color.DS.sageDeep)
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            if !isShort { ownField }
        }
    }

    private var ownField: some View {
        HStack(spacing: 8) {
            TextField(isShort ? "Write your own" : "Or write your own", text: $ownName)
                .font(.DS.body)
                .submitLabel(.continue)
                .onSubmit(useOwn)
            Button("Continue", systemImage: "arrow.right", action: useOwn)
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
                .foregroundStyle(Color.DS.sageDeep)
                .opacity(canUseOwn ? 1 : 0.35)
                .disabled(!canUseOwn)
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(minHeight: 52)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.DS.border1, lineWidth: 1) }
    }

    private var canUseOwn: Bool { !ownName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func useOwn() {
        guard canUseOwn else { return }
        onPick(GoalPreset.own(named: ownName))
    }
}

struct GoalIcon: View {
    let symbol: String
    let color: GoalColor
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 36

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.44, weight: .medium))
            .foregroundStyle(color.main)
            .frame(width: size, height: size)
            .background(color.soft, in: .circle)
            .accessibilityHidden(true)
    }
}

/// Pick a goal, then set it up.
struct NewGoalSheet: View {
    var onAdded: (Goal) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var picked: Goal?

    var body: some View {
        NavigationStack {
            ScrollView {
                GoalIdeas { picked = $0 }
                    .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.DS.bg1)
            .navigationTitle("New goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .navigationDestination(item: $picked) { goal in
                GoalForm(goal: goal, isNew: true) {
                    dismiss()
                    onAdded(GoalStore.shared.goal(goal.id) ?? goal)
                }
            }
        }
    }
}
