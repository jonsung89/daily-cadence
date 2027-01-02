# DailyCadence Architecture

## Project Structure

```
daily-cadence/
├── apps/
│   └── ios/                    # Swift + SwiftUI iOS app
│       └── DailyCadence/       # Xcode project (created in Xcode)
├── packages/
│   └── backend/                # Reserved for a future Node/Next.js service (not used in Phase 1)
├── supabase/
│   └── migrations/             # SQL schema migrations (created when schema work begins)
├── design/                     # Design system & branding
│   └── Daily_Cadence_Design_Branding_Guide.md
├── docs/
│   └── ARCHITECTURE.md         # this file
└── README.md
```

## Phase 1: iOS MVP

**Scope** (all shipped as of 2026-07-22)
- Daily timeline view
- Note creation / editing with typed cards (Workout, Meal, Sleep, Mood, Activity, + 6 more)
- Exercise tracking with Swift Charts progress visualization
- Calendar view
- Challenges like 75 Hard with daily tasks, photos and a vision board
- Goals with optional plans, an island that grows with them, and a Progress screen that looks back
- Supabase auth + data sync
- Apple Health integration (read-only)

**iOS stack**
- SwiftUI, Swift 5.9+
- iOS 26.0 minimum deployment target (Liquid Glass, FoundationModels)
- Note text is `Models/RichText.swift`, shown and edited in a UIKit text view on TextKit 2 (`Features/NoteEditor/Body/RichTextField.swift`). SwiftUI's `TextEditor` can't draw checkboxes, let text flow around a photo or share undo with the rest of the page
- `@Observable` macro for view models
- System `TabView` + `NavigationStack` for navigation. Liquid Glass comes from the system controls
- In-memory session caches, plus `NoteOutbox`: unsent note changes as files, one per note and per user. `DraftStorage` (open editor) and `LibraryStore` (offline copy of all notes) keep files per user too (SwiftData deliberately parked — see PROGRESS "Phase F.0"; the repository layer is the seam to add it behind later)
- Swift Charts for progress graphs (exercise progression, Progress histories)
- RealityKit for the island. Shapes and colors are made in code, so there are no model files. One `ARView` (no camera, no AR) is shared by the card and the full screen
- FoundationModels (Apple's on-device model) for plans of goals people type themselves. No server and no key. `PlanWriter` checks every line, and `PlanMaker`'s built-in outlines are the fallback
- The wording of the goal line is `Resources/goal-lines.json`. `GoalWordsStore` lays the server's `app_words` over it when that table has a row, so lines can change without a release
- `GoalStore` and `IslandStore` save to files first and send when they can, like `NoteOutbox`. `ProgressStore` keeps a small copy of what it reads
- `ChallengeStore` and `VisionBoardStore` work the same way. Each keeps the last version both sides agreed on or joins day by day, so two phones don't overwrite each other. Their photos are files first, then uploaded to `note-media`
- Books are looked up at Open Library straight from the phone, with no account or key (`BookFinder`, `BookCovers`). The cover's number, shape and page count are in the note's `structured_data`; the pictures are cached in Caches and erased on sign-out
- HealthKit (read-only; modern descriptor query APIs). WHOOP / Oura / Apple Watch data arrives through their Apple Health sync — no vendor OAuth in Phase 1
- `async`/`await` for all I/O; build is Swift-6-warning-free (MainActor default isolation)

**Backend (Phase 1 = Supabase direct, no middle-tier)**
- Supabase Postgres with Row-Level Security per user
- Supabase Auth: Sign in with Apple (`AuthenticationServices`) + Google (via Supabase OAuth)
- Supabase Swift SDK (`supabase-community/supabase-swift`) called directly from iOS
- Schema maintained as SQL migrations in `supabase/migrations/`
- Structured data rides the `notes` table (`structured_data jsonb` — e.g. workout entries `{"kind": "workout", "entries": [...]}`), not sibling entity tables. Supporting tables exist only where a real catalog is needed (`exercises`), and SQL views (`workout_sets`, security-invoker) give chart queries flat, server-filtered access to jsonb contents
- `notes.body` is a list of blocks: `paragraph` (with styles under `rich`) and `media` (with `group`, `layout` and `side`). Blocks an app version doesn't know are saved back as they were
- Note types people make are rows in `note_types` with `created_by_user_id`. `notes.type_id` is `ON DELETE RESTRICT`, so removing one moves its notes first, and `delete-account` deletes the notes before the user
- Goals have their own tables (`goals`, `goal_completions` with one row per goal per day, `islands` with one `jsonb` per year) and a `goal_months` view for totals. `goals.starts_on` is only set for a goal made ahead of time. See migration `20261230000001_goals.sql`
- Challenges have `challenges`, `challenge_days` (one row per challenge per day) and `vision_boards`, each with its contents in one `jsonb`. See migration `20270102000002_challenges.sql`. Without the tables the app keeps challenges on the phone and sends them once the tables are there
- `Models/NoteDetails.swift` uses the existing `notes.structured_data` column as `{"kind":"details","details":{...}}` or as a `details` key alongside an existing payload such as `workout` or `health_import`. No migration is needed, and an older app can drop the nested details when it edits a workout or Health note. `details.health` holds a matched session's numbers (`Models/HealthSummary.swift`), and `hk_uuid` names the session.

**Deployment**
- iOS → TestFlight
- DB / auth → Supabase cloud (free tier)

## Phase 2+: backend service

When server-side logic is needed (scheduled jobs, aggregations, webhooks, integrations), add a **Next.js (App Router) service on Vercel** as the recommended path. Express remains acceptable. The `packages/backend/` folder is the home for this service when it's introduced.

## Phase 3+: other surfaces

- Android port (native or React Native — to be decided)
- Web dashboard for analytics / settings (likely the same Next.js app as the backend)

## Development tooling

- Xcode 15+ on macOS
- Swift Package Manager for iOS dependencies (Supabase Swift SDK)
- Supabase CLI for local DB + migrations
- GitHub for version control
