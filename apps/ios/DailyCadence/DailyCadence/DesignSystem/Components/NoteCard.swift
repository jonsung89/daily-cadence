import SwiftUI

/// A single note card on the daily timeline.
///
/// Matches `.note` in `design/claude-design-system/ui_kits/mobile/mobile.css`:
/// - `bg-2` surface (white in light, warm near-black in dark)
/// - 1pt `border-1`
/// - 12pt corner radius
/// - 14pt top/bottom × 16pt left/right padding
/// - 6pt vertical gap between head / title / message
/// - Level-1 shadow (resting card)
///
/// **Two scaffolds (Phase E.4):**
/// - **Text** — original layout: `TypeBadge` head + title + optional
///   message. Padded inside the rounded `bg-2` surface.
/// - **Media** (`isMediaNote == true`) — full-bleed: photo or video
///   poster fills the card, no `TypeBadge` head, no inner padding. Caption
///   sits in a gradient overlay at the bottom.
///
/// Both scaffolds share the rounded clip + 1pt border + level-1 shadow,
/// and both cap at `NoteCard.maxHeight`.
struct NoteCard: View {
    let type: NoteType
    let title: String
    let message: AttributedString?
    /// Optional timestamp shown in the head row. Pass `nil` if the surrounding
    /// container (e.g. `TimelineItem`) already shows the time.
    let time: String?
    /// Optional per-note background. `.none` uses the neutral default surface
    /// (`bg-2`); `.color` fills with the user-picked swatch at full opacity
    /// (Phase E.5.20 — WYSIWYG); `.image` renders a photo scaled-to-fill
    /// with user-chosen opacity.
    let background: NoteBackgroundStyle
    /// Optional font + color override for the title text. `nil` = card default.
    let titleStyle: TextStyle?
    /// Optional photo/video payload (Phase E.3). When non-nil, the card
    /// renders with the full-bleed media scaffold (no `TypeBadge` head,
    /// caption in a bottom gradient).
    let media: MediaPayload?
    /// Optional note id (Phase E.5.15). When provided, the card renders
    /// the pin overlay + `.contextMenu` (Pin / Delete). Previews and
    /// other synthetic callers omit this and get a static card.
    let noteId: UUID?
    /// Optional Delete callback fired from the `.contextMenu`. The
    /// parent screen owns the confirmation dialog; this is just the
    /// "user asked to delete" notification.
    let onRequestDelete: ((UUID) -> Void)?

    /// Phase F.1.2.caption — long-press menu entry for editing the
    /// caption of a media note. Only surfaced when `media != nil` AND
    /// this callback is set; text variants don't carry captions.
    let onRequestEditMediaDetails: ((UUID) -> Void)?

    /// Optional tap callback (Phase F.1.0). Fires on tap of the text
    /// scaffold; the media scaffold keeps its existing
    /// "tap → open `MediaViewerScreen`" behavior. Parent screens pass
    /// this to open the editor in edit mode for the tapped note. Nil
    /// = card is non-tappable (preview / static usage).
    let onTap: (() -> Void)?

    /// Phase F.1.1b'.zoom — when set, the card uses the parent's shared
    /// namespace for the matched-transition source and forwards media
    /// taps so the parent can present `MediaViewerScreen` via
    /// NavigationStack push (native zoom transition). When `nil`, the
    /// card falls back to its own `.fullScreenCover`.
    let mediaTapHandler: MediaTapHandler?

    /// Reminders v1, Chunk 6 (UI-pull-forward) — the note's `occurredAt`
    /// as a `Date`. Drives the schedule pill in `ReminderHeaderRow` when
    /// the card is reminder-shaped. Distinct from `time` (already-formatted
    /// String) so the row can format relative to *now* rather than
    /// reusing whatever string the timeline rail already produced.
    let occurredAt: Date?

    /// Minutes-before-`occurredAt` that the OS will fire alerts. Empty =
    /// not a reminder; the card renders with the regular `TypeBadge` and
    /// no leading pigment bar.
    let notificationOffsets: [Int]

