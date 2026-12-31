import Foundation
import Observation

/// Looks books up by title at Open Library, which is free and needs no
/// account. Only while a book is being logged, never in the background.
@Observable
@MainActor
final class BookFinder {
    enum State: Equatable {
        case idle, searching, failed
        /// Empty when nothing was found.
        case found([BookMatch])
    }

    private(set) var state = State.idle
    /// What `state` is about.
    private(set) var query = ""

    @ObservationIgnored private var search: Task<Void, Never>?
    @ObservationIgnored private let fetch: (URL) async throws -> Data
    @ObservationIgnored private let pause: Duration

    /// Leaves no trace on the phone of what was looked up.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    static let host = DevFlags.bookHost ?? URL(string: "https://openlibrary.org")!
    /// They ask apps to keep to one search a second.
    private static let interval: TimeInterval = 1
    private static var lastSearch = Date.distantPast

    init(pause: Duration = .milliseconds(450), fetch: ((URL) async throws -> Data)? = nil) {
        self.pause = pause
        self.fetch = fetch ?? Self.fetch
    }

    private static func fetch(_ url: URL) async throws -> Data {
        let wait = interval + lastSearch.timeIntervalSinceNow
        if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
        lastSearch = .now
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    static func url(for title: String) -> URL {
        host.appending(path: "search.json").appending(queryItems: [
            .init(name: "q", value: title),
            .init(name: "fields", value: "key,title,author_name,first_publish_year,cover_i,number_of_pages_median"),
            .init(name: "limit", value: "6"),
        ])
    }

    /// Waits for a break in the typing before it asks.
    func look(for title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard title != query else { return }
        search?.cancel()
        query = title
        guard title.count >= 2 else {
            state = .idle
            return
        }
        // What was found stays up while the next letters come in.
        if case .found(let books) = state, !books.isEmpty {} else { state = .searching }
        search = Task { [fetch, pause] in
            do {
                try await Task.sleep(for: pause)
                let books = try BookMatch.matches(in: try await fetch(Self.url(for: title)))
                guard !Task.isCancelled else { return }
                state = .found(books)
            } catch {
                guard !Task.isCancelled else { return }
                state = .failed
            }
        }
    }

    func retry() {
        let title = query
        query = ""
        state = .searching
        look(for: title)
    }

    func stop() {
        search?.cancel()
        (state, query) = (.idle, "")
    }
}
