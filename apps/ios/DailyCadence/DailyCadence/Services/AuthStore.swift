import Foundation
import OSLog
import Supabase

/// Manages the user's Supabase auth session for the app's lifetime.
///
/// Bootstrap flow (under `emitLocalSessionAsInitialSession: true`, set in
/// `AppSupabase`):
/// 1. Subscribe to `authStateChanges` — its first emit is `.initialSession`,
///    carrying whatever the SDK has in Keychain. The session may be expired:
///    the SDK no longer refreshes before emitting, and we have to check
///    `session.isExpired` ourselves.
/// 2. Branches:
///    - Valid session → apply, mark ready.
///    - Expired session → wait. The SDK's auto-refresh kicks in and fires
///      `.tokenRefreshed` (success) or `.signedOut` (refresh failed).
///    - No session → mark ready with no user. RootView shows
///      `OnboardingScreen`; the user picks a provider and we exchange.
/// 3. `isReady = true` once we either have a usable session or know we
///    don't (so views can stop showing a loading state and either render
///    the timeline or the onboarding screen).
///
/// Existing anonymous sessions from the dev-mode era still load as valid
/// initial sessions — we don't force a sign-out. The user can choose to
/// sign in with Apple/Google whenever; from that point forward, the
/// session is no longer anonymous. (Migrating an anon user's notes onto a
/// fresh Apple/Google account is a separate concern not solved here.)
@Observable
final class AuthStore {
    static let shared = AuthStore()

    private(set) var currentUserId: UUID?
    private(set) var email: String?
    /// First name pulled from the active session's user metadata
    /// (`raw_user_meta_data->>'first_name'`). Pre-populated by Apple
    /// (when the user shares their name on first sign-in) or Google
    /// (`given_name`); editable through `updateProfile(...)` and
    /// surfaced in the Profile onboarding page.
    private(set) var firstName: String?
    /// Last name from session metadata (`last_name` / `family_name`).
    private(set) var lastName: String?
    /// Bucket-relative path of the user's profile image, e.g.
    /// `{user_id}/{uuid}.jpg`. Lives in `profile_image_path` on the
    /// session metadata. The actual displayable URL is fetched on
    /// demand via `MediaStorageProvider.profileImages.signedURL(...)`
    /// since the bucket is private.
    private(set) var profileImagePath: String?
    private(set) var isReady = false
    private(set) var lastError: String?

    /// The account has been through onboarding, on this device or another.
    private(set) var hasFinishedOnboarding = false
    private static let onboardingKey = "onboarding_finished"

