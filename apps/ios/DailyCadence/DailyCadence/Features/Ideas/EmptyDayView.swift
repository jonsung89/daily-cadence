import SwiftUI

/// A day with nothing on it.
struct EmptyDayView: View {
    let onSeeIdeas: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Nothing yet")
                    .font(.DS.h3)
                    .foregroundStyle(Color.DS.ink)
                Text("Write a few words, or start from an idea.")
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.fg2)
            }
            Button(action: onSeeIdeas) {
                Text("See ideas")
                    .font(.DS.sans(size: 16, weight: .semibold))
                    .foregroundStyle(Color.DS.sageDeep)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 48)
                    .background(Color.DS.sageSoft, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
    }
}
