import SwiftUI

struct ChallengesSection: View {
    var store = ChallengeStore.shared
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        TimelineView(.everyMinute) { _ in
            VStack(alignment: .leading, spacing: 8) {
                let headingLayout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                    : AnyLayout(HStackLayout(spacing: 8))
                headingLayout {
                    Text("Challenges")
                        .font(.DS.serif(size: 21, weight: .bold))
                        .foregroundStyle(Color.DS.ink)
                        .accessibilityAddTraits(.isHeader)
                    if !type.isAccessibilitySize { Spacer(minLength: 0) }
                    NavigationLink(value: ChallengeRoute.list) {
                        Text("See all")
                            .font(.DS.sans(size: 14, weight: .semibold))
                            .foregroundStyle(Color.DS.fgOnAccent)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 4)
                            .frame(minHeight: 34)
                            .background(Color.DS.sageDeep, in: .capsule)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("See all challenges")
                }
                let current = store.current
                if current.isEmpty {
                    invitation
                } else {
                    ForEach(current) { challenge in
                        ChallengeCurrentCard(challenge: challenge, compact: false, store: store)
                    }
                }
            }
        }
    }

    private var invitation: some View {
        let color = ChallengeColor.pink
        return NavigationLink(value: ChallengeRoute.join("75")) {
            VStack(spacing: 0) {
                ChallengeArtStrip(art: ChallengeArt.cover, color: color, columns: 4, height: 84)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("75 Hard").font(.DS.serif(size: 21, weight: .bold)).foregroundStyle(color.ink)
                        Text("Hard, Soft or your own").font(.DS.sans(size: 15)).foregroundStyle(color.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    ChallengeJoinChevron(color: color)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
            }
            .background(color.card, in: .rect(cornerRadius: 24))
            .clipShape(.rect(cornerRadius: 24))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }
}

struct ChallengeCurrentCard: View {
    let challenge: Challenge
    let compact: Bool
    let store: ChallengeStore
    @Environment(\.dynamicTypeSize) private var type

    func counts(today: CalendarDay) -> (number: Int, done: Int, total: Int) {
        let day = store.day(challenge.id, on: challenge.displayDay(today: today))
        let tasks = challenge.tasks(on: day.day)
        return (challenge.number(of: day.day), tasks.count { day.isDone($0.id) }, tasks.count)
    }

    var body: some View {
        let today = store.today(for: challenge)
        let status = challenge.status(today: today)
        let (number, done, total) = counts(today: today)
        let color = challenge.color
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))

        NavigationLink(value: status == .finished ? ChallengeRoute.end(challenge.id) : .day(challenge.id)) {
            HStack(spacing: 10) {
                layout {
                    ring(done: done, total: total, number: number, status: status)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(challenge.name)
                            .font(compact ? .DS.sans(size: 16, weight: .semibold) : .DS.serif(size: 21, weight: .bold))
                            .foregroundStyle(color.ink)
                        if type.isAccessibilitySize, !compact {
                            Text("Day \(number) of \(challenge.length)")
                                .font(.DS.sans(size: 15))
                                .foregroundStyle(color.secondary)
                                .accessibilityHidden(true)
                        }
                        Text(subtitle(status, done: done, total: total, number: number))
                            .font(.DS.sans(size: compact ? 13 : 15))
                            .foregroundStyle(color.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                ChallengeJoinChevron(color: color)
            }
            .padding(compact ? 14 : 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if compact {
                    RoundedRectangle(cornerRadius: 20).fill(color.card)
                } else {
                    RoundedRectangle(cornerRadius: 24)
                        .fill(LinearGradient(colors: [color.top, color.bottom], startPoint: .leading, endPoint: .trailing))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }

    private func ring(done: Int, total: Int, number: Int, status: Challenge.Status) -> some View {
        let color = challenge.color
        return ChallengeRing(
            done: done, total: total, color: color, size: compact ? 54 : 92,
            line: compact ? 7 : 10, track: compact ? color.tint : color.card
        ) {
            if !compact, !type.isAccessibilitySize {
                VStack(spacing: 0) {
                    Text(number.formatted()).font(.DS.serif(size: 25, weight: .bold)).foregroundStyle(color.ink)
                    Text("of \(challenge.length)").font(.DS.sans(size: 13)).foregroundStyle(color.secondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Day \(number) of \(challenge.length)")
        .accessibilityValue(status == .active ? "\(done) of \(total) tasks done today" : "")
    }

    private func subtitle(_ status: Challenge.Status, done: Int, total: Int, number: Int) -> String {
        switch status {
        case .upcoming:
            "Starts \(challenge.startsOn.date().formatted(.dateTime.weekday(.wide).month(.wide).day()))"
        case .finished:
            "See how it went"
        case .active:
            compact ? "Day \(number) of \(challenge.length)"
                : done == total ? "Day \(number) is done" : "\(total - done) left today"
        case .left:
            "Left challenge"
        }
    }
}
