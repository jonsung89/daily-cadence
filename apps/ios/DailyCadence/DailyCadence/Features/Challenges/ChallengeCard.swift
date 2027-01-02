import SwiftUI

/// The finished day's sticky note and task count.
struct ChallengeCard: View {
    private let details: NoteDetails.ChallengeCard
    private let title: String
    private let reservesPinSpace: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Shows the day as it is now. The note keeps how it was when it was
    /// added, for when the challenge is deleted.
    init(details: NoteDetails.ChallengeCard, title: String, reservesPinSpace: Bool = false, store: ChallengeStore = .shared) {
        self.details = details.current(in: store)
        self.title = title
        self.reservesPinSpace = reservesPinSpace
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                vertical
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        sticky
                        words
                    }
                    vertical
                }
            }
        }
        .padding(14)
        .padding(.top, reservesPinSpace ? 26 : 0)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background {
            LinearGradient(colors: [details.color.top, details.color.bottom],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .accessibilityElement(children: .combine)
    }

    private var vertical: some View {
        VStack(alignment: .leading, spacing: 10) {
            sticky
            words
        }
    }

    private var sticky: some View {
        StickyNote(number: details.dayNumber, color: details.color, mark: details.mark, size: 76)
            .accessibilityHidden(true)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Challenge")
                .font(.DS.sans(size: 13, weight: .semibold))
                .foregroundStyle(details.color.accent)
            Text(title.isEmpty ? details.title : title)
                .font(.DS.serif(size: 20, weight: .semibold))
                .foregroundStyle(details.color.ink)
            Text(details.summary)
                .font(.DS.sans(size: 15))
                .foregroundStyle(details.color.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
