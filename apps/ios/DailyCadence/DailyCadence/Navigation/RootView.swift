import SwiftUI

/// The app's root container: sign-in, onboarding, or the tab bar with the
/// five feature screens.
///
/// Each feature screen owns its own `NavigationStack`, so each tab's
/// navigation stack is independent (iOS standard tab-bar behavior).
///
/// **Phase F.1.1b'.zoom — manual matched-geometry overlay.** Cards
/// publish their image-area frames via `CardFrameKey`; on tap, RootView
/// snapshots that frame onto `PresentedMedia` and animates
/// `openProgress` from 0 (image at source frame) to 1 (image at
/// fullscreen-fitted frame). The viewer interpolates the image's
/// `.frame` + `.position` manually between source and full. SwiftUI's
/// `matchedGeometryEffect` was tried but doesn't play well with overlay
/// presentation — the viewer would slide in from the side and the
/// close animation would render in the wrong z-layer.
struct RootView: View {
    @State private var selection: RootTab = {
        // Dev/UI-test runs can open on any tab (`-devInitialTab`);
        // DevFlags hard-returns nil in Release.
        switch DevFlags.initialTab {
        case "calendar": return .calendar
        case "progress": return .progress
        case "library":  return .library
        case "goals":    return .goals
        default:         return .today
        }
    }()

    @State private var showsSettings = DevFlags.initialTab == "settings"

    /// A goal to open on the Goals tab.
    @State private var openedGoal: UUID?
    /// A goal to start a note about on Today.
    @State private var goalToWriteAbout: Goal?

    /// Phase F.1.2.midnight — covers the "app was suspended across
    /// midnight" gap. `significantTimeChangeNotification` fires at
    /// midnight while the app is foreground; iOS may not deliver it
    /// reliably across suspension. On every active transition, ask the
    /// store to recompute — idempotent, no-ops when the day hasn't
    /// changed.
    @Environment(\.scenePhase) private var scenePhase

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Drives the open animation + steady-state viewer. Set/cleared
    /// alongside `openProgress` for the matched-geo zoom feel.
    @State private var presentedMedia: PresentedMedia?

    /// Holds the same payload as `presentedMedia` during the close
    /// animation so the viewer overlay STAYS rendered (above the
    /// timeline + TabBar) while `openProgress` interpolates back to 0.
    /// Cleared on a delayed `Task` once the close animation is past.
    @State private var hidingMedia: PresentedMedia?

    /// 0 = image at source-card frame, 1 = image at fullscreen-fitted
    /// frame. Animated via `withAnimation` on present/dismiss to drive
    /// the manual zoom in `MediaViewerScreen`.
    @State private var openProgress: CGFloat = 0

    var body: some View {
        #if DEBUG
        if let page = ChallengeExample.page {
            ChallengeExample(page: page).readsPageMargin()
        } else {
            gatedContent.readsPageMargin().modifier(OpeningPlant())
        }
        #else
        gatedContent.readsPageMargin().modifier(OpeningPlant())
        #endif
    }

    /// Auth + onboarding gate. Three terminal states once `isReady`:
    /// signed-out → `OnboardingScreen` (sign-in), signed-in and needs
    /// onboarding → `OnboardingFlow`, otherwise → app shell.
    ///
    /// Whether onboarding is done is kept with the account, so it doesn't
    /// return on a new iPhone. Accounts from before that was recorded count
    /// as done when this device remembers it and the account has a name.
    @ViewBuilder
    private var gatedContent: some View {
        let auth = AuthStore.shared
        if !auth.isReady {
            // `OpeningPlant` is over this.
            Color.DS.bg1.ignoresSafeArea()
        } else if auth.currentUserId == nil {
            OnboardingScreen()
        } else if !auth.hasFinishedOnboarding,
                  !(AppPreferencesStore.shared.hasCompletedOnboarding && auth.hasName),
                  !DevFlags.bypassOnboarding {
            OnboardingFlow()
        } else {
            appShell
        }
    }

