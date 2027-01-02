import SwiftUI

/// Changes the app's accent color at once, and offers the app icon to match
/// where there is one. Note-type colors stay as they are.
struct PrimaryColorPickerScreen: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedId: String
    @State private var currentIcon = AppIconChoice.plantSage
    @State private var iconChangeFailed = false
    private let swatches: [PrimarySwatch]

    init(
        swatches: [PrimarySwatch] = PrimaryPaletteRepository.shared.allSwatches(),
        initialSelection: String = ThemeStore.shared.primary.id
    ) {
        self.swatches = swatches
        _selectedId = State(initialValue: initialSelection)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(swatches) { swatch in
                        pickerTile(swatch)
                    }
                }
                ForEach(ChallengeStore.shared.current) { challenge in
                    challengeRow(challenge)
                }
                if let suggestedIcon {
                    iconSuggestion(suggestedIcon)
                        .padding(14)
                        .background(Color.DS.bg2, in: RoundedRectangle(cornerRadius: 20))
                }
            }
            .padding(16)
            .readableWidth(560)
        }
        .animation(.default, value: suggestedIcon)
        .onAppear {
            currentIcon = .from(alternateIconName: UIApplication.shared.alternateIconName)
        }
        .background(Color.DS.bg1)
        .navigationTitle("App color")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 240 : 88), spacing: 10)]
    }

    /// The app icon in the chosen color, unless it already is or the user
    /// turned this off in Settings → App Icon.
    private var suggestedIcon: AppIconChoice? {
        guard !AppPreferencesStore.shared.iconSyncPromptDismissed,
              let match = currentIcon.matching(themeId: selectedId), match != currentIcon else { return nil }
        return match
    }

    /// A challenge's pages keep their own color, whatever the app's is.
    private func challengeRow(_ challenge: Challenge) -> some View {
        HStack(spacing: 12) {
            Text(challenge.name).font(.DS.body.weight(.semibold)).foregroundStyle(Color.DS.ink)
            Spacer(minLength: 8)
            Text(challenge.color.title).font(.DS.body).foregroundStyle(Color.DS.fg2)
        }
        .padding(16)
        .background(Color.DS.bg2, in: RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }

    /// A row under the colors rather than an alert, which would come up
    /// again for every color someone tries.
    private func iconSuggestion(_ icon: AppIconChoice) -> some View {
        HStack(spacing: 14) {
            ThemeIconPreview(choice: icon, size: 36)
                .clipShape(.rect(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            Text(iconChangeFailed ? "Couldn't change the icon. Try again in a moment." : "Match your app icon?")
                .font(.DS.small)
                .foregroundStyle(Color.DS.ink)
            Spacer(minLength: 8)
            Button("Change") {
                Task {
                    do {
                        try await UIApplication.shared.setAlternateIconName(icon.alternateIconName)
                        iconChangeFailed = false
                    } catch {
                        iconChangeFailed = true
                    }
                    currentIcon = .from(alternateIconName: UIApplication.shared.alternateIconName)
                }
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Change app icon to \(icon.displayName)")
        }
    }

    private func pickerTile(_ swatch: PrimarySwatch) -> some View {
        let isSelected = swatch.id == selectedId
        return Button {
            ThemeStore.shared.select(swatch)
            selectedId = swatch.id
            iconChangeFailed = false
        } label: {
            VStack(spacing: 9) {
                Circle()
                    .fill(ChallengeColor(rawValue: swatch.id)?.swatch ?? swatch.primary.color())
                    .overlay { Circle().strokeBorder(Color.DS.border2, lineWidth: 1) }
                    .frame(width: 54, height: 54)
                    .accessibilityHidden(true)
                Text(swatch.name)
                    .font(.DS.small.weight(.semibold))
                    .foregroundStyle(Color.DS.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.DS.bg2, in: RoundedRectangle(cornerRadius: 20))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 20)
                        .strokeBorder(Color.DS.sage, lineWidth: 2.5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A small preview of a primary swatch's trio — three overlapping circles
/// representing `primary` / `deep` / `soft`.
///
/// Reused by Settings rows and the debug design gallery. Stroke separates
/// adjacent circles so overlapping edges stay visually readable.
struct PrimaryTrioDots: View {
    let swatch: PrimarySwatch
    var dotSize: CGFloat = 22
    var separator: Color = .DS.bg2

    var body: some View {
        HStack(spacing: -dotSize * 0.27) {
            dot(swatch.primary.color())
            dot(swatch.deep.color())
            dot(swatch.soft.color())
        }
    }

    private func dot(_ color: Color) -> some View {
        Circle()
            .fill(color)
            .frame(width: dotSize, height: dotSize)
            .overlay(
                Circle()
                    .stroke(separator, lineWidth: dotSize * 0.09)
            )
    }
}

#Preview("Picker") {
    NavigationStack {
        PrimaryColorPickerScreen()
    }
}

#Preview("Picker, dark") {
    NavigationStack {
        PrimaryColorPickerScreen()
    }
    .preferredColorScheme(.dark)
}
