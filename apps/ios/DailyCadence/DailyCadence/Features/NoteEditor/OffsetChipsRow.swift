import SwiftUI
import UIKit
import UserNotifications

/// Multi-select chip row for picking reminder notification offsets.
/// Sits below the editor's date+time picker and only renders when the
/// note's `occurredAt` is in the future. The parent decides visibility;
/// this view trusts it has a meaningful future date.
///
/// **Cascade default + sticky intent.** When `userEdited` is false the
/// chips track the time-horizon cascade in `ReminderOffsetCascade` —
/// i.e., schedule changes re-suggest a sensible offset set without the
/// user touching anything. The first time the user manually toggles a
/// chip we flip `userEdited` to true and stop overriding their choice
/// on subsequent schedule changes (sticky intent — explicit user
/// choice wins over heuristic suggestions).
///
/// Spec: §7.1 "Notification offsets chips" + the time-horizon cascade.
struct OffsetChipsRow: View {
    @Binding var selected: [Int]
    @Binding var userEdited: Bool
    let occurredAt: Date

    /// Tracks the OS's current notification authorization. Refreshed
    /// on `.task` (initial appearance) and on `scenePhase == .active`
    /// (user returned from Settings.app, may have flipped the switch).
    /// Drives the inline "Notifications off" warning row.
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @Environment(\.scenePhase) private var scenePhase

    /// Picker presets — superset of the cascade's suggestions plus the
    /// shorter `15 min` lead the cascade never volunteers (some users
    /// want a "5 minutes before this fires" tap; this keeps it
    /// available without making it the default for any band).
    static let presets: [Int] = [43_200, 10_080, 1440, 60, 15, 0]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "bell")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color.DS.ink.opacity(0.55))
                Text("Notify")
                    .font(.DS.body)
                    .foregroundStyle(Color.DS.ink)
                Spacer(minLength: 8)
            }
            FlowLayout(spacing: 8, rowSpacing: 8, alignment: .leading) {
                ForEach(Self.presets, id: \.self) { offset in
                    chip(for: offset)
                }
            }
            // Inline recovery affordance — only renders when permission
            // is denied AND there are offsets that would otherwise fire.
            // `notDetermined` doesn't show the warning because the lazy
            // prompt below will resolve it on first chip toggle (or on
            // appearance if the cascade pre-filled offsets).
            if notificationStatus == .denied, !selected.isEmpty {
                deniedWarning
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.DS.bg2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.DS.border1, lineWidth: 0.5)
        )
        .padding(.top, 8)
        .task {
            // Cold-start cascade: if the row appeared with no offsets
            // and no manual edits yet, suggest a default cascade so the
            // user sees a sensible starting set rather than nothing.
            if !userEdited, selected.isEmpty {
                selected = ReminderOffsetCascade.suggested(for: occurredAt)
            }
            // Lazy permission prompt. Apple's recommendation is to ask
            // when the user demonstrates intent (here = they're looking
            // at the offset chips, meaning they're authoring a
            // reminder). The system only surfaces the actual sheet on
            // `.notDetermined`; subsequent calls return the cached
            // decision silently — safe to call on every appear.
            _ = await LocalReminderScheduler.shared.requestPermissionIfNeeded()
            await refreshNotificationStatus()
        }
        .onChange(of: scenePhase) { _, newPhase in
            // User went to Settings.app and came back — they may have
            // flipped the switch either direction. Re-read so the
            // warning row appears or disappears accordingly.
            if newPhase == .active {
                Task { await refreshNotificationStatus() }
            }
        }
        .onChange(of: occurredAt) { _, newValue in
            selected = Self.recomputeOffsets(
                currentOffsets: selected,
                userEdited: userEdited,
                newOccurredAt: newValue
            )
        }
    }

    private var deniedWarning: some View {
        Button {
            guard let url = URL(string: UIApplication.openSettingsURLString),
                  UIApplication.shared.canOpenURL(url) else { return }
            UIApplication.shared.open(url)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color.DS.workout)  // terracotta — warm warning, not alarm
                Text("Notifications are off. Tap to turn them on in Settings.")
                    .font(.DS.sans(size: 12, weight: .regular))
                    .foregroundStyle(Color.DS.ink.opacity(0.75))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.DS.ink.opacity(0.4))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.DS.workoutSoft)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Notifications are off. Tap to enable in Settings.")
    }

    private func refreshNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationStatus = settings.authorizationStatus
    }

    /// Pure logic for "what should the offsets become after a schedule
    /// change?" Extracted as a static func so `OffsetChipsRowTests` can
    /// exercise the sticky-intent rule without instantiating a SwiftUI
    /// view + simulating .onChange.
    static func recomputeOffsets(
        currentOffsets: [Int],
        userEdited: Bool,
        newOccurredAt: Date,
        now: Date = .now
    ) -> [Int] {
        // Sticky intent — once the user has explicitly toggled chips
        // for this note, schedule changes leave their selection alone,
        // unless the note moved so close that none of them would fire.
        if userEdited {
            let anyWillFire = currentOffsets.contains {
                newOccurredAt.addingTimeInterval(TimeInterval(-$0 * 60)) > now
            }
            if currentOffsets.isEmpty || anyWillFire { return currentOffsets }
        }
        return ReminderOffsetCascade.suggested(for: newOccurredAt, now: now)
    }

    @ViewBuilder
    private func chip(for offsetMinutes: Int) -> some View {
        let isSelected = selected.contains(offsetMinutes)
        Button {
            toggle(offsetMinutes)
            userEdited = true
            // Belt-and-suspenders: also fire the lazy prompt on every
            // toggle. Idempotent — the system only shows the sheet on
            // `.notDetermined`. Covers the case where the user opens
            // the editor, the .task fires + they dismiss the prompt
            // without deciding, then later returns and toggles a chip.
            Task {
                _ = await LocalReminderScheduler.shared.requestPermissionIfNeeded()
                await refreshNotificationStatus()
            }
        } label: {
            Text(Self.label(for: offsetMinutes))
                .font(.DS.sans(size: 14, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(isSelected ? Color.DS.fgOnAccent : Color.DS.ink)
                .background(
                    Capsule()
                        .fill(isSelected ? Color.DS.sageDeep : Color.DS.taupe)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.label(for: offsetMinutes))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func toggle(_ offsetMinutes: Int) {
        if let idx = selected.firstIndex(of: offsetMinutes) {
            selected.remove(at: idx)
        } else {
            selected.append(offsetMinutes)
            selected.sort(by: >)  // soonest-by-lead-time first reads naturally
        }
    }

    /// User-facing label for an offset preset. Dual-purpose — the chip
    /// renders this and `OffsetChipsRowTests` asserts against it so a
    /// future copy tweak surfaces as a test failure rather than a
    /// silent UI shift.
    static func label(for offsetMinutes: Int) -> String {
        switch offsetMinutes {
        case 0:      return "At time"
        case 15:     return "15 min before"
        case 60:     return "1 hour before"
        case 1440:   return "1 day before"
        case 10_080: return "1 week before"
        case 43_200: return "1 month before"
        default:
            // Catch-all — only reached if presets list grows without
            // a label. Safe but ugly fallback.
            return "\(offsetMinutes) min before"
        }
    }
}
