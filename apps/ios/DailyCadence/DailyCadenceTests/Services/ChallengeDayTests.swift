import Foundation
import Testing
@testable import DailyCadence

@MainActor
struct ChallengeDayTests {
    private let workout = ChallengeTask(kind: .workout, name: "Workout", amount: 45, unit: .minutes)
    private let read = ChallengeTask(kind: .read, name: "Read", amount: 10, unit: .pages)

    @Test func finishingTodayRequiresANewCheckOnTheSameDay() {
        let store = ChallengeStore()
        var challenge = Challenge(name: "Read and move", length: 3, tasks: [workout, read])
        let today = store.today(for: challenge)
        challenge.startsOn = today.adding(-1)
        store.showExample(challenge, days: [])
        func check(_ day: CalendarDay) -> ChallengeCheck {
            ChallengeCheck(store.day(challenge.id, on: day), for: challenge)
        }

        #expect(challenge.canCheck(today.adding(-1), today: today))
        #expect(!challenge.canCheck(today.adding(1), today: today))
        store.setDone(true, task: read.id, challenge: challenge.id, on: today)
        let before = check(today)
        challenge.tasks = [read]
        #expect(!check(today).finished(since: before, today: today))
        challenge.tasks = [workout, read]
        store.setDone(true, task: workout.id, challenge: challenge.id, on: today)
        let after = check(today)
        #expect(after.finished(since: before, today: today))
        #expect(!check(today).finished(since: after, today: today))
        #expect(!after.finished(since: before, today: today.adding(1)))
        #expect(!after.finished(since: check(today.adding(-1)), today: today))
    }

    @Test func missedDaysShrinkAsTasksAreCheckedAndStayAnswered() {
        let store = ChallengeStore()
        var challenge = Challenge(name: "Read and move", length: 75, tasks: [workout, read])
        let today = store.today(for: challenge)
        challenge.startsOn = today.adding(-3)
        store.showExample(challenge, days: [])
        func title() -> String {
            challenge.missedTitle(days: challenge.missedDays(in: store), today: today, store: store)
        }
        #expect(title() == "3 days have things left")
        store.markAllDone(challenge: challenge.id, on: today.adding(-3))
        store.markAllDone(challenge: challenge.id, on: today.adding(-2))
        #expect(title() == "Yesterday has two left")
        store.setDone(true, task: workout.id, challenge: challenge.id, on: today.adding(-1))
        #expect(title() == "Yesterday has one left")
        store.setDone(true, task: read.id, challenge: challenge.id, on: today.adding(-1))
        #expect(title() == "All done")
        store.setDone(false, task: read.id, challenge: challenge.id, on: today.adding(-1))
        #expect(title() == "Yesterday has one left")
        store.keepGoing(challenge.id)
        #expect(store.challenge(challenge.id)?.missedDays(in: store).isEmpty == true)
        #expect(store.day(challenge.id, on: today.adding(-1)).doneCount(of: challenge) == 1)
    }

    @Test func noteAmountsHaveTheirOwnSource() {
        var entry = ChallengeDay.Entry(isDone: true, noteId: UUID(), byHand: false, amount: 52, changedAt: .now)
        #expect(workout.dayDetail(entry, source: "Apple Watch") == "52 min from Apple Watch")
        #expect(workout.dayDetail(entry, source: nil) == "52 min from your note")
        entry.amount = 12
        entry.book = "Atomic Habits"
        #expect(read.dayDetail(entry, source: nil) == "12 pages of Atomic Habits")
        #expect(read.dayTitle == "Read 10 pages")
        #expect(read.dayDetail(nil, source: nil) == nil)
        let book = ChallengeStore.Book(title: "Atomic Habits", page: 96, pageCount: 320, daysLeft: 19)
        #expect(book.pageText == "Page 96 of 320, about 19 days left")
    }

    @Test func aMissStillCountsAtTheEnd() {
        let challenge = Challenge(name: "75 Hard", length: 75, tasks: [read])
        let progress = ChallengeProgress(challenge, today: challenge.endsOn) { day in
            day != challenge.day(numbered: 70)
        }
        #expect(progress.streakText == "5 days in a row, best 69")
        #expect(progress.remainingText == "0 days to go")
        #expect(challenge.endTitle(daysDone: progress.daysDone) == "75 Hard is finished")
        #expect(challenge.endTitle(daysDone: challenge.length) == "You did all 75 days")
    }

    @Test func anEarlyVisitDoesNotCountAsSeeingTheEnd() {
        var challenge = Challenge(name: "Read", length: 2, tasks: [read])
        var lastDay = ChallengeDay(challengeId: challenge.id, day: challenge.endsOn)
        #expect(!challenge.canMarkEndSeen(today: challenge.endsOn, lastDay: lastDay))
        #expect(challenge.canMarkEndSeen(today: challenge.endsOn.adding(1), lastDay: lastDay))
        lastDay.entries[read.id] = .init(isDone: true, byHand: true, changedAt: .now)
        #expect(challenge.canMarkEndSeen(today: challenge.endsOn, lastDay: lastDay))
        lastDay.entries = [:]
        challenge.leftAt = .now
        #expect(challenge.canMarkEndSeen(today: challenge.startsOn, lastDay: lastDay))
    }

