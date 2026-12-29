import Foundation
import Testing
@testable import DailyCadence

@MainActor
struct LogDetailsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func savedDraftAndOutboxStillDecodeWithoutDetails() throws {
        let draft = NoteDraftStore()
        draft.title = "Before details"
        draft.details.mood = .good
        let note = MockNote(
            occurredAt: now, type: .mood, content: .text(title: draft.title),
            details: draft.details
        )

        let saved = SavedDraft(id: UUID(), contents: draft.contents, original: note, defaultDate: now)
        let plist = try PropertyListEncoder().encode(saved)
        #expect(try PropertyListDecoder().decode(SavedDraft.self, from: plist).contents.details == note.details)
        var file = try #require(try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any])
        var contents = try #require(file["contents"] as? [String: Any])
        var original = try #require(file["original"] as? [String: Any])
        contents.removeValue(forKey: "details")
        original.removeValue(forKey: "details")
        file["contents"] = contents
        file["original"] = original
        let oldPlist = try PropertyListSerialization.data(fromPropertyList: file, format: .binary, options: 0)
        let restored = try PropertyListDecoder().decode(SavedDraft.self, from: oldPlist)
        draft.restore(restored, now: now)
        #expect(draft.title == "Before details" && draft.details == NoteDetails())
        #expect(restored.original?.details == nil && restored.original?.id == note.id)

