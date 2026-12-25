import SwiftUI
import PhotosUI
import AVFoundation

/// Editor flow for a photo or video note (Phase E.3 → E.4.1 → E.5.10).
///
/// **Phase E.4.1** dropped the type picker UI. **Phase E.5.10** finished
/// the job: every saved media note is now auto-tagged `NoteType.media`
/// (was `.general`), so Group / Stack views collect them into their own
/// "Media" section instead of dropping them into the neutral catch-all.
/// If the user wants semantic context with a photo (e.g., "great
/// workout" + image), the canonical pattern is a text note with an
/// attached image — once inline-attachments-in-text-notes ships
/// (deferred follow-up).
///
/// `PhotoCropView` provides the photo crop step. Videos still skip
/// cropping; timeline-trim UX is a separate, larger feature.
///
/// Differs from `NoteEditorScreen` by being single-purpose: the user has
/// already committed to "this is a media note," so we skip the whole
/// styling toolbar / background sheet / rich-text apparatus. Just:
/// - PhotosPicker (photos + videos) — opened from the FAB or via Replace
/// - **Crop step** for photos (`PhotoCropView`) — pan + aspect presets
/// - Optional caption
///
/// Save commits to `TimelineStore.shared` like the text editor does. Cancel
/// dismisses without saving — there's no draft store for media because the
/// asset is the substance and forcing a re-pick on accidental dismiss is
/// less disruptive than re-typing a long message.
struct MediaNoteEditorScreen: View {
    /// Where the editor's first asset came from. The FAB flow can hand
    /// in either a `PhotosPickerItem` (library path) or a fresh capture
    /// from `CameraPicker`. The editor switches to the right
    /// `MediaImporter` adapter based on the case; everything downstream
    /// (trim sheet, crop, payload state) is shared.
    /// Phase F.1.2.cameraflow — wrapper struct gives `Identifiable`
    /// conformance with a STABLE id per instance (a `let id = UUID()`
    /// computed once at construction). Required for `.sheet(item:)`
    /// presentation, which is the race-free alternative to toggling
    /// two presentation booleans across a fullScreenCover dismiss.
    /// The first-time-camera bug was: `isCameraPresented = false`
    /// and `isMediaEditorPresented = true` set in the same closure
    /// fought UIKit's modal stack — the editor sheet silently failed
    /// to receive the captured photo. With `.sheet(item:)`, presentation
    /// is purely data-driven; setting `pendingCapture = InitialMedia(...)`
    /// presents the sheet exactly once with that data, and SwiftUI
    /// handles the post-cover-dismissal timing internally.
    struct InitialMedia: Identifiable {
        let id = UUID()
        let source: Source

        enum Source {
            case pickerItem(PhotosPickerItem)
            case cameraImage(UIImage)
            case cameraVideoURL(URL)
        }
    }

    @Environment(\.dismiss) private var dismiss

    /// Initial source passed in from the FAB flow. May be `nil` if we
    /// want the user to pick inside the sheet — we render the picker
    /// upfront in that case.
    let initialMedia: InitialMedia?

    /// Picker state for the in-editor "Replace" action. Bound to the
    /// editor's `PhotosPicker`. Initialized from `initialMedia` when
    /// it's a `.pickerItem` so the picker reflects the user's choice;
    /// camera captures leave this `nil` since they don't round-trip
    /// through `PhotosPickerItem`.
    @State private var pickerItem: PhotosPickerItem?
    @State private var payload: MediaPayload?
    /// Owned crop state for image payloads. `nil` for videos (no crop UX
    /// in this phase) and while `payload` is still loading.
    @State private var cropState: PhotoCropState?
    @State private var caption: String = ""
    @State private var isLoading = false
    @State private var importError: String?
    @State private var isDiscardAlertPresented = false
    /// Identifies the latest import, so a slow earlier one can't replace it.
    @State private var latestImport = UUID()

    /// Phase F.1.1b' — video over the duration cap. When non-nil, drives
    /// the `.sheet(item:)` that hosts `VideoTrimSheet`. Cleared on
    /// confirm or cancel.
    @State private var trimSource: MediaImporter.VideoTrimSource?

    /// Phase F.0.3 — user-overridable timestamp. `nil` until the user
    /// touches the picker; reads default via `defaultOccurredAt` (selected
    /// day + current time-of-day). Lives as @State here rather than in a
    /// shared draft store because media-note editor doesn't persist drafts.
    @State private var occurredAt: Date?

    /// Tags applied to the media note. Local @State (matching this
    /// editor's no-shared-draft pattern). Round-trips through
    /// `notes.tags`.
    @State private var tags: [String] = []

