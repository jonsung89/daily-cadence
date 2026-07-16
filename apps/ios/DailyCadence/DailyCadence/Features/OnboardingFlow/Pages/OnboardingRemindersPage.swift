import SwiftUI

/// Reminders page — pre-permission for OS notifications. Apple's
/// recommendation is to explain *why* before the system prompt fires:
/// the system prompt only fires once per install, and a denied prompt
/// requires the user to flip the switch in Settings.app to recover.
///
/// Reminders v1, Chunk 5 — copy updated to reflect what reminders
/// actually do in v1 (user-set reminders only — no "haven't logged
/// in" prompts; those need a server-side scheduler that ships in
/// v1.1). Routed through `LocalReminderScheduler.requestPermissionIfNeeded()`
/// so the path is shared with the in-editor lazy prompt and stays
/// idempotent across re-presentations.
struct OnboardingRemindersPage: View {
    let pageIndex: Int
    let pageCount: Int
    let onDone: () -> Void

    @State private var inFlight = false

    var body: some View {
        OnboardingChrome(
            pageIndex: pageIndex,
            pageCount: pageCount,
            title: "Stay on track",
            body: "We'll only ping you about reminders you set. No spam, no marketing — just the moments you've asked us to remember.",
            primaryLabel: inFlight ? "Asking…" : "Enable reminders",
            secondaryLabel: "Maybe later",
            isPrimaryEnabled: !inFlight,
            onPrimary: { Task { await requestPermission() } },
            onSecondary: onDone,
            onSkip: nil
        ) {
            RemindersIllustration()
                .padding(.top, Spacing.s4)
        } control: {
            EmptyView()
        }
    }

    @MainActor
    private func requestPermission() async {
        inFlight = true
        defer { inFlight = false }
        // We don't branch on granted/denied — both outcomes advance to
        // the next page. The system surfaces the prompt itself; if the
        // user denies, the Settings → Notifications row in v1 reflects
        // that state so they can recover later.
        _ = await LocalReminderScheduler.shared.requestPermissionIfNeeded()
        onDone()
    }
}
