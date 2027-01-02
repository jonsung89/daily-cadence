import SwiftUI

struct ChallengeDayScreen: View {
    let challengeId: UUID
    private let selectedDay: CalendarDay?

    init(challengeId: UUID) {
        self.challengeId = challengeId
        selectedDay = nil
    }

    init(challengeId: UUID, selectedDay: CalendarDay) {
        self.challengeId = challengeId
        self.selectedDay = selectedDay
    }

    var body: some View {
        ChallengePage(id: challengeId) { challenge, today in
            if selectedDay == nil, challenge.isPast(today: today) {
                ChallengeEndScreen(challengeId: challenge.id)
            } else {
                DayPage(challenge: challenge, day: selectedDay ?? challenge.displayDay(today: today),
                        today: today, followsToday: selectedDay == nil)
            }
        }
    }
}

extension View {
    /// The bundled Playfair face is upright. Shear it around the middle of the line.
    func challengeSlant() -> some View {
        visualEffect { content, proxy in
            content.transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.2, d: 1, tx: proxy.size.height * 0.1, ty: 0))
        }
    }
}

/// The day can turn over hours after the system date changes.
struct ChallengePage<Content: View>: View {
    let id: UUID
    @ViewBuilder let content: (Challenge, CalendarDay) -> Content

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let store = ChallengeStore.shared
            if let challenge = store.challenge(id) {
                content(challenge, store.today(for: challenge))
                    .font(.DS.body)
                    .foregroundStyle(challenge.color.ink)
                    .tint(challenge.color.accent)
                    .background(challenge.color.background.ignoresSafeArea())
            } else if !store.hasLoaded && !store.loadFailed {
                ProgressView()
            } else {
                ContentUnavailableView("Challenge unavailable", systemImage: "calendar",
                                       description: Text("Go back and open your challenges again."))
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct DayPage: View {
    let challenge: Challenge
    let day: CalendarDay
    let today: CalendarDay
    let followsToday: Bool
    @Environment(\.challengeNavigator) private var navigator
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var presentation = ChallengeDayPresentation()

    private var store: ChallengeStore { .shared }
    private var color: ChallengeColor { challenge.color }
    private var record: ChallengeDay { store.day(challenge.id, on: day) }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heading
                if followsToday && challenge.reminderMinutes != nil { ChallengeReminderNotice(color: color) }
                VStack(spacing: 8) {
                    ForEach(challenge.tasks(on: record.day)) { task in
                        taskRow(task)
                    }
                }
                if followsToday {
                    ChallengeTiles(challenge: challenge, day: day)
                    if let book = store.book(challenge) {
                        ChallengeBookCard(book: book, color: color)
                    }
                }
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
        .toolbar {
            if followsToday {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Challenge settings", systemImage: "ellipsis") { navigator.open(.settings(challenge.id)) }
                }
            }
        }
        .modifier(ChallengeDayActions(challenge: challenge, record: record, today: today,
                                      presentation: $presentation, canOpenEnd: followsToday, checksMisses: followsToday))
    }

