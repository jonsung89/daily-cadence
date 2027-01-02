import SwiftUI

/// Keep the page until dismissal finishes, even when the day changes underneath it.
struct ChallengeDayPresentation {
    enum Page: Identifiable {
        case photo(CalendarDay)
        case missed
        case finished(CalendarDay)
        case viewer(ChallengePicture, playing: Bool, task: UUID? = nil)

        var id: String {
            switch self {
            case .photo(let day): "photo-\(day.string)"
            case .missed: "missed"
            case .finished(let day): "finished-\(day.string)"
            case .viewer(let picture, _, _): "viewer-\(picture.id)"
            }
        }
    }

    var page: Page?
    var previous: ChallengeCheck?
    private var closing = false
    private var prompted = MissedTaskRows()

    var sheet: Page? {
        get {
            switch page {
            case .photo, .missed: closing ? nil : page
            default: nil
            }
        }
        set { if newValue == nil { closing = true } }
    }

    var cover: Page? {
        get {
            switch page {
            case .finished, .viewer: closing ? nil : page
            default: nil
            }
        }
        set { if newValue == nil { closing = true } }
    }

    mutating func tap(_ task: ChallengeTask, on record: ChallengeDay, in store: ChallengeStore) {
        guard page == nil, let challenge = store.challenge(record.challengeId) else { return }
        let day = store.day(challenge.id, on: record.day)
        if task.kind == .photo, let photo = day.photos.first {
            page = .viewer(ChallengePicture(day: day.day, photo: photo), playing: false, task: task.id)
        } else if challenge.canCheck(day.day, today: store.today(for: challenge)) {
            if day.needsPhoto(for: task) {
                page = .photo(day.day)
            } else {
                store.setDone(!day.isDone(task.id), task: task.id, challenge: challenge.id, on: day.day)
            }
        }
    }

    mutating func closed() {
        page = nil
        closing = false
    }

    mutating func review(_ id: UUID, day: CalendarDay, checksMisses: Bool, in store: ChallengeStore) {
        guard !closing, let before = previous, let current = store.challenge(id) else { return }
        if case .missed = page {
            // Don't reopen a sheet the user swiped away unless something changes.
            prompted = current.missingTasks(in: store, evenIfUpdating: true)
        }
        guard page == nil else { return }
        let today = store.today(for: current)
        let after = ChallengeCheck(store.day(id, on: day), for: current)
        previous = after
        if current.canCheck(day, today: today), after.finished(since: before, today: today) {
            page = .finished(day)
            return
        }
        guard checksMisses, store.knowsMissedDays else { return }
        let missed = current.missingTasks(in: store)
        if missed.count == 0 {
            prompted = missed
        } else if current.missRule == .keepGoing {
            store.keepGoing(id)
        } else if missed != prompted {
            prompted = missed
            page = .missed
        }
    }
}

struct ChallengeDayActions: ViewModifier {
    let challenge: Challenge
    let record: ChallengeDay
    let today: CalendarDay
    @Binding var presentation: ChallengeDayPresentation
    var canOpenEnd = true
    var checksMisses = false
    @Environment(\.challengeNavigator) private var navigator
    @State private var opensEnd = false
    /// The day we last gave the other phone's ticks a moment to arrive.
    @State private var caughtUp: CalendarDay?

    private var store: ChallengeStore { .shared }

    func body(content: Content) -> some View {
        let check = ChallengeCheck(record, for: challenge)
        let missed = checksMisses ? challenge.missingTasks(in: store) : MissedTaskRows()
        content
            .onAppear {
                if presentation.previous == nil { presentation.previous = check }
                review()
            }
            .onDisappear {
                if presentation.page == nil { presentation.previous = nil }
            }
            .onChange(of: check) { review() }
            .onChange(of: today) { review() }
            .onChange(of: missed) { review() }
            .onChange(of: challenge.missRule) { review() }
            .task(id: today) {
                guard checksMisses else { return }
                // Without a connection it asks once the other phones' checks are in.
                _ = await store.prepareForMissedDays()
                guard !Task.isCancelled else { return }
                caughtUp = today
                review()
            }
            .sheet(item: $presentation.sheet, onDismiss: closed) { page in
                switch page {
                case .photo(let day): AddChallengePhoto(challenge: challenge, day: day)
                case .missed: MissedChallengeDays(challengeId: challenge.id)
                default: EmptyView()
                }
            }
            .fullScreenCover(item: $presentation.cover, onDismiss: closed) { page in
                switch page {
                case .finished(let day):
                    ChallengeCompletion(challenge: challenge, day: day) {
                        opensEnd = canOpenEnd && day == challenge.endsOn
                        presentation.cover = nil
                    }
                case .viewer(let picture, let playing, let task):
                    let days = task == nil ? store.allDays(challenge.id) : [store.day(challenge.id, on: picture.day)]
                    ChallengePhotoViewer(challenge: challenge, pictures: ChallengePicture.all(days),
                                         selection: picture.id, playing: playing, task: task)
                default: EmptyView()
                }
            }
    }

