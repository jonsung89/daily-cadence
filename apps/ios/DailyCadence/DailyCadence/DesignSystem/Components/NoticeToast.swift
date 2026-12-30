import SwiftUI

extension View {
    /// Confirms a change the user can't see on this screen, with one way to
    /// act on it: Undo for a deleted note, View for one saved to another day.
    ///
    /// - Parameters:
    ///   - onView: Opens a day. Leave it out on screens where a note landing
    ///     on another day isn't news; only deletions show there.
    ///   - onWrite: Starts a note about a goal that was just checked off, for that day.
    func noticeToast(
        onView: ((Date) -> Void)? = nil, onWrite: ((Goal, Date) -> Void)? = nil, aboveBottomBar: Bool = false
    ) -> some View {
        modifier(NoticeToast(onView: onView, onWrite: onWrite, aboveBottomBar: aboveBottomBar))
    }
}

private struct NoticeToast: ViewModifier {
    let onView: ((Date) -> Void)?
    let onWrite: ((Goal, Date) -> Void)?
    let aboveBottomBar: Bool

    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var notice: TimelineStore.Notice? {
        let notice = TimelineStore.shared.notice
        if case .savedToOtherDay = notice, onView == nil { return nil }
        if case .checkedOff = notice, onWrite == nil { return nil }
        return notice
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomLeading) {
                if let notice {
                    toast(notice)
                        .padding(.leading, 16)
                        .padding(.trailing, aboveBottomBar ? 16 : 92)
                        .padding(.bottom, aboveBottomBar ? 8 : 20)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? .easeOut(duration: 0.16) : .snappy(duration: 0.24), value: notice)
            .task(id: notice) {
                guard let notice else { return }
                AccessibilityNotification.Announcement(message(notice)).post()
                // VoiceOver needs time to finish speaking and to get here.
                try? await Task.sleep(for: .seconds(isVoiceOverOn ? 20 : 6))
                guard !Task.isCancelled else { return }
                TimelineStore.shared.notice = nil
            }
    }

    private func toast(_ notice: TimelineStore.Notice) -> some View {
        HStack(spacing: 4) {
            Text(message(notice))
                .font(.DS.sans(size: 14, weight: .medium))
                .foregroundStyle(Color.DS.ink)
            Button(actionTitle(notice)) {
                TimelineStore.shared.notice = nil
                switch notice {
                case .deleted(let note): TimelineStore.shared.restore(note)
                case .savedToOtherDay(let day): onView?(day)
                case .checkedOff(let goal, let day): onWrite?(goal, day)
                }
            }
            .font(.DS.sans(size: 14, weight: .semibold))
            .foregroundStyle(Color.DS.sageDeep)
            .fixedSize(horizontal: true, vertical: false)
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .padding(.leading, 18)
        .padding(.trailing, 6)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func message(_ notice: TimelineStore.Notice) -> String {
        switch notice {
        case .deleted:
            return "Note deleted"
        case .checkedOff(let goal, _):
            return "\(goal.name), done"
        case .savedToOtherDay(let day):
            let format = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
            // An older photo can land years back.
            let isThisYear = Calendar.current.isDate(day, equalTo: .now, toGranularity: .year)
            return "Saved to \(day.formatted(isThisYear ? format : format.year()))"
        }
    }

    private func actionTitle(_ notice: TimelineStore.Notice) -> String {
        switch notice {
        case .deleted: return "Undo"
        case .savedToOtherDay: return "View"
        case .checkedOff: return "Write about it"
        }
    }
}