    /// Recurrence rule. Drives the small repeat icon at the end of the
    /// reminder row.
    let repeatRule: RepeatRule?

    /// `notes.completed_at` projected through. Drives the
    /// `ReminderState` resolution that paints the card's leading-bar
    /// color + the row label. Read-only on the iOS side — dedicated
    /// repository PATCH sets it.
    let completedAt: Date?

    /// `notes.cancelled_at` projected through. Same role as
    /// `completedAt` for the cancelled state (gray bar + "Cancelled"
    /// row label + 60% card opacity).
    let cancelledAt: Date?

    /// Structured exercise log (Beyond-MVP). Non-empty → the text
    /// scaffold renders a `WorkoutSummaryView` below the message.
    let workoutEntries: [WorkoutEntry]
    /// Session length for the summary's aggregate line.
    let workoutDurationSeconds: Int?
    let workoutActivity: String?
    let workoutEffort: WorkoutEffort?
    /// Auto-imported from Apple Health → provenance chip on the card.
    let isHealthImport: Bool

    /// Counts of inline media blocks in the note's text body, by kind.
    /// The timeline's text scaffold doesn't render inline media (Board
    /// does), so a note whose only content is media rendered as a
    /// completely blank card — these drive a type-aware indicator row
    /// ("1 photo" / "1 video" / "3 attachments") when there's no other
    /// visible content.
    let inlinePhotoCount: Int
    let inlineVideoCount: Int

    /// Maximum rendered height for any timeline card. Tall portrait media
    /// or long messages are clipped to this. Slightly higher than `KeepCard`
    /// since the timeline is single-column and cards can afford more height.
    static let maxHeight: CGFloat = 520

    @Environment(\.colorScheme) private var colorScheme

    /// Dynamic-contrast foreground for user-swatch backgrounds (WCAG
    /// luminance pick; see CardForeground).
    private var cardForeground: CardForeground {
        CardForeground.forBackground(background, colorScheme: colorScheme)
    }

    @State private var isMediaViewerPresented = false

    /// Phase F.1.2.inlinevideo — first-tap-to-play inline state. URL is
    /// resolved asynchronously (signed URL or temp-file write); the
    /// `isTempFile` flag drives cleanup when playback ends or the card
    /// disappears.
    @State private var isInlinePlaying = false
    @State private var inlineVideoURL: URL?
    @State private var inlineVideoIsTempFile = false

    init(
        type: NoteType,
        title: String,
        message: AttributedString? = nil,
        time: String? = nil,
        background: NoteBackgroundStyle = .none,
        titleStyle: TextStyle? = nil,
        media: MediaPayload? = nil,
        noteId: UUID? = nil,
        onRequestDelete: ((UUID) -> Void)? = nil,
        onTap: (() -> Void)? = nil,
        mediaTapHandler: MediaTapHandler? = nil,
        onRequestEditMediaDetails: ((UUID) -> Void)? = nil,
        occurredAt: Date? = nil,
        notificationOffsets: [Int] = [],
        repeatRule: RepeatRule? = nil,
        completedAt: Date? = nil,
        cancelledAt: Date? = nil,
        workoutEntries: [WorkoutEntry] = [],
        workoutDurationSeconds: Int? = nil,
        workoutActivity: String? = nil,
        workoutEffort: WorkoutEffort? = nil,
        isHealthImport: Bool = false,
        inlinePhotoCount: Int = 0,
        inlineVideoCount: Int = 0
    ) {
        self.type = type
        self.title = title
        self.message = message
        self.time = time
        self.background = background
        self.titleStyle = titleStyle
        self.media = media
        self.noteId = noteId
        self.onRequestDelete = onRequestDelete
        self.onTap = onTap
        self.mediaTapHandler = mediaTapHandler
        self.onRequestEditMediaDetails = onRequestEditMediaDetails
        self.occurredAt = occurredAt
        self.notificationOffsets = notificationOffsets
        self.repeatRule = repeatRule
        self.completedAt = completedAt
        self.cancelledAt = cancelledAt
        self.workoutEntries = workoutEntries
        self.workoutDurationSeconds = workoutDurationSeconds
        self.workoutActivity = workoutActivity
        self.workoutEffort = workoutEffort
        self.isHealthImport = isHealthImport
        self.inlinePhotoCount = inlinePhotoCount
        self.inlineVideoCount = inlineVideoCount
    }

