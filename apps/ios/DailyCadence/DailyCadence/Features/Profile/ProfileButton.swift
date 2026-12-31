import SwiftUI

extension EnvironmentValues {
    /// Opens Settings over whichever tab is showing. Set by `RootView`.
    @Entry var showSettings: () -> Void = {}
}

/// The round button at the top right of every tab. Opens Settings.
struct ProfileButton: View {
    @Environment(\.showSettings) private var showSettings

    var body: some View {
        Button(action: showSettings) {
            Group {
                if let path = AuthStore.shared.profileImagePath {
                    ProfileAvatarImage(path: path)
                        .frame(width: 32, height: 32)
                        .background(Color.DS.sageSoft)
                        .clipShape(.circle)
                } else {
                    Image(systemName: "person.fill")
                        .foregroundStyle(Color.DS.sageDeep)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Profile and settings")
    }
}