        let pending = PendingNoteChange(note: note, needsInsert: true)
        let json = try JSONEncoder().encode(pending)
        #expect(try JSONDecoder().decode(PendingNoteChange.self, from: json) == pending)
        var envelope = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        var oldNote = try #require(envelope["note"] as? [String: Any])
        oldNote.removeValue(forKey: "details")
        envelope["note"] = oldNote
        let oldJSON = try JSONSerialization.data(withJSONObject: envelope)
        let restoredChange = try JSONDecoder().decode(PendingNoteChange.self, from: oldJSON)
        #expect(restoredChange.needsInsert && restoredChange.note?.id == note.id)
        #expect(restoredChange.note?.details == nil)
    }

    @Test func aMoodSavesOnItsOwnAndRetitlesWithoutTakingTheBody() throws {
        let draft = NoteDraftStore()
        draft.applyPreset(.log(.mood))
        #expect(!draft.canSave)
        draft.details.mood = .good
        let note = try #require(draft.makeNote(defaultDate: now))
        #expect(note.timelineTitle == "Good" && note.details == NoteDetails(mood: .good))

        let editing = NoteDraftStore()
        editing.populate(from: note)
        #expect(editing.title.isEmpty && editing.makeNote(from: note, defaultDate: now) == note)
        let opened = editing.snapshot
        editing.details.feelings = ["  ", ""]
        #expect(editing.snapshot == opened)
        editing.details.mood = .great
        editing.message = AttributedString("Walked after work")
        let changed = try #require(editing.makeNote(from: note, defaultDate: now))
        #expect(changed.timelineTitle == "Great")
        #expect(changed.timelineMessage == AttributedString("Walked after work"))
        #expect(editing.snapshot != opened)
    }

    @Test func switchingTypesKeepsDraftFieldsAndSavesOnlyMatchingDetails() throws {
        let draft = NoteDraftStore()
        draft.selectedType = .mood
        draft.details = NoteDetails(mood: .okay, feelings: [" Calm ", ""], author: "  Ada ")
        let blank = draft.addChecklistItem()
        let first = draft.addChecklistItem(after: blank)
        let second = draft.addChecklistItem()
        draft.details.checklist?[1].text = " First "
        draft.details.checklist?[2].text = "Second"
        draft.moveChecklistItem(id: second, before: first)
        draft.removeChecklistItem(id: blank)
        #expect(draft.hasChecklist && draft.details.checklist?.map(\.id) == [second, first])

        draft.selectedType = .book
        let book = try #require(draft.makeNote(defaultDate: now))
        #expect(book.details?.author == "Ada" && book.details?.mood == nil)
        #expect(book.details?.checklist?.map(\.text) == ["Second", "First"])
        #expect(draft.details.mood == .okay)

        draft.selectedType = .mood
        let mood = try #require(draft.makeNote(defaultDate: now))
        #expect(mood.details?.feelings == ["Calm"] && mood.details?.author == nil)
        draft.selectedType = .general
        let checklist = try #require(draft.makeNote(defaultDate: now))
        #expect(checklist.timelineTitle == "Checklist")
        draft.populate(from: checklist)
        #expect(draft.title.isEmpty && draft.makeNote(from: checklist, defaultDate: now) == checklist)
        draft.clear()
        #expect(draft.isEmpty && !draft.hasChecklist)
    }

    @Test func legacyContentSurvivesEditingWithDetails() throws {
        let draft = NoteDraftStore()
        let list = MockNote(occurredAt: now, type: .general, content: .list(title: "Pack", items: ["Shoes", "Coat"]))
        draft.populate(from: list)
        let opened = draft.snapshot
        draft.populate(from: list)
        #expect(draft.snapshot == opened)
        #expect(draft.details.checklist?.map(\.text) == ["Shoes", "Coat"])
        let saved = try #require(draft.makeNote(from: list, defaultDate: now))
        #expect(saved.content == .text(title: "Pack", body: []))
        #expect(saved.details?.checklist?.map(\.text) == ["Shoes", "Coat"])

        let unusual = MockNote(occurredAt: now, type: .general, content: .list(title: "Raw", items: [" tea "]))
        draft.populate(from: unusual)
        #expect(!draft.hasChecklist && draft.makeNote(from: unusual, defaultDate: now) == unusual)

        let stat = MockNote(occurredAt: now, type: .sleep, content: .stat(title: "Rest", value: "7h", sub: "Good"))
        draft.populate(from: stat)
        draft.details.sleepQuality = .fair
        #expect(draft.makeNote(from: stat, defaultDate: now)?.content == stat.content)
        draft.message = AttributedString("Woke up early")
        let edited = try #require(draft.makeNote(from: stat, defaultDate: now))
        #expect(edited.textBodyBlocks.count == 2)
        #expect(edited.timelineMessage == AttributedString("7h\nGood Woke up early"))
        #expect(edited.details?.sleepQuality == .fair)
    }

    @Test func logPresetsKeepSuggestedMealsCleanAndSaveable() throws {
        let calendar = Calendar(identifier: .gregorian)
        let draft = NoteDraftStore()
        let meals: [(Int, NoteDetails.Meal)] = [
            (10, .breakfast), (11, .lunch), (14, .lunch), (15, .snack),
            (17, .dinner), (21, .dinner), (22, .snack),
        ]
        for (hour, meal) in meals {
            let date = try #require(calendar.date(bySettingHour: hour, minute: 0, second: 0, of: now))
            draft.applyPreset(.log(.meal, now: date, calendar: calendar))
            #expect(draft.isEmpty && draft.canSave && draft.details.meal == meal)
            #expect(draft.makeNote(defaultDate: now)?.timelineTitle == meal.title)
            let opened = draft.snapshot
            draft.details.meal = nil
            #expect(draft.snapshot != opened && !draft.isEmpty && !draft.canSave)
        }
        draft.applyPreset(.log(.sleep))
        #expect(draft.details.sleepMinutes == nil && !draft.canSave)
        #expect(NoteDraftPreset.log(.general).navTitle == "New note")
        #expect(NoteDraftPreset.log(.book).navTitle == "Log book")
        #expect(NoteDraftPreset.log(.mood).navTitle == "Log mood")
        #expect(NoteDraftPreset.log(.workout, now: now, calendar: calendar) == .workout(now: now, calendar: calendar))
        #expect(NoteDraftPreset.log(.appointment).navTitle == NoteDraftPreset.reminder.navTitle)
    }

    @Test func repeatPresetsAndRecurrenceCarryOnlyReusableFields() throws {
        let item = NoteDetails.ChecklistItem(text: "Put away", isDone: true)
        let note = MockNote(
            occurredAt: now, type: .book, content: .text(title: "Read", body: [
                .paragraph(AttributedString("Yesterday")), .media(.init(kind: .image, data: Data([1]), aspectRatio: 1)),
            ]),
            background: .color(swatchId: "blue"), notificationOffsets: [60], repeatRule: .init(kind: .daily),
            tags: ["reading"], details: NoteDetails(
                mood: .good, feelings: ["Calm"], meal: .lunch, sleepMinutes: 400, sleepQuality: .fair,
                author: "Ada", pagesRead: 18, bookStatus: .reading, checklist: [item]
            )
        )
        let draft = NoteDraftStore()
        draft.applyPreset(.again(note))
        #expect(draft.selectedType == .book && draft.title == "Read" && draft.tags == ["reading"])
        #expect(!draft.isEmpty && draft.bodyIsEmpty && draft.occurredAt == nil && draft.background == nil)
        #expect(draft.notificationOffsets.isEmpty && draft.repeatRule == nil)
        #expect(draft.details.author == "Ada" && draft.details.bookStatus == .reading)
        #expect(draft.details.pagesRead == nil && draft.details.mood == nil)
        #expect(draft.details.checklist == [.init(id: item.id, text: item.text)])
        let next = try #require(note.nextOccurrence(now: now))
        #expect(next.details == NoteDetails(meal: .lunch, author: "Ada", checklist: [.init(id: item.id, text: item.text)]))
    }

    @Test func logTypesRankRecentUseAndKeepDefaultTies() {
        let notes = [
            logged("Daily", .pets, hoursAgo: 30), logged("Daily", .pets, hoursAgo: 10),
            logged("A meal", .meal, hoursAgo: 1), logged("Mood", .mood, hoursAgo: 1),
            logged("Old", .workout, hoursAgo: 61 * 24), logged("Future", .workout, hoursAgo: -1),
            logged("General", .general, hoursAgo: 3), logged("Media", .media, hoursAgo: 3),
        ]
        #expect(LogSuggestions.types(from: [], now: now) == [.mood, .meal, .workout, .sleep, .activity, .appointment, .book])
        #expect(LogSuggestions.types(from: notes, limit: 4, now: now) == [.pets, .mood, .meal, .appointment])
        #expect(!LogSuggestions.types(from: notes, limit: 99, now: now).contains(.general))
        #expect(!LogSuggestions.types(from: notes, limit: 99, now: now).contains(.media))
    }

    @Test func againRanksByFrequencyAndPicksTheNewestMatchingTitle() {
        let newestWalk = logged("  CAFÉ walk  ", .activity, hoursAgo: 6)
        let newestRecipe = logged("Oats", .recipe, hoursAgo: 1)
        var notes = [
            newestWalk, logged("cafe walk", .activity, hoursAgo: 48), logged("Café Walk", .activity, hoursAgo: 100),
            newestRecipe, logged("oats", .recipe, hoursAgo: 4), logged("oats", .general, hoursAgo: 5),
            logged("Old pair", .general, hoursAgo: 61 * 24), logged("Old pair", .general, hoursAgo: 3),
            logged("Duplicate", .general, hoursAgo: 3),
        ]
        notes.append(notes[notes.count - 1])
        let excludedTypes: [NoteType] = [.mood, .sleep, .media, .workout, .appointment]
        for type in excludedTypes {
            notes += [logged("Excluded type", type, hoursAgo: 3), logged("Excluded type", type, hoursAgo: 5)]
        }
        for title in ["", "Checklist", "PHOTO", "Video"] {
            notes += [logged(title, .general, hoursAgo: 3), logged(title, .general, hoursAgo: 5)]
        }
        var imported = logged("Health walk", .activity, hoursAgo: 2)
        imported.healthImportUUID = "health-id"
        var cancelled = logged("Rainy run", .activity, hoursAgo: 4)
        cancelled.cancelledAt = now
        notes += [imported, logged("Health walk", .activity, hoursAgo: 3)]
        notes += [cancelled, logged("Rainy run", .activity, hoursAgo: 1)]
        #expect(LogSuggestions.again(from: notes, now: now) == [newestWalk, newestRecipe])
        #expect(LogSuggestions.again(from: notes, limit: 1, now: now) == [newestWalk])
    }

    private func logged(_ title: String, _ type: NoteType, hoursAgo: Double) -> MockNote {
        MockNote(occurredAt: now - hoursAgo * 3600, type: type, content: .text(title: title))
    }

    @Test func librarySearchIncludesDetails() {
        let note = MockNote(
            occurredAt: now, type: .book, content: .text(title: "Reading"),
            details: NoteDetails(feelings: ["Curious"], author: "Márquez", pagesRead: 27, checklist: [.init(text: "Return copy")])
        )
        var filter = LibraryFilter()
        filter.query = "return curious marquez 27 pages"
        #expect(filter.results(in: [.init(note)]).notes == [note])
    }
}