    private var appShell: some View {
        tabs
            .environment(\.mediaTapHandler, mediaTapHandler)
            .environment(\.showSettings) { showsSettings = true }
            .sheet(isPresented: $showsSettings) { SettingsScreen() }
            // Signing out from Settings shouldn't reopen it at the next sign-in.
            .onDisappear { showsSettings = false }
            .overlay {
                if let displayed = presentedMedia ?? hidingMedia {
                    MediaViewerScreen(
                        media: displayed.payload,
                        // Without a source the viewer fades in place.
                        sourceFrame: reduceMotion ? nil : displayed.sourceFrame,
                        openProgress: openProgress,
                        onDismiss: dismissViewer
                    )
                    // `.identity` so SwiftUI doesn't apply a default
                    // appearance transition over our manual frame
                    // interpolation. The viewer container materializes
                    // instantly; openProgress drives the visible zoom.
                    .transition(.identity)
                }
            }
            // Root-level tint propagates the user's chosen primary color to
            // all SwiftUI controls (buttons, links, progress indicators) via
            // the environment. Reading `Color.DS.sage` here makes RootView
            // observe `ThemeStore.shared.primary`; any theme change triggers
            // a re-render and the tint updates everywhere at once.
            .tint(Color.DS.sage)
            // Refetch the timeline on either auth changes (anon sign-in
            // completes asynchronously) or day changes (user navigates to
            // a different date via the header / swipe / picker). The id
            // tuple combines both, plus a count of recovered loads, so what
            // couldn't load offline is fetched once the network is back.
            // SwiftUI restarts the task when any value changes. `hasLoaded` is the idempotency guard so the
            // task body bails out when a re-render fires the same id.
            .task(id: TimelineLoadKey(
                userId: AuthStore.shared.currentUserId,
                date: TimelineStore.shared.selectedDate,
                recoveries: TimelineStore.shared.recoveries
            )) {
                guard let userId = AuthStore.shared.currentUserId else { return }
                #if DEBUG
                // Dev-only, launch-arg gated; no-ops otherwise. Run
                // before the first load so the purged/seeded state is
                // what renders.
                await TestDataJanitor.purgeIfRequested(userId: userId)
                await WorkoutDevSeeder.seedIfRequested(userId: userId)
                await DemoWeekSeeder.seedIfRequested(userId: userId)
                #endif
                guard AuthStore.shared.currentUserId == userId else { return }
                // Before anything that waits for the network: a note left
                // open last time has to be back before the user starts one.
                // Types come first, because a draft may have a removed one.
                NoteTypeStore.shared.open(for: userId)
                DraftStorage.shared.open(for: userId)
                ExerciseStore.shared.open(for: userId)
                GoalStore.shared.open(for: userId)
                ChallengeStore.shared.open(for: userId)
                IslandStore.shared.open(for: userId)
                VisionBoardStore.shared.open(for: userId)
                Task { await VisionBoardStore.shared.load(userId: userId) }
                if !NoteTypeStore.shared.hasLoaded { Task { await NoteTypeStore.shared.load(userId: userId) } }
                // Its own task, so changing day doesn't cut it off.
                if !GoalStore.shared.hasLoaded || !ChallengeStore.shared.hasLoaded {
                    Task {
                        guard AuthStore.shared.currentUserId == userId else { return }
                        // The island grows from both, so it comes after them.
                        async let challenges: Void = ChallengeStore.shared.refreshIfNeeded()
                        if !GoalStore.shared.hasLoaded { await GoalStore.shared.load(userId: userId) }
                        await challenges
                        // Someone else may have signed in meanwhile, and
                        // loading would open the last person's island.
                        guard AuthStore.shared.currentUserId == userId else { return }
                        await IslandStore.shared.load(userId: userId)
                    }
                }
                if !TimelineStore.shared.hasLoaded {
                    await TimelineStore.shared.load(userId: userId)
                }
                // Phase F.1.2.weekstrip — load the week-strip data
                // alongside the day's notes. Same auth + selectedDate
                // trigger; same-week navigations short-circuit inside
                // the store so this is idempotent.
                await WeekStripStore.shared.load(
                    userId: userId,
                    day: TimelineStore.shared.selectedDate
                )
                // Phase F.1.2.daymarks — bulk fetch of per-day emoji
                // markers. Set is small (most users have <50 marked
                // days), so a single load on launch + user-change
                // covers the whole UX. `hasLoaded` short-circuits
                // re-fires from selectedDate changes.
                if !DayMarkStore.shared.hasLoaded {
                    await DayMarkStore.shared.load(userId: userId)
                }
                // Phase F.1.2.pageflip — warm the cache for the days
                // adjacent to `selectedDate` so the timeline doesn't
                // show empty state while a day's notes load mid-
                // navigation. ±7 days covers the dial's week-swipes
                // (the new selection lands at exactly +7/-7 from the
                // current week's same weekday) AND casual day-to-day
                // navigation in either direction. Concurrent + best-
                // effort — prefetch failures are silent inside the
                // store; the next on-demand `load(userId:)` will
                // surface any real error.
                let cal = Calendar.current
                let center = TimelineStore.shared.selectedDate
                await withTaskGroup(of: Void.self) { group in
                    for offset in (-7...7) where offset != 0 {
                        guard let day = cal.date(byAdding: .day, value: offset, to: center) else { continue }
                        group.addTask {
                            await TimelineStore.shared.prefetch(userId: userId, day: day)
                        }
                    }
                }
                // Reminders v1 — sync OS pending notifications now that
                // auth + the timeline data are warm. Idempotent; safe to
                // re-run on auth re-emits and day-switches (the scheduler
                // is an actor, calls serialize).
                await LocalReminderScheduler.shared.refreshAll()
                // For reading offline. Library fetches again when it's opened.
                await LibraryStore.shared.load(userId: userId, maxAge: 12 * 3600)
                await TimelineStore.shared.emptyOldDeletedNotes(userId: userId)
            }
            .onChange(of: ProgressStore.shared.hasLoaded) { _, loaded in
                if loaded { ChallengeStore.shared.bookHistoryLoaded() }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .background, let userId = AuthStore.shared.currentUserId {
                    LibraryStore.shared.saveOfflineCopy(userId: userId)
                }
                if newPhase == .active {
                    TimelineStore.shared.refreshCurrentDay()
                    TimelineStore.shared.retry()
                    HealthStore.shared.syncInBackground()
                    GoalReminderScheduler.shared.refreshSoon()
                    ChallengeStore.shared.refreshClock()
                    // Reminders v1 — re-sync OS pending notifications on
                    // every foreground transition (covers across-suspension
                    // gaps where the schedule could have drifted from the
                    // current set of reminder notes).
                    Task { await LocalReminderScheduler.shared.refreshAll() }
                }
            }
            // Reminders v1 — notification-tap deep-link. When the user
            // taps a delivered reminder banner, NotificationDelegate
            // writes the note's id into `NotificationRouter.shared`.
            // We observe, switch to Today, and select the note's day
            // so the user lands on the right context. Clearing the
            // pending id after consumption prevents repeat triggers
            // across body re-renders.
            // `initial: true` because a tap that launches the app is
            // recorded before this view exists.
            .onChange(of: NotificationRouter.shared.pendingTap, initial: true) { _, tap in
                guard let tap else { return }
                route(to: tap)
                NotificationRouter.shared.pendingTap = nil
            }
            // A goal's reminder opens the goal, where it can be checked off.
            .onChange(of: NotificationRouter.shared.pendingGoalId, initial: true) { _, id in
                guard let id else { return }
                NotificationRouter.shared.pendingGoalId = nil
                showsSettings = false
                (openedGoal, selection) = (id, .goals)
            }
            .onChange(of: NotificationRouter.shared.pendingChallengeId, initial: true) { _, id in
                guard let id else { return }
                NotificationRouter.shared.pendingChallengeId = nil
                showsSettings = false
                openedGoal = nil
                selection = .goals
                ChallengeStore.shared.opened = id
            }
    }

