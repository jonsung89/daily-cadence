import Foundation
import Testing
import UserNotifications
@testable import DailyCadence

/// Tests the pure-logic surface of `LocalReminderScheduler` — request
/// computation + identifier scheme. The actor's `UNUserNotificationCenter`
/// integration isn't unit-tested (it'd need a fake center, and the OS
/// behavior is small enough to validate by manual run).
struct LocalReminderSchedulerTests {

    private let now = Date(timeIntervalSince1970: 1_770_000_000)
    private let noteId = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!

    private func candidate(
        offsets: [Int],
        atMinutesFromNow: Int,
        title: String = "Dental cleaning",
        id: UUID? = nil
    ) -> ReminderCandidate {
        ReminderCandidate(
            noteId: id ?? noteId,
            title: title,
            occurredAt: now.addingTimeInterval(TimeInterval(atMinutesFromNow * 60)),
            notificationOffsets: offsets
        )
    }

    @Test func emptyCandidatesProduceEmptyRequests() {
        #expect(LocalReminderScheduler.computeRequests(from: [], cap: 32, now: now).isEmpty)
    }

    @Test func saysWhatTheNoteSays() {
        let titled = ReminderCandidate.words(title: "Dentist", body: [.paragraph("Ask about the night guard."), .paragraph()])
        #expect(titled.title == "Dentist" && titled.message == "Ask about the night guard.")
        #expect(ReminderCandidate.words(title: "Dentist", body: [.paragraph()]).message == nil)
        let short = ReminderCandidate.words(title: "", body: [.paragraph("Bins out")])
        #expect(short.title == "Bins out" && short.message == nil, "Not said twice")
        let long = "Call Mom about the photo albums before she drives up on Friday, and ask which ones she wants copied"
        let untitled = ReminderCandidate.words(title: "", body: [.paragraph(RichText(long))])
        #expect(untitled.title.hasSuffix("…") && untitled.message == long)

        let cutOff = ReminderCandidate.words(title: "", body: [.paragraph("Call Mom about the photo albums and which box")])
        #expect(cutOff.title == "Call Mom about the photo…" && cutOff.message == "Call Mom about the photo albums and which box")

        var c = candidate(offsets: [60], atMinutesFromNow: 120)
        c.message = "Bring the forms"
        let content = LocalReminderScheduler.computeRequests(from: [c], cap: 32, now: now)[0].content
        #expect(content.title == "Dental cleaning" && content.subtitle == "In 1 hour" && content.body == "Bring the forms")
    }

    @Test func eachOffsetExpandsToOwnRequest() {
        // Note 5 days out, three offsets (1d, 1h, at-time) — three requests.
        let c = candidate(offsets: [1440, 60, 0], atMinutesFromNow: 7200)
        let requests = LocalReminderScheduler.computeRequests(from: [c], cap: 32, now: now)
        #expect(requests.count == 3)
    }

    @Test func pastFireDatesExcluded() {
        // Event 30 minutes from now. Offsets:
        //   1440 (1d before) → fireDate is 23.5h *before* now → excluded
        //     30 (30m before) → fireDate equals now exactly → excluded
        //                       (the guard is strict `> now`)
        //      0 (at time)    → fireDate equals occurredAt = now+30 → kept
        let c = candidate(offsets: [1440, 30, 0], atMinutesFromNow: 30)
        let requests = LocalReminderScheduler.computeRequests(from: [c], cap: 32, now: now)
        #expect(requests.count == 1)
    }

    @Test func sortedByFireDateAscending() {
        let earlyId = UUID()
        let lateId = UUID()
        let early = candidate(offsets: [0], atMinutesFromNow: 60, id: earlyId)
        let late = candidate(offsets: [0], atMinutesFromNow: 120, id: lateId)
        // Pass them in reverse to verify the function sorts.
        let requests = LocalReminderScheduler.computeRequests(from: [late, early], cap: 32, now: now)
        #expect(requests.count == 2)
        #expect(requests[0].identifier.contains(earlyId.uuidString.lowercased()))
        #expect(requests[1].identifier.contains(lateId.uuidString.lowercased()))
    }

