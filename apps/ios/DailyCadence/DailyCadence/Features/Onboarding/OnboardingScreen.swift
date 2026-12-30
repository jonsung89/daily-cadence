import AuthenticationServices
import OSLog
import SwiftUI

/// First-launch sign-in surface.
///
/// Shown by `RootView` whenever `AuthStore` has settled with no user. The
/// only way out is a successful provider sign-in; once that lands, the
/// auth listener flips `currentUserId` and RootView swaps to the timeline.
///
/// Apple's HIG mandates that "Sign in with Apple" is offered when any
/// other social provider is — we offer Google too, and Apple sits on top
/// at equal prominence. The Google flow uses Supabase's built-in
/// `signInWithOAuth(provider:redirectTo:)` which wraps
/// `ASWebAuthenticationSession` end-to-end.
struct OnboardingScreen: View {
    /// Breaks the line under the headline into three even ones.
    @ScaledMetric(relativeTo: .body) private var subtitleWidth: CGFloat = 285

    @Environment(\.colorScheme) private var colorScheme
    @State private var nonce: AppleSignInNonce?
    @State private var inFlight = false
    @State private var errorMessage: String?

    /// How tall the words and buttons are, so the film fills the rest.
    @State private var wordsHeight: CGFloat = 0

    var body: some View {
        GeometryReader { space in
            if space.size.width >= 600, space.size.width > space.size.height { sideBySide(space) } else { stacked(space) }
        }
        .background(Color.DS.bg1)
    }

