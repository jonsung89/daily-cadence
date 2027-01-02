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
- [Ideas](#ideas)
- [Note editor (text)](#note-editor-text)
- [Note editor (media)](#note-editor-media)
- [Reminders](#reminders)
- [Workout logging](#workout-logging)
- [Exercise progress charts](#exercise-progress-charts)
- [Calendar tab](#calendar-tab)
- [Library tab](#library-tab)
- [Goals](#goals)
- [Challenges](#challenges)
- [Vision board](#vision-board)
- [Island](#island)
- [Progress and Apple Health](#progress-and-apple-health)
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
- Single user-pickable **primary color** (sage default + 11 alternates: blush, coral, mulberry, taupe, lavender, storm, teal, ocean, forest, clay, graphite), called App color in Settings. The last four have no app icon of their own. Drives the add button, active-tab indicator, accent buttons. Persisted to local prefs.
- All design-system color tokens are **dark-mode aware** via runtime trait checks. Light + dark palettes match the design system's `colors_and_type.css`.
- Per-note background: a design, a color, or a photo with adjustable strength.
- Per-note-type **semantic color overrides** — user can repaint Workout / Meal / Sleep / Mood / Activity / General with any palette swatch from Settings → Note types.

### Typography
- Sans display: **Inter** variable (bundled).
- Serif display: **Playfair Display** variable (bundled).
- Quote app icons: **Manrope ExtraBold 800** (bundled).
- User-pickable per-field fonts (title styling) from a JSON-backed registry: Inter, Playfair, New York, SF Rounded, Baskerville, American Typewriter, Noteworthy.
- Message body uses `RichText`: lines with a kind, and runs with font, size, color, highlight and link.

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
  | Glass composer and add sheet | Today |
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

**Opening the app** (`Navigation/OpeningPlant.swift`): when the app starts from scratch, a small brand plant (104 points, thin lines) draws itself in the middle of the plain page background and fades into the app. It shows for 0.7 seconds, or until the app knows who's signed in when that takes longer, and the app loads underneath meanwhile. Coming back to an app that's still in memory doesn't show it, and neither does a second window. Someone signed out goes straight to the sign-in page, which has its own plant. With Reduce Motion the plant is there from the start and doesn't move. The system launch screen before it is the same background color, light or dark (`LaunchBackground`).

**A stored session opens the app even with an expired token or no network.** The SDK refreshes the token before the next request.

**Onboarding is shown once per account.** Finishing it writes `onboarding_finished` to the account's user metadata, so it doesn't come back on a new device. Accounts from before that count as done when this device remembers it and the account has a name. A first or last name is enough on the profile page, and the page can be skipped.

**Signing out** clears everything of that user's from memory, plus their scheduled and delivered reminders. Notes that haven't been sent yet stay on disk for their next sign-in.

`OnboardingScreen` has a 31-second silent video on top (`WelcomeFilm`). The brand plant is drawn in pencil and grows into a tree and a whole island in about 5 seconds, color and a sunrise spread over it, and then a year of days goes by: wind, rain, snow, and a melt back to green grass. It plays once and stays on its last frame, a sunny afternoon in light mode and dusk in dark mode. With Reduce Motion only that last frame shows. The buttons work from the start. The video fades into the logo, the headline "Small days add up.", one line about the app, two stacked sign-in buttons, and a small line, "By continuing you agree to our terms and privacy policy.", where both open in a sheet. While signing in, the terms line turns into "Signing you in". Any failure reads "We couldn't sign you in. Check your connection and try again." and the details go to the log; user-cancelled is silent. With large text or a small screen the page scrolls.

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

- System `TabView`: **Today**, **Calendar**, **Goals**, **Progress**, and **Library** as the separate search button (`role: .search`). Settings opens from the round profile button at the top of each tab. A profile photo fills the whole circle. Cards, titles and bar buttons share the phone's own side margin (16 points, 20 on larger iPhones). It shrinks when scrolling down (`.tabBarMinimizeBehavior(.onScrollDown)`).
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
- Goals, islands and the numbers on Progress have their own copies and also work offline. **Not covered:** the Strength chart and Health history.

### Toasts (`NoticeToast.swift`)
- **Deleted a note** → "Note deleted" with **Undo**.
- **Saved to another day** than the one on screen → "Saved to Fri, Jan 1" with **View**, which goes there. The year is added when it isn't this one.

---

## Today screen

**Owns:** `Features/Timeline/TimelineScreen.swift`

Today shows the selected day's notes in Timeline or Board.

### Header

- A small day caption sits above the large date. Tap the date to pick another day. A short date stays at the top once the large date scrolls away.
- **Today** returns to the current day when viewing another date. Settings is available from its own tab.
- Swipe across the note content to move between days. Board's Group layout keeps its horizontal scrolling when it has notes.

### Week strip indicator (Phase F.1.2.weekstrip)

The week strip sits below the date and view toggle. Renders the current week as 7 columns (locale-aware first-day-of-week from `Calendar.current.firstWeekday`).

- Each column: three rows top-to-bottom — single-letter weekday abbreviation (`Calendar.veryShortWeekdaySymbols` — "S M T W T F S" in en_US, 10pt), day-of-month number (13pt, `.monospacedDigit()` so 1-digit and 2-digit numbers don't shift the column center), 9pt dot.
- **Dot fill** — sage when the day has at least one non-deleted note, hollow ring (1pt `fg2` @ 0.4) otherwise.
- **Today** — column gets a 1pt sage-tinted ring around its 8pt rounded background. Phase F.1.2.midnight — when midnight rolls over within the displayed week (Mon → Tue, etc.), the ring **slides** between adjacent columns via `matchedGeometryEffect` instead of fading out / fading in. Cross-week rollovers (the new today is outside the displayed week) just fade the ring out — no destination to slide to. Driven by `TimelineStore.currentDay`, which updates from `UIApplication.significantTimeChangeNotification` and a `scenePhase == .active` re-check.
- **Selected day** — sage-soft pill background fills the column. Today + selected = pill + ring stacked.
- Tap a column to select that day.
- Swipe the dates to page through weeks. The weekday letters stay fixed, and the selected weekday carries over to the new week. Picking a date also moves the strip to that week.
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

One button in the header switches between Timeline and Board. Settings controls the starting view. A separate layout menu appears in Board.

### Pinned section (shared by Timeline + Board)

Pins sync with the note. The Pinned section uses full-width cards in Timeline, masonry in Cards and Stack, and a horizontal row in Group. Pinned notes also appear in chronological order in Timeline. In Board they appear only in the Pinned section.

### Timeline view

Notes appear in full-width cards. Text card headers show the type on the left and the full time on the right, including AM or PM in 12-hour locales. Photos and other inline attachments appear inside cards. After adding a note, Today scrolls to it when its card is visible in the current layout.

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
  - Dropping a card saves the order through `TimelineStore.moveCard(_:onto:)` to `notes.position`, so it lasts across relaunches and shows on the user's other devices. The first move on a day gives every note that day a position; later moves usually save only the dragged card. Moves made offline are sent when the connection returns.
- **Reset order:** on a day whose cards were rearranged, a small `↺ Reset order` pill appears at the top-right of the Board area. Tap → animated return to chronological order, for that day only. This clears the saved positions.
- Notes added after a manual reorder land at the **end** (never in the middle of a hand-curated layout). A note moved to another day, the next occurrence of a repeating reminder, and a "Log again" copy start without a saved place. A deleted note that is restored returns to its place unless the day's order was reset.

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

**Owns:** `DesignSystem/Components/PinButton.swift`, the pin overlay + `.contextMenu` on `KeepCard.swift` and `NoteCard.swift`, and the delete alert on `TimelineScreen.swift`

Every card surfaces actions through two parallel paths (Phase E.5.15 — modeled on Google Keep + Apple Notes):

- **Pin glyph as status indicator** (Phase E.5.16 refinement) — appears in the top-right corner of a card **only when that card is pinned** (Apple Notes / Mail flag / iMessage pinned-conversation pattern). Tapping the visible glyph unpins. Unpinned cards show no glyph at all, keeping the surface visually quiet for the common case. Glyph is honey-yellow `pin.fill`; on media cards a thin `.ultraThinMaterial` backdrop circle sits behind it for readability.
- **Long-press menu** is the path to **pin** an unpinned card (Pin entry) and to access **Delete**. Across all Board sub-modes the menu comes from SwiftUI's `.contextMenu` on `KeepCard`. Unpin is also available there in addition to the glyph tap.

**Cards-mode gesture model.** A single SwiftUI surface owns both interactions:
- Hold + start moving → `.draggable` initiates a system drag for reorder.
- Hold + stay still → `.contextMenu` opens.

iOS arbitrates between the two automatically — the same Apple Photos / Files pattern, expressed in SwiftUI primitives.

**Delete confirmation.** Selecting Delete arms `pendingDeleteId` on `TimelineScreen`, which presents an `.alert("Delete this note?" / "You can bring it back from Recently Deleted in Library.")` (centered modal — Apple's pattern for irreversible single-item destruction; see Notes / Photos / Calendar / Reminders). Buttons: destructive **Delete** + cancel **Keep**. Confirmation animates the row out via `withAnimation(.easeOut(0.2))` while `TimelineStore.delete(noteId:)` removes the note (and `PinStore.forget(_:)` clears any ghost pin reference). Cancel just clears `pendingDeleteId` and dismisses. Deleting offers **Undo** in a toast, and the note stays in Library → Recently Deleted.

### Composer and add sheet

- The bottom composer opens a blank note from **What's on your mind?**. Its camera button opens camera and gallery options, and its face button opens the Mood editor. When a draft is unfinished, its title and **Continue** replace the writing prompt and shortcuts. The **+** button stays available.
- **+** opens a sheet with shortcuts to write, pick a photo or video, or use the camera when available. Media opens in the media editor.
- **Log something** shows up to seven types, ranked by use over the last 60 days. Reminder always has a tile. **More** opens the searchable type picker.
- **Log again** appears when eligible notes share a type and title at least twice in that period. A suggestion opens a new note with the latest match's title, type, tags and repeatable details. Checklist items start unchecked.
- Today and the add sheet use light selection or impact feedback where appropriate. Editor zoom, list entrances and scrolling use system motion, with fades or no animation when Reduce Motion is on.

---

## Ideas

**Owns:** `Models/NoteIdea.swift`, `Features/Ideas/`

- 42 example notes, six for each topic: Everyday, Home, Food, Trips, Health, Books and Reminders. **All** shows every one. Open them from **See ideas** on an empty day or from **+** → **Ideas for a note**. No examples show on the day itself.
- They cover photos side by side, photos to swipe, a photo beside the words, a photo on its own, recipes, lists, book covers and repeating reminders.
- Tap one to open a new note with its type, background, title font, list and photo layout, and questions in place of the example's words. The questions and the sample photos are never saved.
- A reminder idea keeps its time and how often it repeats. The time is always from tomorrow on.
- Examples never mix with real cards, search or goals.

---

## Note editor (text)

**Owns:** `Features/NoteEditor/NoteEditorScreen.swift`, `Features/NoteEditor/Body/`, `Services/NoteDraftStore.swift`

The writing shortcut opens the text editor. A log shortcut opens the same editor with its type selected.

### Layout

- Top bar: Cancel, Undo, Redo, and a green Save (Done for a note that's there already). At accessibility text sizes Cancel and Save are ✕ and ✓, so they always fit. No page title is shown.
- **Save needs something to save, not a title.** Mood, Meal and Sleep can supply a title from their details. The editor can also derive a title from the message, attachments, workout or checklist.
- Save waits while a photo or video is being prepared ("Adding to your note…").
- Whole content is wrapped in a `ScrollView(.vertical)` with `.scrollDismissesKeyboard(.interactively)` so the canvas can be panned even when the keyboard is up.

### Type picker (top of editor) — Phase F.1.2.picker

The type chip sits beside the time or schedule chip. You can start writing with the default type and change it later.

- Default selected type: `.general` (neutral, warm-gray pigment, generic note icon — quick notes don't get implicitly tagged).
- Tap the chip for `NoteTypePickerSheet`: a search field, **Yours**, then **Built in**. Media isn't listed, since photos and videos saved on their own get it.
- **New type** adds one. With no match for a search, it offers to make a type with that name.

### Your own note types

**Owns:** `Models/CustomNoteType.swift`, `Services/NoteTypeStore.swift`, `Features/NoteEditor/NoteTypeEditorSheet.swift`

- A name of up to 24 characters, one of 24 icons and one of 12 colors. Up to 20 types. A name can't repeat one that's there, built in or not.
- They work like the others: in the picker, **+**, filters, Board groups, Calendar dots and Library. Extra fields (meals, sleep, workouts) stay with the built-in types.
- Change or remove them in Settings → Note types. Removing a type moves its notes to General and deletes no notes.
- They can be made offline. A type is sent before the first note that uses it.
- A note whose type isn't known shows as "Note" and keeps its type when it's saved.

### Title field

- `NoteTitleField`, a UIKit text view. Wraps to as many lines as needed. Return goes on to the text, and pasting several lines keeps the first as the title.
- Default font: Inter 22pt semibold, ink color.
- Live-styled with the user's chosen `titleStyle` (font + color overrides).
- A new note opens with the cursor here. A note that's there already opens without a keyboard, to read it first.

### Text

- The body is a list of blocks: text, and photos or videos between them. Each text block is one `RichTextField`. The photo a person adds goes after the line with the cursor.
- **Lines** are a title, heading, subheading, body text, bullet, number or checkbox, indented up to four steps. Markers are drawn, not typed, so copied text is clean.
- **Words** can be bold, italic, underlined or struck through, in any of the app's fonts, 12 to 32 points, with a text color, one of six highlights, or a link.
- Return continues a list. Return on an empty item ends it. If the next item is empty, Return goes to it. `- `, `1. ` and `[] ` at the start of a line make a list.
- Web addresses turn into links as they're typed or pasted. The link button puts one behind any words.
- Undo and redo are in the navigation bar and cover text, photos, layouts, title style and background. Letters typed together go together.
- Saved as `{"kind": "paragraph", "text": "…", "rich": {"v": 1, "lines": […], "runs": […]}}` with UTF-16 ranges. Plain text has no `rich`. A block with an unknown `kind` isn't shown and is saved back as it was.
- With no title, a plain first line of up to 80 characters becomes the title. A styled or longer one stays in the text, and lists show its first words.

### Photos and videos in a note

- Up to 10 can be picked at once. They're laid out together. Videos over 60 seconds open the trim sheet, one after another.
- Tap a photo to change its group: **side scroll**, **grid**, **beside text** (left or right) or **full width**; small, medium or large; add, crop, reorder or remove.
- Backspace at the start of the text below a photo picks the photo. It doesn't delete it.
- Beside text, words flow around the photo and then under it. On Board cards, and at accessibility text sizes, the photo goes above the text.
- Each block saves its `group`, `layout` and `side`. One photo with no layout shows full width at its own size, as before.

### Notes on cards

- Cards show styles, links, highlights and photo layouts (`NoteBodyView`). Checkboxes can be tapped. A list stops at eight lines and says how many more there are.
- On the Board, a grid or a large photo at the start of a note fills the top of its card. A grid shows four photos and a count.

### Bottom bar

A floating bar has text style, checklist, bullets, photos, link, background and tags. The first six open in place of the keyboard, so the note stays in view, and the cursor and the selection stay where they were. The bar hides while entering workout numbers.

### Quick log pages

- **Mood:** choose one of five faces and add suggested or custom feelings.
- **Meal:** choose breakfast, lunch, dinner or snack, and optionally add a photo.
- **Sleep:** enter sleep and wake times to calculate a duration, and optionally choose sleep quality. With Apple Health connected, "Use 7h 50m from Apple Health" fills in the recorded night.
- **Book:** type the title and matches from Open Library show under it with cover, author and year. Picking one fills in the title, author, cover and page count. **Use "…" as the title** keeps what was typed, with a plain cover that has the title on it. Tap the cover to take or choose a photo of it, look it up again or remove it. Then pages read, and Reading or Finished.
  - The search waits for a pause in typing and asks at most once a second. Only the typed title is sent. Nothing is looked up when an existing note opens.
  - Covers keep their own shape and are never stretched. Fetched ones stay on the phone, so they show offline. The user's own photo is saved small, inside the note.
  - **Show on the card:** Both (cover beside title and author, the words below at full width), Words, or Cover. The words are always kept. Books from before this look the same until a cover is added.

### Checklists

A checklist item is a line of the text. Notes from before that kept items in `details.checklist`: cards still show those, and opening the note turns them into lines. **Log again** keeps the items, unchecked.

### Background

- **Designs** are 15 drawings and papers (`Resources/designs.json`): Kittens, Lined, Dotted, Gingham, Hills, Sea, Clouds, Leaves, Flowers, Lemons, Trail, Paws, Confetti, Night and Rainbow. Each has a light and a dark version and is faded into its paper color behind the words. The picker shows them in full color.
- **Colors** has 18 soft colors, then every palette.
- **My photo** crops and saves at up to 1600px, starts at 40% strength, and can be faded or removed.
- Designs and soft colors are saved as swatch ids (`design.kittens`, `soft.peach`). An id this version doesn't know shows the plain surface and is kept when the note is saved.
- On a dark color the note page switches to light text, and the other way around.
- Cards with a drawing have a minimum height, so it can be seen.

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

### Date and time

The time chip sits beside the type chip. Tap it to change the note's date and time. A new note defaults to the selected day at the current time unless its preset supplies a date. Workouts use a start and end time chip.

The media editor keeps its own date picker. It starts from capture metadata when available and otherwise uses the selected day and current time. A relative-time hint can identify the capture date. Replacing media preserves a date the user has edited.

### Live preview

- The editor's canvas tints with the user's chosen background at the chosen opacity for photos. Default card and editor tints are lighter, with dark-mode surfaces and foregrounds adjusted for contrast.

### Draft recovery

- All editor state lives on `NoteDraftStore.shared` (not local `@State`).
- **Save** → builds a `MockNote`, hands it to `TimelineStore`, calls `draft.clear()`.
- **Cancel** → if draft is non-empty, shows confirmation dialog ("Discard draft?" / "Keep Editing" / "Discard Draft"); if empty, dismisses immediately.
- **Drag-to-dismiss** (sheet swipe) → does NOT clear the draft. Re-opening the editor shows the draft. New reminders and workouts aren't kept as drafts, so once there's something in them they close only with Cancel or Save.
- Three-path discard model:

  | Path | Clears? | Confirms? |
  | --- | --- | --- |
  | Save | yes | no — explicit commit |
  | Cancel | yes | yes (if non-empty) |
  | Drag-to-dismiss | no | no — recovery path |

- **If iOS closes the app** (`Services/DraftStorage.swift`): what's in the editor is written to `Application Support/Drafts/<user id>/` whenever the app leaves the foreground, photos included. On the next launch:
  - A new note, workout or reminder appears in the Today composer with **Continue**. Without a date of its own it keeps the day it was started on.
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

### Add sheet → Reminder

The add sheet has **Reminder** (bell icon). Tapping it opens the note editor pre-configured for time-anchored use:

- Note type defaults to `reminder`. The user can switch via the type chip, for example to Appointment for the dentist or Milestone for a birthday.
- `occurred_at` defaults to **tomorrow at 9:00 AM**.
- Notification offsets prefilled via the time-horizon cascade (below).
- The schedule slot is expanded and focused.
- The tag input is prominent and ready, with no pre-filled tag.

If the user clears the schedule and offsets while editing, the note saves as a regular note (no `occurred_at`, no offsets) — same editor, soft fall-through.

### Editor slots

Reminder-specific slots appear in the editor when the note is scheduled in the future:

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

The note's words go in the message under the title. Without a title, the first words are the title and the message has all of them.

Notification payloads carry the note's `title`, a state-aware **subtitle** showing how soon the event is from the moment the alert fires (`In 1 hour` / `Tomorrow` / `Now` / etc.), and a `threadIdentifier` per note so multiple cascade alerts for the same reminder collapse into one expandable group in iOS's notification center.

Tap a delivered notification → the Today tab opens on the event's day. The date travels in the notification, so this also works when the tap launches the app and the note isn't loaded yet.

A refresh replaces the scheduled set only after the list has loaded, so being offline never clears existing reminders. Reminders that haven't been sent to the server yet are scheduled too.

### Tags

Free-form tags (`#dental`, `#dr-park`, `#tax-2026`) attach to any note, not just reminders. Lowercase, hyphens-not-spaces, alphanumeric — typed in any case, stored normalized, displayed title-cased.

The Tags button opens a searchable picker. It ranks recent and frequently used tags, offers starter tags and lets you create a tag from the search text. Appointment notes give extra weight to tags used on appointments.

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
- **`ReminderHeaderRow`** adds a schedule pill below the type and time on Timeline. On Board the reminder header takes the place of the type badge.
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
- **Page order:** type and workout time, title, workout, then note text and attachments. The workout editor shares the note editor’s bottom bar.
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
- **Recorded numbers** (heart rate, max, kcal, graph) sit under the title when a session is matched. Remove takes them off and they stay off. Otherwise "Recorded that day" lists that day's sessions to add by hand.
- **Card aggregate line** shows counts + duration ("7 exercises · 22 sets · 1h 15m") — total volume is deliberately NOT on cards (stats-surface metric; per-exercise rows carry the numbers). Exercise rows never truncate: name+numbers share a line when the cell is wide enough, otherwise stack with full wrapping (`ViewThatFits`).
- **Dynamic contrast**: cards with dark user-picked swatch backgrounds flip all text (title/body/summary) to warm near-white via WCAG relative-luminance comparison (`CardForeground`); pale tints keep ink. Board cards use Google Keep's type scale (16pt titles / 14pt body).

---

## Exercise progress charts

**Owns:** `Features/Progress/ExerciseProgressScreen.swift`, `Services/ExerciseProgressModel.swift`

Per-exercise progression view (wireframe Screen 5). Reached from the workout editor's entry menu and Progress (the Strength card and All exercises).

- **Chart:** Swift Charts line + points of the day's **top set** weight, with an **Est. 1RM** toggle (Epley: `w × (1 + reps/30)`; a 1-rep set estimates as its own weight). Monotone interpolation; scrub selection snaps to the nearest day and shows a tooltip ("225 lb × 5 · Jul 20").
- **Weight axis doesn't start at zero** — it pads around the data range so progressions stay visible (Strong/Hevy convention). Distance charts keep a zero floor.
- **Ranges:** 1M / 3M / 6M / All (default 3M). Stats compute over the FULL history regardless of range: Heaviest set, Best est. 1RM, Last session's top set, Days logged.
- **Exercises without weights** chart what was logged: total distance, total time (planks, stretching), or most reps in a set (bodyweight). When there is more than one, the toggle switches between them.
- **Recent list:** last 10 active days, newest first ("Wed, Jul 20 · 225 lb × 5 · 3 sets"). Rows are tappable only where the host provides day-navigation (Progress); from the editor they're inert.
- States: loading spinner, retry-able error, "No logs yet" empty state.

---

## Calendar tab

**Owns:** `Features/Calendar/CalendarScreen.swift`, `Models/MonthGridModel.swift`, `Services/MonthSummaryStore.swift`

Month overview of logged activity (wireframe Screen 6).

- **Header:** navigation toolbar with the month as title, a jump-to-date button (reuses `DatePickerSheet`), chevrons, and **Today** when the selected day is away from today. Horizontal swipe also pages months, with a direction-aware slide.
- **Grid:** locale-aware (respects the calendar's first weekday), single-letter weekday header, leading/trailing blanks pad complete weeks.
- **Day cells:** day number; up to **4 pigment dots** (one per note type present that day, canonical type order); day-mark **emoji** in the top-right corner; **sage ring** on today; active days get a raised `bg2` surface. Press-down scale feedback matches the week strip.
- Goals done that day are short colored bars under the dots, and the picked day lists them above its notes. A goal's planned date (a race, a trip) shows with a flag.
- Tap a day to show its notes below the month grid. **Open day** opens that date in Today. Empty days offer **Add something**, which also opens the date in Today. Long-press a day to open the shared day-mark emoji picker.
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

## Goals

**Owns:** `Models/{Goal,GoalPreset,GoalSource,CalendarDay,GoalPlan}.swift`, `Services/{GoalStore,GoalRepository,GoalReminderScheduler,PlanMaker,PlanWriter}.swift`, `Features/Goals/*`, `Features/NoteEditor/NoteGoalsSection.swift`, `Resources/goal-plans.json`, `Resources/goal-lines.json`

- **A goal** is something to do on 1 to 7 days a week, on any days or on set days. It counts **once a day**. A missed day takes nothing away, and nothing counts misses.
- **Starting one:** 16 ready-made goals (10 shown, the rest under More ideas) or one in your own words. Nothing is picked beforehand. The form has the name, icon and color, how often, what counts, a reminder and an optional plan.
- **When to start:** from October to December a new goal can start today or on January 1. Today is the starting choice, and the goal keeps going into the new year. One that waits sits under "Coming up" on the Goals tab. Until its first day it has no ring, no reminders, nothing counts for it and it can't be checked off. While it waits, Edit can change it to today.
- **Goals have no year.** They keep going until they're paused or deleted. Only islands belong to a year.
- **What counts:** kinds of note count without asking, so a run note counts for Run. Any goal can also be checked off by hand: its ring on the Goals tab, its row under a day in Calendar, the goal's own page (any of the last five weeks, or an earlier day) or Goals in the note editor. Unchecking a day keeps it unchecked even if a note would count.
- **Notes from before the goals have loaded,** such as Apple Health workouts brought in right after signing in, count once the goals are here.
- **"Photos and videos"** counts a photo post, and any note with a photo or video attached.
- **"Any workout"** includes workouts Apple Health brought in or matched, though those cards are Activity notes.
- **Deleting, moving or changing an older note** takes back its day too. If that month isn't on the phone, it's fetched first, or once there's a connection. A day checked by hand, or that another note counts for, stays. A note turned off for a goal never takes over the day. That choice is kept on the iPhone it was made on.
- **Adding a note to an older day, or checking it off,** keeps what was already there: the first note still counts, and a check by hand stays when the note is deleted.
- **Goals tab:** the island, then each goal with its ring and week. Without goals it's the island, then goals to pick from (see [Island](#island)). A goal's page has the week, plan, last five weeks, the latest days and what counts. Pause, edit and delete are there. Deleting keeps notes.
- **On a wide screen** the island fills the whole Goals tab and the goals float over its right side, so checking one off and watching it land happen together. See "Wide screens".
- **Today is for notes**, so goals have no rings or lists there. A goal added from Today says "Added to Goals" with **See goal**. "Write about it", held on a ring or on a day in Calendar, opens a note on that day.
- **After ten quiet days** the goal's page offers "Pick up from here?": did it today, one day a week less, or pause.
- **Reminders** are local and quiet on days already done and once the week is full. Tapping one opens the goal.

### The line on Today

**Owns:** `Models/{GoalLine,GoalSummary,GoalWords}.swift`, `Services/GoalWordsStore.swift`, `Features/Goals/{GoalLineRow,GoalLineSheet,GoalCharts}.swift`

One small line above today's notes, a few times a year. Tapping it opens a sheet over Today. The ✕ hides it for that occasion, on that phone.

- **Without a goal:** 26 December to 10 January ("Got a goal in mind for 2027?"), 11 to 20 January, 21 January to 10 February, and about the first four weeks of spring, summer and fall. Seasons go by the phone's region: flipped in the south, "autumn" outside the US and Canada, none near the equator. Southern summer has no line because New Year follows right after. The sheet has six ideas, a field for your own and More ideas.
- **With a goal** begun between 15 December and 15 January, only the one done most gets a line:
  - **25 January to 5 February:** "You read on 11 days this month", or "How's the reading going?" when it was less than half of what they set out to do. The sheet has January's calendar. After a quiet month it offers a smaller number of days or a pause. Nothing is chosen for them.
  - **1 to 10 March**, after at least five times: "You've run 50 miles this year". The sheet has the weeks so far. That's the last line until the next New Year.
- **It never says someone is behind.** With nothing good to say, it says nothing more.
- **Distance** comes from Apple Health when a workout has it, or what was typed. A run that's in both counts once. If any run has no distance, runs are counted instead ("You've gone on 19 runs this year").
- **Wording** is in `Resources/goal-lines.json`. A row in the server's `app_words` table can replace any line without an app update. It's asked for once a day. A line that's empty, too long or asks for a value the app doesn't have is ignored. Ready-made goals have their own words, until they're renamed.

### Plans

Optional, from the goal form or its page. A few questions (all skippable), then up to three stretches of weeks with steps, a first week, a bad-day version and a first milestone. "Make it gentler" and changing the days a week redo it.

- **Changing a plan** makes a new one that starts today. A date that has passed is cleared.
- **A goal that starts on January 1** has its plan start then too. Changing the start day moves the plan, and makes its steps again if there's a date to work toward.
- **The reading question** says "How many books in 2027?" for a plan that starts on January 1, and "How many books in a year?" otherwise.
- **Ready-made goals** use outlines in `goal-plans.json`. They work offline and always give the same answer for the same choices. When a date is too close, the plan says how far it gets instead of promising the goal.
- **Goals in your own words** use Apple's on-device model for the answer choices and steps. The question titles stay fixed. Nothing leaves the phone. Every line goes through wording and safety checks. If the model isn't there, takes over 12 seconds or fails a check, the general plan is used.
- **Goals about weight, quitting, pain, anxiety or investing** always get the general plan.

## Challenges

**Owns:** `Models/{Challenge,ChallengeDay,ChallengeColor,ChallengeCatalog}.swift`, `Services/{ChallengeStore,ChallengeRepository,ChallengeMatcher,ChallengeTimeline,ChallengeReminderScheduler}.swift`, `Features/Challenges/*`

A challenge is a set of daily tasks for a set number of days, like 75 Hard. It sits under the island on the Goals tab.

- **Ready-made ones** are in `ChallengeCatalog`: 75 Hard, 75 Soft and your own 75 (one page with a switch), Alcohol-free month, No spend month and Walk every day. Adding one there puts it in the list. The list can be searched, filtered by kind and sorted.
- **Joining:** what's in it, then "Make it yours": tasks and amounts, color (8), first day, a reminder, what happens on a missed day, and a vision board if they want one. The type of a task decides what can check it off.
- **Before it starts** it says when it starts. The first day can be changed in its settings until then.
- **The day page:** the day number, a ring with one piece per task, the tasks, the book being read, and the way to the days, photos and vision board. A tap checks a task.
- **Checks itself off:** a workout or Apple Health session, a run or walk, a book note and a journal note count for the matching task when they're long enough. One note counts for one task. Deleting or changing the note takes it back, unless it was also checked by hand. A late note counts for the day it's dated, the last day included.
- **The day can end later than midnight,** 2:00 AM to start with.
- **A photo or video** (up to 10 seconds) checks the photo task. Tapping the task again opens the photos. They're kept in the challenge, not on the Timeline, and can be played one after another.
- **When every task is done** the sticky note for that day gets its mark: check, cross, star, smile or heart. A newly finished day starts with the last one picked, and older days keep theirs. The note doesn't move. The page can be shared, and can add one card to the Timeline. That card shows the day's mark and count as they are now.
- **Days:** calendar, sticky notes or hearts, remembered. Above them: days done, days in a row, days to go and the last day.
- **Missed days** are asked about the next time it's opened, after the latest from other phones is in. They can be marked done. Otherwise it starts over, keeps going or asks, as chosen. Starting over keeps the earlier days and photos.
- **Tasks can change midway.** Earlier days keep the tasks they had.
- **The end page** has totals from its own tasks, the photos and the sticky notes. Finished and left challenges are under Your challenges, and their days, photos and vision board can still be opened.
- **Deleting** one removes its days, photos and vision board for good. Cards already on the Timeline stay.
- **Settings:** color, Timeline cards, reminder, tasks, when the day ends, missed days, leave.

## Vision board

**Owns:** `Models/VisionBoard.swift`, `Services/{VisionBoardStore,VisionBoardRepository}.swift`, `Features/VisionBoard/*`

One per challenge, made like a story: photos, short videos, words in five looks, stickers, drawing and a background color.

- One finger moves an item, two fingers size and turn it. Undo and redo, front and back, and VoiceOver actions for each. New words go where no other words are, and everything else fades while typing. The eraser takes whole lines.
- **Layouts** place the photos as a collage, magazine or polaroids.
- Stickers for the day, today's ring and the dates stay up to date.
- **Saves as it's made.** When two phones change the same board, the changes are joined item by item.
- **Save for wallpaper** puts a picture in Photos at the phone's own size. Add to Timeline and Share use the whole board.
- A board made while setting up a challenge is only kept if the challenge starts.

## Wide screens

**Owns:** `DesignSystem/Components/WideLayout.swift`

For an open iPhone Duo, an iPad, or an iPhone on its side. Pages go by the space they have, never by the device or orientation, so they change live when a phone opens, closes or turns, and whatever is open stays open.

- **700 pt or wider** gets two parts side by side:
  - **Today:** the date and week stay on the left while the notes scroll on the right.
  - **Calendar:** the month on the left, the chosen day on the right. Their names share one line above, which stays put while either side scrolls. On a sideways iPhone the month's name is in the bar.
  - **Goals:** the island fills the page and the goals float over it.
  - **A goal:** its week, plan and latest days on the left, the last five weeks on the right.
  - **Progress:** Strength next to the other tiles.
  - **Island:** the build list and the character editor open as a panel beside the island instead of a sheet over it.
- **Narrower than that** keeps the phone's layout. The island picture on Goals grows with the width.
- Boards and the Library get 2 to 4 columns. Pages that are mostly reading stop at 680 pt.
- **iPhone Duo:** until the app is built with the iOS 27.1 SDK (Xcode 27.1), an open Duo shows it in a smaller window in the middle of the screen.

## Island

**Owns:** `Models/{Island,YearReview}.swift`, `Services/{IslandStore,IslandRepository}.swift`, `Features/Island/*` (RealityKit, all shapes made in code)

One island per person per year, shared by every goal.

- **Each finished task** adds a flower, waters that goal's tree and adds one piece to what's being built. Each goal has a tree and gets another every 25 tasks. Without a build picked, trees and flowers still grow.
- **Challenges grow it too.** Each finished task adds a flower and a piece of the build, and each challenge has a blossom tree in its color with flowers to match. Workout tasks bring a mat and weights, water a table with glasses, walks a bench with sneakers, reading a pile of books. What's checked off today decides what the little person does, such as lifting, jogging or reading. No alcohol brings tea and no spend brings fishing.
- **Builds** come in stages. The first ones take 5 tasks. Building four opens the next stage.
- **Two kittens** live on every island: one with short black fur, and a slightly smaller long-haired tabby. They explore, wash, stretch, nap, lie in the sun, chase each other, cuddle, climb the roof, rub around the little person's legs, and sleep on their belly when they lie down (reading in the grass, sunbathing, watching the clouds or stars). They sleep more at night and in bad weather, and never go in the sea or start up the roof in the rain. They have no names and nothing to tap. With Reduce Motion they stay still.
- **The little person** has body, face, hair, clothes and extras, changeable anytime. They water, hammer and do other things that depend on the weather and time of day.
- **Sky:** day, night and season follow the phone's clock and time zone. Weather is made up from the date. No location is used.
- Tap a tree, a build or the person for details. VoiceOver reads a description. Reduce Motion keeps the camera and person still.
- **Full screen moves like a map** (`IslandHands`, `IslandCamera`). One finger moves the island and the ground stays under the finger, with a short glide after a flick (none with Reduce Motion). Pinch zooms on the spot between the fingers. Two fingers swiped sideways or twisted turn it, all the way around. Two fingers up or down tilt it. A button on the right goes to the little person and stays with them until the map is moved or zoomed. Turning goes around them. Only the X closes the full screen (or VoiceOver's escape). While choosing a look, a finger only turns the person around.
- **Before the first goal** the island they'll get is already there, with the same name and shape. It isn't saved until there's a goal that has started. With only goals that start next year, it's next year's island. Until then its full screen has a button back to the goals instead of the look, name and build choices.
- **A new year:** look back at the old one (tasks, busiest month, per goal, what was built), then choose which goals come along and start a new island. Every goal in progress starts switched on, and paused ones start off. Turning one off pauses it when they sail, with its history kept. New goals can be added there. Sailing fetches the latest goal days first, since the old island's count is final after that, so it needs a connection. Old islands can still be visited. One begun in December is for the year ahead. What was done for a goal counts on the island of that year, even if the goal is deleted.
- **A spot for each goal:** a goal gets its spot when it's in progress. A paused one keeps the spot it has but doesn't get one on a new island until it's resumed. One waiting for January 1 gets its spot on the new year's island.
- Settings → Goals → **Show my island** hides it. It keeps growing.

---

## Progress and Apple Health

**Owns:** `Features/Progress/*`, `Models/LookBack.swift`, `Services/ProgressStore.swift`, `Services/HealthDataSource.swift`, `Services/HealthStore.swift`, `Models/StreakMath.swift`

Looks back, with or without a goal. It only shows what's been logged, so someone who never lifts doesn't see Strength.

- **Books, Runs and Walks** come first and count every year, goal or not. Ones with a goal go on top.
  - **Books:** how many in all and this year, and a shelf of covers to swipe, newest first. Tap the middle one for its day, a year to jump to it, and the header for the list by year. A book read twice is there once.
  - **Runs and walks:** the distance of all of them, this year's, how many, and the last nine weeks. The header opens every year by month and the latest ones.
  - A run in a note and a day checked off for a goal add up. A day with both counts by its notes. A day that was only checked off is one run with no distance.
  - A goal that's only about one of these is a line on its card ("Goal: 2 of 3 runs this week") and opens the goal.
- **Other goals** follow, one card per goal in progress. Tapping one opens the goal. The chart goes by what counts for it:
  - **Sleep:** the last 30 nights next to the 30 before.
  - **Strength:** the best sets of the lift that's in the most workouts.
  - **Cooking, meals, photos and making things:** the photos from this month's notes, from two on.
  - **Everything else:** a calendar of the month with the days it was done. In the first week of a month that's still empty, the month before.
  - Under it, one good thing that's true ("You read every week this month."), or nothing.
- **Strength:** the six most recently logged exercises as chips (it remembers the last pick), the best set of the last four weeks it was done, the change since the start of the last year, and a line chart. A lighter day doesn't read as a step back. If the chart can't load, it says so with Try again. **All exercises** is a searchable list of everything ever logged.
- **Tiles**, the last 30 days next to the 30 before: sleep, steps, workouts, mood, days you wrote, resting heart rate, active energy. Averages are compared only with 5 or more days in both months. Steps and energy leave out today. Something logged in the last year but not in the last 30 days keeps its tile, which says when the last entry was and opens on the shortest stretch that shows it.
- **Each tile opens a history:** Month (days), 3 months (weeks) or Year (months). Touch the chart for one bar.
- **Mood pattern:** one line such as "Usually better on days you work out", from the last 90 days. It needs 6 days with and 6 without, and half a step of difference on the five-step scale.
- **Books** count once a note says Finished. Before the first one there's a tile with the book being read.
- Sleep prefers Apple Health and uses sleep notes for other nights.
- Reminders are on Today and Calendar, not here.
- **Loading:** a narrow copy is kept on the phone and shown at once, then refreshed after a note changes or every ten minutes. Books, runs and walks from before the last year are fetched once a week, or after one of them changes. Pull down to refresh.
- **Apple Health** (read-only): steps, active energy, exercise minutes, resting heart rate, HRV, sleep, workout sessions and the heart rate during them. **WHOOP, Oura, and Apple Watch data arrives via their Apple Health sync — no vendor OAuth.** Until it's connected, a card at the bottom offers it.
  - Sleep rule: samples attribute to the day the session **ends** (wake-day), and anything ending after 6 PM counts toward the next morning. When several sources recorded a night, the day reports the **largest single source's total**. Overlapping samples from one source count once.
  - HealthKit's statistics queries dedupe overlapping step/energy sources natively.
- **Recorded workouts join the notes** (`Services/HealthMatcher.swift`, `Services/HealthAutoImporter.swift`). Runs when the app opens, after each Health refresh and after a workout is saved.
  - **One session, several devices:** recordings that overlap by at least half of the longer one count as one session, so a Watch and a WHOOP don't make two.
  - **A hand-logged workout is matched** when its time overlaps the session by at least half of the shorter one. A workout with no end time matches a session that started up to 15 minutes after it or ended up to 60 minutes before it, and takes the session's times. Walks never match a workout with no end time.
  - The match adds heart rate (average, max, small graph), kcal, distance and the source. It never changes the note's exercises, title or own start and end.
  - **No matching workout:** the session becomes an Activity note at its start time, tagged `apple-health`, with the ♥ chip. If a workout is logged later for the same time, an untouched card moves to Recently Deleted. A card the user edited stays.
  - Deleting an imported card keeps that session from coming back. Heart rate that reaches Health late is added on a later pass.
  - The numbers are saved with the note (`structured_data.details.health`), so they sync to the user's account.
- **Heart rate permission** is asked separately. People who connected Health before it existed see an Allow card on Progress and "Show heart rate" on the workout page.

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
  - The detail screen lists the user's own types, which open for editing, then the built-in ones, whose color can be changed.
  - "Reset all" action on the parent screen.
- **App icon** — `NavigationLink` to `AppIconPickerScreen`. Row preview: tiny tile of the currently-installed icon + name (`UIApplication.shared.alternateIconName`). Picker is a grid of two designs, plant and quote, in the 8 theme colors. The sage plant is the default icon and also has a dark version. Every color goes from a lighter shade at the top to a deeper one at the bottom, with cream lines (near white on blush, dark ink on taupe). Picking a color during setup keeps the plant. `scripts/render-app-icons.swift` draws all the pictures. Tap calls `setAlternateIconName(_:)`.

### Notifications

- Shows whether reminders can alert. **Turn on** asks for permission the first time, and opens the system's settings if it was declined before.

### Account

- **Signed in as** row — shows the user's email. Falls back to `Guest · {short-id}` for any leftover anonymous Keychain sessions; falls back to `—` / `Loading…` while `AuthStore` settles.
- **Error** row — surfaces the latest `AuthStore.lastError` or sign-out error (workout-color text, monospaced small).
- **Sign Out** button — destructive role. Calls `AuthStore.signOut()` → emits `.signedOut` → RootView swaps to `OnboardingScreen`. Disabled while in flight or when no user.
- **Delete account** — opens a screen that asks for the account's email before deleting everything. Notes waiting to be sent are erased from the device too. An account with an Apple sign-in asks the person to confirm with Apple, and the link with their Apple Account is ended. If that fails or they close Apple's sheet, nothing is deleted and they can try again, delete anyway (with the steps to disconnect it in the Settings app), or cancel. If a photo or file can't be deleted, the account stays and they can try again.
- Connecting a second sign-in provider has no UI yet — see PROGRESS.md "Critical path → App Store."

### About

- Version (read from `CFBundleShortVersionString`, monospaced).
- Build number (from `CFBundleVersion`, monospaced).
- **Terms** and **Privacy policy** rows open the full text in the app. Both come from `Resources/legal.json`, which also makes the web pages in `docs/legal/` (`python3 docs/legal/build.py`).
- No "coming soon" placeholders for unimplemented sections — empty is louder than a stub.

---

## Design system primitives

**Path:** `apps/ios/DailyCadence/DailyCadence/DesignSystem/`

### Colors (`Tokens/Colors.swift`)

- All tokens are `dynamicColor(light:dark:)` (UIColor trait-aware).
- Surface: `bg1` (cream / warm near-black), `bg2` (white / dark surface), `border1` / `border2`.
- Text: `ink` (warm dark / warm off-white), `fg2` (warm gray).
- Accents: `sage` / `sageDeep` / `sageSoft` (primary theme — computed through `ThemeStore`).
- 11 note-type pairs: `reminder`/`reminderSoft` (soft indigo), `workout`/`workoutSoft`, `meal`/`mealSoft`, `sleep`/`sleepSoft`, `mood`/`moodSoft`, `activity`/`activitySoft`, plus `general` using `warmGray`/`taupe`, `media` using `periwinkle`/`periwinkleSoft`, `pets` using `blush`/`blushSoft`, `book` using `book`/`bookSoft` (coffee-brown), and `recipe` using `recipe`/`recipeSoft` (paprika red).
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
| `NoteCard.swift` | Single-column card on the Timeline. Same dual scaffold (text vs full-bleed media). |
| `NoteBackgroundStyle.swift`, `NoteBackgroundView.swift` | What a saved background looks like (`.none / .color / .design / .image`), drawn on cards and behind the note page. |
| `NoteBodyView.swift`, `RichTextView.swift`, `MediaGroupView.swift` | A note's text and photo layouts on cards. |
| `TypeBadge.swift` | Colored dot, uppercase type label and optional right-aligned time. Text uses the card foreground colors. |
| `PinButton.swift` | Honey-colored pin on pinned cards. Tap the 44pt target to unpin. |
| `InlineMediaBlockView.swift` | Inline photo/video block (Phase E.5.18) used by KeepCard and NoteEditorScreen's attachments strip. Sizes via `MediaBlockSize.widthFraction` (~45% / ~75% / 100%); `isInteractive` toggle controls whether tapping opens fullscreen (cards) or is suppressed for a parent Menu (editor). Video blocks support first-tap muted inline playback (Phase F.1.2.inlinevideo) — tap once to play, tap again to open fullscreen. |
| `InlineVideoPlayer.swift` | Phase F.1.2.inlinevideo. Minimal `UIViewRepresentable` over `AVPlayerLayer` for in-card muted single-shot playback. Distinct from the fullscreen `VideoMediaContent` — no AVKit chrome, no drag-dismiss, no scrubber. Cards (NoteCard, KeepCard, InlineMediaBlockView) own the play state and render this view only while it should be active; `dismantleUIView` pauses + cleans up automatically. |
| `TypeChip.swift` | Note-type picker chip (icon + label, ink-filled when selected). |
| `ChecklistView.swift` | Checklist preview with tappable checkboxes on Timeline and Board cards. |

### Brand

- `DailyCadenceLogomark` — the plant in the colors of the theme's app icon, the same in light and dark mode, with a paleTaupe variant.
- `DailyCadenceWordmark` — Playfair Display 500. `.oneWord` is canonical.
- `DailyCadenceLogo` — combined mark + wordmark.

---

## Data model

**Owns:** `Models/`, `Features/Timeline/MockNotes.swift`

### MockNote

- `id: UUID` (auto), `time: String` ("9:30 AM"), `type: NoteType`, `content: Content`, `background: Background?`, `titleStyle: TextStyle?`.
- `details: NoteDetails?` stores optional quick log fields and checklist items.
- `kind: Kind` derived from content — `.text` / `.photo` / `.video`. Drives whether cards render the text scaffold or the full-bleed media scaffold.

### Content variants

- `.text(title: String, body: [TextBlock])`: the title is plain. Blocks are text (`RichText`) or media.
- `.stat(title: String, value: String, sub: String?)` — e.g. "Slept / 7h 14m / Woke once".
- `.list(title: String, items: [String])` is a legacy display-only list. Interactive checklists use `NoteDetails`.
- `.quote(text: String)` — italicized serif quote card.
- `.media(MediaPayload)` — photo or video (Phase E.3).

### NoteType

- Built-in types are General, Workout, Meal, Sleep, Mood, Activity, Pets, Book, Recipe, Reminder, Appointment, Milestone and Media. Bare photo or video notes use Media.
- Each has a title, default pigment + soft color, and a SF Symbol placeholder. Color/icon overrides via `NoteTypeStyleStore` flow into all card visuals.
- `.custom(id)` is one of the user's own. `NoteType.builtIn` has the fixed ones, `all` puts the user's first, and `textEditorPickable` leaves out Media.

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
| `PinStore` | Supabase (`notes.pinned_at`) | session cache | Set of pinned note ids (Phase E.5.15). Drives the "Pinned" section at the top of Timeline + every Board sub-mode, plus the visible pin glyph on each card. |
| `ExerciseStore` | Supabase (`exercises` + `workout_sets` view) | disk copy, per user | Exercise catalog + last-logged captions for the picker and Progress. Loaded lazily on first workout surface. Kept in `Application Support/Exercises/<user>.plist`; signing out keeps only exercises that haven't been sent. |
| `MonthSummaryStore` | Supabase (`notes` narrow projection) | session | Per-month day→note-type sets for the Calendar grid. Stale-while-revalidate + ±1-month prefetch. |
| `GoalStore` | Supabase (`goals`, `goal_completions`, `goal_months`) | files, per user | Goals and the days they were done. Saved on the phone first, sent when it can be. |
| `IslandStore` | Supabase (`islands`) | files, per user | One island per year. Follows `GoalStore`. |
| `ProgressStore` | Supabase (`notes` narrow projections) | file, per user | What Progress looks back on. |
| `HealthStore` | HealthKit (device-local) | session | Connection state, the last 7 days of workouts and a year of daily numbers for Progress. Not reset on sign-out (the phone's Health data isn't account-scoped). |

Repository services (read-only) for JSON-backed catalogs:

- `FontRepository` (`fonts.json`): 7 user-pickable fonts.
- `PaletteRepository` (`palettes.json`): 4 palettes × 6 swatches (Neutral / Pastel / Bold / Bright).
- `PrimaryPaletteRepository` (`primary-palettes.json`): 8 primary themes.

---

## Out of scope (Phase 1)

These are deferred. When porting, don't rebuild them on Android either — match the Phase-1 surface so we keep platforms in step.

- Inline text formatting toggles (bold / italic / underline / strikethrough).
- Auto-bullet on `-` inside text notes.
- Reordering or hiding what's on Progress (wireframe Screen 8).
- Direct WHOOP / Oura API integrations (recovery %, readiness score — the fields that never reach Apple Health). Requires vendor OAuth apps; core sleep/workout/HR data already flows through the Health integration.
- Drag-to-reorder on Stack and Group Board layouts (only Cards layout is reorderable in Phase 1).

---

*This file is maintained by hand. If something here disagrees with the iOS code, the iOS code wins — file an issue and update this doc.*
