import SwiftUI

/// The scrolling pages used to find and set up a challenge.
struct ChallengeJoinPage<Content: View>: View {
    let color: ChallengeColor
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .readableWidth()
        }
        .challengeJoinChrome(color)
    }
}

extension View {
    func challengeJoinChrome(_ color: ChallengeColor) -> some View {
        scrollDismissesKeyboard(.interactively)
            .background { color.background.ignoresSafeArea() }
            .foregroundStyle(color.ink)
            .tint(color.accent)
            .font(.DS.sans(size: 15))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
    }
}

struct ChallengeJoinHeading: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.DS.serif(size: 33, weight: .bold))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

struct ChallengeJoinCard<Content: View>: View {
    let color: ChallengeColor
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .background(color.card, in: .rect(cornerRadius: 20))
    }
}

/// A label and optional value that can stack when either needs more room.
struct ChallengeJoinRow: View {
    let title: String
    var symbol: String? = nil
    var value: String? = nil
    var chevron = false
    let color: ChallengeColor
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        HStack(spacing: 10) {
            if let symbol {
                Image(systemName: symbol)
                    .foregroundStyle(color.accent)
                    .frame(width: 20)
                    .accessibilityHidden(true)
            }
            if type.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    titleText
                    valueText
                }
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        titleText.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        valueText.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        titleText
                        valueText
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if chevron { ChallengeJoinChevron(color: color) }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 7)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var titleText: some View {
        Text(title).font(.DS.sans(size: 15, weight: .medium)).foregroundStyle(color.ink)
    }

    @ViewBuilder private var valueText: some View {
        if let value {
            Text(value).font(.DS.sans(size: 15)).foregroundStyle(color.secondary)
        }
    }
}

struct ChallengeJoinChevron: View {
    let color: ChallengeColor

    var body: some View {
        Image(systemName: "chevron.forward")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(color.secondary)
            .accessibilityHidden(true)
    }
}

struct ChallengeJoinDivider: View {
    let color: ChallengeColor

    var body: some View {
        Rectangle().fill(color.ink.opacity(0.09)).frame(height: 1)
            .accessibilityHidden(true)
    }
}

struct ChallengeJoinAction: View {
    let title: String
    let color: ChallengeColor
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.DS.sans(size: 17, weight: .semibold))
                .foregroundStyle(color.onAccent)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .tint(color.accent)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .readableWidth()
    }
}

struct ChallengeColorPicker: View {
    @Binding var selection: ChallengeColor

    var body: some View {
        ChallengeJoinCard(color: selection) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Color")
                    .font(.DS.sans(size: 15, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 44)), count: 4), spacing: 8) {
                    ForEach(ChallengeColor.allCases) { color in
                        Button { selection = color } label: {
                            Circle().fill(color.swatch)
                                .frame(width: 38, height: 38)
                                .overlay {
                                    if selection == color {
                                        Circle().strokeBorder(selection.accent, lineWidth: 2)
                                            .padding(-5)
                                    }
                                }
                                .frame(width: 48, height: 48)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(color.title)
                        .accessibilityAddTraits(selection == color ? .isSelected : [])
                    }
                }
            }
            .padding(.vertical, 8)
        }
    }
}

extension Challenge.MissRule {
    var joinTitle: String {
        switch self {
        case .startOver: "Start over"
        case .keepGoing: "Keep going"
        case .ask: "You choose"
        }
    }
}

struct ChallengeMissRulePicker: View {
    @Binding var rule: Challenge.MissRule
    let color: ChallengeColor

    var body: some View {
        Menu {
            Picker("If you miss a day", selection: $rule) {
                ForEach([Challenge.MissRule.startOver, .keepGoing, .ask], id: \.self) { option in
                    Text(option.joinTitle).tag(option)
                }
            }
        } label: {
            ChallengeJoinRow(title: "If you miss a day", symbol: "arrow.uturn.backward", value: rule.joinTitle, chevron: true, color: color)
        }
        .accessibilityLabel("If you miss a day")
        .accessibilityValue(rule.joinTitle)
    }
}

extension ChallengeTask {
    var joinAmountText: String? {
        amountText ?? (kind == .photo ? "1 a day" : nil)
    }
}

extension ChallengePreset {
    var joinDaysText: String { length == 1 ? "1 day" : "\(length) days" }
}