    @Test func tappingAPhotoTaskOpensItsDayAndOnlyRemovingTheLastPictureUnchecksIt() {
        let task = ChallengeTask(kind: .photo, name: "Progress photo")
        let challenge = Challenge(name: "Daily", length: 7, tasks: [task], startsOn: CalendarDay.today.adding(-1))
        let store = ChallengeStore()
        let first = ChallengeDay.Photo(aspect: 1), last = ChallengeDay.Photo(videoSeconds: 6, aspect: 1)
        var day = ChallengeDay(challengeId: challenge.id, day: challenge.startsOn)
        day.photos = [first, last]
        for byHand in [false, true] {
            day.entries[task.id] = .init(isDone: true, byHand: byHand, changedAt: .now)
            store.showExample(challenge, days: [day])
            var presentation = ChallengeDayPresentation()
            presentation.tap(task, on: day, in: store)
            guard case .viewer(let picture, let playing, let openedTask) = presentation.page else {
                Issue.record("Expected the photo viewer")
                return
            }
            #expect(picture.day == day.day && picture.id == first.id && !playing && openedTask == task.id)
            #expect(store.day(challenge.id, on: day.day) == day)
            picture.remove(from: challenge.id, task: openedTask, in: store)
            #expect(store.day(challenge.id, on: day.day).isDone(task.id))
            ChallengePicture(day: day.day, photo: last).remove(from: challenge.id, task: openedTask, in: store)
            #expect(!store.day(challenge.id, on: day.day).isDone(task.id))
        }
    }

    @Test func tappingAManualPhotoCheckWithoutMediaUnticksIt() {
        let task = ChallengeTask(kind: .photo, name: "Progress photo")
        let challenge = Challenge(name: "Daily", length: 1, tasks: [task])
        let store = ChallengeStore()
        store.save(challenge)
        let today = challenge.startsOn
        store.markAllDone(challenge: challenge.id, on: today)
        var presentation = ChallengeDayPresentation()
        presentation.tap(task, on: store.day(challenge.id, on: today), in: store)
        #expect(!store.day(challenge.id, on: today).isDone(task.id))
        #expect(presentation.page == nil)
        presentation.tap(task, on: store.day(challenge.id, on: today), in: store)
        guard case .photo(today) = presentation.page else { Issue.record("Expected the photo picker"); return }
    }

    @Test func sharingStartsPrivateAndLeavesOutRemovedPictures() {
        var day = ChallengeDay(challengeId: UUID(), day: .today)
        let still = ChallengeDay.Photo(aspect: 1)
        let video = ChallengeDay.Photo(videoSeconds: 6, aspect: 0.75)
        day.photos = [still, video]
        #expect(day.photosForSharing().isEmpty)
        #expect(day.photosForSharing(include: true) == [still, video])
        day.removedPhotos.insert(still.id)
        #expect(day.photosForSharing(include: true) == [video])
        #expect(day.photosForSharing(include: false).isEmpty)
    }

    @Test func onlyWeeksTouchingTheChallengeAreShown() throws {
        let start = try #require(CalendarDay("2026-12-21"))
        let challenge = Challenge(name: "Read", length: 3, tasks: [read], startsOn: start)
        let sunday = try #require(ChallengeMonth.months(of: challenge, firstWeekday: 1).first)
        #expect(sunday.leading == 0)
        #expect(sunday.days.map(\.day) == Array(20...26))
        let monday = try #require(ChallengeMonth.months(of: challenge, firstWeekday: 2).first)
        #expect(monday.days.map(\.day) == Array(21...27))
    }

    @Test func monthsFollowTheLocalWeekAndIncludeLeapDay() throws {
        let start = try #require(CalendarDay("2024-01-30"))
        let challenge = Challenge(name: "Read", length: 365, tasks: [read], startsOn: start)
        let months = ChallengeMonth.months(of: challenge, firstWeekday: 2)
        #expect(months.count == 13)
        #expect(months[0].leading == 0)
        #expect(months[1].leading == 3)
        #expect(months[1].days.last?.string == "2024-02-29")
        #expect(months.flatMap(\.days).filter(challenge.contains).count == 365)
        #expect(months[0].days.first?.string == "2024-01-29")
        #expect(months.last?.days.last?.string == "2025-01-31")
        let sunday = ChallengeMonth.months(of: challenge, firstWeekday: 1)
        #expect(sunday.first?.leading == 0)
        #expect(sunday.first?.days.first?.string == "2024-01-28")
    }

