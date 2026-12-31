import Foundation

/// An example note to start from. It's never kept with the real ones.
struct NoteIdea: Identifiable, Hashable {
    enum Topic: String, CaseIterable, Identifiable {
        case everyday, home, food, trips, health

        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    let id: String
    let topic: Topic
    let note: MockNote
    /// What the new note asks for, in place of the example's words.
    let prompts: NoteDraftStore.Prompts

    /// The look and layout of the example, without its words or photos.
    var preset: NoteDraftPreset {
        var body: [TextBlock] = []
        if let text = note.textBodyBlocks.first(where: \.isParagraph)?.text {
            let lines = text.unchecked.lines
            body = [.paragraph(RichText(String(repeating: "\n", count: lines.count - 1), lines: lines))]
        }
        return NoteDraftPreset(
            noteType: note.type, occurredAt: nil, titleSeed: nil, navTitle: "New note",
            look: .init(body: body.isEmpty ? [.paragraph()] : body, background: note.background,
                        titleStyle: note.titleStyle, prompts: prompts)
        )
    }
}

extension NoteIdea {
    /// In the order they're shown.
    static let all: [NoteIdea] = [
        idea("garden", .home, .activity, "Plant in March",
             [("Sweet peas", .check(true)), ("Dahlias", .check()), ("Basil", .check())], background: "design.flowers",
             asks: "What are you planting?", "First thing", "Another", "One more"),
        idea("cats", .home, .pets, "Vet at 3:30", [("Both of them. Bring treats.", .init())], background: "design.kittens",
             asks: "What's happening?", "Anything to remember"),
        idea("trip", .trips, .activity, "Cabin weekend", [("Four photos and one line.", .init())], font: "playfair",
             photos: ["ridge", "lake", "cabin", "mug"], layout: .grid, background: "soft.peach",
             asks: "Where did you go?", "Add a few photos and a line about it"),
        idea("good", .everyday, .mood, "Three good things",
             [("Warm bread", .number), ("A long call with Sam", .number), ("Home before dark", .number)],
             background: "design.rainbow", asks: "Three good things", "The first one", "Another", "One more"),
        idea("pasta", .food, .recipe, "Lemon pasta",
             [("Zest two lemons", .bullet), ("Save a cup of pasta water", .bullet)], background: "design.lemons",
             asks: "What are you making?", "First step", "Then"),
        idea("run", .health, .workout, "Trail run", [("8.2 km before the rain", .init())], bold: 6, background: "design.trail",
             asks: "What did you do?", "How far, or how it felt"),
        idea("call", .home, .general, nil, [("Call Mom about the photo albums before Friday", .init())],
             look: .init(fontId: "noteworthy", size: 19), highlight: "photo albums", background: "design.lined",
             asks: nil, "What do you need to remember?"),
        idea("sleep", .health, .sleep, "7h 50m", [("Out before ten.", .init())], look: .init(isItalic: true),
             background: "design.night", asks: "How long did you sleep?", "How was it?"),
        idea("pack", .trips, .activity, "Pack for the coast",
             [("Rain jacket", .check(true)), ("Book", .check(true)), ("Sunscreen", .check())], background: "design.sea",
             asks: "What are you packing for?", "First thing", "Another", "One more"),
        idea("year", .everyday, .milestone, "One year here", [("Same keys, better curtains.", .init())], font: "playfair",
             background: "design.confetti", asks: "What are you marking?", "What you want to remember about it"),
        idea("coffee", .food, .meal, "Sunday coffee", [("The place on the corner. Get the oat one.", .init())],
             photos: ["mug"], layout: .full, background: "soft.sand",
             asks: "Where did you go?", "Add a photo and what to order next time"),
        idea("book", .everyday, .book, "Chapter nine", [("The part with the lighthouse. Read it twice.", .init())],
             font: "playfair", background: "soft.sage", asks: "What are you reading?", "A part you liked"),
    ]

    /// For someone's first day.
    static let starters = ["garden", "trip", "good", "cats"].compactMap { id in all.first { $0.id == id } }

    private static func idea(
        _ id: String, _ topic: Topic, _ type: NoteType, _ title: String?, _ lines: [(text: String, line: RichText.Line)],
        font: String? = nil, bold: Int = 0, look: RichText.Look = .plain, highlight: String? = nil,
        photos: [String] = [], layout: MediaPlacement.Layout? = nil, background: String,
        asks title2: String?, _ prompts: String...
    ) -> NoteIdea {
        let plain = RichText(items: lines)
        var runs: [RichText.Run] = []
        if look != .plain { runs.append(.init(start: 0, length: plain.length, look: look)) }
        if bold > 0 { runs.append(.init(start: 0, length: bold, look: .init(isBold: true))) }
        if let highlight, let range = plain.text.range(of: highlight) {
            var marked = look
            marked.highlightId = NoteHighlight.blush.id
            let start = plain.text.utf16.distance(from: plain.text.startIndex, to: range.lowerBound)
            let end = start + highlight.utf16.count
            runs = [.init(start: 0, length: start, look: look), .init(start: start, length: end - start, look: marked),
                    .init(start: end, length: plain.length - end, look: look)]
        }
        let placement = layout.map { MediaPlacement(group: UUID(), layout: $0) }
        let media = photos.compactMap { photo in
            samplePhoto(photo).map { TextBlock.media($0, size: .large, placement: placement) }
        }
        return NoteIdea(
            id: id, topic: topic,
            note: MockNote(
                occurredAt: nil, type: type,
                content: .text(title: title ?? "", body: media + [.paragraph(RichText(plain.text, lines: plain.lines, runs: runs))]),
                background: .color(swatchId: background), titleStyle: font.map { TextStyle(fontId: $0, colorId: nil) }
            ),
            prompts: .init(title: title2, lines: prompts, look: look == .plain ? nil : look, photoLayout: layout)
        )
    }

    private static func samplePhoto(_ name: String) -> MediaPayload? {
        guard let url = Bundle.main.url(forResource: "idea-\(name)", withExtension: "jpg"),
              let data = try? Data(contentsOf: url) else { return nil }
        return MediaPayload(kind: .image, data: data, aspectRatio: 1)
    }
}

private extension RichText.Line {
    static let bullet = RichText.Line(kind: .bullet)
    static let number = RichText.Line(kind: .number)
    static func check(_ isChecked: Bool = false) -> RichText.Line { .init(kind: .check, isChecked: isChecked) }
}
