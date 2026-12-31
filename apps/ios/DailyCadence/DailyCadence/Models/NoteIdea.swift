import UIKit

/// An example note to start from. It's never kept with the real ones.
struct NoteIdea: Identifiable, Hashable {
    enum Topic: String, CaseIterable, Identifiable {
        case everyday, home, food, trips, health, books, reminders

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
            noteType: note.type == .media ? .general : note.type, occurredAt: note.occurredAt, titleSeed: nil,
            navTitle: note.type == .reminder ? "New reminder" : "New note",
            // Which way round a book's card is, for the book they pick.
            details: note.details?.cardShows.map { NoteDetails(cardShows: $0) }, repeatRule: note.repeatRule,
            look: .init(body: body.isEmpty ? [.paragraph()] : body, background: note.background,
                        titleStyle: note.titleStyle, prompts: prompts)
        )
    }
}

extension NoteIdea {
    /// In the order they're shown. Reminders are always for a day to come, so
    /// they're made again each day.
    static var all: [NoteIdea] {
        let today = Calendar.current.startOfDay(for: .now)
        if made.day != today { made = (today, make(now: .now)) }
        return made.ideas
    }

    private static var made: (day: Date, ideas: [NoteIdea]) = (.distantPast, [])

    private static func make(now: Date) -> [NoteIdea] {
        everyday + home + food + trips + health + books + reminders(now: now)
    }

    private static let everyday = [
        idea("good", .everyday, .mood, "Three good things",
             [("Warm bread", .number), ("A long call with Sam", .number), ("Home before dark", .number)],
             background: "design.rainbow", asks: "Three good things", "The first one", "Another", "One more"),
        picture("sunset", .everyday, "Add a photo you like"),
        idea("skies", .everyday, .general, "A week of skies", [("Same window, every day.", .init())],
             photos: ["dawn", "noon", "rain", "night"], layout: .scroll, background: "soft.linen",
             asks: "What are you keeping track of?", "Add a photo each day"),
        idea("year", .everyday, .milestone, "One year here", [("Same keys, better curtains.", .init())], font: "playfair",
             background: "design.confetti", asks: "What are you marking?", "What you want to remember about it"),
        idea("said", .everyday, .general, nil, [("“The moon followed us home.” Theo, age 4", .init())],
             look: handwriting, background: "design.lined", asks: nil, "What did they say?"),
        idea("letter", .everyday, .general, "Dear next year", [("I hope you kept the plants alive.", .init())], font: "playfair",
             background: "design.clouds", asks: "Who is it to?", "What do you want to tell them?"),
    ]

    private static let home = [
        idea("garden", .home, .activity, "Plant in March",
             [("Sweet peas", .check(true)), ("Dahlias", .check()), ("Basil", .check())], background: "design.flowers",
             asks: "What are you planting?", "First thing", "Another", "One more"),
        idea("cats", .home, .pets, "Vet at 3:30", [("Both of them. Bring treats.", .init())], background: "design.kittens",
             asks: "What's happening?", "Anything to remember"),
        idea("room", .home, .activity, "The spare room", [("Before and after. Two weekends.", .init())],
             photos: ["before", "after"], layout: .grid, background: "soft.mint",
             asks: "What did you change?", "Add a photo from before and one from after"),
        picture("plant", .home, "Add a photo from around the house"),
        idea("paint", .home, .general, "Hall paint", [("Third one down. Looks best in the morning.", .init())],
             photos: ["paint"], layout: .wrap, background: "soft.white",
             asks: "What are you choosing?", "Add a photo, and which one you like"),
        idea("saturday", .home, .activity, "Saturday",
             [("Fix the gate", .check(true)), ("Wash the rugs", .check()), ("Hang the mirror", .check())], background: "design.gingham",
             asks: "What's the list for?", "First thing", "Another", "One more"),
    ]

    private static let food = [
        idea("soup", .food, .recipe, "Tomato soup",
             [("6 ripe tomatoes", .check()), ("1 onion", .check()), ("Basil", .check()), ("Roast 40 minutes", .number), ("Blend, then taste", .number)],
             photos: ["soup"], layout: .full, background: "soft.white",
             asks: "What are you making?", "First ingredient", "Another", "One more", "First step", "Then"),
        idea("pancakes", .food, .recipe, "Sunday pancakes",
             [("Mix, leave it lumpy", .number), ("Flip when it bubbles", .number), ("Stack them high", .number)],
             photos: ["batter", "pan", "stack"], layout: .scroll, background: "soft.butter",
             asks: "What are you making?", "First step, with a photo", "Then", "And last"),
        picture("ramen", .food, "Add a photo of what you ate"),
        idea("pasta", .food, .recipe, "Lemon pasta",
             [("Zest two lemons", .bullet), ("Save a cup of pasta water", .bullet)], background: "design.lemons",
             asks: "What are you making?", "First step", "Then"),
        idea("groceries", .food, .general, "Groceries",
             [("Eggs", .check(true)), ("Oat milk", .check(true)), ("Limes", .check()), ("Rice", .check())], background: "design.dots",
             asks: "What's the list for?", "First thing", "Another", "Another", "One more"),
        idea("coffee", .food, .meal, "Sunday coffee", [("The place on the corner. Get the oat one.", .init())],
             photos: ["mug"], layout: .full, background: "soft.sand",
             asks: "Where did you go?", "Add a photo and what to order next time"),
    ]