    /// True when at least one of `firstName` / `lastName` is non-empty.
    /// Used by `RootView`'s onboarding gate as a cross-device safety
    /// net: `hasCompletedOnboarding` is device-local
    /// (`UserDefaults`), so a returning user on a new device would
    /// otherwise see onboarding again. Names round-trip through
    /// `auth.users.raw_user_meta_data` (server-side), so checking
    /// them here gives us a reliable "this user has been set up"
    /// signal regardless of which device they're on.
    var hasName: Bool {
        let first = (firstName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let last = (lastName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !first.isEmpty || !last.isEmpty
    }

    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "AuthStore")
    private var listenerTask: Task<Void, Never>?

    private init() {
        listenerTask = Task { await self.bootstrap() }
    }

    deinit {
        listenerTask?.cancel()
    }

    private func bootstrap() async {
        // Unit-test host: stay signed OUT. The simulator keychain
        // carries a real dev session, and without this guard every
        // store test's optimistic-persist Task wrote fixture rows to
        // the live backend (each full suite run left a batch of
        // "First"/"X"/"Today's note" notes — found 2026-07-22). All
        // persist paths guard on `currentUserId`, so nil = no writes.
        // UI tests are unaffected: XCTest never loads into the app
        // process there, and their end-to-end persistence is the point.
        if DevFlags.isUnitTesting {
            isReady = true
            return
        }
        for await (event, session) in AppSupabase.client.auth.authStateChanges {
            log.debug("auth event: \(String(describing: event)) user=\(session?.user.id.uuidString ?? "nil") expired=\(session?.isExpired ?? false)")
            switch event {
            case .initialSession:
                if let session {
                    // Open the app even when the token has expired (they
                    // last an hour). The SDK refreshes it before the next
                    // request and emits `.signedOut` if the server refuses.
                    // Waiting for that here would leave someone offline on a
                    // spinner until the network came back.
                    apply(session)
                    isReady = true
                } else {
                    // Nothing in Keychain — show onboarding.
                    currentUserId = nil
                    email = nil
                    isReady = true
                }
            case .signedIn, .tokenRefreshed, .userUpdated:
                if let session { apply(session) }
                isReady = true
            case .signedOut, .userDeleted:
                clearUser()
                isReady = true
            default:
                break
            }
        }
    }

    /// Exchanges an Apple ID token for a Supabase session.
    ///
    /// The caller (`OnboardingScreen`) generates a fresh `AppleSignInNonce`
    /// before invoking `SignInWithAppleButton`, sends the hashed half to
    /// Apple in the authorization request, and forwards the raw half here.
    /// Supabase re-hashes and matches against the `nonce` claim inside the
    /// ID token, which proves the token was minted in response to *our*
    /// request and isn't a replay.
    ///
    /// On success the SDK emits `.signedIn` through `authStateChanges`,
    /// `apply(_:)` updates `currentUserId` + `email`, and RootView swaps
    /// the onboarding screen for the timeline. On failure we surface the
    /// error to the caller for UI display *and* mirror it on `lastError`.
    func signInWithApple(idToken: String, rawNonce: String) async throws {
        do {
            _ = try await AppSupabase.client.auth.signInWithIdToken(
                credentials: .init(
                    provider: .apple,
                    idToken: idToken,
                    nonce: rawNonce
                )
            )
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            log.error("signInWithApple failed: \(error.localizedDescription)")
            throw error
        }
    }

    /// Exchanges a Google sign-in for a Supabase session via the OAuth
    /// authorization-code flow.
    ///
    /// The Supabase SDK wraps `ASWebAuthenticationSession` for us — it
    /// builds the `/authorize?provider=google` URL, presents the system
    /// browser sheet, listens for the `com.jonsung.dailycadence://...`
    /// redirect, and exchanges the returned code for a session. The
    /// resulting `.signedIn` event flows through `authStateChanges` and
    /// `apply(_:)` updates `currentUserId` + `email`.
    ///
    /// User-cancelled is surfaced as `ASWebAuthenticationSessionError`;
    /// the caller (`OnboardingScreen`) silences it.
    func signInWithGoogle() async throws {
        do {
            let redirectURL = URL(string: "com.jonsung.dailycadence://login-callback")!
            _ = try await AppSupabase.client.auth.signInWithOAuth(
                provider: .google,
                redirectTo: redirectURL,
                // `prompt=select_account` forces Google to show its account
                // chooser even when a session is cached in the in-app
                // browser. Without it, Google silently reuses whichever
                // Google account the user is currently signed into in
                // Safari, which surprises users on shared devices and
                // makes "sign in as someone else" impossible.
                queryParams: [(name: "prompt", value: "select_account")]
            )
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            log.error("signInWithGoogle failed: \(error.localizedDescription)")
            throw error
        }
    }

    /// Clears the current Supabase session. Emits `.signedOut` through
    /// `authStateChanges`, which our handler routes back to a no-user
    /// state so RootView shows the onboarding screen again.
    func signOut() async throws {
        do {
            try await AppSupabase.client.auth.signOut()
            lastError = nil
        } catch where AppSupabase.client.auth.currentSession == nil {
            // Signed out on this device; only telling the server failed.
            log.info("signOut: server not reached (\(error.localizedDescription))")
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            log.error("signOut failed: \(error.localizedDescription)")
            throw error
        }
    }

    /// Nothing was deleted, because Apple didn't confirm or the server
    /// couldn't end the link with the Apple Account.
    struct AppleStillConnected: Error {}

    /// The account can be opened with Sign in with Apple.
    var hasAppleSignIn: Bool {
        AppSupabase.client.auth.currentUser.flatMap(Self.appleUserID) != nil
    }

    nonisolated static func appleUserID(of user: User) -> String? {
        let apple = user.identities?.first { $0.provider == "apple" }
        guard case let .string(id)? = apple?.identityData?["sub"] else { return nil }
        return id
    }

    /// Deletes the account and everything in it, here and on the server. The
    /// `delete-account` function does the server's part, because only it can
    /// remove the files and the account (Apple Review Guideline 5.1.1(v)).
    ///
    /// Apple wants the link with the person's Apple Account ended too, and
    /// takes only a fresh code for it, so an account with an Apple sign-in
    /// asks the person to confirm with Apple first. When that can't be done
    /// this throws `AppleStillConnected`, and `leavingAppleConnected` deletes
    /// the account without it.
    ///
    /// The SDK declares a `.userDeleted` event but never sends it, so on
    /// success we sign out here; the resulting `.signedOut` clears the user
    /// and the RootView gate swaps to `OnboardingScreen`.
    func deleteAccount(leavingAppleConnected: Bool = false) async throws {
        let userId = currentUserId
        do {
            var body: [String: String] = [:]
            // Asked of the server, so a sign-in added on another device counts.
            if !leavingAppleConnected, let appleID = Self.appleUserID(of: try await AppSupabase.client.auth.user()) {
                do {
                    body["apple_code"] = try await AppleAccountCheck.code(for: appleID)
                } catch {
                    log.info("No code from Apple: \(error.localizedDescription)")
                    throw AppleStillConnected()
                }
            }
            do {
                try await AppSupabase.client.functions.invoke("delete-account", options: .init(body: body))
            } catch let error as FunctionsError where Self.saysAppleStillConnected(error) {
                throw AppleStillConnected()
            }
            lastError = nil
            if let userId {
                TimelineStore.shared.eraseUnsent(userId: userId)
                NoteDraftStore.shared.clear()
                DraftStorage.shared.erase(userId: userId)
                LibraryStore.shared.eraseOfflineCopy(userId: userId)
                ExerciseStore.shared.erase(userId: userId)
                NoteTypeStore.shared.erase(userId: userId)
                GoalStore.shared.erase(userId: userId)
                IslandStore.shared.erase(userId: userId)
                ChallengeStore.shared.erase(userId: userId)
                VisionBoardStore.shared.erase(userId: userId)
                ProgressStore.shared.erase(userId: userId)
                BookCovers.shared.erase()
            }
            try? await AppSupabase.client.auth.signOut(scope: .local)
        } catch let error as AppleStillConnected {
            throw error
        } catch {
            lastError = error.localizedDescription
            log.error("deleteAccount failed: \(error.localizedDescription)")
            throw error
        }
    }

    nonisolated static func saysAppleStillConnected(_ error: FunctionsError) -> Bool {
        struct Answer: Decodable { let code: String? }
        guard case let .httpError(_, data) = error else { return false }
        return (try? JSONDecoder().decode(Answer.self, from: data))?.code == "apple_not_disconnected"
    }

    /// Persists first/last name to the active user's
    /// `raw_user_meta_data`. We use the auth metadata (vs. a separate
    /// `profiles` table) because Apple/Google already populate keys
    /// like `first_name`/`given_name` here on sign-in; reading + writing
    /// the same JSONB keeps Phase 1 simple. A future `profiles` table
    /// can mirror this when we add structured profile fields beyond
    /// names (bio, timezone, etc.).
    /// Persists the profile image path (bucket-relative) to the
    /// active user's `raw_user_meta_data`. Pass `nil` to clear it
    /// (user removed their photo). The Storage object itself isn't
    /// touched here; orphan cleanup happens through pg_cron later
    /// (same lifecycle as background images).
    func updateProfileImagePath(_ path: String?) async throws {
        do {
            let attrs = UserAttributes(
                data: ["profile_image_path": path.map { .string($0) } ?? .null]
            )
            _ = try await AppSupabase.client.auth.update(user: attrs)
            self.profileImagePath = path
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            log.error("updateProfileImagePath failed: \(error.localizedDescription)")
            throw error
        }
    }

    func updateProfile(firstName: String, lastName: String) async throws {
        let trimmedFirst = firstName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLast = lastName.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let attrs = UserAttributes(
                data: [
                    "first_name": .string(trimmedFirst),
                    "last_name": .string(trimmedLast),
                ]
            )
            _ = try await AppSupabase.client.auth.update(user: attrs)
            // Optimistic local update — `.userUpdated` will reaffirm.
            self.firstName = trimmedFirst.isEmpty ? nil : trimmedFirst
            self.lastName = trimmedLast.isEmpty ? nil : trimmedLast
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            log.error("updateProfile failed: \(error.localizedDescription)")
            throw error
        }
    }

