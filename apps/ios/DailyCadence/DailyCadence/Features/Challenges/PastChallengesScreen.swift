import SwiftUI
import UIKit

struct PastChallengesScreen: View {
    var store = ChallengeStore.shared
    @Environment(\.challengeNavigator) private var navigator
    private let color = ChallengeColor.pink

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let now = store.current.filter {
                let status = $0.status(today: store.today(for: $0))
                return status == .active || status == .upcoming
            }
            let finished = store.past
            ChallengeJoinPage(color: color) {
                ChallengeJoinHeading(title: "Your challenges")
                if now.isEmpty && finished.isEmpty {
                    ChallengeJoinCard(color: color) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(store.loadFailed ? "Couldn't load your challenges" : "No challenges yet")
                                .font(.DS.serif(size: 21, weight: .bold))
                                .accessibilityAddTraits(.isHeader)
                            Text(store.loadFailed ? "Check your internet connection and try again." : "Challenges you join will show up here.")
                                .foregroundStyle(color.secondary)
                            Button { navigator.replaceAll(.list) } label: {
                                Text("Find a challenge")
                                    .font(.DS.sans(size: 15, weight: .semibold))
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                    }
                }
                if !now.isEmpty {
                    heading("Now")
                    ForEach(now) { challenge in
                        ChallengeCurrentCard(challenge: challenge, compact: true, store: store)
                    }
                }
                if !finished.isEmpty {
                    heading("Finished")
                    ForEach(finished) { challenge in
                        PastChallengeCard(challenge: challenge, store: store)
                    }
                }
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.DS.sans(size: 15, weight: .semibold))
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct PastChallengeCard: View {
    let challenge: Challenge
    let store: ChallengeStore
    @Environment(\.challengeNavigator) private var navigator
    @Environment(\.dynamicTypeSize) private var type

    private var color: ChallengeColor { challenge.color }

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))
        VStack(spacing: 0) {
            let photos = photoStrip
            if !photos.isEmpty {
                NavigationLink(value: ChallengeRoute.end(challenge.id)) {
                    HStack(spacing: 3) {
                        ForEach(photos) { photo in ChallengeHistoryPhoto(photo: photo, color: color, store: store) }
                    }
                    .frame(height: 78)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            }
            layout {
                NavigationLink(value: ChallengeRoute.end(challenge.id)) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(challenge.name)
                            .font(.DS.serif(size: 21, weight: .bold))
                            .foregroundStyle(color.ink)
                        Text(challenge.historyDates).font(.DS.sans(size: 13)).foregroundStyle(color.secondary)
                        Text(summary).font(.DS.sans(size: 13)).foregroundStyle(color.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 13)
                    .padding(.leading, 16)
                    .padding(.trailing, type.isAccessibilitySize ? 16 : 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .multilineTextAlignment(.leading)
                .accessibilityElement(children: .combine)

                Button { navigator.open(.settings(challenge.id)) } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(color.accent)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings for \(challenge.name)")
                .padding(.trailing, 4)
            }
        }
        .background(color.card, in: .rect(cornerRadius: 22))
        .clipShape(.rect(cornerRadius: 22))
    }

    /// A few pictures across the challenge, including the first and last.
    private var photoStrip: [ChallengeDay.Photo] {
        let photos = store.allDays(challenge.id).flatMap(\.photos)
        guard photos.count > 5 else { return photos }
        return (0..<5).map { photos[$0 * (photos.count - 1) / 4] }
    }

    private var summary: String {
        let days = store.progress(challenge).daysDone
        if challenge.leftAt != nil {
            return days == 1 ? "Left, 1 day done" : "Left, \(days) days done"
        }
        let totals = store.totals(challenge).lines.prefix(2)
        if totals.isEmpty { return "\(days) of \(challenge.length) days" }
        return totals.map { "\($0.value) \($0.label)" }.joined(separator: ", ")
    }
}

private struct ChallengeHistoryPhoto: View {
    let photo: ChallengeDay.Photo
    let color: ChallengeColor
    let store: ChallengeStore
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { proxy in
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
            } else {
                color.tint
                    .overlay {
                        Image(systemName: "photo").foregroundStyle(color.secondary)
                    }
            }
        }
        .allowsHitTesting(false)
        .task(id: photo) {
            image = nil
            let bytes = await store.imageData(photo, thumbnail: true)
            guard !Task.isCancelled else { return }
            image = bytes.flatMap { UIImage(data: $0) }
        }
    }
}