    /// Drives the fullscreen video player from the editor's preview area.
    /// Tapping the play poster sets this true; `MediaViewerScreen` handles
    /// the actual `AVPlayer`. Same surface used by the timeline cards.
    @State private var isVideoPreviewPresented = false

    init(initialMedia: InitialMedia? = nil) {
        self.initialMedia = initialMedia
        // Only seed the in-editor PhotosPicker binding when the initial
        // source is itself a picker item. Camera captures don't have a
        // matching `PhotosPickerItem` representation.
        if case .pickerItem(let item) = initialMedia?.source {
            self._pickerItem = State(initialValue: item)
        } else {
            self._pickerItem = State(initialValue: nil)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    previewArea
                        .padding(.horizontal, 16)
                    captionField
                        .padding(.horizontal, 20)
                    occurredAtRow
                        .padding(.horizontal, 20)
                    TagInput(tags: $tags, noteType: .media)
                        .padding(.horizontal, 20)
                }
                .padding(.top, 16)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.DS.bg1)
            .navigationTitle("New media note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .task {
                if let initialMedia, payload == nil {
                    await importMedia(initialMedia)
                }
            }
            .onChange(of: pickerItem) { _, newItem in
                // Replace flow only — `.onChange` doesn't fire for the
                // initial seeded value, so the `.task` above owns the
                // first import.
                guard let newItem else { return }
                Task { await importMedia(InitialMedia(source: .pickerItem(newItem))) }
            }
            .sheet(item: $trimSource) { source in
                VideoTrimSheet(
                    source: source,
                    maxDurationSeconds: MediaImporter.videoMaxDurationSeconds,
                    onCancel: { cancelTrim(source) },
                    onConfirm: { range in confirmTrim(source: source, range: range) }
                )
            }
        }
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(hasUnsavedWork)
        .alert("Discard this note?", isPresented: $isDiscardAlertPresented) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text(isCameraCapture
                 ? "What you just captured isn't in your photo library, so it will be lost."
                 : "Your caption and tags will be lost.")
        }
    }

    /// A library photo can be picked again. Something just captured, or
    /// typed, can't.
    private var hasUnsavedWork: Bool {
        (isCameraCapture && (payload != nil || isLoading))
            || !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !tags.isEmpty
    }

    private var isCameraCapture: Bool {
        guard pickerItem == nil else { return false }
        switch initialMedia?.source {
        case .cameraImage, .cameraVideoURL: return true
        case .pickerItem, nil:              return false
        }
    }

    // MARK: - Preview area

    @ViewBuilder
    private var previewArea: some View {
        if isLoading {
            loadingPlaceholder
        } else if let payload {
            switch payload.kind {
            case .image:
                imageCropArea
            case .video:
                videoPreview(payload)
            }
        } else {
            pickerCallout
        }
    }

    private var loadingPlaceholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.DS.bg2)
                .frame(height: 360)
            ProgressView()
        }
        .frame(maxWidth: .infinity)
    }

    /// Image flow: full crop view + Replace/Remove actions.
    @ViewBuilder
    private var imageCropArea: some View {
        if let cropState {
            VStack(spacing: 8) {
                PhotoCropView(state: cropState)
                    .frame(maxWidth: .infinity)
                    .frame(height: 420)

                replaceRemoveRow
                    .padding(.horizontal, 4)
            }
        } else {
            // Defensive — payload exists but cropState init failed (e.g.,
            // the data couldn't decode as a UIImage). Show the picker
            // again so the user can recover.
            pickerCallout
        }
    }

    /// Video flow: read-only preview with tap-to-play + Replace/Remove.
    /// Tapping the poster opens the same `MediaViewerScreen` used from
    /// the timeline — that's where `AVPlayer` runs. Video trim UX is a
    /// separate, larger feature (Phase F.1.1b'); we don't crop video at
    /// all in this phase.
    private func videoPreview(_ payload: MediaPayload) -> some View {
        VStack(spacing: 8) {
            ZStack {
                Color.DS.bg2
                if let posterImage = posterImage(for: payload) {
                    Image(uiImage: posterImage)
                        .resizable()
                        .scaledToFit()
                }
                ZStack {
                    Circle()
                        .fill(.ultraThinMaterial)
                        .frame(width: 56, height: 56)
                    Image(systemName: "play.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Color.DS.ink)
                        .offset(x: 2)
                }
            }
            .aspectRatio(payload.aspectRatio, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .frame(maxHeight: 360)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.DS.border1, lineWidth: 1)
            }
            .contentShape(Rectangle())
            .onTapGesture { isVideoPreviewPresented = true }
            .accessibilityLabel("Play video")
            .accessibilityAddTraits(.isButton)
            .fullScreenCover(isPresented: $isVideoPreviewPresented) {
                MediaViewerScreen(media: payload)
            }

            replaceRemoveRow
                .padding(.horizontal, 4)
        }
    }

    private var replaceRemoveRow: some View {
        HStack(spacing: 12) {
            PhotosPicker(
                selection: $pickerItem,
                matching: .any(of: [.images, .videos]),
                preferredItemEncoding: .current,
                photoLibrary: .shared()
            ) {
                Label("Replace", systemImage: "photo.on.rectangle")
                    .font(.DS.label)
            }
            Spacer()
            Button(role: .destructive) {
                payload = nil
                cropState = nil
                pickerItem = nil
            } label: {
                Label("Remove", systemImage: "trash")
                    .font(.DS.label)
            }
        }
        .frame(minHeight: 44)
        // The callout shows the error when there's no photo; this covers a
        // replacement that failed while the old one is still here.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let importError {
                Text(importError)
                    .font(.DS.small)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func posterImage(for payload: MediaPayload) -> UIImage? {
        if let poster = payload.posterData, let img = UIImage(data: poster) { return img }
        return payload.data.flatMap(UIImage.init(data:))
    }

    private var pickerCallout: some View {
        PhotosPicker(
            selection: $pickerItem,
            matching: .any(of: [.images, .videos]),
            preferredItemEncoding: .current,
            photoLibrary: .shared()
        ) {
            VStack(spacing: 10) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(Color.DS.fg2)
                Text("Choose a photo or video")
                    .font(.DS.body)
                    .foregroundStyle(Color.DS.ink)
                Text("From your library")
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.fg2)
                if let importError {
                    Text(importError)
                        .font(.DS.small)
                        .foregroundStyle(.red)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 56)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.DS.bg2)
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.DS.border1, style: StrokeStyle(lineWidth: 1, dash: [4]))
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Caption

    private var captionField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Caption")
                .font(.DS.label)
                .foregroundStyle(Color.DS.fg2)
            TextField("Optional", text: $caption, axis: .vertical)
                .font(.DS.sans(size: 16, weight: .regular))
                .foregroundStyle(Color.DS.ink)
                .lineLimit(1...4)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.DS.bg2)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.DS.border1, lineWidth: 1)
                )
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") {
                if hasUnsavedWork { isDiscardAlertPresented = true } else { dismiss() }
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Save", action: save)
                .fontWeight(.semibold)
                .tint(Color.DS.sageDeep)
                .disabled(payload == nil || isLoading)
        }
    }

    // MARK: - Actions

    private func importMedia(_ source: InitialMedia) async {
        let importId = UUID()
        latestImport = importId
        isLoading = true
        importError = nil
        defer { if latestImport == importId { isLoading = false } }
        do {
            let result: MediaImporter.ImportResult
            switch source.source {
            case .pickerItem(let item):
                result = try await MediaImporter.makePayload(from: item)
            case .cameraImage(let image):
                result = try await MediaImporter.makePayload(fromCameraImage: image)
            case .cameraVideoURL(let url):
                result = try await MediaImporter.makePayload(fromCameraVideoURL: url)
            }
            guard latestImport == importId else { return }
            await MainActor.run {
                switch result {
                case .payload(let payload):
                    self.payload = payload
                    self.cropState = payload.kind == .image
                        ? payload.data.flatMap(PhotoCropState.init(data:))
                        : nil
                    self.seedOccurredAtFromCaptureIfUnset(payload.capturedAt)
                case .needsTrim(let source):
                    // Hand off to VideoTrimSheet. Picker item is consumed —
                    // clear it so a re-pick of the same asset re-fires.
                    self.trimSource = source
                    self.pickerItem = nil
                }
            }
        } catch {
            await MainActor.run {
                self.importError = (error as? LocalizedError)?.errorDescription
                    ?? "Couldn't load that file. Try another one."
            }
        }
    }

    private func cancelTrim(_ source: MediaImporter.VideoTrimSource) {
        MediaImporter.discardTrimSource(source)
        trimSource = nil
    }

    private func confirmTrim(source: MediaImporter.VideoTrimSource, range: CMTimeRange) {
        // Dismiss trim sheet immediately, then run the export with a
        // loading placeholder in the editor's preview area. Export is
        // typically <2s for a 60s clip on modern hardware.
        trimSource = nil
        isLoading = true
        importError = nil
        Task {
            defer { isLoading = false }
            do {
                let payload = try await MediaImporter.makeTrimmedVideoPayload(
                    source: source,
                    range: range
                )
                await MainActor.run {
                    self.payload = payload
                    self.cropState = nil
                    self.seedOccurredAtFromCaptureIfUnset(payload.capturedAt)
                }
            } catch {
                await MainActor.run {
                    self.importError = (error as? LocalizedError)?.errorDescription
                        ?? "Couldn't trim that video. Try a different clip."
                }
            }
        }
    }

    private func save() {
        guard var payload else { return }

        // For image notes, commit the user's crop choices into a fresh
        // MediaPayload before saving. Falls back to the original payload
        // when the crop math fails or the source was a video. Crop only
        // runs in the editor flow where `payload.data` is non-nil
        // (freshly imported), so the cropState bind site already filtered
        // for that.
        if payload.kind == .image, let cropState,
           let result = cropState.commitCrop() {
            payload = MediaImporter.croppedPayload(
                result.data, aspectRatio: result.aspectRatio, from: payload
            )
        }

        let trimmedCaption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalPayload = MediaPayload(
            kind: payload.kind,
            data: payload.data,
            posterData: payload.posterData,
            thumbnailData: payload.thumbnailData,
            aspectRatio: payload.aspectRatio,
            caption: trimmedCaption.isEmpty ? nil : trimmedCaption,
            capturedAt: payload.capturedAt
        )
        let note = MockNote(
            occurredAt: occurredAt ?? defaultOccurredAt,
            type: .media,  // Phase E.5.10 — media notes auto-tag as Media
            content: .media(finalPayload),
            tags: tags
        )
        TimelineStore.shared.add(note)
        dismiss()
    }

    /// "Selected day, current time-of-day" — the picker's default when
    /// the imported media has no `capturedAt` metadata (screenshots,
    /// edited exports, etc.).
    private var defaultOccurredAt: Date {
        NoteEditorScreen.combine(
            day: TimelineStore.shared.selectedDate,
            timeOfDay: .now
        )
    }

    /// Auto-seeds the time picker from the imported media's capture
    /// moment (EXIF `DateTimeOriginal` for images, `AVAsset.creationDate`
    /// for videos), but only when the user hasn't manually touched the
    /// picker. Replacing the photo after manually editing the time
    /// preserves the user's choice. When metadata is missing, the
    /// picker keeps falling back to `defaultOccurredAt` via the binding.
    private func seedOccurredAtFromCaptureIfUnset(_ capturedAt: Date?) {
        guard occurredAt == nil, let capturedAt else { return }
        occurredAt = capturedAt
    }

    /// Date+time row at the bottom of the editor. Same pattern as
    /// `NoteEditorScreen.occurredAtRow` so the two editors stay
    /// visually consistent. When the picker still reflects the
    /// imported media's `capturedAt` (auto-seeded, untouched), a
    /// relative-time hint appears below the picker to make the gap
    /// from "now" obvious — surfaces the fact that the time isn't
    /// the user's wall-clock now without forcing them to read the
    /// full date.
    private var occurredAtRow: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: "clock")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color.DS.fg2)
                Text("Time")
                    .font(.DS.body)
                    .foregroundStyle(Color.DS.ink)
                Spacer(minLength: 8)
                DatePicker(
                    "Time",
                    selection: Binding(
                        get: { occurredAt ?? defaultOccurredAt },
                        set: { occurredAt = $0 }
                    ),
                    displayedComponents: [.date, .hourAndMinute]
                )
                .datePickerStyle(.compact)
                .labelsHidden()
            }
            if let hint = relativeTimeHint {
                Text(hint)
                    .font(.DS.caption)
                    .foregroundStyle(Color.DS.fg2)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: relativeTimeHint)
    }

    /// Friendly "X days ago" / "yesterday" annotation under the time
    /// picker. Visible only while the picker still reflects the
    /// imported media's `capturedAt` AND the gap from now is at least
    /// 60 seconds — the threshold suppresses the hint for camera
    /// captures (which set `capturedAt = Date()` at shutter, so the
    /// gap is essentially zero). User edits to the picker break the
    /// equality check and hide the hint; replacing the photo while
    /// the picker shows the prior media's timestamp also breaks the
    /// equality and hides the hint, signalling that something needs
    /// attention. `.named` presentation prefers friendly strings
    /// ("yesterday", "today") and falls back to "X units ago" beyond.
    private var relativeTimeHint: String? {
        guard let occurredAt,
              let capturedAt = payload?.capturedAt,
              occurredAt == capturedAt
        else { return nil }
        let delta = abs(capturedAt.timeIntervalSinceNow)
        guard delta >= 60 else { return nil }
        return capturedAt.formatted(.relative(presentation: .named))
    }
}

// MARK: - Previews

#Preview("Empty, light") {
    MediaNoteEditorScreen()
}

#Preview("Empty, dark") {
    MediaNoteEditorScreen()
        .preferredColorScheme(.dark)
}
