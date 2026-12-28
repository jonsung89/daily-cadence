# DailyCadence — Features & Behavior Spec

**This is the cross-platform behavioral source of truth.** The iOS app is the
reference implementation; when porting to Android (Phase 2+) or rebuilding
on web, this doc tells you what each surface does and how it should feel.
PROGRESS.md tracks *when* things shipped; this tracks *what they do*.

**Maintenance rule.** Update this doc in the **same change** as any
feature work that adds, removes, or changes user-visible behavior. If you
edit a screen or component, scan the section here and bring it in line.
Catching a doc/code drift later is much harder than keeping them in step.

> Convention: each section names the iOS file(s) that own the behavior.
> Numeric values (sizes, timings) are the iOS reference; ports should
> match unless platform conventions argue otherwise (e.g., Material
> elevation tokens vs. iOS shadows). Capture deviations explicitly.

---

## Table of contents

- [Global concerns](#global-concerns)
- [Navigation shell](#navigation-shell)
- [Saving and syncing](#saving-and-syncing)
- [Today screen](#today-screen)
- [Note editor (text)](#note-editor-text)
- [Note editor (media)](#note-editor-media)
- [Reminders](#reminders)
- [Workout logging](#workout-logging)
- [Exercise progress charts](#exercise-progress-charts)
- [Calendar tab](#calendar-tab)
- [Library tab](#library-tab)
- [Progress dashboard + Apple Health](#progress-dashboard--apple-health)
- [Photo crop tool](#photo-crop-tool)
- [Media viewer](#media-viewer)
- [Settings](#settings)
- [Design system primitives](#design-system-primitives)
- [Data model](#data-model)
- [Persistence stores](#persistence-stores)
- [Out of scope (Phase 1)](#out-of-scope-phase-1)

---

## Global concerns

### Theming
- Single user-pickable **primary color** (sage default + 7 alternates: blush, coral, mulberry, taupe, lavender, storm, teal). Drives the add button, active-tab indicator, accent buttons. Persisted to local prefs.
- All design-system color tokens are **dark-mode aware** via runtime trait checks. Light + dark palettes match the design system's `colors_and_type.css`.
- Per-note background customization: a swatch palette (Neutral / Pastel / Bold / Bright × 6 each) or a photo with adjustable opacity.
- Per-note-type **semantic color overrides** — user can repaint Workout / Meal / Sleep / Mood / Activity / General with any palette swatch from Settings → Note types.

### Typography
- Sans display: **Inter** variable (bundled).
- Serif display: **Playfair Display** variable (bundled).
- Logomark: **Manrope ExtraBold 800** (bundled).
- User-pickable per-field fonts (title styling) from a JSON-backed registry: Inter, Playfair, New York, SF Rounded, Baskerville, American Typewriter, Noteworthy.
- Message body uses iOS 26 `AttributedString` per-character runs (font + foregroundColor + size).

### Spacing / radius / shadow
- 8pt grid (`s1`–`s9`).
- Card radius: 10pt (KeepCard / Board), 12pt (NoteCard / Timeline).
- Shadow tokens: 4 levels via `dsShadow(_:)`. Tint switches by color scheme (warm ink in light, pure black in dark).

### Platform chrome
The content (colors, type, cards, copy) is DailyCadence's own on every platform. The controls around it are the platform's.
- **iOS** uses system controls, which bring Liquid Glass, Dynamic Type, VoiceOver and Reduce Motion with them: `TabView`, `NavigationStack` toolbars, `Picker(.segmented)`, `.searchable`, `Menu`, `.alert`, `.glassProminent` buttons. Glass is for controls that float over content, never for cards. Tap targets are at least 44pt.
- **Android** (Phase 2+, no app yet) should use the Material 3 counterpart instead of copying the iOS look:

  | iOS | Material 3 |
  | --- | --- |
  | Tab bar with separate search button | Navigation bar with five destinations, search bar at the top of Library |
  | Large title toolbar | Medium top app bar |
  | Glass add button with menu | FAB menu |
  | Segmented picker | Connected button group |
  | Sheet with detents | Modal bottom sheet |
  | Long-press menu | Long-press menu |
  | Toast with Undo | Snackbar with action |
  | Centered delete alert | Basic dialog |
  | Compact date picker | Date and time picker dialogs |
  | Filter capsules | Filter chips |

### Voice / copy
- Sentence case in UI labels.
- Brand name is **DailyCadence** (one word) everywhere user-facing.
- Empty states are calm — no marketing exclamation points.

---

## Auth gate + onboarding

**Owns:** `Features/Onboarding/OnboardingScreen.swift`, `Services/AuthStore.swift`, `Services/AppleSignInNonce.swift`

`RootView` reads `AuthStore.shared`:
- `!isReady` → quiet loading (`ProgressView` on `bg1`) so users with a valid Keychain session don't see a flash of OnboardingScreen.
- `isReady && currentUserId == nil` → `OnboardingScreen`.
- `isReady && currentUserId != nil` → onboarding if it hasn't been finished, otherwise the app shell.

**A stored session opens the app even with an expired token or no network.** The SDK refreshes the token before the next request.

**Onboarding is shown once per account.** Finishing it writes `onboarding_finished` to the account's user metadata, so it doesn't come back on a new device. Accounts from before that count as done when this device remembers it and the account has a name. A first or last name is enough on the profile page, and the page can be skipped.

**Signing out** clears everything of that user's from memory, plus their scheduled and delivered reminders. Notes that haven't been sent yet stay on disk for their next sign-in.

`OnboardingScreen` shows the brand logo + tagline, two stacked sign-in buttons, and a small terms disclaimer. Errors render inline below the buttons; user-cancelled is silent.

### Continue with Apple

- `SignInWithAppleButton(.continue)` — system-rendered. Style is `.black` on light, `.white` on dark.
- Generates a fresh `AppleSignInNonce` per request (random 32-char raw + SHA-256 hex). Hashed half goes to Apple in `request.nonce`; raw half is kept and forwarded to Supabase.
- On success, calls `AuthStore.signInWithApple(idToken:rawNonce:)` → `client.auth.signInWithIdToken(provider: .apple, ...)`. Supabase re-hashes raw and matches against the ID token's `nonce` claim — replay protection.
- `ASAuthorizationError.canceled` is treated as silent.

### Continue with Google

- Custom button matching Apple's height + corner radius. Bundles the official 4-color G logo as a vector imageset (`Assets.xcassets/GoogleG.imageset/`).
- Light: white background, near-black text, subtle 1pt border.
- Dark: `#1F1F1F` background, white text, faint white border.
- Calls `AuthStore.signInWithGoogle()` → `client.auth.signInWithOAuth(provider: .google, redirectTo: "com.jonsung.dailycadence://login-callback")`. Supabase Swift SDK wraps `ASWebAuthenticationSession` end-to-end (presents the browser sheet, listens for the redirect, exchanges the code, returns a session). Custom URL scheme registered via `Info.plist` `CFBundleURLTypes`; Supabase Auth → URL Configuration allowlist contains the same.
- `ASWebAuthenticationSessionError.canceledLogin` is treated as silent.

### Account collision strategy (Apple ↔ Google with same email)

- **A. Auto-link by verified email.** Supabase default. When both providers verify the same email, identities merge to one user. Free for the common case.
- **B. Manual `linkIdentity()` API.** Toggled ON in Supabase Auth → Sign In / Up → "Allow manual linking" so future Settings → Account "Connect provider" UI can attach a second provider to an existing session.
- **Apple-with-relay edge case** (Hide-My-Email + Google with real Gmail) creates two separate accounts; Pattern B's manual link is the user-driven recovery path.

---

## Navigation shell

**Owns:** `Navigation/RootView.swift`, `Navigation/RootTab.swift`

- System `TabView`: **Today**, **Calendar**, **Progress**, **Settings**, and **Library** as the separate search button (`role: .search`). It shrinks when scrolling down (`.tabBarMinimizeBehavior(.onScrollDown)`).
- The first tab's label + icon **mirror the user's chosen default Today view** — if the user picked Board, the first tab reads **Board** with `square.grid.2x2`; otherwise **Timeline** with `list.bullet`. Updates live when the preference changes.
- Each feature screen owns its own `NavigationStack` so per-tab navigation history is independent (iOS standard).
- Tabs stay alive, so each keeps its place when you leave it.
- Large titles are Playfair Display bold.
- Root applies `.tint(Color.DS.sage)` to propagate the user's primary color to all SwiftUI controls.
- Mounted only when `AuthStore.shared.currentUserId != nil`. See the Auth gate section above.

---

## Saving and syncing

**Owns:** `Services/TimelineStore.swift`, `Services/NoteOutbox.swift`, `Services/NotesRepository.swift`

**Nothing the user wrote is dropped because a save failed.** Every add, edit, delete, pin and done/cancel shows at once, is recorded on disk (`Application Support/PendingNotes/<user id>/`, one file per note), then sent.

- One save at a time per note. Edits made meanwhile fold into the next one, so changes can't arrive out of order.
- Retried when the network returns, when the app comes to the foreground, and from **Try again**.
- While something couldn't be sent, Today shows a banner: "1 change hasn't synced yet. It's safe on this iPhone." with **Try again**.
- A day that fails to load says so, with **Try again**, instead of claiming to be empty. Once it loads, the week strip, day marks and neighbouring days are fetched too. Notes that only exist on this device are still shown.
- Turning something off (alerts, repeat, title style, background) is sent as an explicit `null`. Columns this version couldn't read are left alone, so an older app never wipes what a newer one wrote.
- If a change can't be stored on the device either (storage full), the banner says to keep the app open.
- An edit that is saved while a sign-out closes the editor is kept for its owner, never for the next person who signs in.
- What's open in the note editor is kept too, see "Draft recovery".

### Reading offline

A copy of every note is kept at `Application Support/OfflineNotes/<user id>.plist`, left out of iCloud backup. The list is fetched once per launch (again after 12 hours) and written when the app goes to the background.

- When a day can't load, Today shows it from the copy, still with "Couldn't refresh this day." The week strip, calendar dots, Library and its search use the copy too.
- Text only: photos, videos and background photos show only if iOS still has them cached. Editing such a note never clears its background.
- It needs one launch with a connection first. Signing out deletes it.
- **Not covered:** the Progress tab's charts and Health history offline.

### Toasts (`NoticeToast.swift`)
- **Deleted a note** → "Note deleted" with **Undo**.
- **Saved to another day** than the one on screen → "Saved to Fri, Jan 1" with **View**, which goes there. The year is added when it isn't this one.

---

## Today screen

**Owns:** `Features/Timeline/TimelineScreen.swift`

The day's notes, viewable as a Timeline rail or a Board grid.

### Header

**Toolbar** (glass, stays put while scrolling)
- Leading: small caps day caption (`TODAY · FRIDAY`). Once the big date has scrolled away it becomes the short date ("Fri, Dec 25").
- Trailing: **Today** (only when another day is selected), the Board layout menu (Board only), and the Settings gear.

**Date navigator** (scrolls with the content)
- Chevrons for the previous and next day, 44pt targets.
- Date title between them: 28pt serif-bold, full month + day. Tap opens a **graphical `DatePicker` sheet** for jumping to any date.

**Swipe gesture**: a horizontal drag on the content area (≥60pt translation, dominant-horizontal motion: `|dx| > |dy| × 1.5`) advances/rewinds one day. Vertical scroll keeps working — the gesture only fires when motion is decisively horizontal.

### Week strip indicator (Phase F.1.2.weekstrip)

Minimal motivational indicator slotted between the date header and the view toggle. Renders the current week as 7 columns (locale-aware first-day-of-week from `Calendar.current.firstWeekday`).

- Each column: three rows top-to-bottom — single-letter weekday abbreviation (`Calendar.veryShortWeekdaySymbols` — "S M T W T F S" in en_US, 10pt), day-of-month number (13pt, `.monospacedDigit()` so 1-digit and 2-digit numbers don't shift the column center), 9pt dot.
- **Dot fill** — sage when the day has at least one non-deleted note, hollow ring (1pt `fg2` @ 0.4) otherwise.
- **Today** — column gets a 1pt sage-tinted ring around its 8pt rounded background. Phase F.1.2.midnight — when midnight rolls over within the displayed week (Mon → Tue, etc.), the ring **slides** between adjacent columns via `matchedGeometryEffect` instead of fading out / fading in. Cross-week rollovers (the new today is outside the displayed week) just fade the ring out — no destination to slide to. Driven by `TimelineStore.currentDay`, which updates from `UIApplication.significantTimeChangeNotification` and a `scenePhase == .active` re-check.
- **Selected day** — sage-soft pill background fills the column. Today + selected = pill + ring stacked.
- **Tappable** — tap a column → `TimelineStore.shared.selectDate(...)`. Doubles as day-level navigation alongside the chevrons.
- **Apple Calendar–style dial** (Phase F.1.2.weekstrip.dial) — paged via `TabView(.page(indexDisplayMode: .never))`. Day-of-week letters (S M T W T F S) render in a fixed row above the TabView and **never move**; only the date numbers slide horizontally as the user drags. TabView gives the interactive drag, peek of adjacent weeks during the swipe, snap-on-release physics, and velocity-based commit — all native, no custom gesture math. Soft `UIImpactFeedbackGenerator` haptic when a swipe commits to a new week. **Selection sync:** the TabView's selection is the visible week's start date; when the user pages, `selectedDay` shifts by the matching day delta to preserve the weekday (Wed → Wed in the new week, Apple Calendar pattern). When `selectedDay` changes externally (chevron tap, day picker, etc.), the TabView animates to the matching week. Page range is ±52 weeks from app-launch (105 total) — TabView is lazy so off-screen pages don't pay layout costs. Per-cell taps and long-presses still arbitrate cleanly inside each page; TabView's pan gesture handles horizontal swipe physics, individual cells handle their own tap / long-press / hit-area pad.
- **Long-press → emoji marker** (Phase F.1.2.daymarks) — long-press (0.35 s, `maximumDistance: 50pt` so finger jitter during the hold doesn't silently cancel) any column to mark that day with an emoji. The cell scales to 0.94× during the hold (spring-back when the sheet takes over). Two haptics make the gesture feel native: a soft `UIImpactFeedbackGenerator(.soft)` on touch-down (the "I felt that" feedback iOS context menus give) and a medium one on long-press completion. Each column carries an extra 4pt-vertical / 2pt-horizontal hit-area pad outside its visible bounds so a slightly-off finger still registers without growing the strip's visible height.
- **`EmojiPickerSheet`** (Phase F.1.2.daymarks) — reusable bottom-sheet emoji picker, mirrors iOS-native reaction trays (Messenger / Discord / iMessage). `.medium` + `.large` detents with drag indicator, slide-up animation, dimmed backdrop, swipe-down to dismiss — all free with `.sheet`. Layout: navigation title and subtitle (e.g., "Mark this day" + the weekday/month/day) → system search field → "Commonly used" curated quick-picks (caller-supplied per feature) → "Recent" (last 10 picks for that feature, persisted to `UserDefaults` per `recentStorageKey`) → six categorized sections (Celebrations / Hearts / Faces & people / Food & drink / Travel & places / Symbols) with ~18 emojis each, sourced from `EmojiCatalog.default` (~108 hand-picked). Search filters by emoji-keyword (lowercase substring match against `EmojiCatalog.keywords`), category title, or the emoji itself. Designed for reuse: any future feature that needs emoji input (message reactions, mood tagging, etc.) passes its own `commonlyUsed` curation + `recentStorageKey` and gets the same UX.
- **Day-mark configuration:** the picker's `commonlyUsed` for week-strip day marks is 20 special-day picks (🎂 🎉 ❤️ 💍 ⭐ / ✨ 🎁 🎈 🍾 🥂 / 👶 🎓 🌈 ✈️ 🏠 / ❗ 📅 🏆 💐 🌙), `recentStorageKey` is `com.jonsung.DailyCadence.daymarks.recentEmojis`, and `onRemove` surfaces a wide Remove footer button (fg2 + trash icon) only when the day is already marked. Selection commits and dismisses; the chosen emoji renders in the cell's top-right corner (~14pt, offset 2pt up/right of the rounded-rectangle corner) and animates in via `.bouncy(duration: 0.4, extraBounce: 0.2)` scale-in spring; removes via fade. Marks sync across devices via the `day_marks` Supabase table — household TestFlight scenario: marking the anniversary on one phone surfaces on the partner's.
- **VoiceOver:** each day is a button that reads the full date, whether it has notes, and its mark. "Mark this day" is a custom action, since a long press isn't discoverable.
- Sized ~36pt tall total. Padded 12pt horizontal so the columns spread across the screen evenly.

Backed by `WeekStripStore` (`@Observable @MainActor` singleton) which caches `daysWithNotes: Set<Date>` for the loaded week. `RootView`'s existing `.task(id:)` triggers `WeekStripStore.load(userId:day:)` alongside the regular timeline load — same-week navigations short-circuit; cross-week navigations refetch via `NotesRepository.fetchDaysWithNotes`. Optimistic in-memory updates fire from `TimelineStore.add` / `update` / `delete` so dot fills track live with no refetch.

Day marks are backed by `DayMarkStore` (`@Observable @MainActor` singleton) keyed by `startOfDay`; bulk-fetched once via `DayMarkRepository.fetchAll(userId:)` in `RootView.task(id:)` (gated on `hasLoaded` so day-changes don't refetch). Mutations route through `set(day:emoji:)` / `clear(day:)` — optimistic in-memory write + background `upsert` / `delete` against `public.day_marks`. RLS scopes rows to owner; primary key `(user_id, day)` makes set an upsert. Reset via `resetForUserChange()` from `AuthStore`'s sign-out and user-switch handlers, alongside `TimelineStore` and `WeekStripStore`.

### Loading state

"Nothing yet" only appears once the day has really loaded. While the day's notes are being fetched (initial app launch or any day-switch), a thin 2pt indeterminate progress bar overlays the very top of the screen. Sage-tinted, segment slides left → right, animated linearly with `.repeatForever`. The rest of the layout doesn't change — empty days show the same `emptyState` they show after a confirmed-empty load. Replaces the prior redacted-skeleton approach (which flashed in/out on every short fetch and felt noisy).

### View mode toggle

- System segmented `Picker` with **Timeline** + **Board** options.
- Order: the user's **default view leads** (default = Timeline → "Timeline | Board"; default = Board → "Board | Timeline"). Live-updates when the default changes in Settings.
- Initial value: `AppPreferencesStore.shared.defaultTodayView` (default `.timeline`).

### Pinned section (shared by Timeline + Board)

Pins are stored with the note (`pinned_at`), so they survive a relaunch and show on every device.

A **Pinned section** appears at the top of every Today view whenever any note is pinned. Section header is uppercase "PINNED" with a honey-yellow `pin.fill` glyph and a count. Layout per mode:
- **Timeline / Cards / Stack** — pinned cards render in a flat 2-col masonry. Drag-to-reorder is intentionally disabled in the pinned section (matches Apple Notes — pinned items keep chronological order; unpin + re-pin to rearrange).
- **Group** — pinned cards render in a horizontal scroll rail above the per-type rails, matching Group's all-rails visual rhythm.

**Duplication differs by mode** — a deliberate design choice:
- **Board** sub-modes (Cards / Stack / Group) feed `unpinnedNotes` into their content below the section, so a pinned note appears **once** (in the shelf only).
- **Timeline** feeds the full chronological list into the rail below, so a pinned note appears **twice** (shelf + natural time slot). Yanking pinned items out of the rail would distort the day's chronological shape, which is the timeline's whole point — the shelf is a quick-access shortcut, not a re-categorization.

Pinning is toggled either by **tapping the pin glyph** in the card's top-right corner (`pin` outline → `pin.fill` honey, idempotent), or via the card's **`.contextMenu`** (Pin / Unpin entry). Both surfaces flow through the same `PinStore.togglePin(_:)` call. The honey-yellow color is invariant across the design system (only token that doesn't light/dark-flip), giving the pinned state a stable universal cue regardless of theme or card tint.

**Discoverability hint** — a first-launch `TipKit` popover ("Pin or delete a card · Touch and hold any card to see options.") anchors to the Timeline / Board segmented toggle, so the long-press affordance is surfaced without permanent chrome. The tip auto-dismisses the first time the user actually uses Pin or Delete via the context menu (`CardActionsTip.userDidUseContextMenu` is donated from the Pin and Delete button actions in `KeepCard.contextMenu`). No nag — once you've used it, you never see it again, on any device after iCloud syncs the TipKit datastore.

### Timeline view

- Optional **Pinned section** (see above) sits above the rail when any note is pinned.
- Vertical rail of `NoteCard`s connected by a sage-dotted line.
- Each row: time column on left + dot/rail + card on right.
- `lineStyle` per row: `belowDotOnly` for the first row, `aboveDotOnly` for the last, `full` for middle, `dotOnly` if there's only one note.
- Cards sit in single-column at full row width.
- Empty state: sun-horizon SF Symbol + "Nothing yet" + "Tap + to add the first note of your day."

### Board view

All three sub-layouts share the same **Pinned section** at the top (see "Pinned section" above). Below the shelf, each sub-mode renders the unpinned subset.

Three sub-layouts, picked from a **top-right toolbar Menu** that only appears when Board is selected (Phase E.5.13 — Apple Files / Photos pattern). The Menu's icon reflects the active sub-mode (`square.grid.2x2` for Cards, `square.stack.3d.up` for Stack, `rectangle.grid.2x2.fill` for Group) so the user has a glance-level cue of which layout is current; opening the Menu shows all three options with a checkmark on the active one. **Cards is the default and listed first**:

#### Cards (default)

- 2-column (one column at accessibility text sizes) shortest-column-first masonry — pure SwiftUI via the iOS 16+ `Layout` protocol (`MasonryLayout`).
- 12pt gap between cards (column gap = row gap), 12pt outer horizontal padding.
- Each card uses its **intrinsic** height — short cards don't inflate to fill column space.
- Card max height capped at 480pt.
- **Drag-to-reorder:** long-press any card → drag → drop on a target card.
  - **Drag side:** SwiftUI's `.draggable(NoteDragPayload(id:))` — routes through iOS's system drag (`UIDragInteraction`). The system owns long-press initiation, haptic, lift animation, the floating drag preview, and cancel-on-empty-space.
  - **Drop side:** `.onDrop(of: [.data], delegate: CardsReorderDropDelegate(...))`. The legacy delegate API is used (instead of `.dropDestination`) specifically so `dropUpdated` can return `DropProposal(operation: .move)` — that's the only way in SwiftUI to suppress the system's default green `+` "copy" badge on the drag preview. Reorder is a move, not an add.
  - Drop on a card: the dragged card lands at that card's slot — target (and anything between) shifts toward where the dragged card came from. Symmetric in both directions: backward drag (later → earlier) places source before target; forward drag (earlier → later) places source after target. Surrounding cards reflow to the new packed positions in a single animated layout pass.
  - Drop on empty space: drag is cancelled, no order change.
  - Because `.draggable` participates in UIKit's gesture arbitration (not SwiftUI's), the parent `ScrollView`'s pan recognizer continues to work from any touch start, including over a card.
  - `KeepCard`'s built-in `.contextMenu` (Pin / Delete; **Edit details** for media notes only) coexists with `.draggable`: tap-and-hold-without-drift opens the menu; tap-and-hold-then-drag begins a reorder. Standard iOS disambiguation, no manual gesture coordination. Edit details opens `MediaDetailsEditSheet` — a `.medium` detent sheet with a multi-line caption field and a `DatePicker(.compact)` for occurred-at. Save reconstructs the `MockNote` with the updated caption + timestamp and routes through `TimelineStore.update`.
  - Reorder writes the final item order to `CardsViewOrderStore` (via `move(_:onto:in:)`) so the Reset-order pill and subsequent renders stay in sync.
- **Reset order:** when the user has any custom ordering, a small `↺ Reset order` pill appears at the top-right of the Board area. Tap → animated revert to chronological order.
- New notes added after a manual reorder always land at the **end** of the custom order (never injected into the middle of a hand-curated layout).

#### Stack

- Per-`NoteType` overlapping-card stacks in a 2-col masonry.
- Shares the same 12pt column/row gutter as Cards mode.
- Default top card is the newest of that type; older cards peek above (each layer 4pt down from the one above it, 0.04 smaller, 0.16 more faded).
- A total-count badge sits in the stack's upper-right corner when the group has more than 1 note.
- Tap a stack → unfurls vertically inside its column with `matchedGeometryEffect(id:in:properties: .position)` for smooth in-place expansion. Other column unaffected.
- Only one stack open at a time; switching collapses the previous.
- Single-card "stacks" are non-interactive (the card is the whole content).
- Expanded view has a "Collapse ↑" pill anchored bottom-right below the newest card.
- **Double-tap anywhere in the expanded section collapses it** (Phase E.5.9) — quick shortcut alongside the pill. Works on cards and on the gaps between them; single taps on inner views (e.g., a media card opening the fullscreen viewer) still pass through.

#### Group

- One section per `NoteType`, with a type-colored dot + uppercase header + count.
- Each section is a **horizontal scroll rail** (Phase E.5.11) — Apple Music / App Store rail pattern. Cards are uniform-width (~55% of the viewport via iOS 17's `.containerRelativeFrame(.horizontal)`) so two fit per screen with a peek of the third (visual affordance for "more to swipe"). `.scrollTargetBehavior(.viewAligned)` snaps flicks to card boundaries.
- Card heights stay intrinsic per card (capped at `KeepCard.maxHeight`); section height = tallest card in the rail.
- Empty types are filtered (no hollow headers).

### Per-card actions (Pin / Delete)

**Owns:** `DesignSystem/Components/PinButton.swift`, the pin overlay + `.contextMenu` on `KeepCard.swift` and `NoteCard.swift`, and the `.confirmationDialog` on `TimelineScreen.swift`

Every card surfaces actions through two parallel paths (Phase E.5.15 — modeled on Google Keep + Apple Notes):

- **Pin glyph as status indicator** (Phase E.5.16 refinement) — appears in the top-right corner of a card **only when that card is pinned** (Apple Notes / Mail flag / iMessage pinned-conversation pattern). Tapping the visible glyph unpins. Unpinned cards show no glyph at all, keeping the surface visually quiet for the common case. Glyph is honey-yellow `pin.fill`; on media cards a thin `.ultraThinMaterial` backdrop circle sits behind it for readability.
- **Long-press menu** is the path to **pin** an unpinned card (Pin entry) and to access **Delete**. Across all Board sub-modes the menu comes from SwiftUI's `.contextMenu` on `KeepCard`. Unpin is also available there in addition to the glyph tap.

**Cards-mode gesture model.** A single SwiftUI surface owns both interactions:
- Hold + start moving → `.draggable` initiates a system drag for reorder.
- Hold + stay still → `.contextMenu` opens.

iOS arbitrates between the two automatically — the same Apple Photos / Files pattern, expressed in SwiftUI primitives.

**Delete confirmation.** Selecting Delete arms `pendingDeleteId` on `TimelineScreen`, which presents an `.alert("Delete this note?" / "You can bring it back from Recently Deleted in Library.")` (centered modal — Apple's pattern for irreversible single-item destruction; see Notes / Photos / Calendar / Reminders). Buttons: destructive **Delete** + cancel **Keep**. Confirmation animates the row out via `withAnimation(.easeOut(0.2))` while `TimelineStore.delete(noteId:)` removes the note (and `PinStore.forget(_:)` clears any ghost pin reference). Cancel just clears `pendingDeleteId` and dismisses. Deleting offers **Undo** in a toast, and the note stays in Library → Recently Deleted.

### Add button

**Owns:** the add menu in `TimelineScreen`. The choice travels with the sheet (`NewNoteRequest`), so each option opens its own editor from the first use

- Round sage `.glassProminent` button with a plus, bottom-trailing above the tab bar.
- Tap opens a SwiftUI `Menu` (popover anchored to the button). Items in visual top-to-bottom order (most-frequent first to minimize thumb travel):
  - **Note** → opens `NoteEditorScreen`.
  - **Reminder** and **Workout** → the same editor, prefilled. See [Reminders](#reminders) and [Workout logging](#workout-logging).
  - **Gallery** → opens `PhotosPicker` (filter `.any(of: [.images, .videos])`, `preferredItemEncoding: .current` to skip Apple's H.264 transcode for ProRes / ProRAW); on selection, presents `MediaNoteEditorScreen` with the picked item wrapped in `InitialMedia.pickerItem(...)`.
  - **Camera** (Phase F.1.1b'.camera) → presents `CameraPicker` (a `UIViewControllerRepresentable` over `UIImagePickerController(.camera)`) full-screen. On capture, the result wraps into `InitialMedia.cameraImage(UIImage)` for stills or `InitialMedia.cameraVideoURL(URL)` for clips and the same `MediaNoteEditorScreen` opens. Captured videos route through the same `MediaImporter.videoImportResult` pipeline as picker imports — including the trim sheet for >60 s captures. Hidden on devices without a camera. Permissions: `NSCameraUsageDescription` + `NSMicrophoneUsageDescription` in `Info.plist`.
- **Persistent — does not hide on scroll.** Bottom of the ScrollView reserves a 120pt buffer via `.contentMargins(.bottom, 120, for: .scrollContent)` so the last card never lands underneath the button. (Apple Mail / Reminders / Google Keep iOS pattern; we explicitly chose this over Material-style hide-on-scroll.)

---

### Timeline layout & navigation (updated 2026-07-22)

- **Hour-grouped rows.** A bold uppercase hour header ("9 AM", 15pt ink) marks each hour; the rail line BREAKS at headers so every hour group is its own dot-to-dot segment. Each card shows a compact clock time ("9:07") at its top-left; the header carries AM/PM.
- **Edge rail.** The dot + line hug the screen edge (~20pt lane); the old 32pt stacked time column is gone and its width went to the cards.
- **Crash-proof rows.** Row data (headers, rail segments) is precomputed into row models before the ForEach — row closures never index the live notes array (a stale index during a day swap crashed the app once; structurally impossible now).
- **Week strip paging** navigates to the SAME WEEKDAY of the new week (Tue → Tue), computed as week-start + weekday offset (cannot drift). The day-swipe gesture lives ONLY on the note content below the toggle — strip swipes and content swipes are separate owners (they used to stack into ±8-day jumps).
- **Header chevrons never glide**: animations are scoped (content crossfade on the content subtree, Today-pill transition keyed to today-ness), so date-width changes snap instead of animating the chevron like a button press.
- **Media-only text notes** (only inline photos/videos, no text) show a type-aware indicator ("1 photo" / "1 video" / "N attachments") instead of rendering a blank card.

---

## Note editor (text)

**Owns:** `Features/NoteEditor/NoteEditorScreen.swift`, `Features/NoteEditor/StyleToolbar.swift`, `Features/NoteEditor/BackgroundPickerView.swift`, `Services/NoteDraftStore.swift`

Sheet presented from the add menu's **Note** option.

### Layout

- Header: nav-bar-inline title.
  - "New note" when the draft is empty.
  - "Resume draft" when a draft exists from a prior accidentally-dismissed session. Decided when the editor opens, so it doesn't change while typing.
- Cancel / Save in nav bar. **Save needs something to save, not a title.** Without one, the note takes the first line of the message (moved out of the body when it's 80 characters or less), then "Photo" or "Video", then the exercise names.
- Save waits while a photo or video is being prepared ("Adding to your note…").
- Whole content is wrapped in a `ScrollView(.vertical)` with `.scrollDismissesKeyboard(.interactively)` so the canvas can be panned even when the keyboard is up.

### Type picker (top of editor) — Phase F.1.2.picker

**Defer the decision + searchable sheet** (combo A+B from the captured TODO discussion). The editor opens straight to writing — the type is represented by a single chip near the title field showing the current selection. The user never has to interact with a type picker just to start typing.

- Default selected type: `.general` (neutral, warm-gray pigment, generic note icon — quick notes don't get implicitly tagged).
- Tap the chip → presents `NoteTypePickerSheet` (`.medium` / `.large` detents) with the system search field + 2-column grid of all `NoteType.textEditorPickable` (`.media` excluded — auto-tagged on bare-media saves).
- Type to filter live — `title.lowercased().contains(query.lowercased())` against the type's display name.
- Tap a grid cell → commits the selection + dismisses. Cancel via toolbar dismisses without changing.
- Scales to N types without changing the UI — handles the existing 7 system types, future custom user types, and any new system types added via migration.

### Title field

- Single `TextField` with `axis: .vertical`, `lineLimit(1...)`. Wraps to as many lines as needed.
- Default font: Inter 22pt semibold, ink color.
- Live-styled with the user's chosen `titleStyle` (font + color overrides).
- Autofocused when the editor opens (unless restoring a draft with content).

### Message field

- `TextEditor(text: $attributedString, selection: $selection)` (iOS 26+) — rich-text editing.
- Per-character runs carry font, foregroundColor, and size attributes.
- `.scrollDisabled(true)` so it self-sizes; the parent ScrollView is the single source of vertical scroll.
- Placeholder ("What's on your mind?") overlay-rendered behind the editor; hides as soon as the message is non-empty.
- **Backed by a `[TextBlock]` body** (Phase E.5.18). The editor's TextEditor reads/writes the first paragraph block via a `NoteDraftStore.message` bridge. Inserting a photo via the toolbar's `+image` icon appends a media block (with default `MediaBlockSize.medium`) plus a fresh trailing paragraph — the model supports interleaving paragraphs with media in any order; the Phase 1 editor UI just appends new attachments after the typed paragraph (mid-paragraph insertion is a future iteration).

### Attachments strip (inline media in text notes)

Phase E.5.18 / E.5.18a. When the user taps the `+image` icon in the StyleToolbar, the iOS PhotosPicker opens (`.any(of: [.images, .videos])`); the selected asset is imported via `MediaImporter`. **For images, a crop sheet** (`PhotoCropView`) is presented with freeform + aspect-preset chips before the cropped payload is added to `draft.body` as a `TextBlock.media` (Phase E.5.18a). Videos skip cropping and insert directly. The strip below the message editor renders one `InlineMediaBlockView` per media block, sized by `MediaBlockSize.widthFraction` (Small ~45% / Medium ~75% / Large 100%).

- **Tap a thumbnail in the editor** → opens the fullscreen `MediaViewerScreen` viewer (Phase E.5.18a — pinch-zoom for images, AVPlayer for videos). Same behavior as cards.
- **Long-press a thumbnail in the editor** → `.contextMenu` opens with a size `Picker` (Small / Medium / Large) and a destructive **Remove** entry. Apple Notes / Photos pattern. Picking a size mutates the block's size in `NoteDraftStore.resizeMediaBlock(id:to:)`; Remove drops the block via `NoteDraftStore.removeBlock(id:)`. If removal would empty the body, an empty paragraph is restored so the editor keeps a cursor target. When the last photo goes, the text below it joins the text above, so no words end up saved but out of reach.
- Errors during import surface inline below the strip ("Couldn't load that file…") so the user knows without a disruptive alert.
- Saved blocks survive `TimelineStore.add` round-trip — the test suite covers paragraph + media interleaving.

### Trailing TextEditor (type after the images)

Phase E.5.18a. `NoteDraftStore.insertMedia(...)` maintains the structural invariant `[firstParagraph?, media*, trailingParagraph]` — every inline media block sits between the first and last paragraph. When the body has any media, the editor renders a **second TextEditor below the attachments strip** bound to `NoteDraftStore.trailerMessage` (the last paragraph). This is the "type after the images" affordance: write some intro text → attach a photo → keep typing in the new editor below the photo.

- Hidden when the body has no media (one TextEditor handles the only paragraph).
- Style toolbar applies to whichever paragraph is currently focused — first or last — by routing the `transformAttributes(in:)` call via `transformActiveBody`.
- Mid-paragraph media insertion (full per-block focused TextEditors) is intentionally deferred — the data model supports it; the UI ships the simpler "intro / attachments / outro" three-zone editor for now.

### Card rendering of inline media (Board view)

`KeepCard` walks the `.text` content's body block-by-block: paragraphs render as `Text(AttributedString)`, media blocks render via `InlineMediaBlockView` at the user's chosen size (centered for Small / Medium, full-width for Large). Tapping an **image** block opens `MediaViewerScreen` full-screen with pinch-zoom. Tapping a **video** block (Phase F.1.2.inlinevideo) starts muted inline playback in-card (single shot, no loop); tap during playback opens fullscreen with audio. On the Timeline (`NoteCard`), inline media is intentionally *not* rendered — `MockNote.timelineMessage` flattens paragraph blocks to a single AttributedString and skips media (the dense rail favors text-only summaries; the full block layout is the Board view's job).

### Style toolbar (compact icon bar above keyboard)

Pinned via `.safeAreaInset(edge: .bottom)`. Always visible.

- Glass icon bar with 44pt buttons; each shows a **live preview** of its current value:
  - **Aa** (Font) — rendered in the active font face. Tap → expands the Font panel (horizontal scrolling chips per `FontRepository` font, each chip rendered in its own face). Tap a chip = apply.
  - **●** (Color) — filled with the active swatch (slash-glyph for default). Tap → expands the Color panel (horizontal scrolling dots, all 24 swatches across the 4 palettes, "Default" first).
  - **↕** (Size) — two stacked `A` glyphs. Tap → expands a one-line hint and reveals the vertical size slider on the canvas right edge.
  - **🖼** (Background) — shows the current background swatch / photo thumb / tag-color dot. Tap → opens `BackgroundPickerView` sheet (no inline panel — too much UI for the bar).
- Tapping an icon toggles its panel; tapping a different icon swaps; one panel open at a time.
- Active button: filled `ink` capsule with `bg2` text. Inactive: `bg1` with thin border.
- Expanded panel header reads "FONT · TITLE" / "COLOR · MESSAGE" etc., based on focused field.
- Style operations target the **focused field**:
  - Title focused → mutate per-field `titleStyle` (uniform across the title).
  - Message focused → call `attributedString.transformAttributes(in: &selection)`. With a non-empty selection, attrs apply to that range. With a collapsed cursor, attrs become typing attributes — next characters typed inherit them.
- Vertical size slider:
  - Compact (30pt × 170pt) Instagram-Story-style on the right edge of the message canvas.
  - Visible only when the toolbar's Size panel is active.
  - 12...48pt range. Default 16pt. Pan-only (no pinch).

### Background picker

Sheet pushed from the toolbar's `🖼` icon.

- Three sections: **None** (slash-swatch), **Photo** (PhotosPicker + opacity slider + Replace / Edit crop / Remove when set), **Color** (palette tabs + adaptive swatch grid).
- Photo and Color are mutually exclusive.
- Opacity slider: 0.1 to 1.0, sage-tinted.
- **Photo import (Phase D.2.2)** — picking a photo downscales it to 1024px max longest edge (JPEG q=0.85) so the stored bytes stay small, then auto-launches the same `PhotoCropView` media notes use for cropping (full Free / 1:1 / 4:3 / 3:4 / 16:9 / 9:16 aspect chips). Cancel from the auto-crop keeps the uncropped picked photo. The crop sheet closes only with its buttons. **Edit crop** re-opens the same sheet against the current bytes for refinement. The cropped bytes replace `ImageBackground.imageData`; cards still render `.scaledToFill().clipped()` against those bytes — no render-time transform.

### Background row in editor (deprecated path)

The dedicated "Background" row was removed when the toolbar got a `🖼` icon (Phase E.2.2). The icon is the only entry point now.

### Edit existing note (Phase F.1.0)

Tapping a text card on the timeline opens `NoteEditorScreen` in **edit mode**, pre-populated with the note's data. Modern instant-edit pattern — no separate view-only mode (the cards already are the read view). Mode-specific behaviors:

- **Save button** reads "Done"; calls `TimelineStore.update(_:)` (see [Saving and syncing](#saving-and-syncing)). An untouched note writes nothing.
- **Only what the editor shows is replaced.** The Health import id, the reminder it recurred from and its pin stay. Stat, list and quote notes keep their extra parts unless a message is added.
- **Moving a done or cancelled reminder to a later time** makes it active again.
- **Drag-to-dismiss autosaves** — Apple Notes pattern. Different from create mode, where drag-to-dismiss preserves the draft for cross-session recovery.
- **Cancel** triggers a "Discard changes?" alert when anything that would be saved differs from when the editor opened; otherwise dismisses immediately. Blank lines and suggested alerts don't count as changes.
- **Toolbar actions menu** (`ellipsis.circle`): Pin/Unpin toggle + Delete (arms the standard centered-alert delete confirmation).
- **Per-instance `NoteDraftStore`** so opening a note for edit doesn't trample any in-progress new-note draft (and vice versa). The shared singleton remains the create-mode store.
- **Nav title** shows the note's `occurredAt` formatted as `Apr 27`.
- **Type picker** opens collapsed (the user already committed); user can still expand to re-categorize.

**Tap targets**: only text-content cards (`.text` variant). Stat / list / quote / media notes are non-tappable for now (no editor for stat/list/quote variants exists yet; media uses a different flow). Media cards retain their existing tap-to-fullscreen via `MediaViewerScreen`.

### Date + time row (Phase F.0.3)

A compact `DatePicker(.compact)` row sits at the bottom of the form, between the body content and the toolbar. Layout: `🕐 Time ........ [picker]`. Tapping the picker opens iOS's standard popover with a calendar grid + time wheels.

- **Default value:** `TimelineStore.selectedDate` spliced with the current wall-clock time-of-day. So when you tap + while viewing today, it defaults to right-now; when you've navigated to a past day and tap +, it defaults to that day at the current time-of-day so the new note lands at a believable position in that day's chronology.
- **User picks override the default** — once the picker is touched, `draft.occurredAt` is the source of truth on save. `draft.clear()` resets it to `nil` so the next session re-defaults.
- **Range:** unbounded. Future dates are valid (those notes appear in the timeline as reminders/todos per the schema). If/when the timeline gains a "Today" filter or there's UX to distinguish "what happened" vs "what's planned," the picker may grow a constraint.
- **Same row in `MediaNoteEditorScreen`** — visually identical, except its `occurredAt` lives in local `@State` rather than the shared draft store (media notes don't persist drafts). Additionally, when an imported photo or video has capture metadata (`payload.capturedAt`), the picker auto-seeds to that timestamp so the note lands at the moment the media was actually taken — even for older library imports. Falls back to the "selected day + now" default when metadata is missing (screenshots, edited exports). User edits to the picker are sticky across photo replacement.
- **Relative-time hint** under the picker (`MediaNoteEditorScreen` create flow + `MediaDetailsEditSheet` edit flow). Renders in `.DS.caption` / `Color.DS.fg2` when the picker still reflects the underlying media's `capturedAt` AND the gap from now is at least 60 seconds — surfaces "yesterday" / "5 days ago" / "2 weeks ago" / "in 3 hours" via `Date.formatted(.relative(presentation: .named))`. The 60-second floor suppresses the hint for camera captures (where `capturedAt = Date()` at shutter, gap ≈ 0). The moment the user touches the picker, equality breaks and the hint fades out (`.easeInOut(0.2)`); replacing a photo in the create flow while the picker still shows the prior media's timestamp also breaks equality and hides the hint, signalling a mismatch that needs attention.

### Live preview

- The editor's canvas tints with the user's chosen background at the same 0.333 opacity used by KeepCard (or the photo at chosen opacity). Tag-default tinting reflects the selected `NoteType.color`.

### Draft recovery

- All editor state lives on `NoteDraftStore.shared` (not local `@State`).
- **Save** → builds a `MockNote`, hands it to `TimelineStore`, calls `draft.clear()`.
- **Cancel** → if draft is non-empty, shows confirmation dialog ("Discard draft?" / "Keep Editing" / "Discard Draft"); if empty, dismisses immediately.
- **Drag-to-dismiss** (sheet swipe) → does NOT clear the draft. Re-opening the editor shows the draft with "Resume draft" title. New reminders and workouts aren't kept as drafts, so once there's something in them they close only with Cancel or Save.
- Three-path discard model:

  | Path | Clears? | Confirms? |
  | --- | --- | --- |
  | Save | yes | no — explicit commit |
  | Cancel | yes | yes (if non-empty) |
  | Drag-to-dismiss | no | no — recovery path |

- **If iOS closes the app** (`Services/DraftStorage.swift`): what's in the editor is written to `Application Support/Drafts/<user id>/` whenever the app leaves the foreground, photos included. On the next launch:
  - A new note, workout or reminder is offered on Today: "You didn't finish “Morning workout”." with **Continue**. Without a date of its own it keeps the day it was started on.
  - An edit to an existing note is saved, as swiping the editor away does. As with any edit, the last save wins if the note was changed on another device meanwhile.
  - The file goes when the note is saved or discarded. It stays through a sign-out, for that user only.
- The photo or video editor (caption, crop) isn't covered.

---

## Note editor (media)

**Owns:** `Features/NoteEditor/MediaNoteEditorScreen.swift`, `Services/MediaImporter.swift`

Sheet presented from the add menu's **Gallery** and **Camera** paths. Single-purpose — no rich-text apparatus, no type picker. Always saves with `NoteType.media` (Phase E.5.10), so all bare media notes auto-collect into the Media section in Group / Stack views.

### Layout

- Nav: Cancel / Save. Title: "New media note".
- Content: media preview at top → Replace / Remove → Caption field.

### Photo flow

- Selected image is loaded via `MediaImporter.makePayload(from:)` → decodes via `UIImage`, computes aspect ratio.
- Preview displays a `PhotoCropView` for cropping (see [Photo crop tool](#photo-crop-tool)).
- Save commits the user's crop into a fresh `MediaPayload` (re-encoded, with its own thumbnail), then attaches the optional caption.
- Decoding and encoding run off the main thread.

### Video flow

- All video-capable `PhotosPicker` / `.photosPicker` call sites use **`preferredItemEncoding: .current`**. The default `.automatic` policy transcodes ProRes / ProRAW to H.264 before handoff (multi-minute server-side render); `.current` returns raw bytes — picker → ready typically <2 s for a 1 GB+ ProRes clip.
- The picker hands back a `VideoFile: Transferable` (file-based, copies via `FileRepresentation`) — never `Data`. ProRes assets can be 1+ GB and the `Data` path materializes the whole thing in RAM.
- `MediaImporter.videoImportResult(from url:)` opens an `AVURLAsset`, loads `.duration` + first track's `naturalSize` + `preferredTransform` for aspect ratio.
- **Under-cap clips** (≤ 60 s): generates a first-frame poster JPEG, re-encodes to **H.264 720p** via `AVAssetExportSession` (`AVAssetExportPreset1280x720`), cleans up the temp file, returns `.payload(MediaPayload)`. Codec choice is sized to stay under Supabase Storage Free tier's 50 MB upload cap on a full 60 s clip; iPhone HDR HEVC at 1080p tripped that cap on clips as short as ~21 s. Reverts to HEVC 1080p when storage tier moves up (Pro / R2).
- **Over-cap clips** (> 60 s): skips the upfront poster (saves a ProRes frame decode), returns `.needsTrim(VideoTrimSource)` — the [Video trim sheet](#video-trim-sheet) takes over.
- Preview is read-only — poster image with `.ultraThinMaterial` play button overlay; tap opens the same `MediaViewerScreen` used from the timeline.
- Save attaches caption + saves with the encoded video bytes + generated poster.

### Video trim sheet

**Owns:** `Features/MediaTrim/VideoTrimSheet.swift`

Shown automatically when the user picks a video longer than `MediaImporter.videoMaxDurationSeconds` (60 s). Apple Photos pattern adapted to DailyCadence's sage palette.

- **Preview**: `AVPlayerLayer` (bare — no `AVKit.VideoPlayer` chrome). Tap to play / pause; preview audio is muted by default. Playback loops within the trim window — a boundary observer at the end seeks back to start and resumes.
- **Filmstrip**: 14 evenly-spaced frames generated via `AVAssetImageGenerator` across the full source duration. Empty `bg2` block while frames generate (decorative; trim still works without them).
- **Range selection**: dual sage handles + sage border around the trim window. **Three drag zones**:
  - Left handle: moves the start (1 s minimum, 60 s maximum — past the cap, the right handle comes along, so the window slides).
  - Right handle: moves the end (same constraints, mirrored).
  - Both handles are adjustable with VoiceOver. The sheet closes only with its buttons.
  - Middle band: slides the window as a unit (essential when the desired slice is in the middle of a long clip).
- **Playhead**: 2 pt white bar inside the window, animated via a 30 Hz periodic time observer during playback; snaps to the dragged handle's time during scrubs.
- **Duration label**: "0:43 of 1:00 max" plus current `start – end` timestamps (mm:ss, monospaced digits).
- **Toolbar**: Cancel / Save. Save disabled if window is shorter than 1 s.
- **Export**: confirm calls `MediaImporter.makeTrimmedVideoPayload(source:range:)` — sets `AVAssetExportSession.timeRange` and re-runs the same H.264 720p export, plus regenerates the poster from the new start frame. Cancel calls `MediaImporter.discardTrimSource(_:)` which removes the temp source file.

### MediaImporter return shape

- `MediaImporter.makePayload(from:)` returns an `ImportResult` enum: `.payload(MediaPayload)` for normal flow, or `.needsTrim(VideoTrimSource)` for over-cap videos. Both editor surfaces (`MediaNoteEditorScreen`, `NoteEditorScreen`) handle both cases.
- `VideoTrimSource` carries the temp file URL + duration + aspect + first-frame poster — the trim sheet's input. Cleanup is owned by the trim path: `makeTrimmedVideoPayload` cleans up on success, `discardTrimSource` on cancel.

### Caption

- Single-line label "Caption" (12pt label) → 1...4 line `TextField` with rounded `bg2` background.
- Whitespace-trimmed at save; empty → `nil`.

### No draft store for media

- Media notes don't use `NoteDraftStore`. The asset itself is the substance — forcing a re-pick on accidental dismiss is less disruptive than re-typing a long text body.

---

## Reminders

A reminder in DailyCadence is **a regular note with a future `occurred_at` and one or more notification offsets**. There's no separate reminder entity — reminders compose with the rest of the note model (type, body, media, tags, backgrounds) and surface in search the same way as journal entries. The longitudinal-memory promise: searching `#dental` two years from now returns last visit's notes alongside next month's reminder, no special-case query.

### Add menu → Reminder

The Today screen's add menu has **Reminder** (bell icon). Tapping it opens the note editor pre-configured for time-anchored use:

- Note type defaults to `appointment` (broad shape covering medical visits, vehicle service, deadlines, follow-ups). The user can switch via the type chip; `milestone` is one tap away for birthdays / anniversaries.
- `occurred_at` defaults to **tomorrow at 9:00 AM**.
- Notification offsets prefilled via the time-horizon cascade (below).
- The schedule slot is expanded and focused.
- The tag input is prominent and ready, with no pre-filled tag.

Nav title reads "New reminder" instead of "New note" so the entry path is unambiguous. If the user clears the schedule and offsets while editing, the note saves as a regular note (no `occurred_at`, no offsets) — same editor, soft fall-through.

### Editor slots

Reminder-specific slots appear in the editor below the existing date+time row, gated on `occurred_at` being in the future:

- **Notification offsets row** — multi-select chip row. Presets: `1 month before`, `1 week before`, `1 day before`, `1 hour before`, `15 min before`, `at time`. The bell icon at the row's leading edge marks it as a reminder slot.
- **Repeat chip** — opens `RepeatPickerSheet` (`.medium` detent). Cadences: `Doesn't repeat`, `Daily`, `Weekly`, `Monthly`, `Yearly`. (`Every N days` custom-interval picker is v1.x — the model decodes it already.)
- **Tag input** — always present, not reminder-specific. See Tags subsection below.

Location field deferred to v2 alongside geofencing.

### Time-horizon cascade

When the user sets or changes the schedule, the offset chips auto-suggest a cascade scaled to how far away the event is:

| event is …       | suggested offsets                                    |
|------------------|------------------------------------------------------|
| < 24 hours       | `1 hour before` + `at time`                          |
| 1–7 days         | `1 day before` + `1 hour before`                     |
| 7–30 days        | `1 week before` + `1 day before` + `1 hour before`   |
| > 30 days        | `1 month before` + `1 week before` + `1 day before`  |

Once the user manually toggles any chip on this reminder, the cascade stops re-suggesting (sticky intent — DailyCadence never overrides what the user explicitly set). Deliberate improvement over iOS Reminders' bare "at time" default, which silently fails the most common use case (you get pinged when you should already be there).

### Notifications

Local notifications via `UNUserNotificationCenter` (server-push deferred to v1.1). Lazy permission flow — the system prompt fires the moment the user toggles their first notification offset on a note (or earlier, on the onboarding "Stay on track" screen). If denied, the offsets row shows an inline amber warning ("Notifications off — tap to enable in Settings") that deep-links to Settings.app and auto-clears when permission flips. Settings → **Notifications** also surfaces the current authorization state with the same deep-link.

Each (note, offset) pair becomes one `UNNotificationRequest` with stable identifier `"reminder.{noteId}.{offsetMinutes}"`. iOS caps each app at ~64 pending local notifications; DailyCadence prefers the soonest offsets and re-registers on every refresh — app launch (after first sync), `scenePhase == .active`, `significantTimeChange` (midnight rollover), and post-write debounce. Triggers use `UNCalendarNotificationTrigger` with `DateComponents` resolved in the user's local time zone (fires at the wall-clock target; survives suspension and DST).

Notification payloads carry the note's `title`, a state-aware **subtitle** showing how soon the event is from the moment the alert fires (`In 1 hour` / `Tomorrow` / `Now` / etc.), and a `threadIdentifier` per note so multiple cascade alerts for the same reminder collapse into one expandable group in iOS's notification center.

Tap a delivered notification → the Today tab opens on the event's day. The date travels in the notification, so this also works when the tap launches the app and the note isn't loaded yet.

A refresh replaces the scheduled set only after the list has loaded, so being offline never clears existing reminders. Reminders that haven't been sent to the server yet are scheduled too.

### Tags

Free-form tags (`#dental`, `#dr-park`, `#tax-2026`) attach to any note, not just reminders. Lowercase, hyphens-not-spaces, alphanumeric — typed in any case, stored normalized, displayed title-cased.

The tag input surfaces a suggestion picker (`TagPickerSheet`, `.medium`/`.large` detents, system search field) when focused. Suggestions ranked: recently used → user's frequency-ranked history → curated starter set (`dental`, `medical`, `vision`, `car`, `home`, `bills`, `subscription`, `travel`, `work`, `tax`, `gift`, `pets-vet`, `kids`) → a "Create '#typed-string'" row at the bottom. Suggestions are **type-aware** — when the editor's note type is `appointment`, tags previously used on `appointment`-typed notes weight 2× higher than the user's all-time history.

When the user types a title that obviously matches an existing tag (e.g., "Dental cleaning at Dr. Park"), a single non-modal **Suggested: #dental** chip surfaces above the tag input. Tap to add; long-press dismisses for that draft. A small synonym table covers semantic-but-not-substring aliases (`tooth → dental`, `dr → medical`, `glasses → vision`, etc.).

Validation: max 8 tags per note, max 32 chars per tag.

### Recurrence

Recurring reminders are defined by a `repeat_rule` on the note row of the form `{kind: yearly|monthly|weekly|daily|interval_days, interval: N, anchor: due}`.

When the user marks a recurring reminder done via the long-press menu, the device **immediately spawns the next occurrence as a new note row**: every content field copied (title, body, type, background, tags, media), `occurred_at` advanced by the rule, completion / cancellation cleared, and `recurred_from_id` set to the prior row's id. Each occurrence gets its own dated row with its own attached photos / notes. Searching `#dental` in 2027 surfaces both 2026's completed appointment (with that visit's notes) and the upcoming 2027 reminder; the chain walks backward via `recurred_from_id`.

**Dates.** The next occurrence is the first one still in the future, however long the reminder sat unresolved. Monthly and yearly reminders on the 29th to 31st fall on the last day of shorter months and return to their own day afterwards (`anchor_day` in the rule). The time of day survives daylight saving changes.

**One next occurrence, once.** Its id is derived from the one it follows, so completing the same reminder on two devices, or retrying a lost save, can't create two.

(Spawning is on-completion only in v1. A midnight sweep that auto-spawns next occurrences for recurring reminders the user never explicitly completed is a v1.1 backend addition.)

### Reminder card visual treatment

Reminder-shaped notes (non-empty `notification_offsets` + non-nil `occurred_at`) render distinctly from journal cards in both Timeline and Board:

- **Leading 3pt pigment bar** down the card's left edge (Apple Calendar pattern). State-keyed color: type pigment for active reminders, warm gray for resolved (completed / cancelled).
- **`ReminderHeaderRow`** replaces the regular `TypeBadge`. On Timeline, just the relative-day pill ("Tomorrow" / "Wed" / "May 15") — the rail's left column already shows the time + a bell glyph in the dot slot, so the row drops both. On Board, the full pill with bell + day + time.
- **Repeat icon** (small `repeat` SF Symbol) trails the schedule pill when `repeat_rule` is set.
- **Cancelled cards** render at 60% opacity to fade them visually without removing them.
- **Completed cards** keep all their content (body, media, tags) and just swap the row label to "Completed {relative time}" in fg2.

Past-but-unresolved reminders are intentionally **not** flagged "Overdue" or painted red. DailyCadence is journal-first: most reminders are events the user remembered (doctor's appointment, anniversary) rather than todos that need action. Apple Reminders' red-date pattern fits a TODO model that doesn't fit ours; loud alarms on past anniversaries / appointments would be wrong. The user can long-press → Mark Done if they want explicit resolution tracking.

### Long-press menu on reminder cards

In addition to the existing pin / edit-details / delete actions, reminder cards surface state-aware items:

- **Active reminders** (`scheduled`): Mark Done / Cancel.
- **Resolved reminders** (`completed` or `cancelled`): Restore (cancelled) / Mark as not done (completed).

Marking done on a recurring reminder spawns the next occurrence (see Recurrence). Mark Done and Cancel are mutually exclusive — setting one clears the other server-side via dedicated PATCH methods on `NotesRepository` (don't go through the general edit flow, which would touch unrelated fields).

Reschedule (a third action listed in the spec) is currently expressed via the existing "tap card → editor → adjust date" flow. A dedicated long-press Reschedule action is v1.x.

### Special days (anniversaries, birthdays, …)

Special days use the `milestone` note type — same primitive as a reminder plus a yearly recurrence rule. Tags differentiate the kind: `#wedding-anniversary`, `#friend-birthday`, `#work-anniversary`, etc. (One type, not two, because birthdays and anniversaries share identical UI behavior; tags carry granularity.)

The "Year N" badge that walks the `recurred_from_id` chain is v1.x — needs either a server-side CTE or a depth-denormalized column to render efficiently. The repeat icon on the row already conveys "this recurs."

### Onboarding pre-permission

Page 5 of the onboarding flow (illustrated by `RemindersIllustration` — crescent moon + scattered sparkles) explains: "We'll only ping you about reminders you set. No spam, no marketing — just the moments you've asked us to remember." Tapping **Enable reminders** triggers the OS permission prompt via `LocalReminderScheduler.requestPermissionIfNeeded()` (same path used by the in-editor lazy prompt — idempotent, won't re-prompt if already decided). Tapping **Maybe later** advances the flow without prompting; reminders still save, they just don't fire push until permission is granted later.

---

## Workout logging

**Owns:** `Features/NoteEditor/WorkoutLogSection.swift`, `Features/NoteEditor/ExercisePickerSheet.swift`, `Features/NoteEditor/RepeatWorkoutSheet.swift`, `Features/NoteEditor/WorkoutActivitySection.swift`, `Features/NoteEditor/WorkoutTimeChip.swift`, `Models/Workout.swift`, `Models/WorkoutActivity.swift`, `Models/WorkoutHistory.swift`, `Models/StarterExercises.swift`, `Models/Exercise.swift`, `Services/ExerciseRepository.swift`, `Services/ExerciseStore.swift`, migration `20260722000001_exercise_tracking.sql`

A workout is **still a note** (same architecture call as Reminders): `.text` content plus a structured exercise log riding `notes.structured_data` as `{"kind": "workout", "entries": [...]}`. Free text, photos, tags, and backgrounds all keep working on workout notes.

- **Entry points:** Add menu → **Workout** (pre-fills workout type + a time-of-day title: "Morning/Afternoon/Evening/Night workout"; date defaults to the viewed day; opens without the keyboard, so the exercises are visible) — or pick the Workout type on any text note.
- **Page order:** title, time, the workout itself, then the note text ("Add a note") and photos. Photo, tags, text style ("Aa": font, color, size) and background are in one bottom bar. Tags take up room on the page only once there are some. Other note types keep the usual order and bar.
- **Repeat a past workout.** While nothing is logged yet, the last eight different workouts and classes are cards to swipe through (title, "Sat, Dec 26", what was in it), with "See all" for a searchable list. Workouts with the same exercises in the same order show once. Tapping one adds its exercises with the same number of **blank** sets, so a session that's cut short doesn't log sets that never happened; a class comes back without its length or effort. It also takes that workout's title, unless the user typed their own. The cards go away once something is added.
- **Or start fresh:** "Add exercise" or "Class or activity".
- **Classes and activities.** Yoga, hot yoga, Pilates, HIIT and others as chips (the user's recent ones first), "See all" for about 40 with search, and anything else can be typed in. Then "How hard was it?" (Easy / Medium / Hard, optional). The title follows the class until the user writes their own. A workout can have a class and exercises; the class then sits below the exercises. Stored in `structured_data` as `activity` (the name) and `effort` (`easy`/`medium`/`hard`). An app version from before this ignores both, and editing the note there removes them.
- **The workout page** shows when type = workout OR the note already has entries or a class (so re-typing a logged note never hides its data). Per exercise entry:
  - Set rows, inline (Strong/Hevy pattern, no sub-screen): set number badge, weight field + unit label, `×`, reps field, remove-set ✕.
  - **"+ Add set" duplicates the previous set's values.** New entries start with one empty set; empty sets are dropped at save (entries with zero sets are kept — a planned exercise is still data).
  - **A value changes only when it's typed.** Focusing a field and leaving it keeps the stored number exactly, though it shows rounded. Fields accept the region's decimal separator, and the keyboard has Done.
  - **Last time's numbers** show as placeholders, set by set: the exercise's most recent session *before this workout's date*. Extra rows repeat its final set. The header captions its top set ("Last: Jul 12 · 225 lb × 5"). Placeholders aren't saved until taken over: the ↺ button at the end of a row fills that row's blanks, and "Use last 3 sets" fills an exercise that's still all blank. Once a row has nothing left to fill, ↺ becomes ✕ (remove).
  - The **set number is a menu**: Use last time's numbers, Duplicate set, Remove set.
  - **Above the number pad:** − and + (5 lb or 2.5 kg, 1 rep, 1 minute, 0.1 mi/km; a blank field starts from last time's number), Next (weight → reps → next set → next exercise) and Done. The text style bar hides meanwhile.
  - Cardio mode (time + distance fields) auto-selects for cardio/flexibility-tagged exercises or entries whose sets carry duration/distance; switchable per entry via the ⋯ menu ("Log time & distance" / "Log weight & reps").
  - ⋯ menu also has: View progress (→ progress chart sheet), Add/Remove note (per-exercise note), Remove exercise.
- **lb/kg toggle** in the section header — app-wide display preference (`AppPreferencesStore.weightUnit`, defaults from locale). **Storage is always canonical kg** (HealthKit convention); display rounds to 0.1 so lb↔kg round-trips are stable.
- **Exercise picker** (sheet): system search field + muscle-group chips (Chest/Back/Legs/Shoulders/Arms/Core/Cardio/Flexibility/Other) + multi-select rows with checkmarks + one bottom CTA ("Add N exercises"). **Your exercises** come first, then **Common exercises** (about 60, built in) that aren't in the user's list yet; one joins the list the first time it's added to a workout. Typing an unknown name surfaces **Create "name"** → inline mini-form (muscle-group chips) → creates the catalog row and selects it. The catalog is per-user (`exercises` table), auto-built from logging; case-insensitive name uniqueness with a DB unique-index race backstop.
- **Offline:** the list is kept on the device, and adding or creating an exercise never waits for the network. New ones are sent when the connection returns. If the server already has that name from another device, logged sets move to the existing exercise so its chart stays whole.
- **Cards** (Timeline + Board) render a workout summary under the note body: one row per exercise (name + top set / cardio totals), capped (4 rows Timeline / 3 Board) with "+N more", plus an aggregate line ("3 exercises · 9 sets · 12,450 lb"; volume omitted for pure cardio). A class shows its length and effort ("1h · Medium effort"), and its name when the title is something else.
- **Server shape:** the `workout_sets` SQL view (security-invoker) flattens entries/sets to one row per set for chart queries; snake_case JSON keys (`exercise_id`, `weight_kg`, `duration_s`, `distance_m`) are a pinned contract (unit-tested).

- **Start and end** are one chip under the title ("7:02 – 7:54 AM · 52 min"). Tapping it opens start, end and quick lengths (30 min to 2 hr). The end is optional. Moving the start keeps the length; an end earlier than the start is the next day. A new workout starts when it's opened, not when it's saved. Stored as `occurred_at` plus `duration_s`; cards append the length to the aggregate line.
- **Card aggregate line** shows counts + duration ("7 exercises · 22 sets · 1h 15m") — total volume is deliberately NOT on cards (stats-surface metric; per-exercise rows carry the numbers). Exercise rows never truncate: name+numbers share a line when the cell is wide enough, otherwise stack with full wrapping (`ViewThatFits`).
- **Dynamic contrast**: cards with dark user-picked swatch backgrounds flip all text (title/body/summary) to warm near-white via WCAG relative-luminance comparison (`CardForeground`); pale tints keep ink. Board cards use Google Keep's type scale (16pt titles / 14pt body).

---

## Exercise progress charts

**Owns:** `Features/Progress/ExerciseProgressScreen.swift`, `Services/ExerciseProgressModel.swift`

Per-exercise progression view (wireframe Screen 5). Reached from the workout editor's entry menu and the dashboard's progression card.

- **Chart:** Swift Charts line + points of the day's **top set** weight, with an **Est. 1RM** toggle (Epley: `w × (1 + reps/30)`; a 1-rep set estimates as its own weight). Monotone interpolation; scrub selection snaps to the nearest day and shows a tooltip ("225 lb × 5 · Jul 20").
- **Weight axis doesn't start at zero** — it pads around the data range so progressions stay visible (Strong/Hevy convention). Distance charts keep a zero floor.
- **Ranges:** 1M / 3M / 6M / All (default 3M). Stats compute over the FULL history regardless of range: Heaviest set, Best est. 1RM, Last session's top set, Days logged.
- **Exercises without weights** chart what was logged: total distance, total time (planks, stretching), or most reps in a set (bodyweight). When there is more than one, the toggle switches between them.
- **Recent list:** last 10 active days, newest first ("Wed, Jul 20 · 225 lb × 5 · 3 sets"). Rows are tappable only where the host provides day-navigation (dashboard); from the editor they're inert.
- States: loading spinner, retry-able error, "No logs yet" empty state.

---

## Calendar tab

**Owns:** `Features/Calendar/CalendarScreen.swift`, `Models/MonthGridModel.swift`, `Services/MonthSummaryStore.swift`

Month overview of logged activity (wireframe Screen 6).

- **Header:** navigation toolbar with the month as title, a jump-to-date button (reuses `DatePickerSheet`), chevrons, and **Today** whenever the displayed month isn't the current one. Horizontal swipe also pages months, with a direction-aware slide.
- **Grid:** locale-aware (respects the calendar's first weekday), single-letter weekday header, leading/trailing blanks pad complete weeks.
- **Day cells:** day number; up to **4 pigment dots** (one per note type present that day, canonical type order); day-mark **emoji** in the top-right corner; **sage ring** on today; active days get a raised `bg2` surface. Press-down scale feedback matches the week strip.
- **Tap a day → Today tab at that date** (empty days too — the timeline's empty state + add button is the "create here" affordance). **Long-press → day-mark emoji picker** (same shared picker + recents history as the week strip).
- **Legend:** only the types actually present in the displayed month.
- **Data:** one narrow query per month (`occurred_at`, `type_id`), cached per month with stale-while-revalidate + ±1-month prefetch, so swipes render instantly and timeline edits can't leave the calendar permanently stale. Thin `LoadingBar` overlays during fetches.

---

## Library tab

**Owns:** `Features/Library/{LibraryScreen, RecentlyDeletedScreen}.swift`, `Models/LibraryFilter.swift`, `Services/LibraryStore.swift`

Every note, newest first, under month headings with a count. The Board's cards in two columns, each with its date below.

- **Search** is the tab bar's own search field. Every word has to match somewhere: title, text, caption, list items, exercises, tags or the type's name. Case and accents don't matter, and `#dental` works like `dental`.
- **Filter chips:** types widen the result (Recipe or Meal), tags narrow it (korean and spicy). Only filters that still lead somewhere are offered, plus the ones already on. Most used tags come first.
- **Cards** open, pin, complete and delete like on the Board. The long-press menu adds **Go to day**.
- **Data:** all notes are fetched once in pages, without background photos, then kept in step with every change made on this device. Pull to refresh, or reopening after a minute, picks up changes from other devices.
- **Empty and failed states:** "No notes yet", "No notes with these filters", the system's no-results view, and "Couldn't load your notes" with **Try again**.

### Recently Deleted

Trash button in Library's toolbar. Deleted notes, most recent first, each with **Restore** (button or swipe). A restored note goes back to its own day. Needs a connection to load.

- **Delete forever:** swipe left on a note, or **Delete All**. Both ask first. Offline nothing is deleted.
- **After 30 days** a deleted note is removed for good. The app does this itself, at most once a day, under the owner-only database rules. The cutoff uses the server's clock, not the iPhone's. There is no server job.
- The 30 days start no earlier than the first run of a version that has this, per device, so notes deleted before then aren't gone without warning.
- **Photos and videos** go with the note unless another note still uses them (repeats of a reminder share files), including one that hasn't synced yet.
- A Health import from the last two weeks loses its content but keeps its session id, or it would be imported again.

---

## Progress dashboard + Apple Health

**Owns:** `Features/Dashboard/DashboardScreen.swift`, `Services/HealthDataSource.swift`, `Services/HealthStore.swift`, `Models/StreakMath.swift`

The Progress tab (wireframe Screen 7, v1 scope — fixed widget order; Screen 8's reorder/hide customization is a tracked follow-up).

- **Scope toggle:** Today ↔ This Week (system segmented `Picker`).
- **Apple Health integration** (read-only): steps, active energy, exercise minutes, resting heart rate, HRV, sleep, workout sessions. **WHOOP, Oura, and Apple Watch data arrives via their Apple Health sync — no vendor OAuth.** Direct vendor APIs (WHOOP recovery %, Oura readiness) are Phase 2.
  - Until authorized, a **Connect Apple Health** card explains the value + passthrough and triggers the system permission sheet. Devices without Health (iPad) get an info card.
  - Sleep rule: samples attribute to the day the session **ends** (wake-day), and anything ending after 6 PM counts toward the next morning; when multiple sources recorded the same night, the day reports the **largest single source's total** — never a sum (no double-counting Watch + WHOOP + Oura).
  - HealthKit's statistics queries dedupe overlapping step/energy sources natively.
- **Widgets:** stat grid (steps, active kcal, sleep with a 7-day sparkline, resting HR + HRV; week scope shows 7-day averages) · workout sessions list (icon, duration, kcal, distance, source app/device) · **progression mini-chart** of the most recently logged exercise ("See all" → full progress screen; its recent rows jump the timeline) · **Coming up** (next 3 reminders, including ones not sent yet; tap → that day) · **streak card**.
- **Streak rule:** consecutive days with ≥1 note, counting back from today, with a grace rule — an unlogged today doesn't zero the streak until the day ends ("Log something today to keep it going"). If it can't be loaded the card says so rather than showing zero.
- Health widgets refresh on tab appearance and app foregrounding; journal widgets refetch on appearance. Health and journal loads run concurrently so neither can starve the other.

- **Fetch cadence + manual refresh**: Health is fetched on tab appearance and app foregrounding (no periodic polling — HealthKit reads are on-device). The Health block's footer shows "Apple Health · updated 10:24 AM" with a refresh button, and the whole dashboard supports pull-to-refresh (also refetches journal widgets).
- **Auto-import Health sessions → journal cards.** After each successful Health refresh, new HKWorkout sessions (Watch recordings/auto-detections, WHOOP/Oura sessions) auto-create **Activity notes** at the session's start time: title = activity name, body = "27 min · 1.5 mi · 120 kcal · via Apple Watch", tag `apple-health`, and an ♥ Apple Health provenance chip on the card. Dedupe: the HK session UUID rides `structured_data` (`{"kind": "health_import", "hk_uuid": ...}`); deleting an imported card leaves a tombstone so that session never re-imports. Imports are Activity notes by design — Health doesn't know sets, so they never pollute workout progression data.

---

## Photo crop tool

**Owns:** `Features/MediaCrop/PhotoCropView.swift`

Photos.app-style. Built into the media editor.

- **Image** lays out at scale-to-fit inside the canvas (`imageRect`), then receives the user's pinch + pan transform → `displayedImageRect`.
- **Crop rectangle** floats in canvas coordinates. Initially fills the visible image.
- **Four corner handles** — white L-shapes, 18×18 visual / 36×36 hit target. Visible glyph is offset 9pt inward from the corner so it stays inside the rect (and inside the canvas) even when the crop equals the image bounds. Drag to resize.
  - **Free** mode: resize freely.
  - Aspect-locked modes (1:1 / 4:3 / 3:4 / 16:9 / 9:16): resize maintains the locked aspect by anchoring on the corner opposite the dragged handle, also when it reaches the edge of the photo.
  - Corners are adjustable with VoiceOver.
- **Pinch (two-finger) on the canvas** — zooms the image in place around its center. Range 1×–5×. Offset re-clamps on every scale change so the displayed image always covers the base `imageRect`.
- **Drag (single-finger) inside the crop rect** — pans the *image* under the rect (Apple Photos pattern: the rect is fixed, the image moves). Translation is clamped against the current scale so the displayed image always covers the base rect.
- **Aspect chips row** — Free / 1:1 / 4:3 / 3:4 / 16:9 / 9:16. Selecting one resets zoom + pan and snaps the rect to that ratio centered inside the base image rect (matches Apple Photos: changing aspect is a clean state).
- **Dimmed exterior** — eo-fill `Canvas` paints `black @ 0.55` over the canvas with a hole punched at the crop rect.
- **Rule-of-thirds guides** — two horizontal + two vertical white lines at 1/3 / 2/3 inside the crop rect at 0.4 opacity.
- **Minimum crop dimension** — 60pt in canvas coords.
- **Commit** maps the canvas-space crop rect back to image pixel coordinates via `displayedImageRect` (which folds in pinch + pan); clamps; calls `CGImage.cropping(to:)`; encodes JPEG at 0.9 quality. At zoom = 1× / offset = 0 this collapses to the original `imageSize / imageRect.size` mapping.
- **Orientation normalization** — `UIImage.normalizedUp()` redraws non-`.up`-oriented inputs (iPhone portrait photos arrive as `.right`) so the cropped output lands in visible coordinates rather than raw rotated pixel space. Wrapped in `autoreleasepool` so the intermediate render buffer drains synchronously — without it, a 48 MP iPhone Pro photo holds two ~187 MB bitmaps live during the redraw and gets jetsamed on memory-constrained devices.

---

## Media viewer

**Owns:** `Features/MediaViewer/{MediaViewerScreen, ImageMediaContent, VideoMediaContent}.swift`

Full-screen viewer presented as a `RootView` overlay (so the underlying timeline keeps rendering through the backdrop fade), opened with an Apple Photos-style matched-geometry zoom from the source card. Falls back to `.fullScreenCover` for surfaces without a tap handler (previews, non-Timeline screens).

### Open / close zoom (Phase F.1.1b'.zoom)

- Cards publish their image-area frame via `CardFrameKey`; on tap, `RootView` snapshots that frame onto `PresentedMedia` and animates `openProgress` from 0 (content at source-card frame) to 1 (content at fullscreen-fitted frame). The viewer interpolates `.frame` + `.position` between the two each render.
- **Reduce Motion:** the viewer fades in place instead of zooming.
- Frames are kept per tab, since the same photo can be in Today and Library.
- Animation: `.smooth(duration: 0.5)` symmetric on both directions; the close keeps the overlay rendered for 510 ms via a deferred-clear `hidingMedia` slot so the close runs above the TabBar layer.
- Constant 10pt corner radius matches the source card so the close-handoff has no corner-shape pop.
- Source-card opacity gates on `MatchedGeometryModifier.visibleID` (covers `presentedMedia ?? hidingMedia`) so the card stays invisible across the entire close.

### Shared viewer envelope

`MediaViewerScreen` is a thin shared envelope that handles zoom interpolation, corner clip, drag-dismiss visual effect (`.scaleEffect(dismissScale).offset(dismissOffset)` applied at outer level), and chrome — the kind-specific content lives in `ImageMediaContent` / `VideoMediaContent`. Both write drag-dismiss state into bindings owned by the envelope so the visual effect is identical for image and video.

- Top-trailing close button (X in a 44pt glass circle, inside the safe area). VoiceOver's escape gesture closes too.
- **Caption** (when present) — bottom gradient overlay (`.clear → .black @ 0.45`), white sans 15pt, 24pt horizontal padding, multiline-centered.
- **Capture date** (when present) — same gradient zone as the caption, leading-aligned below it, white sans 12pt @ 0.85 opacity, locale-aware format (`Date.formatted(date: .abbreviated, time: .shortened)` — "Apr 27, 2026 at 8:42 PM" in en-US). Sourced from EXIF `DateTimeOriginal` for image library imports, `Date()` for camera captures (UIImage.jpegData strips EXIF), `AVAsset.creationDate` for videos. **Distinct from the note's `occurredAt`** — `occurredAt` is when the user logged the note; `capturedAt` is when the moment happened. Photos taken weeks ago and added to today's timeline still display their true capture date.
- Bottom gradient is suppressed entirely when neither caption nor capturedAt is present (metadata-less screenshot → clean unobstructed bottom).
- Status bar hidden during the viewer.

### Image content (`ImageMediaContent`)

- Pinch to zoom 1×–5×, double-tap to toggle 1×↔2.5×, pan-when-zoomed. A zoomed photo can't be dragged off the screen.
- **Drag-down to dismiss** at scale 1: image follows finger (vertical + horizontal), backdrop fades proportionally over 200pt, scales toward 0.7×. Commit threshold: translation > 120pt OR predicted velocity > 600pt. Below threshold, springs back via `.spring(response: 0.35, dampingFraction: 0.85)`.
- The `DragGesture` uses `.global` coordinate space (not the SwiftUI default `.local`). The gesture's own writes drive `.scaleEffect` + `.offset` on the same view, so a `.local` space would shift under the finger and `value.translation` would oscillate — a positive feedback loop manifesting as violent shake / image splitting. `.global` reports translation in stable window coords. Ports must replicate this — the video equivalent uses `UIPanGestureRecognizer.translation(in:)` which is naturally screen-stable.
- Thumbnail bytes (~80 KB HEIC) are sync-decoded in `init` so the very first zoom-in frame paints; full-resolution decode runs in `.task` and swaps in when ready.

### Video content (`VideoMediaContent`)

- **Poster handoff during zoom** — `posterData` is sync-decoded in `init` and shown immediately so the open zoom has visible content from frame one (matches what the source card was showing). Crossfades to the live `AVPlayerViewController` once `currentItem.status == .readyToPlay` (polled at ~30 fps).
- A video that can't load says so, with **Try again**.
- AVKit chrome: scrubber, play/pause, mute, AirPlay (`showsPlaybackControls = true`, `videoGravity = .resizeAspect`).
- **AVKit-coexisting drag-dismiss** — `UIPanGestureRecognizer` attached to the player view via `UIViewControllerRepresentable`. Delegate returns `true` from `shouldRecognizeSimultaneouslyWith` (coexists with all of AVKit's gestures) and only returns `true` from `gestureRecognizerShouldBegin` when initial velocity is vertical-dominant downward — so horizontal scrubs and taps fall through to AVKit untouched. Same translation/velocity thresholds as image.
- **Auto-pause on dismiss** — `isDismissing` flips when the viewer's `performDismiss` runs (X button, drag-commit, or fallback). `.onChange` pauses the player synchronously so audio doesn't bleed through the close animation.
- **Bytes path** — Phase F.1.1: signed URL via `MediaResolver` for fetched videos (`media.ref` set), or temp-file write at `temporaryDirectory/dc-video-<UUID>.mov` for newly-imported inline bytes. Temp file cleaned up in `onDisappear`.

---

## Settings

**Owns:** `Features/Settings/SettingsScreen.swift`

`List` with `.insetGrouped` style on `bg1` background. Sections:

### Today

- **Default view** — `Menu { Picker } label: …` row bound to `AppPreferencesStore.shared.defaultTodayView`. Built as a manual `Menu` rather than a plain `Picker` so the row's selected display uses the same icon-text spacing as the dropdown items (a `Picker`'s collapsed display ignores `currentValueLabel:` inside an inset-grouped list). Footer: "Picks which view the Today tab opens in by default."
- Selection persists to `UserDefaults`. Affects:
  - The first bottom tab's label + icon.
  - The Today screen's initial `viewMode` on next open.
  - The order of segments in the Timeline | Board toggle (default leads).

### Appearance

- **Primary color** — `NavigationLink` to `PrimaryColorPickerScreen`. Row preview: trio of dots + theme name. Live-updates when changed. When the app icon has another color, a row under the chosen color offers the same design in the new one ("Match your app icon?", **Change**). If iOS refuses, the row says so. App icon → **Suggest a matching icon** turns the offer off.
- **Note types** — `NavigationLink` to `NoteTypePickerScreen`. Row preview: the first 5 types as overlapping circles in their current colors + summary string ("Default" / "1 customized" / "N customized").
  - Detail screen lists all 6 types; tap any to push a `TextColorPickerScreen` to pick from any palette swatch or "Default."
  - "Reset all" action on the parent screen.
- **App icon** — `NavigationLink` to `AppIconPickerScreen`. Row preview: tiny tile of the currently-installed icon + name (`UIApplication.shared.alternateIconName`). Picker is a grid of two designs, plant and quote, in the 8 theme colors; tap calls `setAlternateIconName(_:)`.

### Notifications

- Shows whether reminders can alert. **Turn on** asks for permission the first time, and opens the system's settings if it was declined before.

### Account

- **Signed in as** row — shows the user's email. Falls back to `Guest · {short-id}` for any leftover anonymous Keychain sessions; falls back to `—` / `Loading…` while `AuthStore` settles.
- **Error** row — surfaces the latest `AuthStore.lastError` or sign-out error (workout-color text, monospaced small).
- **Sign Out** button — destructive role. Calls `AuthStore.signOut()` → emits `.signedOut` → RootView swaps to `OnboardingScreen`. Disabled while in flight or when no user.
- **Delete account** — opens a screen that asks for the account's email before deleting everything. Notes waiting to be sent are erased from the device too.
- Connecting a second sign-in provider has no UI yet — see PROGRESS.md "Critical path → App Store."

### About

- Version (read from `CFBundleShortVersionString`, monospaced).
- Build number (from `CFBundleVersion`, monospaced).
- No "coming soon" placeholders for unimplemented sections — empty is louder than a stub.

---

## Design system primitives

**Path:** `apps/ios/DailyCadence/DailyCadence/DesignSystem/`

### Colors (`Tokens/Colors.swift`)

- All tokens are `dynamicColor(light:dark:)` (UIColor trait-aware).
- Surface: `bg1` (cream / warm near-black), `bg2` (white / dark surface), `border1` / `border2`.
- Text: `ink` (warm dark / warm off-white), `fg2` (warm gray).
- Accents: `sage` / `sageDeep` / `sageSoft` (primary theme — computed through `ThemeStore`).
- 10 note-type pairs: `workout`/`workoutSoft`, `meal`/`mealSoft`, `sleep`/`sleepSoft`, `mood`/`moodSoft`, `activity`/`activitySoft`, plus `general` using `warmGray`/`taupe`, `media` using `periwinkle`/`periwinkleSoft`, `pets` using `blush`/`blushSoft`, `book` using `book`/`bookSoft` (coffee-brown), and `recipe` using `recipe`/`recipeSoft` (paprika red).
- Brand neutrals: `cream`, `taupe`, `taupeDeep`, `warmGray`.
- Companion brights: `periwinkle`, `blush`, `honey`.

### Typography

- Tokens in `Tokens/Font+DS.swift` (e.g., `Font.DS.body`, `.h1`–`.h3`, `.serif(size:weight:)`, `.sans(size:weight:)`).
- Variable fonts registered at app init (and lazily on first DS access for SwiftUI Previews).

### Spacing / Radius / Shadow

- `Spacing.swift`: 8pt grid `s1 = 4pt` ... `s9 = 64pt`.
- `Radius.swift`: `sm` (6) / `md` (10) / `lg` (16) / `pill` (999).
- `Shadow.swift`: 4 levels via `.dsShadow(_:)`. Tints are warm ink in light mode, pure black in dark.

### Components

| File | Role |
| --- | --- |
| `FilterChip.swift` | Capsule toggle for filters (Library, exercise picker). |
| `NoticeToast.swift` | Glass toast with one action. See [Saving and syncing](#toasts-noticetoastswift). |
| `KeepCard.swift` | Google Keep-style card on the Board. Two scaffolds: text (head + content) and full-bleed media (no head). Max height 480pt. |
| `KeepGrid.swift` + `MasonryLayout.swift` | 2-column masonry — custom `Layout` (shortest-column-first, 12pt gap). Replaces HStack-of-VStacks for tight column packing. |
| `NoteCard.swift` | Single-column card on the Timeline. Same dual scaffold (text vs full-bleed media). Max height 520pt. Level-1 shadow. |
| `NoteBackgroundStyle.swift` | UI-layer background enum (`.none / .color / .image`) — the cards' input. |
| `TypeBadge.swift` | 10pt colored dot + 11pt uppercase type label (rendered in `type.color`) + optional time in mono `fg2`. Phase E.5.14 bump from 8pt/10pt-grey for stronger type signal on Timeline cards. |
| `PinButton.swift` | 13pt `pin` / `pin.fill` SF Symbol in honey-yellow with 32pt hit area. (Phase E.5.15 introduced; E.5.16 made it a status indicator — only shown on pinned cards. Tapping the visible glyph unpins.) The unpinned-state visual is retained for any future read-only contexts. |
| `InlineMediaBlockView.swift` | Inline photo/video block (Phase E.5.18) used by KeepCard and NoteEditorScreen's attachments strip. Sizes via `MediaBlockSize.widthFraction` (~45% / ~75% / 100%); `isInteractive` toggle controls whether tapping opens fullscreen (cards) or is suppressed for a parent Menu (editor). Video blocks support first-tap muted inline playback (Phase F.1.2.inlinevideo) — tap once to play, tap again to open fullscreen. |
| `InlineVideoPlayer.swift` | Phase F.1.2.inlinevideo. Minimal `UIViewRepresentable` over `AVPlayerLayer` for in-card muted single-shot playback. Distinct from the fullscreen `VideoMediaContent` — no AVKit chrome, no drag-dismiss, no scrubber. Cards (NoteCard, KeepCard, InlineMediaBlockView) own the play state and render this view only while it should be active; `dismantleUIView` pauses + cleans up automatically. |
| `TypeChip.swift` | Note-type picker chip (icon + label, ink-filled when selected). |
| `TimelineItem.swift` | Time column + sage-dotted rail + trailing card slot for the Timeline view. |

### Brand

- `DailyCadenceLogomark` — sage/paleTaupe tile variants, Manrope-800 opening quote.
- `DailyCadenceWordmark` — Playfair Display 500. `.oneWord` is canonical.
- `DailyCadenceLogo` — combined mark + wordmark.

---

## Data model

**Owns:** `Models/`, `Features/Timeline/MockNotes.swift`

### MockNote

- `id: UUID` (auto), `time: String` ("9:30 AM"), `type: NoteType`, `content: Content`, `background: Background?`, `titleStyle: TextStyle?`.
- `kind: Kind` derived from content — `.text` / `.photo` / `.video`. Drives whether cards render the text scaffold or the full-bleed media scaffold.

### Content variants

- `.text(title: String, message: AttributedString?)` — title is plain `String`; message is rich text (Phase E.2). Phase 1 default.
- `.stat(title: String, value: String, sub: String?)` — e.g. "Slept / 7h 14m / Woke once".
- `.list(title: String, items: [String])` — checkbox-style list (display only in Phase 1; checkbox interaction is Phase 2+).
- `.quote(text: String)` — italicized serif quote card.
- `.media(MediaPayload)` — photo or video (Phase E.3).

### NoteType

- Ten cases: `general` (text-note default, neutral), `workout`, `meal`, `sleep`, `mood`, `activity`, `pets` (Phase F.1.2.pets — pet-related logs; pawprint icon, blush pigment), `book` (Phase F.1.2.book — reading logs; book.closed.fill icon, coffee-brown pigment; structured-data schema reserved for `title`/`author`/`progress`/`is_finished`), `recipe` (Phase F.1.2.recipe — recipe screenshots + tags; frying.pan.fill icon, paprika-red pigment; structured-data schema reserved for `title`/`food_type`/`tags`/`is_favorite`), `media` (auto-assigned to bare photo/video notes; Phase E.5.10).
- Each has a title, default pigment + soft color, and a SF Symbol placeholder. Color/icon overrides via `NoteTypeStyleStore` flow into all card visuals.
- `NoteType.textEditorPickable` returns `allCases` minus `.media` — used by the text-note editor's type picker so a text note can't accidentally be tagged Media. Settings → Note Types and Group / Stack views still use `allCases`, so Media participates in color overrides and section rendering like any other type.

### MediaPayload

- `kind: .image | .video`, `data: Data`, `posterData: Data?` (videos only), `aspectRatio: CGFloat` (clamped 0.4...2.5 to keep the masonry sane), `caption: String?` (whitespace-trimmed, empty → nil).
- `capturedAt: Date?` (Phase F.1.2.exifdate) — wall-clock moment the asset was captured. Image library imports populate from EXIF `DateTimeOriginal`; camera captures use `Date()` at shutter; video uses `AVAsset.creationDate`. `nil` for assets without metadata (screenshots, edited exports) and for notes saved before this field landed. Surfaced in `MediaViewerScreen`'s bottom chrome.
- Phase 1 stores bytes inline. Phase F+ moves to Supabase Storage URLs (case shape unchanged).

### TextStyle

- `fontId: String?` + `colorId: String?` — both optional. Empty `TextStyle()` collapses to `nil` at note-init time.
- Resolves through `FontRepository` and `PaletteRepository`. Stale ids gracefully resolve to `nil` (card falls back to default styling).

### Background

- `.color(swatchId: String)` or `.image(ImageBackground)` (`imageData` + clamped opacity).
- Resolved to a `NoteBackgroundStyle` (UI-layer enum) for card rendering.
- **Persistence (Phase F.1.2.bgpersist + F.1.2.swatchpersist).** Both background variants round-trip through the `backgrounds` table + (for image) the `note-backgrounds` Supabase Storage bucket. The note's `background_id` FK points at the row. **Image** encode: bytes upload via `MediaStorageProvider.backgrounds`, then a `backgrounds` INSERT with `kind='image'` + `image_url` = bucket-relative path. Decode: signed URL via the backgrounds storage impl → byte download → reconstruct `ImageBackground`. **Swatch** (color) encode: find-or-INSERT pattern keyed by `(user_id, kind='color', swatch_id)` so picking the same swatch on multiple notes reuses one row. Decode: read `swatch_id` from the row, return `.color(swatchId:)`; the iOS palette repository renders the actual color from the design-system swatch JSON. Failures during decode log + return nil so a missing background never blocks loading the rest of the note.

---

## Persistence stores

All `@Observable` singletons, except `NoteOutbox`, which `TimelineStore` owns.

| Store | Backed by | Scope | Purpose |
| --- | --- | --- | --- |
| `TimelineStore` | Supabase, with unsent changes in `NoteOutbox` | session + unsent | Source of truth for notes by day. Every write goes through it. |
| `NoteOutbox` | files, per user | persistent until sent | Changes the server hasn't confirmed. |
| `LibraryStore` | Supabase, with a copy on disk | until sign-out | Every note, for Library and for reading offline. Follows `TimelineStore`'s changes. |
| `ThemeStore` | UserDefaults | persistent | Selected primary color theme. |
| `NoteTypeStyleStore` | UserDefaults | persistent | Per-`NoteType` color overrides (Settings → Note Types). |
| `AppPreferencesStore` | UserDefaults | persistent | Behavioral defaults (e.g., `defaultTodayView`). |
| `NoteDraftStore` | in-memory | session | Recovers in-progress text-note edits across accidental sheet dismiss. |
| `DraftStorage` | files, per user | until saved or discarded | The open editor's contents, in case iOS closes the app. |
| `CardsViewOrderStore` | in-memory | session | Custom note ordering for the Cards Board layout. |
| `PinStore` | Supabase (`notes.pinned_at`) | session cache | Set of pinned note ids (Phase E.5.15). Drives the "Pinned" section at the top of Timeline + every Board sub-mode, plus the visible pin glyph on each card. |
| `ExerciseStore` | Supabase (`exercises` + `workout_sets` view) | disk copy, per user | Exercise catalog + last-logged captions for the picker and dashboard. Loaded lazily on first workout surface. Kept in `Application Support/Exercises/<user>.plist`; signing out keeps only exercises that haven't been sent. |
| `MonthSummaryStore` | Supabase (`notes` narrow projection) | session | Per-month day→note-type sets for the Calendar grid. Stale-while-revalidate + ±1-month prefetch. |
| `HealthStore` | HealthKit (device-local) | session | Connection state + last 7 days of Health metrics/workouts for the dashboard. Not reset on sign-out (the phone's Health data isn't account-scoped). |

Repository services (read-only) for JSON-backed catalogs:

- `FontRepository` (`fonts.json`): 7 user-pickable fonts.
- `PaletteRepository` (`palettes.json`): 4 palettes × 6 swatches (Neutral / Pastel / Bold / Bright).
- `PrimaryPaletteRepository` (`primary-palettes.json`): 8 primary themes.

---

## Out of scope (Phase 1)

These are deferred. When porting, don't rebuild them on Android either — match the Phase-1 surface so we keep platforms in step.

- Inline text formatting toggles (bold / italic / underline / strikethrough).
- Auto-bullet on `-` and Apple-Notes-style checkboxes inside text notes.
- Dashboard widget customization — reorder/hide (wireframe Screen 8).
- Direct WHOOP / Oura API integrations (recovery %, readiness score — the fields that never reach Apple Health). Requires vendor OAuth apps; core sleep/workout/HR data already flows through the Health integration.
- Drag-to-reorder on Stack and Group Board layouts (only Cards layout is reorderable in Phase 1).

---

*This file is maintained by hand. If something here disagrees with the iOS code, the iOS code wins — file an issue and update this doc.*
