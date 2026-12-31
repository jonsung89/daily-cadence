import Foundation
import Testing
import UIKit
@testable import DailyCadence

@MainActor
struct BookTests {
    private static let answer = Data("""
    {"numFound": 4, "docs": [
      {"key": "/works/1", "title": "Low Tide", "author_name": ["Tomas Lind", "Someone Else"], "first_publish_year": 2018, "cover_i": 42, "number_of_pages_median": 312},
      {"key": "/works/2", "title": "Low Tide Again", "cover_i": -1},
      {"key": "/works/3"},
      {"key": "/works/1", "title": "Low Tide"},
      "nonsense"
    ]}
    """.utf8)

    private static func picture(_ width: CGFloat, _ height: CGFloat) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: .init(width: width, height: height), format: format).jpegData(withCompressionQuality: 0.8) {
            UIColor.red.setFill()
            $0.fill(.init(x: 0, y: 0, width: width, height: height))
        }
    }

    private func settled(_ finder: BookFinder) async throws {
        for _ in 0..<200 where finder.state == .searching { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func readsWhatOpenLibrarySays() throws {
        let books = try BookMatch.matches(in: Self.answer)
        #expect(books == [
            BookMatch(id: "/works/1", title: "Low Tide", author: "Tomas Lind", year: 2018, coverId: 42, pages: 312),
            BookMatch(id: "/works/2", title: "Low Tide Again", author: nil, year: nil, coverId: nil, pages: nil),
        ])
        #expect(books[0].detail == "Tomas Lind, 2018" && books[1].detail.isEmpty)
        #expect(throws: (any Error).self) { try BookMatch.matches(in: Data("<html>".utf8)) }
    }

    @Test func asksOnceForAWholeTitle() async throws {
        var asked: [String] = []
        let finder = BookFinder(pause: .milliseconds(60)) { url in
            asked.append(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value ?? "")
            return Self.answer
        }
        for title in ["L", "Lo", "Low", "Low ", "Low & tide"] { finder.look(for: title) }
        try await settled(finder)
        #expect(asked == ["Low & tide"])
        #expect(finder.state == .found(try BookMatch.matches(in: Self.answer)))
        finder.look(for: "L")
        #expect(finder.state == .idle)
    }

    @Test func canTryAgainWithoutAConnection() async throws {
        var isOffline = true
        let finder = BookFinder(pause: .zero) { _ in
            if isOffline { throw URLError(.notConnectedToInternet) }
            return Self.answer
        }
        finder.look(for: "Low Tide")
        try await settled(finder)
        #expect(finder.state == .failed)
        isOffline = false
        finder.retry()
        try await settled(finder)
        #expect(finder.state != .failed)
    }

    @Test func aCoverIsFetchedOnceAndStaysOnThePhone() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var asked = 0
        func covers() -> BookCovers {
            BookCovers(root: root) { _ in
                asked += 1
                try await Task.sleep(for: .milliseconds(20))
                return Self.picture(200, 300)
            }
        }
        let first = covers(), cover = BookCover(id: 42)
        async let one = first.image(cover)
        async let two = first.image(cover)
        let both = await (one, two)
        #expect(both.0 != nil && both.1 != nil && asked == 1)
        let next = covers()
        #expect(await next.image(cover) != nil && asked == 1)
        next.erase()
        #expect(next.cached(cover) == nil)
        #expect(await next.image(cover) != nil && asked == 2)
        #expect(await next.image(BookCover()) == nil && asked == 2)
    }

    @Test func coversKeepTheirShape() throws {
        #expect(BookCover.size(ratio: 0.7, height: 100, maxWidth: 90) == CGSize(width: 70, height: 100))
        // A wide picture book is made smaller, not squeezed.
        let wide = BookCover.size(ratio: 1.25, height: 100, maxWidth: 75)
        #expect(wide == CGSize(width: 75, height: 60))
        #expect(abs(BookCover.size(ratio: nil, height: 90, maxWidth: 200).width - 60) < 0.01)
        #expect(BookCover.size(ratio: 0, height: 90, maxWidth: 200).width > 0)
        let photo = try #require(BookCovers.cover(fromPhoto: Self.picture(1000, 1500)))
        #expect(abs((photo.ratio ?? 0) - 2.0 / 3) < 0.01 && (photo.photo?.count ?? .max) < 60_000)
    }

    @Test func aBookIsSavedWithItsCover() throws {
        var details = NoteDetails(author: "Tomas Lind", pagesRead: 40, bookStatus: .reading)
        details.cover = BookCover(id: 42, ratio: 0.7)
        details.pageCount = 312
        details.cardShows = .cover
        let back = try JSONDecoder().decode(NoteDetails.self, from: JSONEncoder().encode(details))
        #expect(back == details)
        #expect(details.summary(for: .book, title: "Low Tide")?.contains("40 of 312 pages") == true)
        #expect(details.showsOnlyCover(.book) && !details.showsOnlyCover(.general))
        details.cardShows = .words
        #expect(details.bookOnCard(.book) == nil)

        // One from before there were covers.
        let old = try JSONDecoder().decode(NoteDetails.self, from: Data(#"{"author": "Tomas Lind", "pagesRead": 40}"#.utf8))
        #expect(old.cover == nil && old.cardShows == nil && old.bookOnCard(.book) == nil)

        // Reading it again keeps the book, not how far they were.
        let again = details.resetForRepeat
        #expect(again.cover == details.cover && again.pageCount == 312 && again.pagesRead == nil)
    }

    @Test func aBookReadTwiceIsOneBookWithItsCover() {
        func note(_ days: Double, cover: BookCover?) -> LookBackNote {
            var details = NoteDetails(bookStatus: .finished)
            details.cover = cover
            return LookBackNote(occurredAt: .now.addingTimeInterval(-days * 86_400), type: .book, title: "Low Tide", details: details)
        }
        let books = LookBack.finished([note(900, cover: BookCover(id: 42)), note(2, cover: nil)], in: .distantPast..<Date.now)
        #expect(books.count == 1 && books[0].cover == BookCover(id: 42) && books[0].day > .now.addingTimeInterval(-3 * 86_400))
    }

    // MARK: Runs over the years

    private static let today = CalendarDay("2027-02-26")!

    private static func run(_ day: String, _ miles: Double) -> LookBackNote {
        LookBackNote(occurredAt: CalendarDay(day)!.date().addingTimeInterval(7 * 3600), type: .workout, title: "", distances: ["run": miles * 1609.344])
    }

    @Test func runsAddUpOverTheYearsWithoutAGoal() throws {
        let runs = [Self.run("2027-02-24", 3), Self.run("2027-02-24", 2), Self.run("2026-06-01", 10), Self.run("2024-01-01", 5), Self.run("2027-03-01", 9)]
        let summary = try #require(MoveSummary.make(.run, notes: runs, today: Self.today, usesMiles: true))
        #expect(summary.title == "20 miles" && summary.detail == "5 this year · 4 runs in all")
        #expect(summary.years.map(\.year) == [2027, 2026, 2024])
        #expect(summary.weeks.last?.value.rounded() == 5)
        #expect(MoveSummary.make(.walk, notes: runs, today: Self.today) == nil)
    }

    @Test func aRunDoneBothWaysCountsOnce() throws {
        let day = { CalendarDay($0)! }
        // Checked off on the day of the note, and on another without one.
        let checked = MoveSummary.Checked(
            days: [day("2027-02-24"), day("2027-02-25")], months: [day("2027-02-01"): 2, day("2025-03-01"): 4]
        )
        let summary = try #require(MoveSummary.make(.run, notes: [Self.run("2027-02-24", 3)], checked: [checked], today: Self.today, usesMiles: true))
        #expect(summary.years.map(\.count) == [2, 4])
        #expect(summary.title == "3 miles" && summary.detail == "3 this year · 6 runs in all")

        // Never a distance: counted in runs.
        let only = try #require(MoveSummary.make(.run, notes: [], checked: [checked], today: Self.today, usesMiles: true))
        #expect(only.title == "6 runs" && only.detail == "2 this year")
        #expect(only.weeks.last?.value == 2)
    }
}
