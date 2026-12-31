import SwiftUI

extension EnvironmentValues {
    /// Opens Settings over whichever tab is showing. Set by `RootView`.
    @Entry var showSettings: () -> Void = {}
}

/// The round button at the top right of every tab. Opens Settings. A photo
/// fills all of it.
struct ProfileButton: View {
    /// A navigation bar makes its own circle around the symbol. A set size
    /// would stretch it into an oval.
    var isInBar = false
    @Environment(\.showSettings) private var showSettings

    var body: some View {
        Button(action: showSettings) {
            Group {
                if let path = AuthStore.shared.profileImagePath {
                    ProfileAvatarImage(path: path)
                        .frame(width: 44, height: 44)
                        .background(Color.DS.sageSoft)
                        .clipShape(.circle)
                } else {
                    Image(systemName: "person.fill")
                        .foregroundStyle(Color.DS.sageDeep)
                }
            }
            .frame(width: isBare ? nil : 44, height: isBare ? nil : 44)
            .contentShape(Circle())
            // The bar adds this much around it, which would set a photo in from the edge.
            .padding(.horizontal, isInBar && !isBare ? -4 : 0)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Profile and settings")
    }

    private var isBare: Bool { isInBar && AuthStore.shared.profileImagePath == nil }
}

/// `ProfileButton` in a navigation bar. A photo goes without the bar's glass,
/// which would show as a ring around it.
struct ProfileToolbarItem: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) { ProfileButton(isInBar: true) }
            .sharedBackgroundVisibility(AuthStore.shared.profileImagePath == nil ? .automatic : .hidden)
    }
}