    /// The system tab bar: Liquid Glass, gets out of the way of the keyboard
    /// and of scrolling, and keeps each tab's place. Library has the search
    /// role, which puts it in its own button with its search field in the bar.
    private var tabs: some View {
        // The first tab carries the name and icon of the view it opens in
        // (Timeline or Board, from Settings).
        let todayView = AppPreferencesStore.shared.defaultTodayView
        return TabView(selection: $selection) {
            Tab(todayView.title, systemImage: todayView.systemImage, value: RootTab.today) {
                TimelineScreen(onOpenGoal: openGoal, writeAbout: $goalToWriteAbout)
                    .reportsCardFrames(for: .today)
            }
            // A day tapped in the calendar or on a chart opens on Today, also
            // when it's empty: that's where a note can be added to it.
            Tab(RootTab.calendar.title, systemImage: RootTab.calendar.systemImage, value: RootTab.calendar) {
                CalendarScreen(onOpenDay: openDay)
            }
            Tab(RootTab.goals.title, systemImage: RootTab.goals.systemImage, value: RootTab.goals) {
                GoalsScreen(onOpenDay: openDay, openedGoal: $openedGoal, openedChallenge: Bindable(ChallengeStore.shared).opened)
            }
            Tab(RootTab.progress.title, systemImage: RootTab.progress.systemImage, value: RootTab.progress) {
                ProgressScreen(onOpenDay: openDay, onOpenGoal: openGoal)
            }
            Tab(RootTab.library.title, systemImage: RootTab.library.systemImage, value: RootTab.library, role: .search) {
                LibraryScreen(onOpenDay: openDay)
                    .reportsCardFrames(for: .library)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .environment(\.writeAboutGoal) { goal, day in
            openDay(day.date())
            goalToWriteAbout = goal
        }
    }

    private func openDay(_ day: Date) {
        TimelineStore.shared.selectDate(day)
        selection = .today
    }

    private func openGoal(_ goal: Goal) {
        openedGoal = goal.id
        selection = .goals
    }

    // MARK: - Media viewer

    /// Handler injected into `EnvironmentValues.mediaTapHandler` so cards
    /// can fire `onTap` and have RootView flip into presentation. The
    /// `activeID`/`visibleID` split keeps the source card invisible
    /// across the entire close animation.
    private var mediaTapHandler: MediaTapHandler {
        MediaTapHandler(
            activeID: presentedMedia?.sourceID,
            visibleID: (presentedMedia ?? hidingMedia)?.sourceID
        ) { payload, sourceID in
            // Snapshot the source frame at tap time — frozen for the
            // open AND close animations so timeline scrolling /
            // re-layout behind the viewer doesn't move our target.
            // Fades in place if the card hasn't reported a frame yet.
            let frame = CardFrameStore.shared.frames[selection]?[sourceID]
            presentedMedia = PresentedMedia(
                sourceID: sourceID,
                payload: payload,
                sourceFrame: frame
            )
            withAnimation(.smooth(duration: 0.5)) {
                openProgress = 1
            }
        }
    }

    /// Opens the day of a tapped reminder. A loaded copy of the note knows
    /// best (it may have been moved since); otherwise the notification says
    /// when the event is.
    private func route(to tap: NotificationRouter.Tap) {
        selection = .today
        let note = TimelineStore.shared.findLoadedNote(by: tap.noteId)
        if let date = note?.occurredAt ?? tap.occurredAt {
            TimelineStore.shared.selectDate(date)
        }
    }

    /// Closes the viewer with the manual zoom-back. Keeps the overlay
    /// rendered via `hidingMedia` for the animation duration so the
    /// close runs in this overlay layer (above timeline + TabBar).
    /// `.smooth(duration: 0.5)` matched on both directions removes the
    /// spring-physics asymmetry that made open feel faster than close;
    /// the 510 ms deferred clear is just past the animation's end.
    private func dismissViewer() {
        hidingMedia = presentedMedia
        presentedMedia = nil
        withAnimation(.smooth(duration: 0.5)) {
            openProgress = 0
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(510))
            hidingMedia = nil
        }
    }
}

private extension View {
    /// Keeps the on-screen position of this tab's photos, so the viewer can
    /// zoom out of the one that was tapped. Kept per tab: tabs stay alive, and
    /// the same note can be in two of them.
    func reportsCardFrames(for tab: RootTab) -> some View {
        onPreferenceChange(CardFrameKey.self) { frames in
            CardFrameStore.shared.frames[tab] = frames
        }
    }
}

/// Composite id for the timeline's load `.task`. SwiftUI restarts the task
/// whenever any field changes, so the timeline re-fetches on either auth
/// transitions or selected-day changes — exactly the two events that
/// invalidate the currently-displayed list.
private struct TimelineLoadKey: Equatable {
    let userId: UUID?
    let date: Date
    let recoveries: Int
}

#Preview("Light") {
    RootView()
}

#Preview("Dark") {
    RootView().preferredColorScheme(.dark)
}
