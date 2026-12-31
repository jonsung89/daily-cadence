import SwiftUI
import PhotosUI
import AVFoundation

/// Creates or edits a note, keeping in-progress changes available as a draft.
struct NoteEditorScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// When non-nil, the editor is opened in **edit mode** — pre-populated
    /// with this note's data on appear, and Save calls `TimelineStore.update`
    /// instead of `add`. Drag-to-dismiss in edit mode autosaves (Apple
    /// Notes pattern). When nil, the editor is in **create mode** — backed
    /// by `NoteDraftStore.shared` for cross-session draft recovery, and
    /// drag-to-dismiss preserves the draft (no save).
    let editing: MockNote?

    /// Reminders v1, Chunk 5 — when the FAB Reminder action presented
    /// this editor, the preset that pre-configured the draft. Stored
    /// (rather than discarded after init) so `navTitle` can show
    /// "New reminder" instead of "New note" — small but worth it for
    /// the discoverability of the entry path.
    let preset: NoteDraftPreset?

    /// A new workout or reminder that was open when iOS closed the app.
    let resuming: SavedDraft?

    /// Source of truth for every editable field. **Create mode** uses the
    /// shared singleton so drafts survive accidental dismissals across
    /// sessions. **Edit mode** uses a per-instance store populated from
    /// `editing` so opening a note for edit doesn't trample any
    /// in-progress new-note draft (and vice versa).
    @State private var draft: NoteDraftStore

    /// Tracks whether the user explicitly committed (Save) or discarded
    /// (Cancel) before dismiss. If neither fired by the time the sheet
    /// goes away, we infer drag-to-dismiss and apply per-mode semantics
    /// (edit → autosave; create → keep draft).
    @State private var didCommit = false

    /// The draft as it was when the editor opened. See `isDirty`.
    @State private var initialSnapshot: NoteDraftStore.Snapshot
    /// Decided once on open, so the title doesn't change as you type.
    @State private var isResumingDraft: Bool
    @State private var didDiscard = false

    /// This editor's file in `DraftStorage`, and whose it is. The user is
    /// fixed on open: a sign-out can close the editor.
    @State private var draftId: UUID
    @State private var ownerId: UUID?

    init(editing: MockNote? = nil, preset: NoteDraftPreset? = nil, resuming: SavedDraft? = nil) {
        self.editing = editing
        self.preset = preset
        self.resuming = resuming
        let initialDraft: NoteDraftStore
        if let editing {
            let store = NoteDraftStore()
            store.populate(from: editing)
            initialDraft = store
        } else if let preset {
            // FAB → Reminder (and any future preset entry point) gets a
            // fresh local draft with the preset applied. Doesn't share
            // with the singleton's in-progress new-note state — the
            // user explicitly chose this entry, prior unsaved-Note text
            // shouldn't bleed in.
            let store = NoteDraftStore()
            store.applyPreset(preset)
            // A workout starts when it's opened. Left empty, the time would
            // follow the clock and end up being when it was saved.
            if preset.noteType == .workout, store.occurredAt == nil {
                store.occurredAt = Self.combine(day: TimelineStore.shared.selectedDate, timeOfDay: .now)
            }
            initialDraft = store
        } else if let resuming {
            let store = NoteDraftStore()
            store.restore(resuming)
            initialDraft = store
        } else {
            initialDraft = .shared
        }
        self._draft = State(wrappedValue: initialDraft)
        self._initialSnapshot = State(wrappedValue: initialDraft.snapshot)
        self._isResumingDraft = State(wrappedValue: !initialDraft.isEmpty)
        self._draftId = State(wrappedValue: initialDraft === NoteDraftStore.shared
            ? DraftStorage.sharedDraftId : editing?.id ?? resuming?.id ?? UUID())
        self._ownerId = State(wrappedValue: AuthStore.shared.currentUserId)
    }

    @State private var pageHeight: CGFloat = 800
    @State private var isTagPickerPresented = false
    @State private var panel: NotePanel?
    @State private var text = RichTextController()

    @State private var isTitleFocused = false
    /// The title had the cursor last, so "Aa" is about the title.
    @State private var isTitleActive = true

    /// Phase F.1.2.picker — drives the searchable type picker sheet.
    /// The editor opens straight to writing (no picker visible);
    /// tapping the type chip near the title presents the sheet.
    /// "Combo A+B" rationale captured in PROGRESS.md.
    @State private var isTypePickerSheetPresented: Bool = false

    /// Drives the Cancel-button confirmation dialog. Skipped entirely
    /// when there's nothing to lose (draft is empty).
    @State private var isCancelConfirmationPresented = false

    /// Phase F.1.0 — drives the Delete-from-edit confirmation alert.
    /// Tapping Delete in the toolbar's actions menu sets this; the
    /// alert's destructive action calls `TimelineStore.delete` and
    /// dismisses the editor.
    @State private var isDeleteConfirmationPresented = false

    @State private var isPhotoPickerPresented = false
    @State private var photoItems: [PhotosPickerItem] = []
    /// The photo to add the picked ones next to. `nil` puts them at the cursor.
    @State private var addsToGroupOf: UUID?
    /// Everything being added right now, which can be more than one pick.
    @State private var importProgress: (done: Int, total: Int)?
    @State private var importError: String?
    /// Videos over the limit wait here to be trimmed, one at a time.
    @State private var trimQueue: [(source: MediaImporter.VideoTrimSource, nextTo: UUID?)] = []
    @State private var trimSource: MediaImporter.VideoTrimSource?
    @State private var trimNextTo: UUID?

    /// Reminders v1 — drives the recurrence picker sheet. Presented from
    /// `repeatRow` (only visible when the note has a future `occurredAt`).
    @State private var isRepeatPickerSheetPresented = false

    /// A weight, rep, time or distance field has the keyboard.
    @State private var isEnteringNumbers = false

    var body: some View {
        @Bindable var draft = draft
        NavigationStack {
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    editorChips
                    form
                }
                .environment(\.colorScheme, NoteBackgroundStyle(draft.background).readableScheme(in: colorScheme))
            }
            .scrollDismissesKeyboard(.interactively)
            .background {
                NoteBackgroundView(background: draft.background, type: draft.selectedType)
                    .ignoresSafeArea()
            }
            .navigationTitle(navTitle)
            .navigationBarTitleDisplayMode(.inline)
            // There's no room for it beside the buttons.
            .toolbar(removing: .title)
            .toolbar { toolbarContent }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // The number pad needs the room.
                if !isEnteringNumbers { bottomBar.environment(\.notePageHeight, pageHeight) }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeight = $0 }
            .sheet(isPresented: $isTagPickerPresented) {
                TagPickerSheet(currentTags: $draft.tags, noteType: draft.selectedType)
            }
            // Phase F.1.2.picker — searchable note-type picker. Tapping
            // the type chip near the title presents this; cancel keeps
            // the existing selection.
            .sheet(isPresented: $isTypePickerSheetPresented) {
                NoteTypePickerSheet(
                    selectedType: draft.selectedType,
                    onSelect: changeType
                )
            }
            .photosPicker(
                isPresented: $isPhotoPickerPresented, selection: $photoItems,
                maxSelectionCount: 10, selectionBehavior: .ordered,
                matching: .any(of: [.images, .videos]), preferredItemEncoding: .current, photoLibrary: .shared()
            )
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                photoItems = []
                let group = addsToGroupOf
                Task { await importPhotos(items, nextTo: group) }
            }
            .sheet(item: $trimSource, onDismiss: showNextTrim) { source in
                VideoTrimSheet(
                    source: source,
                    maxDurationSeconds: MediaImporter.videoMaxDurationSeconds,
                    onCancel: { cancelTrim(source) },
                    onConfirm: { range in confirmTrim(source: source, range: range) }
                )
            }
            // Phase E.5.18c — discard confirmation is `.alert`, not
            // `.confirmationDialog`. Matches the same Apple-pattern
            // alignment we did in E.5.17 for delete: irreversible
            // single-item destruction → centered alert (Notes / Photos
            // / Calendar / Reminders), not bottom action sheet.
            .alert(
                editing == nil ? "Discard draft?" : "Discard changes?",
                isPresented: $isCancelConfirmationPresented
            ) {
                Button(
                    editing == nil ? "Discard Draft" : "Discard Changes",
                    role: .destructive
                ) {
                    discard()
                }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text(editing == nil
                     ? "Your in-progress note will be lost."
                     : "Your edits to this note will be lost.")
            }
        }
        // iOS keeps room for the keyboard even while it's hidden. Only the
        // link panel has fields of its own.
        .ignoresSafeArea(text.hidesKeyboard && panel != .link ? .keyboard : [], edges: .bottom)
        .presentationDragIndicator(.visible)
        // A plain new note survives a swipe as a draft, and an edit is
        // saved. A new reminder or workout isn't kept anywhere, so swiping
        // it away has to go through Cancel once there's something in it.
        .interactiveDismissDisabled(isImporting || (preset != nil && isDirty) || resuming != nil)
        .onAppear {
            // A note that's there already is opened to read it first.
            let isNew = editing == nil
            isTitleActive = showsTitleField && isNew
            if focusesTitleOnOpen, isNew { isTitleFocused = true }
            DraftStorage.shared.markOpened(draftId)
        }
        // iOS can close an app in the background without warning.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { storeDraft() }
        }
        .onChange(of: isTitleFocused) { _, isFocused in
            guard isFocused else { return }
            isTitleActive = true
            panel = nil
        }
        .onChange(of: text.isEditing) { _, isEditing in
            guard isEditing else { return }
            isTitleActive = false
            if panel != .style, panel != .link { panel = nil }
        }
        .onChange(of: draft.body.last(where: \.isParagraph)?.id, initial: true) { _, id in text.fallback = id }
        // A tap in the text brings its keyboard back.
        .onChange(of: text.hidesKeyboard) { _, isHidden in
            if !isHidden { panel = nil }
        }
        .onChange(of: panel) { _, panel in
            text.hidesKeyboard = panel != nil
            if panel != nil { isTitleFocused = false }
            // Styles need words to go to.
            if panel == .style, !isTitleActive, !text.isEditing { text.resume() }
        }
        // Phase F.1.0 — per-mode drag-to-dismiss semantics. Edit mode
        // autosaves (Apple Notes pattern); create mode keeps the draft
        // for cross-session recovery (the existing behavior).
        .onDisappear {
            guard !didCommit, !didDiscard else { return }
            guard editing != nil else { return storeDraft() }
            save()
            // Everything was cleared out, so nothing was saved. The file from
            // an earlier trip to the background mustn't bring it back.
            if !didCommit { removeStoredDraft() }
        }
        // Phase F.1.0 — Delete confirmation when fired from the edit
        // toolbar's actions menu. Same Apple-pattern alignment as the
        // timeline's long-press Delete (centered alert for irreversible
        // single-item destruction).
        .alert(
            "Delete this note?",
            isPresented: $isDeleteConfirmationPresented,
            presenting: editing?.id
        ) { id in
            Button("Delete", role: .destructive) {
                TimelineStore.shared.delete(noteId: id)
                discard()
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("You can bring it back from Recently Deleted in Library.")
        }
    }

    private var editorChips: some View {
        @Bindable var draft = draft
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            typePicker
            if draft.isWorkout {
                WorkoutTimeChip(start: occurredAtBinding, seconds: $draft.workoutDurationSeconds)
            } else {
                NoteTimeChip(date: occurredAtBinding)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }

    private var typePicker: some View {
        Button {
            isTypePickerSheetPresented = true
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(draft.selectedType.color)
                    .frame(width: 9, height: 9)
                Text(draft.selectedType.title)
                    .font(.DS.sans(size: 13, weight: .medium))
                    .foregroundStyle(Color.DS.ink)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.DS.fg2)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.DS.bg2.opacity(0.75), in: RoundedRectangle(cornerRadius: 18))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Note type, \(draft.selectedType.title)")
        .accessibilityHint("Changes the note type")
    }

    private func changeType(_ type: NoteType) {
        if type == .mood && draft.title.isEmpty && initialSnapshot.title.isEmpty {
            isTitleFocused = false
            isTitleActive = false
        }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
            draft.selectedType = type
        }
    }

    private var showsTitleField: Bool {
        draft.selectedType != .mood || !draft.title.isEmpty || !initialSnapshot.title.isEmpty
    }

    private var focusesTitleOnOpen: Bool {
        !draft.isWorkout && ![NoteType.mood, .meal, .sleep].contains(draft.selectedType)
    }

    private var titlePrompt: String {
        if let title = draft.prompts?.title ?? draft.autoTitle { return title }
        switch draft.selectedType {
        case .meal: return "What did you have?"
        case .book: return "Book title"
        default: return "Title"
        }
    }

    private var bodyPrompt: String {
        if draft.isWorkout || draft.selectedType == .mood || draft.selectedType == .sleep {
            return "Add a note"
        }
        return draft.selectedType == .meal ? "What did you have?" : "What's on your mind?"
    }

    private var titleField: some View {
        NoteTitleField(
            title: draft.title, prompt: titlePrompt,
            label: draft.selectedType == .book ? "Book title" : "Title",
            style: draft.titleStyle, isFocused: $isTitleFocused,
            onChange: setTitle, current: { [draft] in draft.title }
        )
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            if draft.selectedType == .book {
                titleField
            }
            typeDetails
                .transition(.opacity)
            if draft.selectedType != .book && showsTitleField {
                titleField
            }
            // Keep a workout log available after changing the note's type.
            if draft.isWorkout {
                WorkoutHealthSection(draft: draft, date: occurredAtForSave, noteId: editing?.id)
                WorkoutLogSection(draft: draft, date: occurredAtForSave, noteId: editing?.id, isEnteringNumbers: $isEnteringNumbers)
            }

            noteBody
            importStatus

            if occurredAtForSave > .now {
                reminderSlots(occurredAt: occurredAtForSave)
            }

            if !draft.tags.isEmpty { selectedTags }
            let suggestions = suggestedTags
            if !suggestions.isEmpty { tagSuggestionRow(suggestions) }
            NoteGoalsSection(draft: draft, date: occurredAtForSave, original: editing)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var typeDetails: some View {
        @Bindable var draft = draft
        switch draft.selectedType {
        case .mood:
            MoodNoteSection(details: $draft.details)
        case .meal:
            MealNoteSection(meal: $draft.details.meal) { pickPhotos(nextTo: nil) }
        case .sleep:
            SleepNoteSection(details: $draft.details, wake: occurredAtBinding)
        case .book:
            BookNoteSection(
                title: draft.title, details: $draft.details, isTyping: isTitleFocused,
                onLoading: { $0 ? beginImport(of: 1) : endImport(of: 1) }, isClosed: { isClosed }
            ) { title in
                draft.willChange()
                draft.title = title
                isTitleFocused = false
            }
        default:
            EmptyView()
        }
    }

    private func setTitle(_ title: String) {
        guard title != draft.title else { return }
        // Return goes on to the text.
        if title.filter(\.isNewline).count > draft.title.filter(\.isNewline).count {
            draft.willChange()
            if let id = draft.breakTitle(title) { text.focus(id, offset: 0) }
            return
        }
        draft.willChange(typingIn: "title")
        draft.title = title
    }

    // MARK: - Body

    private var noteBody: some View {
        ForEach(draft.body.segments(wrapsText: !dynamicTypeSize.isAccessibilitySize)) { segment in
            switch segment {
            case .text(let block, let beside):
                // An empty line above the photo a note starts with is only
                // there to be tapped.
                let isOpening = beside == nil && draft.hasMedia && block.id == draft.body.first?.id
                    && block.text?.isBlank != false && text.position?.block != block.id
                textField(block, beside: beside)
                    .padding(.vertical, isOpening ? -14 : 0)
            case .media(let group):
                mediaGroup(group)
            }
        }
    }

    private func textField(_ block: TextBlock, beside: BodySegment.Group?) -> some View {
        let isFirst = block.id == draft.body.first(where: \.isParagraph)?.id
        let cutout = beside.map { MediaGroupView.cutout(for: $0.blocks, placement: $0.placement) }
        return RichTextField(
            id: block.id, text: block.text ?? RichText(), controller: text,
            placeholder: draft.bodyIsEmpty && !draft.hasMedia && draft.prompts == nil ? bodyPrompt : "",
            linePrompts: isFirst ? draft.prompts?.lines ?? [] : [],
            startingLook: isFirst ? draft.prompts?.look : nil,
            cutout: cutout,
            onChange: { changed in
                draft.willChange(typingIn: block.id)
                draft.setText(changed, of: block.id)
            },
            onDeleteAtStart: { removeMedia(above: block.id) }
        )
        .overlay(alignment: cutout?.side == .left ? .topLeading : .topTrailing) {
            if let beside, let cutout {
                GeometryReader { geometry in
                    mediaGroup(beside)
                        .frame(width: geometry.size.width * cutout.widthFraction)
                        .frame(maxWidth: .infinity, alignment: cutout.side == .left ? .leading : .trailing)
                }
            }
        }
    }

    private func mediaGroup(_ group: BodySegment.Group) -> some View {
        MediaGroupView(blocks: group.blocks, placement: group.placement, onSelect: selectPhoto, selected: selectedPhoto,
                       bleed: 20)
    }

    private var selectedPhoto: UUID? {
        if case .photo(let id) = panel { return id }
        return nil
    }

    private func selectPhoto(_ id: UUID) {
        text.endEditing()
        panel = selectedPhoto == id ? nil : .photo(id)
    }

    /// Backspace at the start of a text shows the photo above it as picked
    /// first, so nothing disappears by surprise.
    private func removeMedia(above id: UUID) {
        guard let index = draft.body.firstIndex(where: { $0.id == id }), index > 0,
              draft.body[index - 1].isMedia else { return }
        selectPhoto(draft.body[index - 1].id)
    }

    // MARK: - Panels

    @ViewBuilder
    private var bottomBar: some View {
        @Bindable var draft = draft
        VStack(spacing: 8) {
            switch panel {
            case .style:
                TextStylePanel(controller: text, isTitle: isTitleActive, titleStyle: undoable($draft.titleStyle), onClose: closePanel)
            case .link:
                LinkPanel(controller: text, onClose: closePanel)
            case .background:
                BackgroundPanel(
                    selection: undoable($draft.background),
                    fading: undoable($draft.background, typingIn: "photo fade"),
                    onLoading: { $0 ? beginImport(of: 1) : endImport(of: 1) },
                    onClose: closePanel
                )
            case .photo(let id):
                PhotoPanel(draft: draft, id: id, onAdd: { pickPhotos(nextTo: id) }, onClose: closePanel)
            case nil:
                NoteToolbar(
                    controller: text, panel: $panel, hasTags: !draft.tags.isEmpty,
                    onPhotos: { pickPhotos(nextTo: nil) }, onTags: { isTagPickerPresented = true }
                )
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: panel)
    }

    private func closePanel() {
        // The link's own fields had the keyboard.
        if panel == .link { text.resume() }
        panel = nil
    }

    /// A change made from a panel can be undone on its own. Steps of one
    /// slide in the same `field` undo together.
    private func undoable<Value>(_ binding: Binding<Value>, typingIn field: AnyHashable? = nil) -> Binding<Value> {
        Binding(get: { binding.wrappedValue }, set: { value in
            guard !isClosed else { return }
            draft.willChange(typingIn: field)
            binding.wrappedValue = value
        })
    }

    // MARK: - Photos

    private var isImporting: Bool { importProgress != nil }
    /// Saved or discarded. A photo that finishes loading after that has no note
    /// to go in, and the shared draft already belongs to the next one.
    private var isClosed: Bool { didCommit || didDiscard }

    private func beginImport(of count: Int) {
        importProgress = (importProgress?.done ?? 0, (importProgress?.total ?? 0) + count)
    }

    private func endImport(of count: Int) {
        guard var progress = importProgress else { return }
        progress.done += count
        importProgress = progress.done < progress.total ? progress : nil
    }

    @ViewBuilder
    private var importStatus: some View {
        if let importProgress {
            HStack(spacing: 8) {
                ProgressView()
                Text(importProgress.total > 1
                     ? "Adding \(min(importProgress.done + 1, importProgress.total)) of \(importProgress.total)"
                     : "Adding to your note")
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.ink.opacity(0.65))
            }
            .accessibilityElement(children: .combine)
        }
        if let importError {
            Text(importError)
                .font(.DS.small)
                .foregroundStyle(.red)
        }
    }

    private func pickPhotos(nextTo id: UUID?) {
        addsToGroupOf = id
        isPhotoPickerPresented = true
    }

    private func importPhotos(_ items: [PhotosPickerItem], nextTo group: UUID?) async {
        importError = nil
        beginImport(of: items.count)
        var payloads: [MediaPayload] = []
        var videos: [MediaImporter.VideoTrimSource] = []
        var failed = 0
        for item in items {
            do {
                switch try await MediaImporter.makePayload(from: item) {
                case .payload(let payload): payloads.append(payload)
                case .needsTrim(let source): videos.append(source)
                }
            } catch {
                failed += 1
            }
            endImport(of: 1)
        }
        guard !isClosed else { return videos.forEach(MediaImporter.discardTrimSource) }
        if failed > 0 {
            importError = items.count == 1
                ? "Couldn't load that file. Try another one."
                : "Couldn't load \(failed) of \(items.count) files. Try those again."
        }
        insert(payloads, nextTo: group)
        trimQueue += videos.map { ($0, group) }
        showNextTrim()
    }

    private func insert(_ payloads: [MediaPayload], nextTo group: UUID?) {
        guard !payloads.isEmpty, !isClosed else { return }
        // Splitting the text would leave a half-written word behind.
        text.finishComposing()
        draft.willChange()
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            if let id = group, draft.body.contains(where: { $0.id == id }) {
                draft.addMedia(payloads, toGroupOf: id)
            } else {
                draft.insertMedia(payloads, at: isTitleActive ? nil : text.position)
            }
        }
    }

    private func showNextTrim() {
        guard trimSource == nil, !trimQueue.isEmpty else { return }
        (trimSource, trimNextTo) = trimQueue.removeFirst()
    }

    private func cancelTrim(_ source: MediaImporter.VideoTrimSource) {
        MediaImporter.discardTrimSource(source)
        trimSource = nil
    }

    private func confirmTrim(source: MediaImporter.VideoTrimSource, range: CMTimeRange) {
        trimSource = nil
        importError = nil
        beginImport(of: 1)
        let group = trimNextTo
        Task {
            defer { endImport(of: 1) }
            do {
                insert([try await MediaImporter.makeTrimmedVideoPayload(source: source, range: range)], nextTo: group)
            } catch {
                importError = (error as? LocalizedError)?.errorDescription ?? "Couldn't trim that video. Try a different clip."
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            // Words at the largest text sizes would push Done off the bar.
            if dynamicTypeSize.isAccessibilitySize {
                Button("Cancel", systemImage: "xmark", action: handleCancelTap).labelStyle(.iconOnly)
            } else {
                Button("Cancel", action: handleCancelTap)
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Undo", systemImage: "arrow.uturn.backward") { text.finishComposing(); draft.undo() }
                .disabled(!draft.canUndo)
            Button("Redo", systemImage: "arrow.uturn.forward") { text.finishComposing(); draft.redo() }
                .disabled(!draft.canRedo)
        }
        // Phase F.1.0 — edit mode adds a per-note actions menu next to
        // Save: Pin (togglable) and Delete. Surfaced here so the user
        // doesn't have to back out + long-press the card to do these.
        if editing != nil {
            ToolbarItem(placement: .topBarTrailing) {
                editActionsMenu
            }
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .confirmationAction) {
            Button(action: save) {
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        Image(systemName: "checkmark").accessibilityLabel(editing == nil ? "Save" : "Done")
                    } else {
                        Text(editing == nil ? "Save" : "Done")
                    }
                }
                .foregroundStyle(isSaveEnabled ? Color.DS.fgOnAccent : Color.DS.fg2)
            }
            .fontWeight(.semibold)
            .buttonStyle(.glassProminent)
            .tint(Color.DS.sageDeep)
            .disabled(!isSaveEnabled)
        }
    }

    /// Per-note actions menu shown in edit mode only — Pin/Unpin toggle
    /// + Delete. Pin reads through `PinStore.shared` so the label
    /// reflects the current state and tapping toggles + persists.
    /// Delete arms the same confirmation alert the timeline's long-press
    /// menu does.
    @ViewBuilder
    private var editActionsMenu: some View {
        let isPinned = editing.map { PinStore.shared.isPinned($0.id) } ?? false
        Menu {
            Button {
                if let id = editing?.id { TimelineStore.shared.togglePin(id) }
            } label: {
                Label(
                    isPinned ? "Unpin" : "Pin",
                    systemImage: isPinned ? "pin.slash" : "pin"
                )
            }
            Divider()
            Button(role: .destructive) {
                isDeleteConfirmationPresented = true
            } label: {
                Label("Delete", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("Note actions")
    }

    /// Cancel is the *intentional* discard path: in create mode it wipes
    /// the draft so the next open starts fresh; in edit mode it discards
    /// the user's pending changes (the underlying note stays as it was).
    /// We only show the confirmation dialog when there's actually
    /// something to lose. Drag-to-dismiss is the soft path: in create
    /// mode it preserves the draft for accidental cases; in edit mode it
    /// autosaves (Apple Notes pattern) — see `.onDisappear`.
    private func handleCancelTap() {
        // A resumed draft is unchanged but still holds something to lose.
        let isClean = !isDirty && (editing != nil || preset != nil || draft.isEmpty)
        if isClean {
            discard()
        } else {
            isCancelConfirmationPresented = true
        }
    }

    /// Only the shared draft outlives this page. Emptying any other would show
    /// as a blank note while the page slides away.
    private func clearSharedDraft() {
        if draft === NoteDraftStore.shared { draft.clear() }
    }

    private func discard() {
        clearSharedDraft()
        didDiscard = true
        removeStoredDraft()
        dismiss()
    }

    // MARK: - Keeping the draft

    /// Puts what's here on disk, or removes the file if it was all undone.
    private func storeDraft() {
        guard !didCommit, !didDiscard, let ownerId else { return }
        let hasSomething = editing != nil || preset != nil ? isDirty : !draft.isEmpty
        guard hasSomething else {
            // A sign-out empties the shared draft. That isn't the user
            // changing their mind, so the file stays.
            if AuthStore.shared.currentUserId == ownerId { removeStoredDraft() }
            return
        }
        DraftStorage.shared.save(
            SavedDraft(
                id: draftId, contents: draft.contents, original: editing,
                navTitle: preset?.navTitle ?? resuming?.navTitle, defaultDate: defaultOccurredAt
            ),
            userId: ownerId
        )
    }

    private func removeStoredDraft() {
        if let ownerId { DraftStorage.shared.remove(draftId, userId: ownerId) }
    }

    // MARK: - Save

    private var isSaveEnabled: Bool { draft.canSave && !isImporting }

    /// Whether anything changed since the editor opened. Pinning isn't part
    /// of this: it saves on its own.
    private var isDirty: Bool { draft.snapshot != initialSnapshot }

    private func save() {
        // An untouched note has nothing to write.
        if editing == nil || isDirty {
            guard let note = draft.makeNote(from: editing, defaultDate: defaultOccurredAt) else { return }
            if editing == nil {
                TimelineStore.shared.add(note, goals: draft.goals)
            } else {
                TimelineStore.shared.update(note, goals: draft.goals)
            }
            if note.type == .workout || note.hasWorkoutDetails {
                HealthAutoImporter.removeCards(replacedBy: note)
                HealthStore.shared.syncInBackground()
            }
        }
        clearSharedDraft()
        didCommit = true
        removeStoredDraft()
        dismiss()
    }

    /// Edit mode shows the note's date in the nav title (Apple Notes
    /// pattern). Create mode keeps the existing "New note" / "Resume
    /// draft" labels.
    private var navTitle: String {
        if let editing {
            return editing.occurredAt?.formatted(.dateTime.month().day()) ?? "Note"
        }
        // Preset path always opens with a fresh local store — no
        // resume-draft state to surface here; each preset carries its
        // own label ("New reminder" / "New workout").
        if let preset {
            return preset.navTitle
        }
        if let title = resuming?.navTitle { return title }
        return isResumingDraft ? "Resume draft" : "New note"
    }

    /// The timestamp stamped on `MockNote.occurredAt` when the user saves.
    /// Reads the user's date+time picker selection if they touched it,
    /// otherwise defaults to `defaultOccurredAt`.
    private var occurredAtForSave: Date {
        draft.occurredAt ?? defaultOccurredAt
    }

    /// "The day the user is viewing, at the current wall-clock time" —
    /// the editor's picker defaults to this. When the user is viewing
    /// today, that resolves to `Date.now`. When they're viewing a past
    /// day from the timeline, it splices the current time-of-day onto
    /// that day so the backdated entry lands at a believable position
    /// in that day's chronology.
    private var defaultOccurredAt: Date {
        Self.combine(day: TimelineStore.shared.selectedDate, timeOfDay: .now)
    }

    /// Splices the time-of-day from `timeOfDay` onto `day`'s calendar date.
    static func combine(day: Date, timeOfDay: Date) -> Date {
        let cal = Calendar.current
        let timeComps = cal.dateComponents([.hour, .minute, .second], from: timeOfDay)
        return cal.date(
            bySettingHour: timeComps.hour ?? 0,
            minute: timeComps.minute ?? 0,
            second: timeComps.second ?? 0,
            of: day
        ) ?? day
    }

    private var occurredAtBinding: Binding<Date> {
        Binding(get: { occurredAtForSave }, set: { draft.occurredAt = $0 })
    }

    // MARK: - Tag auto-suggestion (Reminders v1, §5.4)

    /// Computed each body invocation — re-runs whenever the title,
    /// the user's tags, the dismissal set, or the loaded-day cache
    /// change. The auto-suggester reads tag history off the same
    /// in-memory loaded-day cache that `TagPickerSheet` uses.
    private var suggestedTags: [String] {
        let allLoaded = TimelineStore.shared.notesByDay.values.flatMap { $0 }
        let historyTags = Set(allLoaded.flatMap { $0.tags })
        return TagAutoSuggester.suggestions(
            from: draft.title,
            currentTags: draft.tags,
            historyTags: historyTags
        ).filter { !draft.dismissedSuggestedTags.contains($0) }
    }

    private var selectedTags: some View {
        FlowLayout(spacing: 6, rowSpacing: 0, alignment: .leading) {
            ForEach(draft.tags, id: \.self) { tag in
                Button {
                    draft.tags.removeAll { $0 == tag }
                } label: {
                    HStack(spacing: 4) {
                        Text(Tag.display(tag))
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.DS.caption)
                    .foregroundStyle(Color.DS.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.DS.bg2.opacity(0.8), in: Capsule())
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove tag \(Tag.display(tag))")
            }
        }
    }

    private func tagSuggestionRow(_ suggestions: [String]) -> some View {
        FlowLayout(spacing: 6, rowSpacing: 0, alignment: .leading) {
            Text("Suggested")
                .font(.DS.caption)
                .foregroundStyle(Color.DS.fg2)
                .frame(minHeight: 44)
            ForEach(suggestions, id: \.self) { tag in
                Button {
                    addSuggestion(tag)
                } label: {
                    Text(Tag.display(tag))
                        .font(.DS.caption)
                        .foregroundStyle(Color.DS.sageDeep)
                        .padding(.horizontal, 8)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add tag \(Tag.display(tag))")
                .contextMenu {
                    Button("Dismiss suggestion") { dismissSuggestion(tag) }
                }
            }
        }
    }

    private func addSuggestion(_ tag: String) {
        guard draft.tags.count < Tag.maxPerNote, !draft.tags.contains(tag) else { return }
        draft.tags.append(tag)
    }

    private func dismissSuggestion(_ tag: String) {
        draft.dismissedSuggestedTags.insert(tag)
    }

    // MARK: - Reminder slots (Reminders v1, Chunk 3)

    /// Alert offsets and recurrence for an upcoming note.
    private func reminderSlots(occurredAt: Date) -> some View {
        @Bindable var draft = draft
        return VStack(alignment: .leading, spacing: 8) {
            OffsetChipsRow(
                selected: $draft.notificationOffsets,
                userEdited: $draft.userEditedOffsets,
                occurredAt: occurredAt
            )
            repeatRow
        }
    }

    private var repeatRow: some View {
        Button {
            isRepeatPickerSheetPresented = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "repeat")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color.DS.ink.opacity(0.55))
                Text("Repeat")
                    .font(.DS.body)
                    .foregroundStyle(Color.DS.ink)
                Spacer(minLength: 8)
                Text(draft.repeatRule?.displayLabel ?? "Doesn't repeat")
                    .font(.DS.body)
                    .foregroundStyle(Color.DS.ink.opacity(0.7))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color.DS.ink.opacity(0.5))
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.DS.bg2.opacity(0.55))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Repeat")
        .accessibilityValue(draft.repeatRule?.displayLabel ?? "Doesn't repeat")
        .sheet(isPresented: $isRepeatPickerSheetPresented) {
            @Bindable var draft = draft
            RepeatPickerSheet(rule: $draft.repeatRule)
        }
    }
}

// MARK: - Previews

#Preview("Empty, light") {
    NoteEditorScreen()
}

#Preview("Empty, dark") {
    NoteEditorScreen()
        .preferredColorScheme(.dark)
}