    private static let trips = [
        idea("trip", .trips, .activity, "Cabin weekend", [("Four photos and one line.", .init())], font: "playfair",
             photos: ["ridge", "lake", "cabin", "mug"], layout: .grid, background: "soft.peach",
             asks: "Where did you go?", "Add a few photos and a line about it"),
        idea("pack", .trips, .activity, "Pack for the coast",
             [("Rain jacket", .check(true)), ("Book", .check(true)), ("Sunscreen", .check())], background: "design.sea",
             asks: "What are you packing for?", "First thing", "Another", "One more"),
        idea("days", .trips, .activity, "Three days away", [("We stayed for the last boat.", .init())], font: "playfair",
             photos: ["harbor", "beach", "road"], layout: .scroll, background: "soft.sky",
             asks: "Where did you go?", "Add photos from each day"),
        picture("beach", .trips, "Add a photo from the trip"),
        idea("ate", .trips, .meal, "Best thing we ate", [("The blue cart by the pier. Go early.", .init())],
             photos: ["tacos"], layout: .wrap, background: "soft.white",
             asks: "What was it?", "Add a photo, and where to find it"),
        idea("dayone", .trips, .activity, "Day one",
             [("Drop the bags", .number), ("Walk the old town", .number), ("Dinner at 7", .number)], background: "design.hills",
             asks: "Which day is it?", "First", "Then", "And after that"),
    ]

    private static let health = [
        idea("run", .health, .workout, "Trail run", [("8.2 km before the rain", .init())], bold: 6, background: "design.trail",
             asks: "What did you do?", "How far, or how it felt"),
        idea("sleep", .health, .sleep, "7h 50m", [("Out before ten.", .init())], look: .init(isItalic: true),
             background: "design.night", asks: "How long did you sleep?", "How was it?"),
        idea("legs", .health, .workout, "Leg day",
             [("Squat 5 × 5", .bullet), ("Lunges 3 × 12", .bullet), ("Calf raises", .bullet)], background: "soft.peach",
             asks: "What did you train?", "First exercise", "Another", "One more"),
        idea("walks", .health, .activity, "Morning walks", [("Four this week.", .init())],
             photos: ["path", "dawn", "road"], layout: .scroll, background: "soft.sage",
             asks: "What do you want to keep up?", "Add a photo from each one"),
        idea("yoga", .health, .workout, "Yoga", [("Twenty minutes. Back feels better.", .init())],
             photos: ["mat"], layout: .wrap, background: "soft.lavender", asks: "What did you do?", "How long, and how it felt"),
        idea("doctor", .health, .appointment, "Ask Dr. Lee",
             [("Is the knee okay to run on?", .bullet), ("New vitamins", .bullet)], background: "design.lined",
             asks: "Who are you seeing?", "First question", "Another"),
    ]

    private static let books = [
        idea("moth", .books, .book, "Moth Season", [("Couldn’t put it down.", .init())], background: "soft.white",
             book: ("moth", "Idris Hale", nil), asks: "What did you read?", "What did you think?"),
        idea("lamp", .books, .book, "Late Lamp", [("", .init())], background: "soft.lavender",
             book: ("lamp", "R. M. Sato", .cover), asks: "What are you reading?", "The card shows only the cover"),
        idea("book", .books, .book, "Chapter nine", [("The part with the lighthouse. Read it twice.", .init())],
             font: "playfair", background: "soft.sage", asks: "What are you reading?", "A part you liked"),
        idea("next", .books, .book, "To read next",
             [("Low Tide", .check(true)), ("Late Lamp", .check()), ("The Salt Road", .check())], background: "design.leaves",
             asks: "What's the list for?", "First book", "Another", "One more"),
        idea("quote", .books, .book, nil, [("“Nobody owns the tide.” Page 88", .init())],
             look: handwriting, background: "design.lined", asks: nil, "A line you want to keep"),
        idea("bear", .books, .book, "Bear Walks Home", [("Third time this week.", .init())], background: "soft.butter",
             book: ("bear", "Pia Rosen", nil), asks: "What did you read together?", "How did they like it?"),
    ]