    @Test func capLimitsTotalRequests() {
        // 50 candidates × 1 offset each = 50 fires. With cap=32, exactly
        // the soonest 32 should make it through.
        let candidates = (0..<50).map { i in
            candidate(offsets: [0], atMinutesFromNow: 60 + i, id: UUID())
        }
        let requests = LocalReminderScheduler.computeRequests(from: candidates, cap: 32, now: now)
        #expect(requests.count == 32)
    }

    @Test func identifierFormatIsStable() {
        let id = LocalReminderScheduler.identifier(for: noteId, offsetMinutes: 60)
        #expect(id == "reminder.\(noteId.uuidString.lowercased()).60")
    }

    @Test func identifierWithoutOffsetIsCancellationPrefix() {
        let prefix = LocalReminderScheduler.identifier(for: noteId)
        #expect(prefix == "reminder.\(noteId.uuidString.lowercased()).")
        // Per-offset identifiers must start with this prefix so
        // `cancel(noteId:)`'s `hasPrefix` filter actually matches them.
        let perOffset = LocalReminderScheduler.identifier(for: noteId, offsetMinutes: 1440)
        #expect(perOffset.hasPrefix(prefix))
    }

    @Test func emptyTitleFallsBackToReminderLiteral() {
        let c = candidate(offsets: [0], atMinutesFromNow: 60, title: "")
        let requests = LocalReminderScheduler.computeRequests(from: [c], cap: 32, now: now)
        #expect(requests.count == 1)
        #expect(requests[0].content.title == "Reminder")
    }

    @Test func userInfoCarriesNoteId() {
        let c = candidate(offsets: [0], atMinutesFromNow: 60)
        let requests = LocalReminderScheduler.computeRequests(from: [c], cap: 32, now: now)
        let info = requests[0].content.userInfo
        #expect(info["noteId"] as? String == noteId.uuidString.lowercased())
    }

    @Test func subtitleFramesOffsetAsDistanceToEvent() {
        // Fire at "1 hour before" (offset = 60). At the moment the
        // notification banners, the event is 1 hour away, so the
        // subtitle reads "In 1 hour" — not "1 hour before."
        #expect(LocalReminderScheduler.leadTimeLabel(forOffsetMinutes: 0) == "Now")
        #expect(LocalReminderScheduler.leadTimeLabel(forOffsetMinutes: 15) == "In 15 minutes")
        #expect(LocalReminderScheduler.leadTimeLabel(forOffsetMinutes: 60) == "In 1 hour")
        #expect(LocalReminderScheduler.leadTimeLabel(forOffsetMinutes: 1440) == "Tomorrow")
        #expect(LocalReminderScheduler.leadTimeLabel(forOffsetMinutes: 10_080) == "Next week")
        #expect(LocalReminderScheduler.leadTimeLabel(forOffsetMinutes: 43_200) == "Next month")
    }

    @Test func subtitleFallbackForNonPresetOffsets() {
        // Custom-interval offsets (future "Every N min" UI may produce
        // these) shouldn't crash or print debug-y output. Falls back
        // to a unit-aware "In N hours" / "In N days" label.
        #expect(LocalReminderScheduler.leadTimeLabel(forOffsetMinutes: 5) == "In 5 minutes")
        #expect(LocalReminderScheduler.leadTimeLabel(forOffsetMinutes: 120) == "In 2 hours")
        #expect(LocalReminderScheduler.leadTimeLabel(forOffsetMinutes: 4320) == "In 3 days")
    }

    @Test func threadIdentifierGroupsAllAlertsForSameNote() {
        // Multiple alerts for one note must share a thread so iOS
        // collapses them into a single expandable group; alerts for
        // *different* notes must stay distinct.
        let otherId = UUID()
        let a = candidate(offsets: [0, 60], atMinutesFromNow: 1440)
        let b = candidate(offsets: [0], atMinutesFromNow: 1440, id: otherId)
        let requests = LocalReminderScheduler.computeRequests(from: [a, b], cap: 32, now: now)
        let aThreads = Set(requests
            .filter { $0.content.userInfo["noteId"] as? String == noteId.uuidString.lowercased() }
            .map { $0.content.threadIdentifier })
        let bThreads = Set(requests
            .filter { $0.content.userInfo["noteId"] as? String == otherId.uuidString.lowercased() }
            .map { $0.content.threadIdentifier })
        // All `a` alerts share one thread.
        #expect(aThreads.count == 1)
        // `a` and `b` use different threads.
        #expect(aThreads.isDisjoint(with: bThreads))
    }
}
