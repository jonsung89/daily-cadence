import SwiftUI

struct ChallengeEndScreen: View {
    let challengeId: UUID
    @State private var showsPetals = false

    var body: some View {
        ChallengePage(id: challengeId) { challenge, today in
            let store = ChallengeStore.shared
            let days = (1...challenge.length).map { store.day(challenge.id, on: challenge.day(numbered: $0)) }
            let totals = store.totals(challenge)
            let done = store.progress(challenge).daysDone
            let canFinish = challenge.canMarkEndSeen(today: today, lastDay: store.day(challenge.id, on: challenge.endsOn))
            ChallengePoster(color: challenge.color, photos: days.compactMap { $0.photos.first },
                            tiles: ChallengeTiles(challenge: challenge, day: challenge.displayDay(today: today))) { images in
                EndPicture(challenge: challenge, days: days, done: done, totals: totals, images: images)
            }
            .id(days)
            .overlay { if showsPetals { ChallengePetals(color: challenge.color) } }
            .onChange(of: canFinish, initial: true) { _, ready in
                guard ready, var seen = store.challenge(challenge.id), !seen.hasSeenEnd, seen.leftAt == nil else { return }
                showsPetals = true
                seen.hasSeenEnd = true
                store.save(seen)
            }
        }
    }
}

private struct EndPicture: View {
    let challenge: Challenge
    let days: [ChallengeDay]
    let done: Int
    let totals: ChallengeTotals
    let images: [UUID: UIImage]
    @Environment(\.dynamicTypeSize) private var typeSize
    private var color: ChallengeColor { challenge.color }

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 8) {
                Text(challenge.endTitle(daysDone: done))
                    .font(.DS.serif(size: 38, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                if challenge.leftAt != nil {
                    Text(done == 1 ? "Left, 1 day done" : "Left, \(done) days done").font(.DS.sans(size: 17, weight: .semibold))
                } else if done != challenge.length {
                    Text("\(done) of \(challenge.lengthText)").font(.DS.sans(size: 17, weight: .semibold))
                }
                Text(challenge.historyDates).foregroundStyle(color.secondary).font(.DS.sans(size: 15))
            }
            .padding(.bottom, 6)
            mosaic
            if !totals.lines.isEmpty {
                let columns = typeSize.isAccessibilitySize ? 1 : 3
                Grid(horizontalSpacing: 4, verticalSpacing: 16) {
                    ForEach(0..<(min(totals.lines.count, 6) + columns - 1) / columns, id: \.self) { row in
                        GridRow {
                            ForEach(0..<columns, id: \.self) { column in
                                let index = row * columns + column
                                if index < min(6, totals.lines.count) {
                                    let line = totals.lines[index]
                                    VStack(spacing: 2) {
                                        Text(line.value).font(.DS.serif(size: 25, weight: .bold))
                                        Text(line.label).font(.DS.sans(size: 13)).foregroundStyle(color.secondary)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .accessibilityElement(children: .combine)
                                } else {
                                    Color.clear.gridCellUnsizedAxes(.vertical)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 16)
                .background(color.card, in: .rect(cornerRadius: 20))
            }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                if let first = days.first { photoCard(first, number: 1) }
                if challenge.length > 1, let last = days.last { photoCard(last, number: challenge.length) }
            }
        }
        .multilineTextAlignment(.center)
    }

    /// Use ordinary rows so ImageRenderer draws every day, including those offscreen.
    private var mosaic: some View {
        let columns = min(9, challenge.length)
        return VStack(spacing: 2) {
            ForEach(0..<((days.count + columns - 1) / columns), id: \.self) { row in
                HStack(spacing: 2) {
                    ForEach(0..<columns, id: \.self) { column in
                        let index = row * columns + column
                        Color.clear.aspectRatio(1.2, contentMode: .fit)
                            .overlay {
                                if days.indices.contains(index) {
                                    let day = days[index]
                                    if let id = day.photos.first?.id, let image = images[id] {
                                        Image(uiImage: image).resizable().scaledToFill()
                                    } else {
                                        GeometryReader { proxy in
                                            StickyNote(number: index + 1, color: color,
                                                       mark: day.isComplete(for: challenge) ? day.mark : nil,
                                                       size: proxy.size.height * 0.93)
                                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        }
                                    }
                                }
                            }
                            .clipped()
                    }
                }
            }
        }
        .clipShape(.rect(cornerRadius: images.isEmpty ? 0 : 16))
        .contentShape(.accessibility, Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Photos and sticky notes for \(challenge.lengthText)")
    }

    @ViewBuilder private func photoCard(_ day: ChallengeDay, number: Int) -> some View {
        if let id = day.photos.first?.id, let image = images[id] {
            HStack(spacing: 12) {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: 54, height: 62).clipShape(.rect(cornerRadius: 13))
                    .accessibilityHidden(true)
                Text("Day \(number)").font(.DS.sans(size: 15, weight: .semibold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(color.card, in: .rect(cornerRadius: 20))
        }
    }
}