    private var mediaIndicatorIcon: String {
        if inlineVideoCount > 0 && inlinePhotoCount > 0 { return "paperclip" }
        return inlineVideoCount > 0 ? "video" : "photo"
    }

    private var mediaIndicatorLabel: String {
        let total = inlinePhotoCount + inlineVideoCount
        if inlineVideoCount > 0 && inlinePhotoCount > 0 {
            return "\(total) attachments"
        }
        if inlineVideoCount > 0 {
            return inlineVideoCount == 1 ? "1 video" : "\(inlineVideoCount) videos"
        }
        return inlinePhotoCount == 1 ? "1 photo" : "\(inlinePhotoCount) photos"
    }

    /// Lifecycle state for reminder-shaped notes. Computed once in the
    /// body via this view-helper so each render uses a fresh `now` for
    /// scheduled→overdue transitions across midnight.
    private var reminderState: ReminderState? {
        ReminderState.resolve(
            occurredAt: occurredAt,
            notificationOffsets: notificationOffsets,
            completedAt: completedAt,
            cancelledAt: cancelledAt
        )
    }

    /// Color of the leading 3pt bar. State-driven so a single token
    /// swap covers scheduled / completed / cancelled styling without
    /// restructuring the layout. Past unresolved reminders stay in
    /// type pigment — they read as journal entries with reminder
    /// lineage, not active alarms.
    private func barColor(for state: ReminderState) -> Color {
        switch state {
        case .scheduled: return type.color
        case .completed, .cancelled: return Color.DS.warmGray
        }
    }

    /// Reads pin state through `PinStore.shared` inside `body` so the card
    /// re-renders when pin state flips. `nil` `noteId` => not pinnable.
    private var isPinned: Bool {
        guard let noteId else { return false }
        return PinStore.shared.isPinned(noteId)
    }

    /// `true` when the note is a cancelled reminder. Cheap derivation
    /// since `cancelledAt` is non-nil only on the cancel path; spares
    /// a full `ReminderState.resolve` call on every body re-render
    /// (the body reads `reminderState` once anyway, but the opacity
    /// modifier is at the .body root and would benefit from a stable
    /// cheap check).
    private var isCancelled: Bool {
        cancelledAt != nil && occurredAt != nil && !notificationOffsets.isEmpty
    }