    /// For an open iPhone Duo or a phone on its side, where the film would be
    /// cut down to a strip above the words.
    private func sideBySide(_ space: GeometryProxy) -> some View {
        HStack(spacing: 0) {
            WelcomeFilm()
                .overlay(alignment: .trailing) {
                    LinearGradient(colors: [Color.DS.bg1.opacity(0), Color.DS.bg1], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Self.fade)
                }
                .ignoresSafeArea()
            ScrollView {
                words.frame(minHeight: space.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
    }

    private func stacked(_ space: GeometryProxy) -> some View {
        // The words start over the bottom of the film, where it fades out.
        let film = max(Self.least, space.size.height - wordsHeight) + space.safeAreaInsets.top + Self.fade
        return ZStack(alignment: .top) {
            WelcomeFilm()
                .frame(height: film)
                .ignoresSafeArea()
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: Self.least)
                    words
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { wordsHeight = $0 }
                }
                .frame(minHeight: space.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
    }

    private static let fade: CGFloat = 72
    /// The film never gets shorter than this. The page scrolls instead.
    private static let least: CGFloat = 200

    private var words: some View {
        VStack(spacing: 0) {
            DailyCadenceLogo(layout: .oneWord, markSize: 34)
                // The mark is a picture, so it doesn't grow with the text.
                .dynamicTypeSize(.large)
                .padding(.bottom, Spacing.s4)

            Text("Small days add up.")
                .font(.DS.serif(size: 30, weight: .semibold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(Color.DS.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, Spacing.s2)

            Text("Keep your notes, meals, workouts, photos and goals in one place, and look back on how far you've come.")
                .frame(maxWidth: subtitleWidth)
                .font(.DS.body)
                .foregroundStyle(Color.DS.fg2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, Spacing.s5)

            VStack(spacing: Spacing.s3) {
                appleButton
                    .frame(height: 52)
                    .clipShape(.capsule)

                googleButton

                if let errorMessage {
                    Text(errorMessage)
                        .font(.DS.small)
                        .foregroundStyle(Color.DS.workout)
                }

                #if DEBUG
                // Simulator/dev-only: anonymous session so the app is
                // testable without Apple/Google credentials. Compiled
                // out of Release builds entirely.
                Button("Continue in dev mode") {
                    Task {
                        inFlight = true
                        defer { inFlight = false }
                        do {
                            try await AuthStore.shared.signInAnonymouslyForDev()
                        } catch {
                            errorMessage = "Dev sign-in failed: \(error.localizedDescription)"
                        }
                    }
                }
                .font(.DS.small)
                .foregroundStyle(Color.DS.fg2)
                .disabled(inFlight)
                .accessibilityIdentifier("devSignInButton")
                #endif

                // Same height either way, so nothing jumps.
                ZStack {
                    Text("By continuing you agree to our terms.")
                        .font(.DS.caption)
                        .foregroundStyle(Color.DS.fg2)
                        .opacity(inFlight ? 0 : 1)
                        .accessibilityHidden(inFlight)
                    if inFlight {
                        HStack(spacing: Spacing.s2) {
                            ProgressView().controlSize(.small)
                            Text("Signing you in")
                                .font(.DS.caption)
                                .foregroundStyle(Color.DS.fg2)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 440)
        .padding(.horizontal, Spacing.s5)
        .padding(.top, Self.fade)
        .padding(.bottom, 44)
        .frame(maxWidth: .infinity)
        .background {
            VStack(spacing: 0) {
                LinearGradient(colors: [Color.DS.bg1.opacity(0), Color.DS.bg1], startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.fade)
                Color.DS.bg1
            }
            .ignoresSafeArea(edges: .bottom)
        }
    }

    /// Apple's HIG: `.black` on light backgrounds, `.white` on dark.
    /// `SignInWithAppleButton` doesn't auto-adapt to color scheme — we
    /// pick the style explicitly so the button always reads correctly
    /// against `Color.DS.bg1` (which is cream in light, near-black in
    /// dark).
    @ViewBuilder
    private var appleButton: some View {
        SignInWithAppleButton(.continue) { request in
            // Generate the nonce pair just before Apple displays the
            // sheet. Holding it in `@State` is fine because the request
            // and completion run back-to-back on the main actor; no
            // concurrent `make()` calls.
            let fresh = AppleSignInNonce.make()
            nonce = fresh
            request.requestedScopes = [.fullName, .email]
            request.nonce = fresh.hashed
        } onCompletion: { result in
            handle(result)
        }
        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
        .disabled(inFlight)
    }

    /// Google brand guidelines: white background + dark text + multi-
    /// color G on light surfaces; near-black background (#1F1F1F) +
    /// white text + same multi-color G on dark surfaces. The `G` logo
    /// is the official 4-color mark bundled as a vector asset
    /// (`Assets.xcassets/GoogleG.imageset`) so it stays sharp at any
    /// scale and the brand colors don't shift.
    private var googleButton: some View {
        let isDark = colorScheme == .dark
        let bg: Color = isDark ? Color(red: 0.12, green: 0.12, blue: 0.12) : .white
        let fg: Color = isDark ? .white : Color(red: 0.11, green: 0.11, blue: 0.11)
        let borderColor: Color = isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.12)
        return Button {
            Task { await runGoogleSignIn() }
        } label: {
            HStack(spacing: 10) {
                Image("GoogleG")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 20, height: 20)
                Text("Continue with Google")
                    .font(.system(size: 19, weight: .medium))
            }
            .foregroundStyle(fg)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 52)
        .background(bg, in: .capsule)
        .overlay(Capsule().strokeBorder(borderColor, lineWidth: 1))
        .contentShape(.capsule)
        .disabled(inFlight)
    }

    private func handle(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            guard
                let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                let tokenData = credential.identityToken,
                let token = String(data: tokenData, encoding: .utf8),
                let raw = nonce?.raw
            else {
                errorMessage = Self.failed
                return
            }
            Task { await exchange(idToken: token, rawNonce: raw) }
        case .failure(let error):
            // ASAuthorizationError.canceled is user-cancelled — no error UI
            if (error as? ASAuthorizationError)?.code == .canceled {
                errorMessage = nil
                return
            }
            fail(error)
        }
    }

    private static let failed = "We couldn't sign you in. Check your connection and try again."

    private func fail(_ error: any Error) {
        Logger(subsystem: "com.jonsung.DailyCadence", category: "Onboarding").error("Sign-in failed: \(error.localizedDescription)")
        errorMessage = Self.failed
    }

    @MainActor
    private func exchange(idToken: String, rawNonce: String) async {
        inFlight = true
        defer { inFlight = false }
        do {
            try await AuthStore.shared.signInWithApple(
                idToken: idToken,
                rawNonce: rawNonce
            )
            errorMessage = nil
        } catch {
            fail(error)
        }
    }

    @MainActor
    private func runGoogleSignIn() async {
        inFlight = true
        defer { inFlight = false }
        do {
            try await AuthStore.shared.signInWithGoogle()
            errorMessage = nil
        } catch {
            // ASWebAuthenticationSessionError.canceledLogin is user
            // dismissing the browser sheet — silent, no error UI.
            if let asError = error as? ASWebAuthenticationSessionError,
               asError.code == .canceledLogin {
                errorMessage = nil
                return
            }
            fail(error)
        }
    }
}

#Preview("Light") {
    OnboardingScreen()
}

#Preview("Dark") {
    OnboardingScreen().preferredColorScheme(.dark)
}
