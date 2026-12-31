import SwiftUI
import PhotosUI
import TipKit

struct TimelineScreen: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.layoutDirection) private var layoutDirection
    @Namespace private var editorNamespace

    @State private var isAddSheetPresented = false
    @State private var addChoice: AddSheet.Choice?
    @State private var isKeyboardVisible = false
    @State private var isWide = false
    @State private var deletedFeedback = 0
    @State private var creationBaseline: Set<UUID>?
    @State private var lastDay = TimelineStore.shared.selectedDate
    @State private var arrivingDay: Date?
    @State private var dayDirection: CGFloat = 1
    @State private var mediaEditorSource: TodayEditorSource = .camera
    @State private var cameraCapture: MediaNoteEditorScreen.InitialMedia?

    private var zoomNamespace: Namespace.ID? { reduceMotion ? nil : editorNamespace }

    @State private var viewMode: TimelineViewMode = AppPreferencesStore.shared.defaultTodayView
    @State private var boardLayout: BoardLayoutMode = .cards
    @State private var newNote: NewNoteRequest?

    /// What the add menu asked for. The preset travels with the request, and
    /// the sheet is presented from it: as two separate values, the first
    /// Workout or Reminder after launch opened a plain note, because the
    /// sheet was built before it could see the preset.
    private struct NewNoteRequest: Identifiable {
        let id = UUID()
        var preset: NoteDraftPreset?
        var resuming: SavedDraft?
        var source: TodayEditorSource?
    }

    /// One-shot guard for the `-devPresentWorkoutEditor` auto-present
    /// (DEBUG/UI-test only; DevFlags hard-returns false in Release).
    @State private var didAutoPresentWorkoutEditor = false

    @State private var isMediaPickerPresented = false
    @State private var mediaPickerItem: PhotosPickerItem?

    @State private var isCameraPresented = false

    @State private var pendingCapture: MediaNoteEditorScreen.InitialMedia?
    @State private var pendingDeleteId: UUID?
    @State private var editingMediaDetailsNoteId: UUID? = nil

    @State private var editingNote: MockNote?
    @State private var editSource: TodayEditorSource?
    @State private var isDatePickerPresented = false
    @State private var isHeaderScrolledAway = false
    /// A note just added here, to bring into view.
    @State private var addedNoteId: UUID?
    @State private var lastAddedBefore: UUID?

    @State private var isNewGoalPresented = false

    private struct IdeasRequest: Identifiable {
        let id = UUID()
        /// The one to show up close. `nil` shows them all.
        var first: NoteIdea?
    }
    @State private var ideas: IdeasRequest?
    @State private var pickedIdea: NoteIdea?

    var onOpenGoal: (Goal) -> Void = { _ in }

    @Environment(\.mediaTapHandler) private var mediaTapHandler

    private let cardActionsTip = CardActionsTip()

    private var notes: [MockNote] { TimelineStore.shared.notes }

    /// `true` while the initial / day-switch fetch is in flight. Drives
    /// the thin `LoadingBar` overlay at the top of the timeline.
    private var isLoadingNotes: Bool {
        !TimelineStore.shared.hasLoaded && !TimelineStore.shared.loadFailed
    }

    /// Notes the user has pinned (Phase E.5.15). Reading
    /// `PinStore.shared.pinnedIds` inside `body` registers this view as
    /// an observer so the Pinned section appears/disappears live as the
    /// user toggles pins.
    private var pinnedNotes: [MockNote] {
        let pinned = PinStore.shared.pinnedIds
        return notes.filter { pinned.contains($0.id) }
    }

    /// The complement — everything not pinned. Used as the input to the
    /// Board sub-mode layouts so a pinned note doesn't appear twice.
    private var unpinnedNotes: [MockNote] {
        let pinned = PinStore.shared.pinnedIds
        return notes.filter { !pinned.contains($0.id) }
    }

    /// Boolean projection of `pendingDeleteId` for the dialog's
    /// `isPresented:` binding (`.confirmationDialog` doesn't take an
    /// optional binding directly).
    private var pendingDeletePresented: Binding<Bool> {
        Binding(
            get: { pendingDeleteId != nil },
            set: { if !$0 { pendingDeleteId = nil } }
        )
    }

    /// Boolean projection of `editingMediaDetailsNoteId` for the
    /// `MediaDetailsEditSheet`'s `isPresented:` binding.
    private var editingMediaDetailsPresented: Binding<Bool> {
        Binding(
            get: { editingMediaDetailsNoteId != nil },
            set: { if !$0 { editingMediaDetailsNoteId = nil } }
        )
    }

    /// Closure passed into every card via the `onRequestDelete:` parameter.
    /// Cards call this from their `.contextMenu` Delete action; this just
    /// arms the confirmation dialog.
    private func requestDelete(_ noteId: UUID) {
        pendingDeleteId = noteId
    }

    /// Phase F.1.2.caption — closure passed to media cards' long-press
    /// menu via `onRequestEditMediaDetails:`. Arms the details-edit sheet
    /// (caption + occurredAt).
    private func requestEditMediaDetails(_ noteId: UUID) {
        editingMediaDetailsNoteId = noteId
    }

    private func requestEdit(_ noteId: UUID, source: TodayEditorSource? = nil) {
        guard let note = TimelineStore.shared.notes.first(where: { $0.id == noteId }),
              case .text = note.content else { return }
        editSource = source ?? .board(noteId)
        // Only a note missing its background photo has anything to wait for.
        if note.unreadColumns.contains(.background) {
            Task { editingNote = await TimelineStore.shared.completeNote(note) }
        } else {
            editingNote = note
        }
    }

    private func tapHandler(for note: MockNote, source: TodayEditorSource? = nil) -> (() -> Void)? {
        guard case .text = note.content else { return nil }
        return { requestEdit(note.id, source: source) }
    }


    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                if isWide { sidePanel }
                day
            }
            .tracksWide($isWide)
            .background(Color.DS.bg1)
            .toolbarVisibility(.hidden, for: .navigationBar)
        }
        .environment(\.todayEditorNamespace, zoomNamespace)
        .onChange(of: AppPreferencesStore.shared.defaultTodayView) { _, mode in
            viewMode = mode
        }
        .task(id: GoalLoadKey(month: TimelineStore.shared.selectedDate, hasLoaded: GoalStore.shared.hasLoaded)) {
            await GoalStore.shared.loadMonth(containing: TimelineStore.shared.selectedDate)
        }
        .onChange(of: TimelineStore.shared.selectedDate) { _, date in
            prepareDayArrival(date)
        }
        .sensoryFeedback(.success, trigger: TimelineStore.shared.lastAddedNoteId)
        .sensoryFeedback(.impact(weight: .light), trigger: deletedFeedback)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardVisible = false
        }
        .sheet(isPresented: $isAddSheetPresented, onDismiss: openAddChoice) {
            AddSheet { addChoice = $0 }
        }
        .sheet(isPresented: $isNewGoalPresented) { NewGoalSheet() }
        .sheet(item: $ideas, onDismiss: startFromIdea) { request in
            IdeasScreen(first: request.first) { pickedIdea = $0 }
        }
        // Dev/UI-test entry: present the Workout editor directly (see
        // DevFlags.presentWorkoutEditor).
        .task {
            if DevFlags.presentWorkoutEditor, !didAutoPresentWorkoutEditor {
                didAutoPresentWorkoutEditor = true
                openNewNote(preset: .workout())
            }
        }
        .photosPicker(
            isPresented: $isMediaPickerPresented,
            selection: $mediaPickerItem,
            matching: .any(of: [.images, .videos]),
            preferredItemEncoding: .current,
            photoLibrary: .shared()
        )
        .onChange(of: mediaPickerItem) { _, newItem in
            // PhotosPicker dismisses on selection — wrap the picked
            // item in InitialMedia and assign to pendingCapture; the
            // .sheet(item:) binding below presents the editor with that
            // data. No separate isPresented boolean to coordinate.
            if let newItem {
                beginCreation()
                pendingCapture = MediaNoteEditorScreen.InitialMedia(source: .pickerItem(newItem))
            }
        }
        .fullScreenCover(isPresented: $isCameraPresented, onDismiss: {
            pendingCapture = cameraCapture
            cameraCapture = nil
            if pendingCapture == nil { finishCreation() }
        }) {
            CameraPicker { capture in
                switch capture {
                case .image(let image):
                    cameraCapture = MediaNoteEditorScreen.InitialMedia(source: .cameraImage(image))
                case .video(let url):
                    cameraCapture = MediaNoteEditorScreen.InitialMedia(source: .cameraVideoURL(url))
                case nil:
                    break
                }
                isCameraPresented = false
            }
            .ignoresSafeArea()
        }
        .sheet(item: $newNote, onDismiss: finishCreation) { request in
            NoteEditorScreen(preset: request.preset, resuming: request.resuming)
                .todayEditorDestination(request.source, in: zoomNamespace)
        }
        .sheet(item: $editingNote) { note in
            NoteEditorScreen(editing: note)
                .todayEditorDestination(editSource, in: zoomNamespace)
        }
        .sheet(item: $pendingCapture, onDismiss: {
            mediaPickerItem = nil
            finishCreation()
        }) { capture in
            MediaNoteEditorScreen(initialMedia: capture)
                .todayEditorDestination(mediaEditorSource, in: zoomNamespace)
        }
        // Phase F.1.2.caption — long-press → "Edit details" sheet for
        // media notes. Light-weight: caption field + date+time picker +
        // Cancel/Save. Reconstructs the MockNote with the updated
        // payload + occurredAt and routes through `TimelineStore.update`
        // (which handles the optimistic in-memory swap + background
        // persist).
        .sheet(isPresented: editingMediaDetailsPresented) {
            if let id = editingMediaDetailsNoteId,
               let note = TimelineStore.shared.notes.first(where: { $0.id == id }) {
                MediaDetailsEditSheet(
                    initialCaption: note.mediaPayload?.caption,
                    initialOccurredAt: note.occurredAt,
                    initialCapturedAt: note.mediaPayload?.capturedAt,
                    onSave: { newCaption, newOccurredAt in
                        TimelineStore.shared.updateMediaDetails(
                            noteId: id, caption: newCaption, occurredAt: newOccurredAt
                        )
                    }
                )
            }
        }
        // Phase F.0.3 — graphical date picker for "jump to any date."
        // Tapping the header date column opens this. `.medium` detent
        // keeps the calendar comfortably sized without taking the whole
        // screen.
        .sheet(isPresented: $isDatePickerPresented) {
            DatePickerSheet(
                selection: TimelineStore.shared.selectedDate,
                onSelect: { picked in
                    selectDay(picked)
                    isDatePickerPresented = false
                },
                onDismiss: { isDatePickerPresented = false }
            )
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        // Phase E.5.17 — delete confirmation uses `.alert` (centered
        // modal) instead of `.confirmationDialog` (bottom action sheet).
        // For irreversible single-item destruction Apple consistently
        // uses an alert (Notes / Photos / Calendar / Reminders all do);
        // action sheets are reserved for multi-option pickers.
        .alert(
            "Delete this note?",
            isPresented: pendingDeletePresented,
            presenting: pendingDeleteId
        ) { id in
            Button("Delete", role: .destructive) {
                withAnimation(reduceMotion ? .easeOut(duration: 0.16) : .snappy(duration: 0.24)) {
                    TimelineStore.shared.delete(noteId: id)
                    deletedFeedback += 1
                }
                CardActionsTip.usedCardActions()
                pendingDeleteId = nil
            }
            Button("Keep", role: .cancel) {
                pendingDeleteId = nil
            }
        } message: { _ in
            Text("You can bring it back from Recently Deleted in Library.")
        }
    }

    /// The day's notes, with the bar for adding one.
    private var day: some View {
        ScrollViewReader { scroller in
            ScrollView {
                // Not lazy: a lazy stack guesses the height of cards it
                // hasn't drawn, and with photo cards reporting where they are
                // the two kept correcting each other and froze the app. A day
                // is a handful of notes.
                VStack(alignment: .leading, spacing: 12) {
                    if !isWide {
                        header
                            .padding(.horizontal, 16)

                        if !GoalStore.shared.active(on: CalendarDay(TimelineStore.shared.selectedDate)).isEmpty {
                            GoalRingsRow(
                                day: CalendarDay(TimelineStore.shared.selectedDate),
                                onWrite: writeAbout, onOpen: onOpenGoal, onCheckOff: announceCheckOff
                            )
                        } else if TimelineStore.shared.isViewingToday {
                            NewYearCard { isNewGoalPresented = true }
                                .padding(.horizontal, 16)
                        }
                    }

                    if cardsOrderBarVisible {
                        resetOrderRow
                            .padding(.horizontal, 16)
                    }

                    content
                        .padding(.horizontal, 16)
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 30)
                                .onEnded { value in
                                    guard viewMode == .timeline || boardLayout != .grouped || notes.isEmpty else { return }
                                    let dx = value.translation.width
                                    let dy = value.translation.height
                                    guard abs(dx) > abs(dy) * 1.5, abs(dx) > 60 else { return }
                                    let forward = layoutDirection == .leftToRight ? dx < 0 : dx > 0
                                    shiftDay(forward ? 1 : -1)
                                }
                        )
                        .id(TimelineStore.shared.selectedDate)
                        .transition(.opacity)

                    if notes.count >= 3, creationBaseline == nil, editingNote == nil {
                        TipView(cardActionsTip)
                            .tipBackground(Color.DS.bg2)
                            .padding(.horizontal, 16)
                    }
                }
                .padding(.vertical, 6)
                // A board fills a wide space with more columns instead.
                .readableWidth(viewMode == .timeline ? WideLayout.readable : .infinity)
            }
            .onChange(of: addedNoteId) { _, id in
                guard let id else { return }
                addedNoteId = nil
                withAnimation(reduceMotion ? nil : .smooth) { scroller.scrollTo(id, anchor: .center) }
            }
        }
        // The big date is about this tall.
        .onScrollGeometryChange(for: Bool.self) {
            $0.contentOffset.y + $0.contentInsets.top > 48
        } action: { _, isPast in
            withAnimation(.easeOut(duration: 0.18)) { isHeaderScrolledAway = isPast }
        }
        .overlay(alignment: .top) {
            if isHeaderScrolledAway, !isWide { scrolledDate.transition(.opacity) }
        }
        .noticeToast(onView: selectDay, onWrite: { writeAbout($0, on: $1) }, aboveBottomBar: true)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            captureBar
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .readableWidth()
                .background {
                    // Cards fade out behind the bar, so its text stays readable.
                    LinearGradient(
                        stops: [.init(color: Color.DS.bg1.opacity(0), location: 0),
                                .init(color: Color.DS.bg1.opacity(0.9), location: 0.35),
                                .init(color: Color.DS.bg1, location: 1)],
                        startPoint: .top, endPoint: .bottom
                    )
                    .padding(.top, -20)
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
                }
                .opacity(isKeyboardVisible ? 0 : 1)
                .allowsHitTesting(!isKeyboardVisible)
                .accessibilityHidden(isKeyboardVisible)
        }
        .overlay(alignment: .top) {
            if isLoadingNotes {
                LoadingBar()
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: isLoadingNotes)
        .animation(.easeOut(duration: 0.18), value: viewMode)
        .animation(.easeOut(duration: 0.18), value: boardLayout)
    }

    /// On a wide screen the date, week and goals stay in view next to the
    /// notes, so another day or a goal is one tap away however far the notes
    /// have been scrolled.
    private var sidePanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if !GoalStore.shared.active(on: CalendarDay(TimelineStore.shared.selectedDate)).isEmpty {
                    GoalRingsList(
                        day: CalendarDay(TimelineStore.shared.selectedDate),
                        onWrite: writeAbout, onOpen: onOpenGoal, onCheckOff: announceCheckOff
                    )
                } else if TimelineStore.shared.isViewingToday {
                    NewYearCard { isNewGoalPresented = true }
                }
            }
            .padding(.leading, 16)
            .padding(.vertical, 6)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .frame(width: dynamicTypeSize.isAccessibilitySize ? 400 : 330)
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            let row = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 6))
            row {
                Button {
                    isDatePickerPresented = true
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(dayOfWeek)
                            .font(.DS.sans(size: 11, weight: .bold))
                            .tracking(0.88)
                            .textCase(.uppercase)
                            .foregroundStyle(Color.DS.fg2)
                        ViewThatFits(in: .horizontal) {
                            Text(TimelineStore.shared.selectedDate.formatted(.dateTime.month(.wide).day()))
                                .lineLimit(1)
                            Text(TimelineStore.shared.selectedDate.formatted(.dateTime.month(.abbreviated).day()))
                        }
                        .font(.DS.serif(size: 28, weight: .bold))
                        .foregroundStyle(Color.DS.ink)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(TimelineStore.shared.selectedDate.formatted(date: .complete, time: .omitted))
                .accessibilityHint("Opens a calendar to pick another day.")
                .accessibilityAddTraits(.isHeader)
                .accessibilityAction(named: Text("Previous day")) { shiftDay(-1) }
                .accessibilityAction(named: Text("Next day")) { shiftDay(1) }

                HStack(spacing: 6) {
                    if !TimelineStore.shared.isViewingToday {
                        Button {
                            selectDay(TimelineStore.shared.currentDay)
                        } label: {
                            Text("Today")
                                .padding(.horizontal, 8)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Jump to today")
                    }
                    if viewMode == .board { boardSubModeMenu }
                    Button {
                        viewMode = viewMode == .timeline ? .board : .timeline
                    } label: {
                        Image(systemName: viewMode == .timeline ? "square.grid.2x2" : "list.bullet")
                            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel(viewMode == .timeline ? "Show board" : "Show timeline")
                    ProfileButton()
                        .glassEffect(.regular.interactive(), in: .circle)
                }
            }
            weekStrip
        }
    }

    private func shiftDay(_ days: Int) {
        if let date = Calendar.current.date(byAdding: .day, value: days, to: TimelineStore.shared.selectedDate) {
            selectDay(date)
        }
    }

    private func selectDay(_ date: Date) {
        prepareDayArrival(Calendar.current.startOfDay(for: date))
        withAnimation(.easeOut(duration: 0.16)) { TimelineStore.shared.selectDate(date) }
    }

    private func prepareDayArrival(_ date: Date) {
        guard date != lastDay else { return }
        let direction: CGFloat = date > lastDay ? 1 : -1
        dayDirection = layoutDirection == .leftToRight ? direction : -direction
        arrivingDay = date
        lastDay = date
    }

    /// Wraps `WeekStripView` with bindings to the live stores.
    /// `WeekStripStore.daysWithNotes` is read inside `body` so the
    /// Observation framework re-renders the strip when a note add /
    /// delete / week-change updates the set. Phase F.1.2.midnight —
    /// also reads `TimelineStore.currentDay` so the today indicator
    /// re-positions when midnight rolls over. Phase F.1.2.daymarks —
    /// reads `DayMarkStore.shared.marks` so the per-day emoji badge
    /// re-renders on long-press → pick / clear.
    private var weekStrip: some View {
        WeekStripView(
            selectedDay: TimelineStore.shared.selectedDate,
            currentDay: TimelineStore.shared.currentDay,
            filledDays: WeekStripStore.shared.daysWithNotes,
            onTap: selectDay,
            dayMarks: DayMarkStore.shared.marks
        )
    }

    /// Top-right Menu picker for the Board sub-mode (Cards / Stack /
    /// Group). Uses SwiftUI's `Picker` inside a `Menu` so the active
    /// option auto-renders with a checkmark — native iOS pattern.
    private var boardSubModeMenu: some View {
        Menu {
            Picker("Board layout", selection: $boardLayout) {
                ForEach(BoardLayoutMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.systemImage)
                        .tag(mode)
                }
            }
        } label: {
            Image(systemName: boardLayout.systemImage)
                .frame(width: 44, height: 44)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel("Board layout")
        .accessibilityValue(boardLayout.title)
    }

    private var dayOfWeek: String {
        let date = TimelineStore.shared.selectedDate
        let weekday = date.formatted(.dateTime.weekday(.wide))
        // Phase F.1.2.midnight — relative-day labels compare against the
        // observed `currentDay` rather than calling
        // `Calendar.current.isDateInToday(_:)` etc. The latter reads
        // `Date()` each invocation but isn't observed, so the label
        // wouldn't update at midnight. Reading `currentDay` here
        // registers TimelineScreen as an observer; midnight rollover
        // crossfades the label via the `withAnimation` in the store.
        let today = TimelineStore.shared.currentDay
        let cal = Calendar.current
        if date == today { return "Today · \(weekday)" }
        if let yesterday = cal.date(byAdding: .day, value: -1, to: today),
           date == yesterday { return "Yesterday · \(weekday)" }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: today),
           date == tomorrow { return "Tomorrow · \(weekday)" }
        return weekday
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        let store = TimelineStore.shared
        VStack(alignment: .leading, spacing: 16) {
            if let status = syncStatus {
                banner(status, icon: "icloud.slash", action: "Try again") { TimelineStore.shared.retry() }
                    .padding(.horizontal, viewMode == .timeline ? 12 : 8)
            }
            if !notes.isEmpty {
                switch viewMode {
                case .timeline: timelineContent
                case .board: boardContent
                }
            } else if store.loadFailed {
                loadFailedState
            } else if store.hasLoaded || store.notesByDay[store.selectedDate] != nil {
                emptyState
            } else {
                // Still loading. "Nothing yet" would be a guess, and the bar
                // at the top says what's happening.
                Color.clear.frame(height: 1)
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.16) : .snappy(duration: 0.28),
                   value: localInsertions)
    }

    /// What the user should know about notes that haven't reached the server
    /// or a day that couldn't be refreshed. The empty day has its own message.
    private var syncStatus: String? {
        let store = TimelineStore.shared
        if store.unstoredCount > 0 {
            return "Some changes couldn't be stored on this iPhone. Keep the app open until they sync, or free up some space."
        }
        switch store.unsavedNoteIds.count {
        case 1... where store.loadFailed:
            return "Couldn't load this whole day. Your changes are safe on this iPhone."
        case 0: return store.loadFailed && !notes.isEmpty ? "Couldn't refresh this day." : nil
        case 1: return "1 change hasn't synced yet. It's safe on this iPhone."
        case let count: return "\(count) changes haven't synced yet. They're safe on this iPhone."
        }
    }

    private func banner(
        _ message: String, icon: String, action: String, perform: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(Color.DS.fg2)
                .accessibilityHidden(true)
            Text(message)
                .font(.DS.small)
                .foregroundStyle(Color.DS.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action, action: perform)
                .font(.DS.sans(size: 14, weight: .semibold))
                .foregroundStyle(Color.DS.sageDeep)
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.DS.border1, lineWidth: 0.5)
        }
    }

    /// A pinned note stays in its chronological position as well.
    @ViewBuilder
    private var timelineContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !pinnedNotes.isEmpty {
                pinnedSection
            }
            timelineView
        }
    }

    /// Board layouts receive only the unpinned notes below the shelf.
    @ViewBuilder
    private var boardContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !pinnedNotes.isEmpty {
                pinnedSection
            }
            switch boardLayout {
            case .cards:
                cardsBoardGrid
            case .grouped:
                groupedView
            case .stacked:
                StackedBoardView(
                    groups: groupedNotes,
                    onRequestDelete: { requestDelete($0) },
                    onRequestEdit: { requestEdit($0) },
                    mediaTapHandler: mediaTapHandler,
                    onRequestEditMediaDetails: { requestEditMediaDetails($0) }
                )
            }
        }
    }

    /// Board shows pinned notes only here. Timeline also keeps their chronological cards.
    @ViewBuilder
    private var pinnedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "pin.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.DS.honey)
                Text("Pinned")
                    .font(.DS.sans(size: 11, weight: .bold))
                    .tracking(0.88)
                    .textCase(.uppercase)
                    .foregroundStyle(Color.DS.honey)
                Text("\(pinnedNotes.count)")
                    .font(.DS.sans(size: 11, weight: .medium))
                    .foregroundStyle(Color.DS.fg2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)

            if viewMode == .timeline {
                ForEach(pinnedNotes) { note in
                    // The chronological copy owns the shared viewer frame for this note.
                    timelineCard(note, source: .pinned(note.id), mediaHandler: nil)
                }
            } else if boardLayout == .grouped {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(pinnedNotes) { note in
                            pinnedBoardCard(note)
                                .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in
                                    width * 0.55
                                }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
            } else {
                KeepGrid(items: pinnedNotes) { note in pinnedBoardCard(note) }
            }
        }
        .padding(.bottom, 4)
    }

    private func pinnedBoardCard(_ note: MockNote) -> some View {
        KeepCard(
            note: note,
            onRequestDelete: { requestDelete($0.id) },
            onTap: tapHandler(for: note),
            mediaTapHandler: mediaTapHandler,
            onRequestEditMediaDetails: { requestEditMediaDetails($0.id) }
        )
    }

    /// Cards-layout 2-col masonry, pure SwiftUI.
    ///
    /// Reorder uses `.draggable` + `.dropDestination` (iOS system drag,
    /// arbitrates cleanly with the parent `ScrollView`'s pan); masonry
    /// is a custom `Layout` that measures and places each card in the
    /// same render context. See `CardsBoardView` for the rationale on
    /// why this replaced the previous `UICollectionView` bridge.
    private var cardsBoardGrid: some View {
        CardsBoardView(
            notes: CardOrder.sorted(unpinnedNotes),
            onRequestDelete: requestDelete,
            onRequestEdit: { requestEdit($0) },
            mediaTapHandler: mediaTapHandler,
            onRequestEditMediaDetails: requestEditMediaDetails
        )
    }

    /// Visible on the Cards layout when the user has rearranged this day.
    private var cardsOrderBarVisible: Bool {
        viewMode == .board
            && boardLayout == .cards
            && unpinnedNotes.contains { $0.position != nil }
    }

    /// "Reset to chronological" pill — restores the default oldest-→-newest
    /// order, for this day only.
    private var resetOrderRow: some View {
        HStack {
            Spacer()
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    TimelineStore.shared.resetCardOrder()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Reset order")
                        .font(.DS.sans(size: 12, weight: .semibold))
                }
                .foregroundStyle(Color.DS.fg2)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(
                    Capsule(style: .continuous).fill(Color.DS.bg2)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.DS.border1, lineWidth: 0.5)
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reset card order to chronological")
        }
    }

    // MARK: - Grouped view

    /// Cards organized into sections by `NoteType`. Sections appear in
    /// `NoteType.ordered` order so the layout stays stable as notes are
    /// added or removed (sections without any notes are filtered out).
    ///
    /// **Phase E.5.11 — horizontal rail per section.** Each section is a
    /// horizontal `ScrollView` of cards (Apple Music / App Store rail
    /// pattern) instead of a 2-col vertical grid. Trade-offs:
    ///
    /// - Carves out a meaningfully different role from Stack (compact
    ///   collapsed glance) and Cards (free 2-col masonry) — Group is now
    ///   "all types visible at once, swipe each row to browse deep
    ///   types" without one busy type pushing every other type off screen.
    /// - Cards use a uniform width (~55% of the container, so 2 fit per
    ///   screen with a peek of the third — visual affordance for "more
    ///   to swipe"). Heights stay intrinsic per card, capped by the
    ///   existing `KeepCard.maxHeight`. Section height = tallest card.
    /// - `.scrollTargetBehavior(.viewAligned)` snaps the scroll to card
    ///   boundaries so flicks land cleanly.
    private var groupedView: some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(groupedNotes, id: \.type) { group in
                VStack(alignment: .leading, spacing: 10) {
                    groupHeader(type: group.type, count: group.notes.count)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(group.notes) { note in
                                KeepCard(
                                    note: note,
                                    onRequestDelete: { requestDelete($0.id) },
                                    onTap: tapHandler(for: note),
                                    mediaTapHandler: mediaTapHandler,
                                    onRequestEditMediaDetails: { requestEditMediaDetails($0.id) }
                                )
                                    // ~55% of the visible scroll width:
                                    // shows ~2 cards with a peek of the
                                    // next so the user knows the rail
                                    // is scrollable. iOS 17 closure form
                                    // keeps this responsive across
                                    // device sizes.
                                    .containerRelativeFrame(
                                        .horizontal,
                                        alignment: .leading
                                    ) { width, _ in
                                        width * 0.55
                                    }
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                }
            }
        }
    }

    private func groupHeader(type: NoteType, count: Int) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(type.color)
                .frame(width: 8, height: 8)
            Text(type.title)
                .font(.DS.sans(size: 11, weight: .bold))
                .tracking(0.88)  // 0.08em at 11pt
                .textCase(.uppercase)
                .foregroundStyle(Color.DS.ink)
            Text("\(count)")
                .font(.DS.sans(size: 11, weight: .medium))
                .foregroundStyle(Color.DS.fg2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }

    /// Notes grouped by `NoteType`, preserving the canonical type ordering.
    /// Empty types are filtered so the layout doesn't render hollow headers.
    /// Phase E.5.15 — operates on `unpinnedNotes` so pinned items don't
    /// double up between the Pinned section and their type grouping.
    private var groupedNotes: [(type: NoteType, notes: [MockNote])] {
        let byType = Dictionary(grouping: unpinnedNotes, by: \.type)
        return NoteType.ordered(present: byType.keys).compactMap { type in
            guard let group = byType[type], !group.isEmpty else { return nil }
            return (type, group)
        }
    }

    private var timelineView: some View {
        VStack(spacing: 8) {
            ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
                timelineCard(note, source: .timeline(note.id), mediaHandler: mediaTapHandler)
                    .modifier(DayCardArrival(
                        day: TimelineStore.shared.selectedDate,
                        shouldAnimate: arrivingDay == TimelineStore.shared.selectedDate
                            && index < 6 && !localInsertions.contains(note.id),
                        direction: dayDirection,
                        delay: Double(min(index, 5)) * 0.02
                    ))
                    .scrollTransition(.interactive) { [reduceMotion] card, phase in
                        card.scaleEffect(reduceMotion || phase.isIdentity ? 1 : 0.985)
                            .opacity(reduceMotion || phase.isIdentity ? 1 : 0.96)
                    }
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.97).combined(with: .opacity))
            }
        }
    }

    private func timelineCard(_ note: MockNote, source: TodayEditorSource,
                              mediaHandler: MediaTapHandler?) -> some View {
        NoteCard(
            type: note.type,
            title: note.cardTitle,
            time: note.occurredAt?.formatted(date: .omitted, time: .shortened),
            background: note.resolvedBackgroundStyle,
            titleStyle: note.titleStyle,
            media: note.mediaPayload,
            noteId: note.id,
            onRequestDelete: requestDelete,
            onTap: tapHandler(for: note, source: source),
            mediaTapHandler: mediaHandler,
            onRequestEditMediaDetails: requestEditMediaDetails,
            occurredAt: note.occurredAt,
            notificationOffsets: note.notificationOffsets,
            repeatRule: note.repeatRule,
            completedAt: note.completedAt,
            cancelledAt: note.cancelledAt,
            workoutEntries: note.workoutEntries,
            workoutDurationSeconds: note.workoutDurationSeconds,
            workoutActivity: note.workoutActivity,
            workoutEffort: note.workoutEffort,
            isHealthImport: note.showsHealthChip,
            details: note.details,
            textBlocks: note.timelineBlocks
        )
        .todayEditorSource(source, in: zoomNamespace)
    }

    private var emptyState: some View {
        EmptyDayView(isNew: hasNoNotes) { idea in
            ideas = IdeasRequest(first: idea)
        }
    }

    /// `false` until that's certain.
    private var hasNoNotes: Bool {
        LibraryStore.shared.hasLoaded && LibraryStore.shared.entries.isEmpty
            && TimelineStore.shared.notesByDay.values.allSatisfy(\.isEmpty)
    }

    private func startFromIdea() {
        guard let idea = pickedIdea else { return }
        pickedIdea = nil
        openNewNote(preset: idea.preset)
    }

    private var loadFailedState: some View {
        ContentUnavailableView {
            Label {
                Text("Couldn't load this day").font(.DS.h3)
            } icon: {
                Image(systemName: "icloud.slash").fontWeight(.light)
            }
        } description: {
            Text("Check your connection. You can still add notes. They'll sync when you're back online.")
                .font(.DS.small)
        } actions: {
            Button("Try again") { TimelineStore.shared.retry() }
                .buttonStyle(.bordered)
        }
        .padding(.top, 12)
    }

    /// Keeps the day in view, and the clock readable, once the big date has
    /// scrolled away.
    private var scrolledDate: some View {
        Button {
            isDatePickerPresented = true
        } label: {
            Text(TimelineStore.shared.selectedDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                .font(.DS.sans(size: 15, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The big date above says the same and takes the same action.
        .accessibilityHidden(true)
        .background {
            LinearGradient(
                stops: [.init(color: Color.DS.bg1, location: 0),
                        .init(color: Color.DS.bg1, location: 0.8),
                        .init(color: Color.DS.bg1.opacity(0), location: 1)],
                startPoint: .top, endPoint: .bottom
            )
            .padding(.bottom, -16)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
        }
    }

    // MARK: - Quick capture

    private var captureBar: some View {
        HStack(spacing: 8) {
            Group {
                if let draft = DraftStorage.shared.unfinished.first {
                    Button {
                        openNewNote(resuming: draft.id == DraftStorage.sharedDraftId ? nil : draft,
                                    source: .write)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "square.and.pencil")
                            Text(draftTitle(draft))
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text("Continue")
                                .fontWeight(.semibold)
                        }
                        .font(.DS.small)
                        .foregroundStyle(Color.DS.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Continue draft: \(draftTitle(draft))")
                    .todayEditorSource(.write, in: zoomNamespace)
                } else {
                    let row = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
                    row {
                        Button {
                            openNewNote(source: .write)
                        } label: {
                            Text("What's on your mind?")
                                .font(.DS.small)
                                .foregroundStyle(Color.DS.ink)
                                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                                .padding(.leading, 14)
                                .padding(.trailing, dynamicTypeSize.isAccessibilitySize ? 14 : 0)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("What's on your mind? Write a note")
                        .todayEditorSource(.write, in: zoomNamespace)

                        HStack(spacing: 0) {
                            cameraMenu
                            Button {
                                openNewNote(preset: .log(.mood), source: .mood)
                            } label: {
                                Image(systemName: "face.smiling")
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Log a mood")
                            .todayEditorSource(.mood, in: zoomNamespace)
                        }
                    }
                }
            }
            .foregroundStyle(Color.DS.ink)
            .glassEffect(.regular.interactive(), in: .capsule)

            Button {
                isAddSheetPresented = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.DS.bg1)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.circle)
            .tint(Color.DS.sage)
            .accessibilityLabel("Add a note")
            .todayEditorSource(.add, in: zoomNamespace)
        }
    }

    private var cameraMenu: some View {
        Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Camera", systemImage: "camera") { openCamera(source: .camera) }
            }
            Button("Gallery", systemImage: "photo.on.rectangle") { openGallery(source: .camera) }
        } label: {
            Image(systemName: "camera")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Add a photo or video")
        .todayEditorSource(.camera, in: zoomNamespace)
    }

    private func draftTitle(_ draft: SavedDraft) -> String {
        let title = draft.contents.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "Unfinished note" : title
    }

    private func openNewNote(preset: NoteDraftPreset? = nil, resuming: SavedDraft? = nil,
                             source: TodayEditorSource? = nil) {
        beginCreation()
        newNote = NewNoteRequest(preset: preset, resuming: resuming, source: source)
    }

    private func openGallery(source: TodayEditorSource) {
        mediaEditorSource = source
        isMediaPickerPresented = true
    }

    private func openCamera(source: TodayEditorSource) {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return }
        mediaEditorSource = source
        beginCreation()
        isCameraPresented = true
    }

    private func openAddChoice() {
        let choice = addChoice
        addChoice = nil
        switch choice {
        case .write: openNewNote(source: .add)
        case .log(let type): openNewNote(preset: .log(type), source: .add)
        case .again(let note): openNewNote(preset: .again(note), source: .add)
        case .gallery: openGallery(source: .add)
        case .camera: openCamera(source: .add)
        case .goal: isNewGoalPresented = true
        case .ideas: ideas = IdeasRequest()
        case nil: break
        }
    }

    private func writeAbout(_ goal: Goal) { openNewNote(preset: .about(goal)) }

    /// From the toast, which stays up when the day on screen changes.
    private func writeAbout(_ goal: Goal, on day: Date) {
        openNewNote(preset: .about(goal, on: day, viewing: TimelineStore.shared.selectedDate))
    }

    private func announceCheckOff(_ goal: Goal) {
        TimelineStore.shared.notice = .checkedOff(goal, TimelineStore.shared.selectedDate)
    }

    // The editor writes to the local outbox synchronously on save.
    private var localInsertions: Set<UUID> {
        guard let creationBaseline else { return [] }
        return TimelineStore.shared.unsentNoteIds.subtracting(creationBaseline)
    }

    private func beginCreation() {
        creationBaseline = TimelineStore.shared.unsentNoteIds
        lastAddedBefore = TimelineStore.shared.lastAddedNoteId
    }

    private func finishCreation() {
        creationBaseline = nil
        let added = TimelineStore.shared.lastAddedNoteId
        if added != lastAddedBefore { addedNoteId = added }
    }
}

private struct DayCardArrival: ViewModifier {
    let day: Date
    let shouldAnimate: Bool
    let direction: CGFloat
    let delay: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasArrived = false

    func body(content: Content) -> some View {
        content
            .opacity(!shouldAnimate || hasArrived ? 1 : 0)
            .offset(x: shouldAnimate && !hasArrived && !reduceMotion ? direction * 12 : 0)
            .task(id: day) {
                guard shouldAnimate else {
                    hasArrived = true
                    return
                }
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.20).delay(reduceMotion ? 0 : delay)) {
                    hasArrived = true
                }
            }
    }
}

// MARK: - Previews

#Preview("Timeline view, light") {
    TimelineScreen()
}

#Preview("Timeline view, dark") {
    TimelineScreen()
        .preferredColorScheme(.dark)
}
