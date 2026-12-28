import SwiftUI
import PhotosUI
import TipKit

/// The Daily Timeline — primary surface of DailyCadence.
///
/// Matches wireframe Screen 2 + the Timeline.jsx prototype in the design
/// system's mobile UI kit:
/// - Navigation bar: which day this is, Today, board layout, Settings
/// - Big serif date with arrows, the week strip
/// - Segmented view switcher (Timeline | Board)
/// - Timeline view: vertical rail of `NoteCard`s connected by a sage-dotted line
/// - Board view: 2-column Keep-style masonry of `KeepCard`s
/// - Glass add button floating at bottom-right to open the note editor
struct TimelineScreen: View {
    /// Optional closure invoked when the top-bar gear is tapped.
    /// `RootView` wires this to switch the active `RootTab` to
    /// `.settings`. Optional + default-nil so previews and any tests
    /// that instantiate `TimelineScreen()` directly keep compiling.
    var onOpenSettings: (() -> Void)? = nil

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
    }

    /// One-shot guard for the `-devPresentWorkoutEditor` auto-present
    /// (DEBUG/UI-test only; DevFlags hard-returns false in Release).
    @State private var didAutoPresentWorkoutEditor = false

    /// Drives the photo/video editor flow when the user picks
    /// "Photo or video" from the FAB menu (Phase E.3).
    @State private var isMediaPickerPresented = false
    @State private var mediaPickerItem: PhotosPickerItem?

    /// Phase F.1.1b'.camera — drives the camera capture flow when the
    /// user picks "Take Photo or Video" from the FAB menu. The captured
    /// asset (image OR video URL) seeds `pendingCapture`; the editor
    /// opens with that as its initial source.
    @State private var isCameraPresented = false

    /// Phase F.1.2.cameraflow — drives the media editor's presentation
    /// via `.sheet(item:)`. When non-nil, SwiftUI presents the editor
    /// with this initial source. Setting this to a fresh
    /// `InitialMedia(source: ...)` is the ONLY way to open the editor —
    /// no separate `isMediaEditorPresented` boolean. Data-driven
    /// presentation eliminates the cover-dismiss / sheet-present race
    /// that lost the captured photo on first-ever camera trips
    /// (UIKit's modal stack rejected the simultaneous transition).
    @State private var pendingCapture: MediaNoteEditorScreen.InitialMedia?

    /// The note id the user has asked to delete (Phase E.5.15). When
    /// non-nil, drives the `.confirmationDialog`. The card's
    /// `.contextMenu` Delete action sets this; user confirmation in
    /// the dialog calls `TimelineStore.shared.delete(noteId:)`.
    @State private var pendingDeleteId: UUID? = nil

    /// Phase F.1.2.caption — id of the media note whose caption + time
    /// the user is editing. When non-nil, presents `MediaDetailsEditSheet`.
    /// On save, the sheet's callback reconstructs the `MockNote` with an
    /// updated payload + occurredAt and forwards to `TimelineStore.update`.
    @State private var editingMediaDetailsNoteId: UUID? = nil

    /// Phase F.1.0 — note the user has tapped to view+edit. When
    /// non-nil, presents `NoteEditorScreen(editing:)` as a sheet.
    /// Tapped from `NoteCard` / `KeepCard`'s `onTap` closures via
    /// `requestEdit(_:)`, which also filters out non-text variants
    /// (their editing flow isn't built yet).
    @State private var editingNote: MockNote? = nil

    /// First-launch discoverability hint for the long-press → context
    /// menu affordance. Auto-dismisses the first time the user pins or
    /// deletes a card via the menu (see `CardActionsTip`).
    private let cardActionsTip = CardActionsTip()

    /// Date picker sheet presentation. Tapping the header date column
    /// opens a graphical `DatePicker` so the user can jump to any day.
    @State private var isDatePickerPresented = false

    /// Phase F.1.1b'.zoom — media viewer state lives at `RootView` so
    /// the viewer overlay can render above the tab bar. The handler
    /// is injected through environment; cards read it directly.
    @Environment(\.mediaTapHandler) private var mediaTapHandler

    /// Read-through to `TimelineStore.shared.notes`. Reading inside `body`
    /// registers this view as an observer of the @Observable store, so any
    /// `add(_:)` call re-renders the timeline automatically.
    private var notes: [MockNote] { TimelineStore.shared.notes }

    /// `true` while the initial / day-switch fetch is in flight. Drives
    /// the thin `LoadingBar` overlay at the top of the timeline.
    private var isLoadingNotes: Bool {
        !TimelineStore.shared.hasLoaded && !TimelineStore.shared.loadFailed
    }

    @State private var isHeaderScrolledAway = false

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

    /// Phase F.1.0 — closure passed to text cards' `onTap:` parameter.
    /// Looks up the tapped note by id and arms the editor sheet for
    /// edit mode. Filters to `.text` content only — `.stat` / `.list` /
    /// `.quote` aren't authored by the current editor and `.media` will
    /// open `MediaViewerScreen` separately when wired (today, media-card
    /// taps still go through `NoteCard`'s internal viewer presenter).
    private func requestEdit(_ noteId: UUID) {
        guard let note = TimelineStore.shared.notes.first(where: { $0.id == noteId }),
              case .text = note.content else { return }
        // Only a note missing its background photo has anything to wait for.
        guard note.unreadColumns.contains(.background) else { return editingNote = note }
        Task { editingNote = await TimelineStore.shared.completeNote(note) }
    }

    /// Convenience: only fire `requestEdit` for text-shaped notes. Cards
    /// with non-text content (stat/list/quote/media) get `nil` here so
    /// `onTapGesture` on their text scaffold no-ops. Media cards retain
    /// their internal media-viewer tap.
    private func tapHandler(for note: MockNote) -> (() -> Void)? {
        guard case .text = note.content else { return nil }
        return { requestEdit(note.id) }
    }


    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                        .padding(.horizontal, 20)
                        .padding(.top, 4)
                        .padding(.bottom, 12)

                    segmentedToggle
                        .padding(.horizontal, 20)
                        .padding(.bottom, cardsOrderBarVisible ? 12 : 16)

                    // Inline banner-style discoverability tip. `TipView`
                    // (vs `.popoverTip`) avoids the popover-placement
                    // squeeze — there's no good spot for a floating
                    // arrow here: above the toggle clips into the safe
                    // area, below it covers the first card. As an
                    // inline row the tip takes its own dedicated slice
                    // of the layout and auto-disappears when its rules
                    // invalidate (after the user pins/deletes once).
                    TipView(cardActionsTip)
                        .tipBackground(Color.DS.bg2)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 12)

                    if cardsOrderBarVisible {
                        resetOrderRow
                            .padding(.horizontal, 20)
                            .padding(.bottom, 12)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    content
                        .padding(.horizontal, horizontalPadding(for: viewMode))
                        // Phase F.0.3 — horizontal swipe between days,
                        // scoped to the DAY CONTENT only (2026-07-22).
                        // It used to sit on the whole ScrollView, which
                        // meant a week-strip swipe fired BOTH the
                        // strip's week paging (+7) and this day shift
                        // (+1) — the "Tue 22 → Thu 30" drift.
                        // `simultaneous` keeps vertical scroll working;
                        // the horizontal-dominance guard (1.5× vertical,
                        // 60pt minimum) keeps casual scrolls from
                        // registering.
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 30, coordinateSpace: .local)
                                .onEnded { value in
                                    let dx = value.translation.width
                                    let dy = value.translation.height
                                    guard abs(dx) > abs(dy) * 1.5, abs(dx) > 60 else { return }
                                    TimelineStore.shared.shiftSelectedDate(byDays: dx > 0 ? -1 : 1)
                                }
                        )
                        // Phase F.1.2.pageflip — `.id(selectedDate)`
                        // forces SwiftUI to treat each day's content
                        // as a new view identity, which lets the
                        // crossfade transition fire on day-switches
                        // rather than animating individual cards in/
                        // out. Combined with the ±7 day prefetch in
                        // RootView, the new day's notes are usually
                        // already cached by the time the transition
                        // starts — so the user sees content fade in,
                        // not the empty state flash.
                        .id(TimelineStore.shared.selectedDate)
                        .transition(.opacity)
                        // Phase F.1.2.pageflip — the day-switch
                        // crossfade, scoped to the CONTENT subtree
                        // (was on the whole ScrollView, which also
                        // animated the header's chevron layout).
                        .animation(.easeInOut(duration: 0.28), value: TimelineStore.shared.selectedDate)
                }
            }
            // Phase E.5.3 — iOS 17+ `.contentMargins(.bottom, _:, for: .scrollContent)`
            // reserves a bottom buffer in the scrollable content area so
            // the persistent FAB never overlaps the last card. 120pt
            // covers the FAB's 56pt frame + 16pt bottom padding + ~48pt
            // breathing room for the shadow. This is the iOS-native
            // pattern (Apple Mail, Reminders, Google Keep iOS all keep
            // the FAB persistent and rely on content insets); the
            // hide-on-scroll trick is more Material Design than UIKit.
            .contentMargins(.bottom, 120, for: .scrollContent)
            .background(Color.DS.bg1)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            // The big date is about this tall.
            .onScrollGeometryChange(for: Bool.self) {
                $0.contentOffset.y + $0.contentInsets.top > 44
            } action: { _, isPast in
                isHeaderScrolledAway = isPast
            }
            // Phase F.0.3 — thin animated indeterminate progress bar at
            // the very top of the timeline while the day fetch is in
            // flight. Replaces the prior redacted-skeleton approach,
            // which flashed in/out on every short day-switch and felt
            // noisy. The bar transitions opacity smoothly and doesn't
            // reorganize the layout when it appears or disappears.
            .overlay(alignment: .top) {
                if isLoadingNotes {
                    LoadingBar()
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: isLoadingNotes)
            .animation(.easeOut(duration: 0.18), value: viewMode)
            .animation(.easeOut(duration: 0.18), value: boardLayout)
        }
        // Phase F.1.1b'.zoom — viewer overlay lives at `RootView` so
        // its z-order is above the TabBar. Cards pull the tap handler
        // from `EnvironmentValues.mediaTapHandler` (injected by
        // RootView).
        .overlay(alignment: .bottomTrailing) {
            // Menu attached directly to the FAB — popup anchors to the
            // button itself rather than sliding up from the screen
            // bottom (the prior `.confirmationDialog` placement felt
            // disconnected from a bottom-right FAB). On iOS 26 the Menu
            // gets the standard glass-styled popover.
            //
            // FAB stays persistent; the ScrollView's `.contentMargins`
            // reserves a 120pt bottom buffer so the last card never
            // ends up underneath the button. The viewer overlay (at
            // RootView level) z-covers the FAB while presented — no
            // explicit hide-on-present plumbing needed.
            // SwiftUI's `Menu` anchored to a bottom-trailing FAB opens
            // upward and orders items closest-to-anchor first (so the
            // last-declared item renders at the visual TOP of the
            // popup). Text Note is the more frequent action — putting
            // it last in source places it on top, matching Apple Mail's
            // compose menu ordering.
            Menu {
                // Source order is bottom-to-top in the popup (SwiftUI
                // anchors the menu above the FAB and renders
                // last-declared closest to the visual top — closest to
                // the anchor for thumb travel). Frequency-first:
                // camera at the bottom of source = bottom of popup;
                // Text Note at top of popup = primary action.
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button {
                        isCameraPresented = true
                    } label: {
                        Label("Camera", systemImage: "camera")
                    }
                }
                Button {
                    isMediaPickerPresented = true
                } label: {
                    Label("Gallery", systemImage: "photo.on.rectangle")
                }
                // Beyond-MVP — FAB Workout action. Pre-fills workout
                // type + a time-of-day title so the first act in the
                // editor is "Add exercise."
                Button {
                    newNote = NewNoteRequest(preset: .workout())
                } label: {
                    Label("Workout", systemImage: "dumbbell")
                }
                // Reminders v1, Chunk 5 — FAB Reminder action. Sits
                // between Workout and Note in source so it renders
                // *just below* Note in the popup (popup is built from
                // the bottom up, so source-last = popup-top).
                Button {
                    newNote = NewNoteRequest(preset: .reminder)
                } label: {
                    Label("Reminder", systemImage: "bell")
                }
                Button {
                    newNote = NewNoteRequest()
                } label: {
                    Label("Note", systemImage: "note.text")
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .semibold))
                    // Light on sage, dark on the lighter sage of dark mode.
                    .foregroundStyle(Color.DS.bg1)
                    .frame(width: 42, height: 42)
            }
            .menuStyle(.button)
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.circle)
            .tint(Color.DS.sage)
            .accessibilityLabel("Add a note")
            .padding(.trailing, 20)
            .padding(.bottom, 16)
        }
        .noticeToast(onView: { TimelineStore.shared.selectDate($0) })
        // Dev/UI-test entry: present the Workout editor directly (see
        // DevFlags.presentWorkoutEditor).
        .task {
            if DevFlags.presentWorkoutEditor, !didAutoPresentWorkoutEditor {
                didAutoPresentWorkoutEditor = true
                newNote = NewNoteRequest(preset: .workout())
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
                pendingCapture = MediaNoteEditorScreen.InitialMedia(source: .pickerItem(newItem))
            }
        }
        // Phase F.1.1b'.camera — full-screen UIImagePickerController for
        // direct camera capture. On accept, just set pendingCapture; the
        // .sheet(item:) binding presents the editor automatically once
        // the cover finishes dismissing. SwiftUI handles the timing —
        // no manual onDismiss-defer dance needed.
        .fullScreenCover(isPresented: $isCameraPresented) {
            CameraPicker { capture in
                isCameraPresented = false
                guard let capture else { return }
                switch capture {
                case .image(let image):
                    pendingCapture = MediaNoteEditorScreen.InitialMedia(source: .cameraImage(image))
                case .video(let url):
                    pendingCapture = MediaNoteEditorScreen.InitialMedia(source: .cameraVideoURL(url))
                }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $newNote) { request in
            NoteEditorScreen(preset: request.preset, resuming: request.resuming)
        }
        // Phase F.1.0 — edit-mode editor, presented when the user taps a
        // text card. Uses `.sheet(item:)` so the binding clears when the
        // user dismisses, which is also our autosave trigger via
        // `NoteEditorScreen.onDisappear`.
        .sheet(item: $editingNote) { note in
            NoteEditorScreen(editing: note)
        }
        // Phase F.1.2.cameraflow — data-driven media-editor presentation
        // via .sheet(item:) replaces the boolean toggling that lost the
        // first camera capture. Setting `pendingCapture = InitialMedia(...)`
        // anywhere presents this sheet exactly once with that source.
        // `mediaPickerItem` cleanup also lives here so a re-pick of the
        // same Photos asset re-fires onChange.
        .sheet(item: $pendingCapture, onDismiss: { mediaPickerItem = nil }) { capture in
            MediaNoteEditorScreen(initialMedia: capture)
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
                    TimelineStore.shared.selectDate(picked)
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
                withAnimation(.easeOut(duration: 0.2)) {
                    TimelineStore.shared.delete(noteId: id)
                }
                pendingDeleteId = nil
            }
            Button("Keep", role: .cancel) {
                pendingDeleteId = nil
            }
        } message: { _ in
            Text("You can bring it back from Recently Deleted in Library.")
        }
    }

    // MARK: - Header

    /// The day being shown: arrows for the days beside it, a tap on the date
    /// for any other day, and the week below. The controls for the screen as
    /// a whole are in the navigation bar.
    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 0) {
                chevronButton(.left)

                Button {
                    isDatePickerPresented = true
                } label: {
                    Text(dateTitle)
                        .font(.DS.serif(size: 28, weight: .bold))
                        .tracking(-0.56)  // -0.02em at 28pt
                        .foregroundStyle(Color.DS.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        // The date snaps to the new day. Animating it would
                        // drag the arrow beside it along.
                        .contentTransition(.identity)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(TimelineStore.shared.selectedDate.formatted(date: .complete, time: .omitted))
                .accessibilityHint("Opens a calendar to pick another day.")
                .accessibilityAddTraits(.isHeader)

                chevronButton(.right)
            }
            // The arrow's glyph lines up with the content below, not its
            // larger touch area.
            .padding(.leading, -16)

            weekStrip
                .padding(.top, 6)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            // Which day this is, and the date once the big one has
            // scrolled away.
            Text(isHeaderScrolledAway ? shortDate : dayOfWeek)
                .font(.DS.sans(size: isHeaderScrolledAway ? 15 : 11, weight: .bold))
                .tracking(isHeaderScrolledAway ? 0 : 0.88)
                .textCase(isHeaderScrolledAway ? nil : .uppercase)
                .foregroundStyle(isHeaderScrolledAway ? Color.DS.ink : Color.DS.fg2)
                .fixedSize()
                .accessibilityHidden(true)
        }
        .sharedBackgroundVisibility(.hidden)

        if !TimelineStore.shared.isViewingToday {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Today") { TimelineStore.shared.goToToday() }
                    .accessibilityLabel("Jump to today")
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        if viewMode == .board {
            ToolbarItem(placement: .topBarTrailing) { boardSubModeMenu }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Settings", systemImage: "gearshape", action: openSettings)
        }
    }

    private var shortDate: String {
        TimelineStore.shared.selectedDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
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
            onTap: { tapped in
                TimelineStore.shared.selectDate(tapped)
            },
            dayMarks: DayMarkStore.shared.marks
        )
    }

    private enum ChevronDirection { case left, right }

    @ViewBuilder
    private func chevronButton(_ direction: ChevronDirection) -> some View {
        Button {
            TimelineStore.shared.shiftSelectedDate(byDays: direction == .left ? -1 : 1)
        } label: {
            Image(systemName: direction == .left ? "chevron.left" : "chevron.right")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.DS.fg2)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(direction == .left ? "Previous day" : "Next day")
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
        }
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

    private var dateTitle: String {
        TimelineStore.shared.selectedDate.formatted(.dateTime.month(.wide).day())
    }

    // MARK: - Segmented toggles

    private var segmentedToggle: some View {
        Picker("View", selection: $viewMode) {
            ForEach(orderedViewModes) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    /// Order the Timeline / Board segments so the user's chosen default
    /// sits in the first (leftmost) slot — Phase E.5.4. The non-default
    /// view follows. Reading `AppPreferencesStore.shared.defaultTodayView`
    /// inside `body` registers the screen as an observer, so flipping
    /// the default in Settings re-orders the toggle live.
    private var orderedViewModes: [TimelineViewMode] {
        let defaultMode = AppPreferencesStore.shared.defaultTodayView
        return [defaultMode] + TimelineViewMode.allCases.filter { $0 != defaultMode }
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
            if let draft = DraftStorage.shared.unfinished.first {
                banner(unfinishedMessage(draft), icon: "square.and.pencil", action: "Continue") { resume(draft) }
                    .padding(.horizontal, viewMode == .timeline ? 12 : 8)
            }
            if !notes.isEmpty {
                switch viewMode {
                case .timeline: timelineContent
                case .board:    boardContent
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

    /// A note that was still open when iOS closed the app.
    private func unfinishedMessage(_ draft: SavedDraft) -> String {
        let title = draft.contents.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "You have an unfinished note." : "You didn't finish \u{201C}\(title)\u{201D}."
    }

    private func resume(_ draft: SavedDraft) {
        // The plain note is already back in the shared draft.
        newNote = draft.id == DraftStorage.sharedDraftId
            ? NewNoteRequest() : NewNoteRequest(resuming: draft)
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

    /// Timeline view + Pinned section above it.
    ///
    /// Unlike Board (where pinned notes are *removed* from the sub-mode
    /// content below to avoid duplicates), Timeline deliberately shows
    /// pinned notes in **both** places: surfaced at the top for quick
    /// access, AND retained in their natural chronological slot in the
    /// rail. The chronological rail is the timeline's whole point —
    /// ripping a note out of its time slot would distort the day's
    /// shape — so the Pinned section here is a lightweight quick-access
    /// shelf, not a re-categorization.
    @ViewBuilder
    private var timelineContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !pinnedNotes.isEmpty {
                pinnedSection
            }
            timelineView
        }
    }

    /// Dispatches Board rendering based on `boardLayout`. The Pinned
    /// section sits at the top when any note is pinned; the sub-mode-
    /// specific layout below it sees only the unpinned subset, so a
    /// pinned note appears exactly once on Board (unlike Timeline,
    /// where it deliberately appears in both the shelf and the rail).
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

    /// The "Pinned" section rendered at the top of every view (Phase
    /// E.5.15 introduced it on Board; later expanded to Timeline so the
    /// affordance is consistent across the whole Today screen).
    ///
    /// **Layout-per-mode.** For Timeline / Cards / Stack the pinned
    /// cards render in a 2-col masonry — pinned notes are the user's
    /// "important now" list, and a flat masonry surfaces them clearly
    /// without the per-type stacking abstraction (you want pinned items
    /// immediately readable, not collapsed into a pile). For Group the
    /// pinned cards render in a horizontal scroll rail to match Group's
    /// all-rails visual rhythm.
    ///
    /// **Duplication semantics differ by mode.** Board sub-modes
    /// (Cards / Stack / Group) feed `unpinnedNotes` into their content
    /// below the section, so a pinned note appears *once* — in the
    /// shelf only. Timeline feeds the full chronological list into the
    /// rail below, so a pinned note appears *twice* — in the shelf AND
    /// in its natural time slot. Pulling pinned items out of the rail
    /// would distort the day's chronological shape, which is the
    /// timeline's whole point.
    ///
    /// **Drag-to-reorder is intentionally not wired** for the pinned
    /// section in Phase 1 — pinned items keep chronological order. To
    /// rearrange pinned items the user can unpin and re-pin in the
    /// desired order. (Apple Notes' pinned section behaves the same
    /// way — sorted automatically, not user-reorderable.)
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

            // Rail variant only on Board / Group — Timeline always uses
            // masonry. Without the `viewMode == .board` guard, switching
            // from Board+Group to Timeline would leak the rail layout
            // onto the Timeline pinned shelf because `boardLayout` state
            // persists across mode toggles.
            if viewMode == .board && boardLayout == .grouped {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(pinnedNotes) { note in
                            KeepCard(
                                note: note,
                                onRequestDelete: { requestDelete($0.id) },
                                onTap: tapHandler(for: note),
                                mediaTapHandler: mediaTapHandler,
                                onRequestEditMediaDetails: { requestEditMediaDetails($0.id) }
                            )
                                .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in
                                    width * 0.55
                                }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
            } else {
                KeepGrid(items: pinnedNotes) { note in
                    KeepCard(
                                note: note,
                                onRequestDelete: { requestDelete($0.id) },
                                onTap: tapHandler(for: note),
                                onRequestEditMediaDetails: { requestEditMediaDetails($0.id) }
                            )
                }
            }
        }
        .padding(.bottom, 4)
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
            notes: CardsViewOrderStore.shared.sorted(unpinnedNotes),
            onRequestDelete: requestDelete,
            onRequestEdit: requestEdit,
            mediaTapHandler: mediaTapHandler,
            onRequestEditMediaDetails: requestEditMediaDetails
        )
    }

    /// Visible whenever the user is on the Free Board layout AND has
    /// reordered at least once. Empty state hides the reset.
    private var cardsOrderBarVisible: Bool {
        viewMode == .board
            && boardLayout == .cards
            && CardsViewOrderStore.shared.hasCustomOrder
    }

    /// "Reset to chronological" pill — restores the default oldest-→-newest
    /// order from `TimelineStore`.
    private var resetOrderRow: some View {
        HStack {
            Spacer()
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    CardsViewOrderStore.shared.reset()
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
                .padding(.vertical, 6)
                .background(
                    Capsule(style: .continuous).fill(Color.DS.bg2)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.DS.border1, lineWidth: 0.5)
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reset Free order to chronological")
        }
    }

    private func horizontalPadding(for mode: TimelineViewMode) -> CGFloat {
        switch mode {
        case .timeline: return 8    // timeline items carry their own left gutter
        case .board:    return 12   // matches `KeepGrid.spacing` for uniform rhythm
        }
    }

    // MARK: - Grouped view

    /// Cards organized into sections by `NoteType`. Sections appear in
    /// `NoteType.allCases` order so the layout stays stable as notes are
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
                .foregroundStyle(type.color)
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
        return NoteType.allCases.compactMap { type in
            guard let group = byType[type], !group.isEmpty else { return nil }
            return (type, group)
        }
    }

    /// One precomputed model per timeline row. Built in a single pass
    /// BEFORE the ForEach so row closures never subscript the ambient
    /// `notes` array — an index captured by a row closure can outlive
    /// an array swap during day navigation (week-strip paging crashed
    /// exactly there: `notes[index]` on a freshly shortened day).
    private struct TimelineRowModel: Identifiable {
        let note: MockNote
        let showsHourHeader: Bool
        let headerRailHidden: Bool
        let lineStyle: TimelineLineStyle
        var id: UUID { note.id }
    }

    private var timelineRows: [TimelineRowModel] {
        let cal = Calendar.current
        let count = notes.count

        func sameHour(_ a: Int, _ b: Int) -> Bool {
            guard a >= 0, b < count,
                  let da = notes[a].occurredAt,
                  let db = notes[b].occurredAt
            else { return false }
            return cal.isDate(da, equalTo: db, toGranularity: .hour)
        }

        return notes.enumerated().map { index, note in
            // Rail segments are scoped to the HOUR GROUP — the line
            // breaks at each header so groups read as distinct
            // segments under their "9 AM" label.
            let firstOfGroup = !sameHour(index - 1, index)
            let lastOfGroup = !sameHour(index, index + 1)
            let style: TimelineLineStyle = {
                switch (firstOfGroup, lastOfGroup) {
                case (true, true):   return .dotOnly
                case (true, false):  return .belowDotOnly
                case (false, true):  return .aboveDotOnly
                case (false, false): return .full
                }
            }()
            return TimelineRowModel(
                note: note,
                showsHourHeader: firstOfGroup && note.occurredAt != nil,
                headerRailHidden: index == 0,
                lineStyle: style
            )
        }
    }

    private var timelineView: some View {
        VStack(spacing: 0) {
            ForEach(timelineRows) { row in
                let note = row.note
                if row.showsHourHeader, let date = note.occurredAt {
                    TimelineHourHeader(date: date)
                }
                TimelineItem(
                    occurredAt: note.occurredAt,
                    type: note.type,
                    lineStyle: row.lineStyle,
                    reminderState: ReminderState.resolve(note),
                    compactTime: true
                ) {
                    NoteCard(
                        type: note.type,
                        title: note.timelineTitle,
                        message: note.timelineMessage,
                        background: note.resolvedBackgroundStyle,
                        titleStyle: note.titleStyle,
                        media: note.mediaPayload,
                        noteId: note.id,
                        onRequestDelete: requestDelete,
                        onTap: tapHandler(for: note),
                        mediaTapHandler: mediaTapHandler,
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
                        isHealthImport: note.healthImportUUID != nil,
                        inlinePhotoCount: note.textBodyBlocks.filter { $0.mediaKind == .image }.count,
                        inlineVideoCount: note.textBodyBlocks.filter { $0.mediaKind == .video }.count
                    )
                }
            }
        }
    }


    // MARK: - Empty state

    private var emptyState: some View {
        ContentUnavailableView {
            Label {
                Text("Nothing yet").font(.DS.h3)
            } icon: {
                Image(systemName: "sun.horizon").fontWeight(.light)
            }
        } description: {
            Text(TimelineStore.shared.isViewingToday
                 ? "Tap + to add the first note of your day."
                 : "Tap + to add a note to this day.")
                .font(.DS.small)
        }
        .padding(.top, 24)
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
        .padding(.top, 24)
    }

    // MARK: - Actions

    private func openSettings() {
        onOpenSettings?()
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