    /// Remembers with the account that the user has seen onboarding, so it
    /// doesn't come back on their next iPhone.
    func finishOnboarding() async {
        hasFinishedOnboarding = true
        do {
            _ = try await AppSupabase.client.auth.update(
                user: UserAttributes(data: [Self.onboardingKey: .bool(true)])
            )
        } catch {
            // This iPhone remembers it by itself.
            log.warning("Couldn't record finished onboarding: \(error.localizedDescription)")
        }
    }

    #if DEBUG
    func replayOnboarding() { hasFinishedOnboarding = false }
    #endif

    #if DEBUG
    /// Development-only sign-in for simulator work: anonymous Supabase
    /// session (the provider toggle from Phase F.0's dev mode) + a stub
    /// name so `RootView`'s onboarding gate passes straight to the app
    /// shell. Compiled out of Release — TestFlight/App Store builds
    /// never contain this path. Used by the sign-in screen's dev button
    /// and by UI tests.
    func signInAnonymouslyForDev() async throws {
        let session = try await AppSupabase.client.auth.signInAnonymously()
        log.info("DEV anonymous session user=\(session.user.id)")
        let attrs = UserAttributes(data: [
            "first_name": .string("Dev"),
            "last_name": .string("Simulator"),
        ])
        _ = try await AppSupabase.client.auth.update(user: attrs)
        await MainActor.run {
            AppPreferencesStore.shared.hasCompletedOnboarding = true
        }
    }
    #endif

