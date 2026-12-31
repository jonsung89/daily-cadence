import SwiftUI

/// A day with nothing on it. Someone new also gets a few examples.
struct EmptyDayView: View {
    let isNew: Bool
    /// `nil` opens the whole list.
    let onOpen: (NoteIdea?) -> Void

    @ScaledMetric(relativeTo: .body) private var cardWidth: CGFloat = 168

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Nothing yet")
                    .font(.DS.h3)
                    .foregroundStyle(Color.DS.ink)
                Text(isNew ? "Write a few words, or start from one of these." : "Write a few words, or start from an idea.")
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.fg2)
            }
            if isNew { examples }
            Button {
                onOpen(nil)
            } label: {
                Label(isNew ? "See more ideas" : "See ideas", systemImage: "chevron.right")
                    .labelStyle(TrailingIconLabelStyle())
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

    private var examples: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(NoteIdea.starters) { idea in
                    Button {
                        onOpen(idea)
                    } label: {
                        IdeaCard(idea: idea).frame(width: cardWidth)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens this example")
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }
}

private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.title
            configuration.icon.imageScale(.small)
        }
    }
}