    private static func reminders(now: Date) -> [NoteIdea] {
        func next(_ hour: Int, _ minute: Int = 0, weekday: Int? = nil, month: Int? = nil, day: Int? = nil) -> Date {
            // From tomorrow, so none of them is over before it's saved.
            let start = Calendar.current.dateInterval(of: .day, for: now)?.end ?? now
            let time = DateComponents(month: month, day: day, hour: hour, minute: minute, weekday: weekday)
            return Calendar.current.nextDate(after: start, matching: time, matchingPolicy: .nextTime) ?? now.addingTimeInterval(86_400)
        }
        return [
            idea("call", .reminders, .reminder, nil, [("Call Mom about the photo albums", .init())], look: handwriting,
                 background: "design.lined", at: next(18, weekday: 6), asks: nil, "What do you need to remember?"),
            idea("water", .reminders, .reminder, "Water the plants", [("Not the cactus.", .init())], background: "design.leaves",
                 at: next(9, weekday: 1), every: .weekly, asks: "What do you need to remember?", "Anything to know about it"),
            idea("passport", .reminders, .reminder, "Renew passport", [("Photos", .check()), ("Old passport", .check())],
                 background: "soft.sky", at: next(9, month: 3, day: 1), asks: "What's due?", "What to bring", "Another"),
            idea("birthday", .reminders, .milestone, "Sam’s birthday", [("Likes the lemon cake.", .init())], background: "design.confetti",
                 at: next(9, month: 5, day: 12), every: .yearly, asks: "Whose day is it?", "What they'd like"),
            idea("bins", .reminders, .reminder, "Bins out", [("Recycling this week too.", .init())], background: "design.gingham",
                 at: next(20, weekday: 3), every: .weekly, asks: "What do you need to remember?", "Anything to know about it"),
            idea("dentist", .reminders, .appointment, "Dentist", [("Ask about the night guard.", .init())], background: "design.hills",
                 at: next(14, 30, weekday: 5), asks: "Where do you need to be?", "What to ask or bring"),
        ]
    }

    private static let handwriting = RichText.Look(fontId: "noteworthy", size: 19)

    /// Just a photo, without a word.
    private static func picture(_ name: String, _ topic: Topic, _ prompt: String) -> NoteIdea {
        NoteIdea(
            id: "photo-\(name)", topic: topic,
            note: MockNote(occurredAt: nil, type: .media, content: samplePhoto(name).map { .media($0) } ?? .text(title: "", body: [])),
            prompts: .init(title: nil, lines: [prompt], photoLayout: .full)
        )
    }

    private static func idea(
        _ id: String, _ topic: Topic, _ type: NoteType, _ title: String?, _ lines: [(text: String, line: RichText.Line)],
        font: String? = nil, bold: Int = 0, look: RichText.Look = .plain,
        photos: [String] = [], layout: MediaPlacement.Layout? = nil, background: String,
        book: (cover: String, author: String, shows: BookCover.Shows?)? = nil, at date: Date? = nil, every rule: RepeatRule.Kind? = nil,
        asks title2: String?, _ prompts: String...
    ) -> NoteIdea {
        let plain = RichText(items: lines)
        var runs: [RichText.Run] = []
        if look != .plain { runs.append(.init(start: 0, length: plain.length, look: look)) }
        if bold > 0 { runs.append(.init(start: 0, length: bold, look: .init(isBold: true))) }
        let placement = layout.map { MediaPlacement(group: UUID(), layout: $0) }
        let media = photos.compactMap { photo in
            samplePhoto(photo).map { TextBlock.media($0, size: layout == .wrap ? .small : .large, placement: placement) }
        }
        return NoteIdea(
            id: id, topic: topic,
            note: MockNote(
                occurredAt: date, type: type,
                content: .text(title: title ?? "", body: media + [.paragraph(RichText(plain.text, lines: plain.lines, runs: runs))]),
                background: .color(swatchId: background), titleStyle: font.map { TextStyle(fontId: $0, colorId: nil) },
                notificationOffsets: date == nil ? [] : [0], repeatRule: rule.map { RepeatRule(kind: $0) },
                details: book.map { NoteDetails(author: $0.author, cover: sampleCover($0.cover), cardShows: $0.shows) }
            ),
            prompts: .init(title: title2, lines: prompts, look: look == .plain ? nil : look, photoLayout: layout)
        )
    }

    private static func sampleCover(_ name: String) -> BookCover? {
        sample("cover-\(name)").flatMap { data in
            UIImage(data: data).map { BookCover(photo: data, ratio: $0.size.width / $0.size.height) }
        }
    }

    private static func samplePhoto(_ name: String) -> MediaPayload? {
        sample(name).map { MediaPayload(kind: .image, data: $0, aspectRatio: 1) }
    }

    private static func sample(_ name: String) -> Data? {
        Bundle.main.url(forResource: "idea-\(name)", withExtension: "jpg").flatMap { try? Data(contentsOf: $0) }
    }
}

private extension RichText.Line {
    static let bullet = RichText.Line(kind: .bullet)
    static let number = RichText.Line(kind: .number)
    static func check(_ isChecked: Bool = false) -> RichText.Line { .init(kind: .check, isChecked: isChecked) }
}