    private var heading: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
        let done = record.doneCount(of: challenge)
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                let date = day.date().formatted(.dateTime.weekday(.wide).month(.wide).day())
                Text(today < challenge.startsOn && day == challenge.startsOn ? "Starts \(challenge.startsOn.date().formatted(.dateTime.month(.wide).day()))" : date)
                    .font(.DS.sans(size: 15, weight: .medium))
                    .foregroundStyle(color.secondary)
                Text("Day \(challenge.number(of: day))").font(.DS.serif(size: 40, weight: .bold))
                Text("of \(challenge.length)").font(.DS.serif(size: 21, weight: .medium)).challengeSlant()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ChallengeRing(done: done, total: challenge.tasks(on: record.day).count, color: color, size: 124, line: 13, track: color.card) {
                if record.isComplete(for: challenge) {
                    Image(systemName: "checkmark").font(.system(size: 38, weight: .bold)).foregroundStyle(color.accent)
                } else {
                    VStack(spacing: 0) {
                        Text("\(done)").font(.DS.serif(size: 31, weight: .bold))
                        Text("of \(challenge.tasks(on: record.day).count)").font(.DS.sans(size: 13)).foregroundStyle(color.secondary)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(done) of \(challenge.tasks(on: record.day).count) tasks done")
        }
    }

    @ViewBuilder private func taskRow(_ task: ChallengeTask) -> some View {
        let done = record.isDone(task.id)
        let hasPhotos = task.kind == .photo && !record.photos.isEmpty
        if hasPhotos || challenge.canCheck(day, today: today) {
            Button {
                presentation.tap(task, on: record, in: store)
            } label: {
                taskLabel(task, done: done, symbol: done ? "checkmark.circle.fill" : "circle")
            }
            .buttonStyle(.plain)
            .accessibilityValue(done ? "Done" : "Not done")
            .accessibilityHint(hasPhotos ? "Opens this day’s photos and videos." : "")
            .sensoryFeedback(.success, trigger: done) { !$0 && $1 }
        } else {
            taskLabel(task, done: done, symbol: done ? "checkmark.circle.fill" : nil)
                .accessibilityElement(children: .combine)
                .accessibilityValue(done ? "Done" : "")
        }
    }

    private func taskLabel(_ task: ChallengeTask, done: Bool, symbol: String?) -> some View {
        let entry = record.entries[task.id]
        let source = entry?.noteId.flatMap { TimelineStore.shared.findLoadedNote(by: $0)?.details?.health?.source }
        return HStack(spacing: 12) {
            Image(systemName: task.kind.symbol)
                .font(.system(size: 18))
                .foregroundStyle(color.accent)
                .frame(width: 40, height: 40)
                .background(done ? color.card : color.tint, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(task.dayTitle).font(.DS.sans(size: 16, weight: .semibold))
                if let detail = task.dayDetail(entry, source: source) {
                    Text(detail).font(.DS.sans(size: 13)).foregroundStyle(color.secondary)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 27, weight: .medium))
                    .foregroundStyle(color.accent)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 14)
        .frame(minHeight: 60)
        .background(done ? color.tint : color.card, in: .rect(cornerRadius: 18))
        .contentShape(Rectangle())
    }
}

/// Navigation stays out of the picture saved or shared from the summary.
struct ChallengeTiles: View {
    let challenge: Challenge
    let day: CalendarDay
    @Environment(\.challengeNavigator) private var navigator
    @Environment(\.dynamicTypeSize) private var typeSize
    private var store: ChallengeStore { .shared }
    private var color: ChallengeColor { challenge.color }
    private var board: VisionBoard? { VisionBoardStore.shared.board(for: challenge.id) }

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 9)) : AnyLayout(HStackLayout(alignment: .top, spacing: 9))
        return layout {
            tile(challenge.lengthText, route: .days(challenge.id)) { notePreview }
            tile("Photos", route: .photos(challenge.id)) {
                if let photo = store.allDays(challenge.id).last(where: { !$0.photos.isEmpty })?.photos.last {
                    ChallengeThumbnail(photo: photo, color: color)
                } else {
                    color.tint.overlay { Image(systemName: "camera").font(.title).foregroundStyle(color.accent) }
                }
            }
            tile("Vision board", route: .board(challenge.id)) {
                VisionBoardPicture(board: board, facts: challenge.boardFacts, top: 250)
            }
        }
    }

    private var notePreview: some View {
        let first = max(1, min(challenge.length - 5, challenge.number(of: day) - 2))
        return GeometryReader { proxy in
            let side = max(1, min(26, (proxy.size.width - 16) / 3))
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: 4), count: 3), spacing: 5) {
                ForEach(first...min(first + 5, challenge.length), id: \.self) { index in
                    let item = store.day(challenge.id, on: challenge.day(numbered: index))
                    StickyNote(number: index, color: color, mark: item.isComplete(for: challenge) ? item.mark : nil, size: side)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func tile<Picture: View>(_ title: String, route: ChallengeRoute, @ViewBuilder picture: () -> Picture) -> some View {
        Button { navigator.open(route) } label: {
            VStack(alignment: .leading, spacing: 0) {
                picture().frame(maxWidth: .infinity).frame(height: 86).clipped()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                Text(title).font(.DS.sans(size: 14, weight: .semibold))
                    .multilineTextAlignment(.leading)
                    .padding(.vertical, 9).padding(.horizontal, 9)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.card)
            .clipShape(.rect(cornerRadius: 18))
            .contentShape([.interaction, .accessibility], .rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

private struct ChallengeBookCard: View {
    let book: ChallengeStore.Book
    let color: ChallengeColor

    var body: some View {
        HStack(spacing: 12) {
            BookCoverView(title: book.title, cover: book.cover, height: 68, maxWidth: 54)
            VStack(alignment: .leading, spacing: 9) {
                Text(book.title).font(.DS.sans(size: 15, weight: .semibold))
                if let count = book.pageCount, count > 0 {
                    GeometryReader { proxy in
                        let width = proxy.size.width * CGFloat(min(max(book.page, 0), count)) / CGFloat(count)
                        Capsule().fill(color.tint)
                        Capsule().fill(LinearGradient(colors: [color.accent.opacity(0.35), color.accent],
                                                      startPoint: .leading, endPoint: .trailing))
                            .frame(width: width)
                        Circle().fill(color.accent).frame(width: 14, height: 14)
                            .overlay { Circle().stroke(color.card, lineWidth: 3) }
                            .position(x: width, y: 3)
                    }
                    .frame(height: 6).padding(.horizontal, 6)
                }
                Text(book.pageText).font(.DS.sans(size: 13)).foregroundStyle(color.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(color.card, in: .rect(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }
}
