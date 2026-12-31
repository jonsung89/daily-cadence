import Foundation
import Testing
@testable import DailyCadence

struct NoteDraftStoreTests {

    private static func samplePayload() -> MediaPayload {
        MediaPayload(kind: .image, data: Data([0xFF, 0xD8, 0xFF]), aspectRatio: 1.5)
    }

    @Test func freshDraftStartsWithOneEmptyParagraph() {
        let store = NoteDraftStore()
        #expect(store.body.count == 1)
        #expect(store.body[0].isEmptyParagraph)
        #expect(store.isEmpty)
    }

    @Test func photosGoAfterTheLineWithTheCursor() {
        let store = NoteDraftStore()
        let text = TextBlock.paragraph("One\nTwo\nThree")
        store.body = [text]
        let below = store.insertMedia([Self.samplePayload(), Self.samplePayload()], at: .init(block: text.id, offset: 5))
        #expect(store.body.map(\.text?.text) == ["One\nTwo", nil, nil, "Three"])
        #expect(store.body.last?.id == below && store.body[0].id == text.id)
        #expect(store.mediaGroup(of: store.body[1].id).count == 2, "Picked together, laid out together")
        #expect(store.body.segments().count == 3)
    }

    @Test func aPhotoAtTheEndLeavesRoomToKeepWriting() {
        let store = NoteDraftStore()
        store.body = [.paragraph("typed")]
        store.insertMedia(Self.samplePayload())
        store.insertMedia(Self.samplePayload())
        #expect(store.body.map(\.isMedia) == [false, true, false, true, false]
            || store.body.map(\.isMedia) == [false, true, true, false])
        #expect(store.body.first?.text == "typed" && store.body.last?.isEmptyParagraph == true)
    }

    @Test func photosAfterAChecklistDontAddAnItem() {
        let store = NoteDraftStore()
        store.body = [.paragraph(RichText("Milk", lines: [.init(kind: .check)]))]
        store.insertMedia(Self.samplePayload())
        #expect(store.body.last?.text == RichText() && store.body.last?.text?.lines.contains { $0.kind == .check } == false)
    }

    @Test func fullWidthStartsAsWideAsTheNote() {
        let store = NoteDraftStore()
        store.insertMedia([Self.samplePayload(), Self.samplePayload()])
        let ids = store.body.filter(\.isMedia).map(\.id)
        store.setLayout(.full, forGroupOf: ids[0])
        let sizes = store.body.compactMap { if case .media(_, let size) = $0.kind { size } else { nil } }
        #expect(sizes == [.large, .large])
    }

    @Test func photoGroupsCanChange() {
        let store = NoteDraftStore()
        store.insertMedia([Self.samplePayload(), Self.samplePayload()])
        let ids = store.body.filter(\.isMedia).map(\.id)
        store.setLayout(.wrap, side: .left, forGroupOf: ids[1])
        store.setSize(.small, forGroupOf: ids[0])
        store.addMedia([Self.samplePayload()], toGroupOf: ids[0])
        let group = store.mediaGroup(of: ids[0])
        #expect(group.count == 3 && Set(group.map(\.placement)).count == 1)
        #expect(group.allSatisfy { $0.placement?.side == .left && $0.placement?.layout == .wrap })
        store.moveMedia(id: ids[0], to: 2)
        #expect(store.mediaGroup(of: ids[0]).map(\.id).last == ids[0])
        #expect(store.body.segments().count == 2, "Wrapped photos share a segment with the text below them")
        #expect(store.body.segments(wrapsText: false).count == 3)
    }

    @Test func undoTakesBackOneThingAtATime() {
        let store = NoteDraftStore()
        let id = store.body[0].id
        let start = Date.now
        for (index, text) in ["H", "Hi"].enumerated() {
            store.willChange(typingIn: id, now: start.addingTimeInterval(Double(index)))
            store.setText(RichText(text), of: id)
        }
        store.willChange(typingIn: id, now: start.addingTimeInterval(10))
        store.setText("Hi there", of: id)
        store.willChange()
        store.background = .color(swatchId: "x")
        store.undo()
        #expect(store.background == nil && store.body[0].text == "Hi there")
        store.undo()
        #expect(store.body[0].text == "Hi", "Letters typed together go together")
        store.undo()
        #expect(store.isEmpty && !store.canUndo)
        store.redo()
        #expect(store.body[0].text == "Hi" && store.canRedo)
        store.willChange()
        #expect(!store.canRedo, "A new change replaces what was undone")
    }

    @Test func oldChecklistsBecomeLinesOfText() throws {
        let note = MockNote(
            occurredAt: .now, type: .general, content: .text(title: "Pack", message: "For the trip"),
            details: NoteDetails(checklist: [.init(text: "Shoes", isDone: true), .init(text: "Coat")])
        )
        let store = NoteDraftStore()
        store.populate(from: note)
        let opened = store.snapshot
        store.populate(from: note)
        #expect(store.snapshot == opened)
        let saved = try #require(store.makeNote(from: note, defaultDate: .now))
        #expect(saved.details == nil && saved.timelineMessage == "For the trip\nShoes\nCoat")
        #expect(saved.textBodyBlocks[0].text?.lines.map(\.isChecked) == [false, true, false])
        let again = NoteDraftStore()
        again.applyPreset(.again(saved))
        #expect(again.body[0].text == RichText(items: [("Shoes", .init(kind: .check)), ("Coat", .init(kind: .check))]))
    }

    @Test func aNoteFromANewerVersionKeepsWhatThisOneCannotShow() {
        let unknown = TextBlock(kind: .unsupported(Data(#"{"kind":"map"}"#.utf8)))
        let note = MockNote(occurredAt: .now, type: .general, content: .text(title: "Trip", body: [.paragraph("Hi"), unknown]))
        let store = NoteDraftStore()
        store.populate(from: note)
        store.title = "Trip two"
        #expect(store.makeNote(from: note, defaultDate: .now)?.textBodyBlocks.contains(unknown) == true)
    }

    @Test func hasMediaReflectsBodyContents() {
        let store = NoteDraftStore()
        #expect(!store.hasMedia)
        store.body = [.paragraph("x")]
        #expect(!store.hasMedia)
        store.body.append(.media(Self.samplePayload(), size: .medium))
        #expect(store.hasMedia)
    }

    @Test func removeBlockKeepsTheOtherPhotosAndText() {
        let store = NoteDraftStore()
        let first = TextBlock.media(MediaPayload(kind: .image, data: Data([1]), aspectRatio: 1))
        let second = TextBlock.media(MediaPayload(kind: .image, data: Data([2]), aspectRatio: 1))
        let above = TextBlock.paragraph("Above")
        let below = TextBlock.paragraph("Below")
        store.body = [above, first, second, below]

        store.removeBlock(id: first.id)
        #expect(store.body == [above, second, below])
    }

    @Test func removeBlockRestoresEmptyParagraphIfBodyWouldBeEmpty() {
        let store = NoteDraftStore()
        let only = TextBlock.media(Self.samplePayload(), size: .medium)
        store.body = [only]
        store.removeBlock(id: only.id)
        #expect(store.body.count == 1)
        #expect(store.body[0].isEmptyParagraph,
                "Removing the last block must restore an empty paragraph so the editor still has a cursor target")
    }

    @Test func resizeMediaBlockUpdatesSize() {
        let store = NoteDraftStore()
        let m = TextBlock.media(Self.samplePayload(), size: .small)
        store.body = [m]
        store.resizeMediaBlock(id: m.id, to: .large)
        if case .media(_, let size) = store.body.first?.kind {
            #expect(size == .large)
        } else {
            Issue.record("Block should still be media after resize")
        }
    }

    @Test func resizeOnParagraphIsNoOp() {
        let store = NoteDraftStore()
        let p = TextBlock.paragraph("text")
        store.body = [p]
        store.resizeMediaBlock(id: p.id, to: .large)
        if case .paragraph = store.body.first?.kind {
            // OK — paragraph untouched.
        } else {
            Issue.record("Paragraph should not be replaced by a resize call")
        }
    }

    @Test func openingANoteWithPhotosLeavesRoomToTypeAroundThem() {
        let store = NoteDraftStore()
        let photo = TextBlock.media(Self.samplePayload())
        for body in [[photo], [.paragraph("a"), photo], [photo, .paragraph("a")]] as [[TextBlock]] {
            store.populate(from: MockNote(occurredAt: .now, type: .general, content: .text(title: "x", body: body)))
            #expect(store.body.map(\.isMedia) == [false, true, false])
            #expect(store.body[0].id != store.body[2].id)
        }
    }

    @Test func populateFromTextOnlyNoteSkipsTheInvariantPad() {
        // No media, no padding — keep the body lean. Otherwise text-only
        // edits would gain a phantom trailing paragraph that save() would
        // immediately strip.
        let store = NoteDraftStore()
        let savedNote = MockNote(
            occurredAt: Date(timeIntervalSince1970: 0),
            type: .general,
            content: .text(title: "Todo", body: [
                .paragraph("just text"),
            ])
        )
        store.populate(from: savedNote)
        #expect(store.body.count == 1)
        #expect(store.body[0].isParagraph)
    }

    @Test func clearResetsBodyToSingleEmptyParagraph() {
        let store = NoteDraftStore()
        store.body = [
            .paragraph("typed"),
            .media(Self.samplePayload(), size: .large),
        ]
        store.title = "title"
        store.clear()
        #expect(store.title.isEmpty)
        #expect(store.body.count == 1)
        #expect(store.body[0].isEmptyParagraph)
        #expect(store.isEmpty)
    }

    // MARK: - What gets saved

    private func text(_ note: MockNote?) -> (title: String, body: [String])? {
        guard case .text(let title, let blocks)? = note?.content else { return nil }
        return (title, blocks.compactMap {
            if case .paragraph(let text) = $0.kind { return text.text }
            return nil
        })
    }

    @Test func aNoteWithoutATitleTakesItsFirstLine() {
        let store = NoteDraftStore()
        #expect(!store.canSave && store.makeNote(defaultDate: .now) == nil)

        store.body = [.paragraph("Buy milk\nand eggs")]
        #expect(text(store.makeNote(defaultDate: .now))! == ("Buy milk", ["and eggs"]))

        store.body = [.paragraph("Just one line")]
        #expect(text(store.makeNote(defaultDate: .now))! == ("Just one line", []))

        let long = String(repeating: "word ", count: 40).trimmingCharacters(in: .whitespaces)
        store.body = [.paragraph(RichText(long))]
        let saved = text(store.makeNote(defaultDate: .now))!
        #expect(saved.title.isEmpty)
        let name = store.makeNote(defaultDate: .now)!.timelineTitle
        #expect(name.count <= 61 && name.hasSuffix("word…"))
        #expect(saved.body == [long], "A long paragraph stays whole")
    }

    @Test func aStyledFirstLineKeepsItsStyle() throws {
        let store = NoteDraftStore()
        let line = RichText("Call Mom", runs: [.init(start: 5, length: 3, look: .init(highlightId: NoteHighlight.sky.id))])
        store.body = [.paragraph(line)]
        let note = try #require(store.makeNote(defaultDate: .now))
        #expect(note.cardTitle.isEmpty && note.timelineTitle == "Call Mom" && note.textBodyBlocks.first?.text == line)
    }

    @Test func returnInTheTitleGoesOnToTheText() throws {
        let store = NoteDraftStore()
        let id = store.body[0].id
        #expect(store.breakTitle("Lake loop\n") == id)
        #expect(store.title == "Lake loop" && store.bodyIsEmpty)

        store.setText("Map", of: id)
        store.breakTitle("Lake\nloop")
        #expect(store.title == "Lake" && store.body[0].text == "loop\nMap")
    }

    @Test func olderNotesKeepTheirSecondLineOnTheTimeline() {
        let sleep = MockNote(occurredAt: .now, type: .sleep, content: .stat(title: "Slept", value: "7h 20m", sub: "Woke once"))
        #expect(sleep.timelineBlocks.first?.text == "7h 20m · Woke once")
        let meal = MockNote(occurredAt: .now, type: .meal, content: .list(title: "Breakfast", items: ["Oatmeal", "Coffee"]))
        #expect(meal.timelineBlocks.first?.text == "Oatmeal · Coffee")
    }

    @Test func aNoteFromAnIdeaTakesTheLookAndNotTheWords() throws {
        for idea in NoteIdea.all {
            let store = NoteDraftStore()
            store.applyPreset(idea.preset)
            #expect(!store.canSave && !store.hasMedia, "Nothing of \(idea.id) is saved without the person's own words")
            #expect(store.background == idea.note.background && store.titleStyle == idea.note.titleStyle)
            #expect(store.prompts?.lines.count == store.body[0].text?.lines.count, "Every line of \(idea.id) asks for something")
        }
        let trip = NoteDraftStore()
        let idea = try #require(NoteIdea.all.first { $0.id == "trip" })
        trip.applyPreset(idea.preset)
        trip.insertMedia(Self.samplePayload())
        let photo = try #require(trip.body.first { $0.isMedia })
        #expect(trip.placement(of: photo.id).layout == .grid)
        #expect(NoteIdea.all.allSatisfy { $0.id != "trip" || $0.note.textBodyBlocks.filter(\.isMedia).count == 4 })
    }

    @Test func thereAreSixIdeasForEveryTopic() throws {
        let ideas = NoteIdea.all
        #expect(Set(ideas.map(\.id)).count == 42)
        for topic in NoteIdea.Topic.allCases { #expect(ideas.count { $0.topic == topic } == 6) }
        for idea in ideas {
            if case .color(let id)? = idea.note.background { #expect(NoteDesignLibrary.shared.designs.contains { $0.id == id } || NoteDesignLibrary.shared.colors.contains { $0.id == id }, "\(id)") }
            if idea.topic == .reminders {
                #expect(try #require(idea.preset.occurredAt) > .now)
                #expect(idea.preset.repeatRule == idea.note.repeatRule)
            }
        }
        // Only photos, with nothing written on them.
        #expect(ideas.count { $0.note.isMediaNote } == 4)
        // The example's cover stays behind; how the card looks doesn't.
        let lamp = try #require(ideas.first { $0.id == "lamp" })
        #expect(lamp.note.details?.cover?.photo != nil && lamp.preset.details == NoteDetails(cardShows: .cover))
        let bins = NoteDraftStore()
        bins.applyPreset(try #require(ideas.first { $0.id == "bins" }).preset)
        #expect(bins.repeatRule?.kind == .weekly && !bins.notificationOffsets.isEmpty)
    }

    @Test func aPhotoAloneIsEnoughForANote() {
        let store = NoteDraftStore()
        store.insertMedia(MediaPayload(kind: .image, data: Data([1]), aspectRatio: 1))
        #expect(store.makeNote(defaultDate: .now)?.timelineTitle == "Photo")
    }

    @Test func clearingTheTitleKeepsOtherEdits() {
        let note = MockNote(occurredAt: .now, type: .general, content: .text(title: "Old", message: "Body"))
        let store = NoteDraftStore()
        store.populate(from: note)
        store.title = ""
        store.tags = ["new"]
        let saved = store.makeNote(from: note, defaultDate: .now)
        #expect(saved?.timelineTitle == "Body" && saved?.tags == ["new"])
    }

    @Test func editingKeepsWhatTheEditorDoesNotShow() {
        var note = MockNote(
            occurredAt: .now, type: .workout, content: .text(title: "Run"),
            recurredFromId: UUID(), healthImportUUID: "hk"
        )
        note.pinnedAt = .now
        note.unreadColumns = [.background]
        let store = NoteDraftStore()
        store.populate(from: note)
        #expect(store.makeNote(from: note, defaultDate: .now) == note, "Unchanged in, unchanged out")

        store.title = "Morning run"
        let saved = store.makeNote(from: note, defaultDate: .now)!
        #expect(saved.healthImportUUID == "hk" && saved.recurredFromId == note.recurredFromId)
        #expect(saved.pinnedAt == note.pinnedAt && saved.unreadColumns == [.background])
    }

    @Test func retitlingAStatKeepsItsValue() {
        let note = MockNote(occurredAt: .now, type: .sleep, content: .stat(title: "Sleep", value: "7h", sub: "ok"))
        let store = NoteDraftStore()
        store.populate(from: note)
        store.title = "Slept"
        #expect(store.makeNote(from: note, defaultDate: .now)?.content == .stat(title: "Slept", value: "7h", sub: "ok"))
    }

    @Test func openingANoteIsNotAChange() {
        // Photos get padding paragraphs, and stats have no body. Neither is
        // an edit worth a "Discard changes?".
        let photo = MockNote(occurredAt: .now, type: .general, content: .text(title: "Trip", body: [
            .media(MediaPayload(kind: .image, data: Data([1]), aspectRatio: 1)),
        ]))
        let store = NoteDraftStore()
        store.populate(from: photo)
        let opened = store.snapshot
        let first = store.body[0].id
        store.setText("  \n", of: first)
        #expect(store.snapshot == opened)
        store.setText("Words", of: first)
        #expect(store.snapshot != opened)
    }

    @Test func textAroundARemovedPhotoJoins() {
        let store = NoteDraftStore()
        let photo = TextBlock.media(Self.samplePayload())
        store.body = [.paragraph("Above"), photo, .paragraph("Below")]
        store.removeBlock(id: photo.id)
        #expect(store.body.map(\.text?.text) == ["Above\nBelow"])
    }

    @Test func alertsTurnedOffOnAnUpcomingNoteStayOff() {
        let store = NoteDraftStore()
        store.populate(from: MockNote(
            occurredAt: .now.addingTimeInterval(86_400), type: .appointment, content: .text(title: "Quiet")
        ))
        #expect(store.userEditedOffsets, "Otherwise just opening the note would suggest alerts again")
    }

    @Test func reschedulingADoneReminderReopensIt() {
        var note = MockNote(
            occurredAt: .now.addingTimeInterval(-3600), type: .appointment,
            content: .text(title: "Dentist"), notificationOffsets: [60]
        )
        note.cancelledAt = .now
        let store = NoteDraftStore()
        store.populate(from: note)
        store.title = "Dentist, Dr. Lee"
        #expect(store.makeNote(from: note, defaultDate: .now)?.cancelledAt != nil, "Renaming doesn't reopen it")
        store.occurredAt = .now.addingTimeInterval(86_400)
        #expect(store.makeNote(from: note, defaultDate: .now)?.cancelledAt == nil)
    }

    @Test func aDraftWithOnlyATagIsNotEmpty() {
        let store = NoteDraftStore()
        store.tags = ["gym"]
        #expect(!store.isEmpty, "Cancel must ask before throwing it away")
        store.clear()
        store.notificationOffsets = [60, 0]  // suggested, not chosen
        #expect(store.isEmpty)
    }
}

/// The weight and distance fields show rounded numbers.
struct WorkoutNumberFieldTests {
    @Test func formatsWithoutTrailingZeros() {
        let us = Locale(identifier: "en_US")
        #expect(WorkoutNumberField.format(225.0000001, fractionDigits: 1, locale: us) == "225")
        #expect(WorkoutNumberField.format(102.5, fractionDigits: 1, locale: us) == "102.5")
        #expect(WorkoutNumberField.format(1050, fractionDigits: 1, locale: us) == "1050")
        #expect(WorkoutNumberField.format(3.11, fractionDigits: 2, locale: us) == "3.11")
        #expect(WorkoutNumberField.format(nil, fractionDigits: 1) == "")
    }

    @Test func readsBackWhatItShowsInCommaLocales() {
        let shown = WorkoutNumberField.format(102.5, fractionDigits: 1, locale: Locale(identifier: "de_DE"))
        #expect(shown == "102,5" && WorkoutNumberField.parse(shown) == 102.5)
    }
}