    var body: some View {
        Group {
            if let media {
                mediaScaffold(media)
            } else {
                textScaffold
                    // Phase F.1.0 — tap a text card to edit. The media
                    // scaffold keeps its own tap → MediaViewerScreen.
                    .contentShape(Rectangle())
                    .onTapGesture { onTap?() }
            }
        }
        // See `KeepCard` for the rationale — `fixedSize(vertical: true)`
        // collapses cards to their intrinsic height before the maxHeight
        // cap kicks in, preventing the parent layout from inflating
        // short cards.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxHeight: Self.maxHeight)
        .background(
            // Default surface — always present so tinted overlays preserve
            // contrast against the cream/ink page background underneath.
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.DS.bg2)
        )
        .background(customBackgroundLayer)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.DS.border1, lineWidth: 1)
        )
        // Reminders v1 — leading 3pt bar with state-driven color.
        // Drawn before `clipShape` so the rounded corners trim its
        // top + bottom cleanly.
        .overlay(alignment: .leading) {
            if let state = reminderState {
                Rectangle()
                    .fill(barColor(for: state))
                    .frame(width: 3)
                    .accessibilityLabel("Reminder")
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .dsShadow(.level1)
        // Cancelled cards read as "didn't happen" — fade them so a
        // glance down the timeline shows them as muted journal-history
        // rather than active items competing for attention.
        .opacity(isCancelled ? 0.6 : 1.0)
        // Phase E.5.15 — pin glyph as status indicator only. Shown
        // exclusively when the note IS pinned (tap to unpin). Pinning
        // an unpinned note happens via `.contextMenu`. Keeps the
        // Timeline visually quiet for the common case where most cards
        // aren't pinned.
        .overlay(alignment: .topTrailing) {
            if let noteId, isPinned {
                PinButton(isPinned: true) {
                    TimelineStore.shared.togglePin(noteId)
                }
                .background(
                    Circle()
                        .fill(.ultraThinMaterial)
                        .opacity(media != nil ? 0.85 : 0)
                        .frame(width: 28, height: 28)
                )
                .padding(4)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: isPinned)
        // Fallback presentation when no `mediaTapHandler` is supplied
        // (previews, non-Timeline surfaces). When the handler is set
        // the parent owns presentation + native zoom transition.
        .fullScreenCover(isPresented: $isMediaViewerPresented) {
            if let media {
                MediaViewerScreen(media: media)
            }
        }
        .contextMenu {
            if let noteId {
                Button {
                    TimelineStore.shared.togglePin(noteId)
                } label: {
                    Label(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin")
                }
                if media != nil, let onRequestEditMediaDetails {
                    Button {
                        onRequestEditMediaDetails(noteId)
                    } label: {
                        Label("Edit details", systemImage: "text.bubble")
                    }
                }
                // Reminder-state actions — surfaced only for reminder-
                // shaped cards. Resolved states get a Restore
                // affordance so the user can undo a misclick;
                // unresolved states get the Mark done / Cancel pair.
                // Calls `TimelineStore.shared` directly (same pattern
                // as the Pin button above) since these are pure local
                // mutations with no parent-screen coordination needed
                // (no confirmation dialog, no screen-level state).
                if let state = reminderState {
                    if state.isResolved {
                        Button {
                            TimelineStore.shared.clearReminderResolution(noteId: noteId)
                        } label: {
                            Label(state.restoreLabel, systemImage: "arrow.uturn.backward")
                        }
                    } else {
                        Button {
                            TimelineStore.shared.markCompleted(noteId: noteId)
                        } label: {
                            Label("Mark done", systemImage: "checkmark.circle")
                        }
                        Button(role: .destructive) {
                            TimelineStore.shared.markCancelled(noteId: noteId)
                        } label: {
                            Label("Cancel", systemImage: "xmark.circle")
                        }
                    }
                }
                if let onRequestDelete {
                    Button(role: .destructive) {
                        onRequestDelete(noteId)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
        }
    }

    // MARK: - Text scaffold

    private var textScaffold: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let state = reminderState {
                ReminderHeaderRow(
                    state: state,
                    repeatRule: repeatRule,
                    size: .compact
                )
            } else {
                // No head dot on the timeline — the rail's type-colored
                // dot next to the time column already carries it.
                TypeBadge(type: type, time: time, showDot: false)
            }
            Text(title)
                .font(titleStyle.resolvedFont(defaultFontId: "inter", size: 16, weight: .semibold))
                .foregroundStyle(titleStyle.resolvedColor(default: cardForeground.primary))
                .frame(maxWidth: .infinity, alignment: .leading)
            if let message, !message.characters.isEmpty {
                Text(message)
                    .font(.DS.sans(size: 14, weight: .regular))
                    .foregroundStyle(cardForeground.secondary)
                    .lineSpacing(14 * 0.5)  // line-height 1.5 ≈ 7pt extra line spacing
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !workoutEntries.isEmpty || workoutActivity != nil || workoutDurationSeconds != nil {
                WorkoutSummaryView(
                    entries: workoutEntries,
                    accentColor: type.color,
                    maxRows: 4,
                    foreground: cardForeground,
                    durationSeconds: workoutDurationSeconds,
                    activity: workoutActivity == title ? nil : workoutActivity,
                    effort: workoutEffort
                )
                .padding(.top, 2)
            }
            // Media-only text note: without this the card renders
            // completely blank on the timeline (inline media only
            // renders on the Board).
            if isHealthImport {
                HealthImportChip(foreground: cardForeground)
            }
            if inlinePhotoCount + inlineVideoCount > 0,
               title.isEmpty,
               (message?.characters.isEmpty ?? true),
               workoutEntries.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: mediaIndicatorIcon)
                        .font(.system(size: 12, weight: .regular))
                    Text(mediaIndicatorLabel)
                        .font(.DS.sans(size: 13, weight: .regular))
                }
                .foregroundStyle(Color.DS.ink.opacity(0.6))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    // MARK: - Media scaffold (full-bleed media + caption-below)

    /// **Phase E.4.1 layout.** Image at top fills the column at native
    /// aspect ratio (no letterbox, `aspectRatio: .fill`); caption — when
    /// present — sits on the `bg-2` surface beneath the image, padded.
    private func mediaScaffold(_ media: MediaPayload) -> some View {
        VStack(spacing: 0) {
            mediaImageRow(media)
            if let caption = media.caption, !caption.isEmpty {
                Text(caption)
                    .font(.DS.sans(size: 13, weight: .regular))
                    .foregroundStyle(Color.DS.ink)
                    .lineSpacing(13 * 0.4)
                    .lineLimit(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color.DS.bg2)
            }
        }
    }

    /// Same explicit `GeometryReader`-based sizing as `KeepCard.mediaImageRow`
    /// — see the comment there for the rationale. Phase E.4.2 fixed a bug
    /// where the asset rendered narrower than the timeline column.
    private func mediaImageRow(_ media: MediaPayload) -> some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = width / media.aspectRatio
            ZStack {
                Color.DS.bg2
                if let poster = mediaPosterImage(media) {
                    Image(uiImage: poster)
                        .resizable()
                        .scaledToFill()
                        .frame(width: width, height: height)
                        .clipped()
                } else if media.ref != nil || media.posterRef != nil {
                    // Phase F.1.1: fetched-from-server media — bytes
                    // resolve via MediaResolver against ref/posterRef.
                    ResolvedMediaPoster(payload: media)
                        .frame(width: width, height: height)
                        .clipped()
                }
                // Phase F.1.2.inlinevideo — first tap on a video card
                // plays muted inline once; second tap (while playing)
                // opens the fullscreen viewer. Player ends → poster +
                // play button return. URL resolution is async (signed
                // URL for fetched videos OR temp file write for inline
                // bytes) — while resolving, the play button is hidden
                // so the user sees only the poster (no spinner; the
                // resolve is fast enough that the brief hide reads as
                // "tap registered, video starting").
                if media.kind == .video, isInlinePlaying, let url = inlineVideoURL {
                    InlineVideoPlayer(url: url, onEnded: stopInlineVideo)
                        .frame(width: width, height: height)
                }
                if media.kind == .video, !isInlinePlaying {
                    ZStack {
                        Circle()
                            .fill(.ultraThinMaterial)
                            .frame(width: 48, height: 48)
                        Image(systemName: "play.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Color.DS.ink)
                            .offset(x: 1.5)
                    }
                }
            }
            .frame(width: width, height: height)
        }
        .aspectRatio(media.aspectRatio, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { handleMediaTap(media) }
        .onDisappear { stopInlineVideo() }
        .modifier(MatchedGeometryModifier(handler: mediaTapHandler, id: noteId ?? UUID()))
        .accessibilityLabel(media.kind == .video ? "Play video" : "Open photo")
        .accessibilityAddTraits(.isButton)
    }

    /// Same routing pattern as `KeepCard.handleMediaTap`. When the
    /// parent provided a `mediaTapHandler`, fires its callback with the
    /// note's id so the parent can present the viewer; otherwise falls
    /// back to the local `.fullScreenCover`.
    ///
    /// Phase F.1.2.inlinevideo — for video cards, first tap starts inline
    /// playback; subsequent tap opens fullscreen. Image cards keep the
    /// single-tap-to-fullscreen behavior they always had.
    private func handleMediaTap(_ media: MediaPayload) {
        if media.kind == .video, !isInlinePlaying {
            startInlineVideo(media)
            return
        }
        // Stop inline playback before opening fullscreen so we don't
        // run two players against the same source (the fullscreen viewer
        // creates its own AVPlayer with audio enabled).
        stopInlineVideo()
        if let handler = mediaTapHandler, let noteId {
            handler.onTap(media, noteId)
        } else {
            isMediaViewerPresented = true
        }
    }

    private func startInlineVideo(_ media: MediaPayload) {
        Task {
            guard let resolved = await InlineVideoPlayer.resolveURL(for: media) else { return }
            await MainActor.run {
                inlineVideoURL = resolved.url
                inlineVideoIsTempFile = resolved.isTempFile
                isInlinePlaying = true
            }
        }
    }

    private func stopInlineVideo() {
        if inlineVideoIsTempFile, let url = inlineVideoURL {
            try? FileManager.default.removeItem(at: url)
        }
        inlineVideoURL = nil
        inlineVideoIsTempFile = false
        isInlinePlaying = false
    }

    /// Phase F.1.1b — kind-aware preview: image prefers `thumbnailData`
    /// (small HEIC) over full `data`; video uses `posterData`. Nil when
    /// payload has no inline bytes (fetched media) — caller wraps with
    /// `ResolvedMediaPoster` for the lazy fetch.
    private func mediaPosterImage(_ media: MediaPayload) -> UIImage? {
        switch media.kind {
        case .image:
            if let thumb = media.thumbnailData, let img = UIImage(data: thumb) { return img }
            return media.data.flatMap(UIImage.init(data:))
        case .video:
            if let poster = media.posterData, let img = UIImage(data: poster) { return img }
            return nil
        }
    }

    @ViewBuilder
    private var customBackgroundLayer: some View {
        switch background {
        case .none:
            EmptyView()
        case .color(let swatch):
            // Phase E.5.20 — full-opacity user-picked swatch (WYSIWYG).
            // Matches the picker preview; the user can pick a contrasting
            // text color via the editor's style toolbar if their swatch
            // demands it. Same change as KeepCard.
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(swatch.color())
        case .image(let data, let opacity, let cacheKey):
            // Phase F.1.2.bgcache — go through the shared decoded-image
            // cache so post-navigation re-renders don't re-decode the
            // JPEG bytes. cacheKey nil → bypass cache (newly-picked,
            // not-yet-uploaded image in the editor; rare in card render
            // surfaces).
            if let uiImage = BackgroundImageCache.shared.image(forKey: cacheKey, data: data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .opacity(opacity)
                    .clipped()
            }
        }
    }
}

#Preview("Light") {
    VStack(spacing: 14) {
        NoteCard(
            type: .workout,
            title: "Leg day — felt strong",
            message: AttributedString("PR attempt on squats today. Bumped from 215 to 225 for 4×6."),
            time: "7:32 AM"
        )
        NoteCard(
            type: .meal,
            title: "Sushi bowl with coworkers",
            time: "12:15 PM"
        )
        NoteCard(
            type: .sleep,
            title: "7h 18m",
            message: AttributedString("Slept through the night. Woke up refreshed."),
            time: "6:45 AM"
        )
        NoteCard(
            type: .mood,
            title: "Focused and calm",
            time: "9:00 AM"
        )
    }
    .padding(20)
    .background(Color.DS.bg1)
}

#Preview("Dark") {
    VStack(spacing: 14) {
        NoteCard(
            type: .workout,
            title: "Leg day — felt strong",
            message: AttributedString("PR attempt on squats today. Bumped from 215 to 225 for 4×6."),
            time: "7:32 AM"
        )
        NoteCard(
            type: .activity,
            title: "4.2 mile walk",
            message: AttributedString("Morning loop around the neighborhood."),
            time: "6:20 AM"
        )
    }
    .padding(20)
    .background(Color.DS.bg1)
    .preferredColorScheme(.dark)
}
