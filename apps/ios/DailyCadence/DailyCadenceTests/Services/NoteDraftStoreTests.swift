import Foundation
import Testing
@testable import DailyCadence

/// Phase E.5.18 — `NoteDraftStore`'s block-list helpers (insertMedia,
/// removeBlock, resizeMediaBlock, updateParagraph) and the
/// single-paragraph compatibility bridge (`message` accessor).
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

    @Test func messageBridgeReadsFirstParagraph() {
        let store = NoteDraftStore()
        store.body = [
            .paragraph(AttributedString("hello")),
            .media(Self.samplePayload(), size: .medium),
        ]
        #expect(String(store.message.characters) == "hello")
    }

    @Test func messageBridgeWritesIntoFirstParagraph() {
        let store = NoteDraftStore()
        store.body = [
            .paragraph(AttributedString("old")),
            .media(Self.samplePayload(), size: .small),
        ]
        store.message = AttributedString("new")
        if case .paragraph(let text) = store.body.first?.kind {
            #expect(String(text.characters) == "new")
        } else {
            Issue.record("First block should remain a paragraph after message bridge write")
        }
        // Media block beneath should be untouched.
        #expect(store.body.count == 2)
        #expect(store.body[1].isMedia)
    }

    @Test func messageBridgePrependsParagraphIfNoneExists() {
        // Body that starts with media (no paragraph) — writing through
        // the bridge prepends a fresh paragraph rather than silently
        // overwriting the media block.
        let store = NoteDraftStore()
        store.body = [.media(Self.samplePayload(), size: .large)]
        store.message = AttributedString("typed")
        #expect(store.body.count == 2)
        #expect(store.body[0].isParagraph)
        #expect(store.body[1].isMedia)
    }

    @Test func insertMediaPlacesBeforeTrailingParagraphAndPreservesIt() {
        // Phase E.5.18a — insertMedia maintains the structural invariant
        // [firstP?, media*, trailingParagraph]. Inserting before an
        // existing trailing paragraph keeps it as the trailer (so the
        // trailer TextEditor stays anchored to a stable block).
        let store = NoteDraftStore()
        let intro = TextBlock.paragraph(AttributedString("intro"))
        let trailer = TextBlock.paragraph(AttributedString("outro"))
        store.body = [intro, trailer]

        let returned = store.insertMedia(Self.samplePayload(), size: .medium)
        #expect(store.body.count == 3)
        #expect(store.body[0].id == intro.id)
        #expect(store.body[1].isMedia)
        #expect(store.body[2].id == trailer.id)
        #expect(returned == trailer.id,
                "insertMedia returns the existing trailer id when one already exists")
    }

    @Test func insertMediaIntoMediaOnlyBodyEnsuresLeadingAndTrailingParagraphs() {
        // Defensive — body contains only media (shouldn't happen with
        // the invariant in place, but the helper still recovers).
        // Phase E.5.18b: leading paragraph is prepended too so the
        // messageEditor has a binding target.
        let store = NoteDraftStore()
        store.body = [.media(Self.samplePayload(), size: .small)]
        let trailing = store.insertMedia(Self.samplePayload(), size: .small)
        // Expect: [paragraph, originalMedia, newMedia, paragraph]
        #expect(store.body.count == 4)
        #expect(store.body[0].isEmptyParagraph)
        #expect(store.body[1].isMedia)
        #expect(store.body[2].isMedia)
        #expect(store.body[3].id == trailing)
        #expect(store.body[3].isEmptyParagraph)
    }

    @Test func insertMediaIntoSingleParagraphBodyAddsDistinctTrailingParagraph() {
        // Phase E.5.18b regression: typing into the messageEditor then
        // tapping +image used to produce [media, paragraph(text)] —
        // both message and trailer accessors then resolved to the same
        // block, causing the trailerEditor to mirror the messageEditor's
        // text. Fix: insertMedia ensures a DISTINCT trailing paragraph.
        let store = NoteDraftStore()
        let typed = TextBlock.paragraph(AttributedString("my snack for today"))
        store.body = [typed]

        let trailingId = store.insertMedia(Self.samplePayload(), size: .medium)
        // Expect: [typed, media, freshTrailingParagraph]
        #expect(store.body.count == 3)
        #expect(store.body[0].id == typed.id, "Typed paragraph stays as the leading block")
        #expect(store.body[1].isMedia)
        #expect(store.body[2].id == trailingId)
        #expect(store.body[2].id != typed.id,
                "Trailing paragraph must be distinct from the leading paragraph (duplicate-text bug)")
        #expect(store.body[2].isEmptyParagraph)

        // The bridges must point to different blocks now — no duplicate.
        #expect(String(store.message.characters) == "my snack for today")
        #expect(String(store.trailerMessage.characters) == "")
    }

    @Test func multipleInsertsKeepSingleTrailingParagraph() {
        // Two consecutive insertions should still produce
        // [firstP, media1, media2, trailerP] — not a paragraph between
        // the media blocks.
        let store = NoteDraftStore()
        let intro = TextBlock.paragraph(AttributedString("intro"))
        let trailer = TextBlock.paragraph()
        store.body = [intro, trailer]

        store.insertMedia(Self.samplePayload(), size: .medium)
        store.insertMedia(Self.samplePayload(), size: .large)

        // Expect: [intro, media1, media2, trailer]
        #expect(store.body.count == 4)
        #expect(store.body[0].id == intro.id)
        #expect(store.body[1].isMedia)
        #expect(store.body[2].isMedia)
        #expect(store.body[3].id == trailer.id)
    }

    @Test func trailerMessageReadsLastParagraph() {
        let store = NoteDraftStore()
        store.body = [
            .paragraph(AttributedString("first")),
            .media(Self.samplePayload(), size: .medium),
            .paragraph(AttributedString("last")),
        ]
        #expect(String(store.trailerMessage.characters) == "last")
    }

    @Test func trailerMessageWritesLastParagraph() {
        let store = NoteDraftStore()
        let trailer = TextBlock.paragraph(AttributedString(""))
        store.body = [
            .paragraph(AttributedString("first")),
            .media(Self.samplePayload(), size: .medium),
            trailer,
        ]
        store.trailerMessage = AttributedString("after image")
        if case .paragraph(let text) = store.body.last?.kind {
            #expect(String(text.characters) == "after image")
        } else {
            Issue.record("Last block should still be a paragraph")
        }
    }

    @Test func hasMediaReflectsBodyContents() {
        let store = NoteDraftStore()
        #expect(!store.hasMedia)
        store.body = [.paragraph(AttributedString("x"))]
        #expect(!store.hasMedia)
        store.body.append(.media(Self.samplePayload(), size: .medium))
        #expect(store.hasMedia)
    }

    @Test func removeBlockKeepsTheOtherPhotosAndText() {
        let store = NoteDraftStore()
        let first = TextBlock.media(MediaPayload(kind: .image, data: Data([1]), aspectRatio: 1))
        let second = TextBlock.media(MediaPayload(kind: .image, data: Data([2]), aspectRatio: 1))
        let above = TextBlock.paragraph(AttributedString("Above"))
        let below = TextBlock.paragraph(AttributedString("Below"))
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
        let p = TextBlock.paragraph(AttributedString("text"))
        store.body = [p]
        store.resizeMediaBlock(id: p.id, to: .large)
        if case .paragraph = store.body.first?.kind {
            // OK — paragraph untouched.
        } else {
            Issue.record("Paragraph should not be replaced by a resize call")
        }
    }

    @Test func updateParagraphMutatesText() {
        let store = NoteDraftStore()
        let p = TextBlock.paragraph(AttributedString("first"))
        store.body = [p]
        store.updateParagraph(id: p.id, to: AttributedString("second"))
        if case .paragraph(let text) = store.body.first?.kind {
            #expect(String(text.characters) == "second")
        } else {
            Issue.record("Block should still be paragraph after updateParagraph")
        }
    }

    @Test func populateFromNoteWithMediaButNoTrailingParagraphPadsTheInvariant() {
        // Phase F.1.2.bug-fix — regression of E.5.18b for the edit-mode
        // path. `save()` strips empty trailing paragraphs from the body
        // before persistence (so cards don't carry phantom blank rows).
        // When the user later edits that saved note, populate() loads
        // body = [paragraph("intro"), media] — no trailer. Without the
        // invariant pad, message.get and trailerMessage.get both resolve
        // to the same single paragraph and the trailerEditor mirrors the
        // messageEditor's text in the editor UI.
        let store = NoteDraftStore()
        let intro = TextBlock.paragraph(AttributedString("DailyCadence: notes"))
        let savedNote = MockNote(
            occurredAt: Date(timeIntervalSince1970: 0),
            type: .general,
            content: .text(title: "Todo", body: [
                intro,
                .media(Self.samplePayload(), size: .medium),
            ])
        )
        store.populate(from: savedNote)

        // Body must end with a DISTINCT trailing paragraph so the two
        // editors bind to different blocks.
        #expect(store.body.count == 3, "Loaded body should be padded to [intro, media, trailingP]")
        #expect(store.body[0].id == intro.id, "Leading paragraph preserved")
        #expect(store.body[1].isMedia)
        #expect(store.body[2].isParagraph)
        #expect(store.body[2].id != intro.id, "Trailing paragraph must be a fresh distinct block")
        #expect(store.body[2].isEmptyParagraph)

        // The bridges resolve to different paragraphs — no duplication.
        #expect(String(store.message.characters) == "DailyCadence: notes")
        #expect(String(store.trailerMessage.characters) == "")
    }

    @Test func populateFromNoteWithMediaButNoLeadingParagraphPadsBoth() {
        // Defensive — if a saved body somehow has shape [media, paragraph]
        // (no leading paragraph), populate must prepend one too. The
        // bridges would otherwise both resolve to the same trailing
        // paragraph (the only paragraph in the body).
        let store = NoteDraftStore()
        let savedNote = MockNote(
            occurredAt: Date(timeIntervalSince1970: 0),
            type: .general,
            content: .text(title: "Todo", body: [
                .media(Self.samplePayload(), size: .medium),
                .paragraph(AttributedString("after image")),
            ])
        )
        store.populate(from: savedNote)

        // Expect: [freshLeadingP, media, "after image"]
        #expect(store.body.count == 3)
        #expect(store.body[0].isParagraph)
        #expect(store.body[0].isEmptyParagraph)
        #expect(store.body[1].isMedia)
        #expect(store.body[2].isParagraph)
        #expect(String(store.message.characters) == "")
        #expect(String(store.trailerMessage.characters) == "after image")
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
                .paragraph(AttributedString("just text")),
            ])
        )
        store.populate(from: savedNote)
        #expect(store.body.count == 1)
        #expect(store.body[0].isParagraph)
    }

    @Test func clearResetsBodyToSingleEmptyParagraph() {
        let store = NoteDraftStore()
        store.body = [
            .paragraph(AttributedString("typed")),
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
            if case .paragraph(let text) = $0.kind { return String(text.characters) }
            return nil
        })
    }

    @Test func aNoteWithoutATitleTakesItsFirstLine() {
        let store = NoteDraftStore()
        #expect(!store.canSave && store.makeNote(defaultDate: .now) == nil)

        store.message = AttributedString("Buy milk\nand eggs")
        #expect(text(store.makeNote(defaultDate: .now))! == ("Buy milk", ["and eggs"]))

        store.message = AttributedString("Just one line")
        #expect(text(store.makeNote(defaultDate: .now))! == ("Just one line", []))

        let long = String(repeating: "word ", count: 40).trimmingCharacters(in: .whitespaces)
        store.message = AttributedString(long)
        let saved = text(store.makeNote(defaultDate: .now))!
        #expect(saved.title.count <= 61 && saved.title.hasSuffix("word…"))
        #expect(saved.body == [long], "A long paragraph stays whole")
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
        store.message = AttributedString("  \n")
        #expect(store.snapshot == opened)
        store.message = AttributedString("Words")
        #expect(store.snapshot != opened)
    }

    @Test func textUnderARemovedPhotoStaysEditable() {
        let store = NoteDraftStore()
        store.message = AttributedString("Above")
        store.insertMedia(MediaPayload(kind: .image, data: Data([1]), aspectRatio: 1))
        store.trailerMessage = AttributedString("Below")
        let photo = store.body.first(where: \.isMedia)!
        store.removeBlock(id: photo.id)
        #expect(String(store.message.characters) == "Above\nBelow", "The one text field left must show all the text")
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