    @Test func finishedAndLeftChallengesKeepTheirChecklist() throws {
        let today = CalendarDay.today
        for length in [1, 7] {
            var now = today.adding(-1).date()
            let store = ChallengeStore(now: { now })
            let challenge = Challenge(name: "Daily", length: length, tasks: [workout, read], startsOn: today.adding(-1))
            store.save(challenge)
            store.setDone(true, task: read.id, challenge: challenge.id, on: challenge.startsOn)
            now = today.date()
            if length == 7 { store.leave(challenge.id) }
            let past = try #require(store.challenge(challenge.id))
            #expect(past.isPast(today: today))
            #expect(!past.canCheck(past.startsOn, today: today))
            ChallengeSettingsScreen.update(\.tasks, to: [read], challengeId: past.id, in: store)
            store.markAllDone(challenge: past.id, on: [past.startsOn])
            #expect(store.challenge(past.id) == past)
            #expect(store.day(past.id, on: past.startsOn).doneCount(of: past) == 1)
        }
    }

    @Test func closingAPickerAfterRolloverShowsNewMissesAndKeepsRowsForUndo() {
        let first = CalendarDay.today, second = first.adding(1), third = first.adding(2)
        var now = second.date()
        let store = ChallengeStore(now: { now })
        let challenge = Challenge(name: "Daily", length: 7, tasks: [workout, read], startsOn: first)
        store.save(challenge)
        store.markAllDone(challenge: challenge.id, on: first)
        store.setDone(true, task: read.id, challenge: challenge.id, on: second)
        var presentation = ChallengeDayPresentation()
        presentation.previous = ChallengeCheck(store.day(challenge.id, on: second), for: challenge)
        presentation.page = .photo(second)
        now = third.date()
        store.refreshClock()
        func review() {
            presentation.review(challenge.id, day: third, checksMisses: true, in: store)
        }
        review()
        guard case .photo(second) = presentation.sheet else { Issue.record("Picker was interrupted"); return }
        presentation.sheet = nil
        review()
        #expect(presentation.sheet == nil && presentation.cover == nil)
        presentation.closed()
        review()
        guard case .missed = presentation.page else { Issue.record("Missed day did not open"); return }
        let original = challenge.missingTasks(in: store)
        #expect(original.days == [second])
        #expect(original.tasks(on: second, for: challenge) == [workout])

        store.setDone(false, task: read.id, challenge: challenge.id, on: second)
        store.setDone(false, task: read.id, challenge: challenge.id, on: first)
        store.setDone(true, task: workout.id, challenge: challenge.id, on: second)
        let rows = challenge.missingTasks(in: store).keeping(original, for: challenge, today: third)
        #expect(rows.days == [first, second])
        #expect(rows.tasks(on: first, for: challenge) == [read])
        #expect(rows.tasks(on: second, for: challenge) == [workout, read])
        store.setDone(false, task: workout.id, challenge: challenge.id, on: second)
        #expect(store.day(challenge.id, on: second).doneCount(of: challenge) == 0)
    }

    @Test func catchingUpOfflineUsesEachDaysTasksAndPreservesPriorEntries() throws {
        let files = ChallengeFiles(root: nil), user = UUID()
        let today = CalendarDay.today, first = today.adding(-100)
        var now = first.adding(50).date()
        let store = ChallengeStore(files: files, now: { now })
        store.open(for: user)
        var challenge = Challenge(name: "Daily", length: 365, tasks: [workout, read], startsOn: first)
        store.save(challenge)
        store.setDone(true, task: read.id, challenge: challenge.id, on: first)
        let entry = try #require(store.day(challenge.id, on: first).entries[read.id])
        challenge.tasks = [read]
        store.save(challenge)
        now = today.date()
        let saved = try #require(store.challenge(challenge.id))
        let days = saved.missedDays(in: store)
        #expect(days.count == 100)
        store.markAllDone(challenge: saved.id, on: days + [first, first.adding(-1), today, today.adding(1)])
        let reopened = ChallengeStore(files: files, now: { now })
        reopened.open(for: user)
        #expect(reopened.hasUnsent)
        #expect(reopened.allDays(saved.id).count == 100)
        #expect(reopened.progress(saved).daysDone == 100)
        #expect(reopened.day(saved.id, on: first).entries[read.id] == entry)
        #expect(reopened.day(saved.id, on: first).entries[workout.id]?.target == 45)
        #expect(reopened.day(saved.id, on: first.adding(50)).entries[workout.id] == nil)
        #expect(reopened.day(saved.id, on: today).entries.isEmpty)
    }

    @Test func goalsCardUsesTheDayBeforeTheNewCutoff() throws {
        let today = CalendarDay.today, yesterday = today.adding(-1)
        let store = ChallengeStore(now: { today.date().addingTimeInterval(3600) })
        var challenge = Challenge(name: "Daily", length: 3, tasks: [read], startsOn: yesterday)
        store.save(challenge)
        store.markAllDone(challenge: challenge.id, on: yesterday)
        challenge.tasks.append(workout)
        store.save(challenge)
        ChallengeSettingsScreen.update(\.dayEndsAt, to: 120, challengeId: challenge.id, in: store)
        let saved = try #require(store.challenge(challenge.id))
        let card = ChallengeCurrentCard(challenge: saved, compact: false, store: store)
        let counts = card.counts(today: store.today(for: saved))
        #expect(counts.number == 1 && counts.done == 1 && counts.total == 1)
    }
}