    private func closed() {
        presentation.closed()
        if opensEnd {
            opensEnd = false
            navigator.open(.end(challenge.id))
        } else {
            review()
        }
    }

    private func review() {
        presentation.review(challenge.id, day: record.day, checksMisses: checksMisses && caughtUp == today, in: store)
    }
}

private struct ChallengeCompletion: View {
    let challenge: Challenge
    let day: CalendarDay
    let onDone: () -> Void
    @State private var post = true
    @State private var sharing = false
    @Environment(\.dynamicTypeSize) private var typeSize
    private var color: ChallengeColor { challenge.color }
    private var number: Int { challenge.number(of: day) }
    private var record: ChallengeDay { ChallengeStore.shared.day(challenge.id, on: day) }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 28)
                    StickyNote(number: number, color: color, mark: record.mark, drawsMark: true, size: 190)
                    Text("Day \(number) is done")
                        .font(.DS.serif(size: 33, weight: .bold))
                        .padding(.top, 34)
                        .accessibilityAddTraits(.isHeader)
                    let left = challenge.length - number
                    if left > 0 {
                        Text(left == 1 ? "1 day to go" : "\(left) days to go")
                            .font(.DS.sans(size: 15))
                            .foregroundStyle(color.secondary).padding(.top, 8)
                    }
                    ChallengeMarkPicker(challenge: challenge, day: record).padding(.top, 26)
                    Spacer(minLength: 36)
                    if challenge.showsOnTimeline {
                        Toggle("Add to Timeline", isOn: $post)
                            .font(.DS.sans(size: 15, weight: .semibold))
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(color.card, in: .rect(cornerRadius: 20))
                            .padding(.bottom, 12)
                    }
                    actions
                }
                .multilineTextAlignment(.center)
                .padding(20)
                .frame(maxWidth: 520, minHeight: proxy.size.height)
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(color.ink)
        .tint(color.accent)
        .background(color.background.ignoresSafeArea())
        .overlay { ChallengePetals(color: color) }
        .sheet(isPresented: $sharing) { ChallengeDayShare(challenge: challenge, day: record) }
    }

    private var actions: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button { sharing = true } label: {
                Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            Button {
                if challenge.showsOnTimeline && post && record.isComplete(for: challenge) {
                    ChallengeTimeline.post(challenge, on: day)
                }
                onDone()
            } label: {
                Text("Done").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .foregroundStyle(color.onAccent)
        }
        .font(.DS.sans(size: 17, weight: .semibold))
        .controlSize(.large)
    }
}

struct ChallengePetals: View {
    let color: ChallengeColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fallen = false

    var body: some View {
        if !reduceMotion {
            GeometryReader { proxy in
                ForEach(0..<16, id: \.self) { index in
                    let x = proxy.size.width * CGFloat(index * 41 % 100) / 100
                    UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 2, bottomTrailingRadius: 10, topTrailingRadius: 1)
                        .fill([color.swatch, color.accent, color.card, color.tint][index % 4])
                        .frame(width: 15, height: 13)
                        .rotationEffect(.degrees(fallen ? 540 : 0))
                        .position(x: x + (fallen ? (index.isMultiple(of: 2) ? 50 : -50) : 0),
                                  y: fallen ? proxy.size.height + 30 : -30)
                        .animation(.linear(duration: 1.8 + Double(index % 4) * 0.25).delay(Double(index % 5) * 0.12), value: fallen)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            // After the first layout, so they fall across the whole width.
            .task {
                try? await Task.sleep(for: .milliseconds(50))
                fallen = true
            }
        }
    }
}