    /// Forgets the signed-in user and everything of theirs held in memory or
    /// scheduled on this device, so none of it shows up for the next person.
    /// Runs in the auth event handler, before any view's `.task(id:)`
    /// re-evaluates. Unsent notes and unfinished ones stay on disk for this
    /// user's next sign-in.
    private func clearUser() {
        let previous = currentUserId
        currentUserId = nil
        email = nil
        firstName = nil
        lastName = nil
        profileImagePath = nil
        hasFinishedOnboarding = false
        TimelineStore.shared.resetForUserChange()
        WeekStripStore.shared.resetForUserChange()
        DayMarkStore.shared.resetForUserChange()
        ExerciseStore.shared.resetForUserChange()
        NoteTypeStore.shared.resetForUserChange()
        GoalStore.shared.resetForUserChange()
        IslandStore.shared.resetForUserChange()
        ChallengeStore.shared.resetForUserChange()
        VisionBoardStore.shared.resetForUserChange()
        NotificationRouter.shared.pendingChallengeId = nil
        IslandStage.shared.forget()
        ProgressStore.shared.resetForUserChange()
        MonthSummaryStore.shared.resetForUserChange()
        LibraryStore.shared.resetForUserChange()
        if let previous {
            LibraryStore.shared.eraseOfflineCopy(userId: previous)
            ProgressStore.shared.erase(userId: previous)
            BookCovers.shared.erase()
        }
        PinStore.shared.reset()
        DraftStorage.shared.close()
        NoteDraftStore.shared.clear()
        ProfileImageCache.shared.invalidate()
        Task {
            await ChallengeReminderScheduler.shared.cancelAll()
            await LocalReminderScheduler.shared.cancelAll()
            await GoalReminderScheduler.shared.cancelAll()
        }
    }

    private func apply(_ session: Session) {
        // Defensive: if a token refresh somehow swapped users (or we
        // missed an intervening .signedOut), wipe the dependent
        // singleton caches before applying so we don't render user A's
        // data as user B. The hadUser=nil → newUser flow doesn't need
        // this — sign-in from onboarding already started from a clean
        // slate (the .signedOut handler above ran when sign-out
        // happened).
        if let prev = currentUserId, prev != session.user.id { clearUser() }
        currentUserId = session.user.id
        email = session.user.email
        // Read names out of the user metadata JSONB. Apple/Google
        // populate slightly different keys (`first_name` vs
        // `given_name`); we honor both so a freshly-signed-in user
        // sees their name pre-filled regardless of provider.
        let meta = session.user.userMetadata
        firstName = stringFromMeta(meta, keys: ["first_name", "given_name"])
        lastName = stringFromMeta(meta, keys: ["last_name", "family_name"])
        profileImagePath = stringFromMeta(meta, keys: ["profile_image_path"])
        if meta[Self.onboardingKey] == .bool(true) { hasFinishedOnboarding = true }
        lastError = nil
        log.info("Active session for user \(session.user.id)")
    }

    private func stringFromMeta(_ meta: [String: AnyJSON], keys: [String]) -> String? {
        for key in keys {
            if case let .string(value)? = meta[key], !value.isEmpty {
                return value
            }
        }
        return nil
    }
}
