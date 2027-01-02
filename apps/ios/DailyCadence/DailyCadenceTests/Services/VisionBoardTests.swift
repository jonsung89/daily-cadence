import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import DailyCadence

@MainActor
struct VisionBoardTests {
    private let user = UUID()
    private let challenge = UUID()

    private func board() -> VisionBoard {
        var board = VisionBoard(id: challenge, challengeId: challenge)
        board.items = [.init(size: VisionBoard.Sticker.heart.size, kind: .sticker(.heart))]
        return board
    }

    @Test func unsentEditsSurviveRestartAndStayWithTheirOwner() async throws {
        let files = BoardFiles(root: nil), server = BoardServerDouble()
        let phone = VisionBoardStore(server: server, files: files)
        phone.open(for: user)
        phone.save(VisionBoard(challengeId: challenge))
        #expect(!phone.hasUnsent)
        server.offline = true
        try files.write(Data([42]), "private-photo", user)
        phone.save(board())
        await phone.retry()
        #expect(phone.hasUnsent)
        let saved = phone.board(for: challenge)
        phone.resetForUserChange()

        let restarted = VisionBoardStore(server: server, files: files)
        await restarted.load(userId: UUID())
        #expect(restarted.boards.isEmpty && !restarted.hasUnsent)
        restarted.open(for: user)
        #expect(restarted.board(for: challenge) == saved)
        #expect(restarted.hasUnsent)
        #expect(files.read("private-photo", user) == Data([42]))
        server.offline = false
        await restarted.retry()
        #expect(server.rows[user] == saved)
        #expect(!restarted.hasUnsent)
        restarted.resetForUserChange()
        #expect(files.read("private-photo", user) == nil && files.read("boards.json", user) == nil)
        restarted.open(for: user)
        restarted.save(board())
        restarted.erase(userId: user)
        restarted.open(for: user)
        #expect(restarted.boards.isEmpty)
    }

    @Test func firstSyncKeepsBothBoardsAfterRestartAndWaitsForDone() async throws {
        let files = BoardFiles(root: nil), server = BoardServerDouble(), storage = BoardMediaDouble()
        var remote = board(), local = board()
        let ref = MediaRef(provider: "memory", path: "\(user.uuidString.lowercased())/board-photo")
        remote.items.append(.init(size: CGSize(width: 30, height: 30), kind: .photo(.init(full: ref, thumbnail: ref, aspect: 1))))
        server.rows[user] = remote
        // A missing local file must not strand the other items.
        local.items.append(.init(size: CGSize(width: 30, height: 30), kind: .photo(.init(aspect: 1))))
        let first = VisionBoardStore(files: files)
        first.open(for: user)
        first.save(local)
        first.resetForUserChange()
        let phone = VisionBoardStore(server: server, storage: storage, files: files)
        phone.open(for: user)
        phone.beginEditing(challenge)
        await phone.retry()
        #expect(server.rows[user] == remote)
        #expect(phone.board(for: challenge)?.items == local.items)
        phone.endEditing(challenge)
        server.conflicts = 1
        await phone.retry()
        let joined = try #require(server.rows[user])
        #expect(joined.items == remote.items + local.items)
        #expect(phone.board(for: challenge) == joined)
        #expect(!phone.hasUnsent && storage.deleted.isEmpty)
    }

    @Test func bothPhonesEditAnExistingBoardWhileOffline() async throws {
        let server = BoardServerDouble(), files = BoardFiles(root: nil)
        var original = board()
        for sticker in [VisionBoard.Sticker.star, .day, .ring, .tape, .torn] {
            original.items.append(.init(size: sticker.size, kind: .sticker(sticker)))
        }
        server.rows[user] = original
        let first = VisionBoardStore(server: server, files: files)
        await first.load(userId: user)
        var mine = original
        mine.items[0].rotation = 45
        mine.items.removeSubrange(1...2)
        mine.items.swapAt(0, 1)
        mine.items[2].rotation = -90
        mine.background = 0x123456
        first.save(mine)
        first.resetForUserChange()

        var other = original
        other.items[2].scale = 2
        other.items[4].rotation = 90
        other.items.removeLast()
        other.layout = .magazine
        other.changedAt = .now.addingTimeInterval(60)
        server.rows[user] = other
        let restarted = VisionBoardStore(server: server, files: files)
        await restarted.load(userId: user)
        let joined = try #require(server.rows[user])
        #expect(joined.items == [mine.items[0], mine.items[1], other.items[2], other.items[4]])
        #expect(joined.background == mine.background && joined.layout == other.layout)
        #expect(restarted.board(for: challenge) == joined && !restarted.hasUnsent)
    }

    @Test func editingAndUndoKeepTheOtherPhonesNewPhoto() async throws {
        let server = BoardServerDouble(), phone = VisionBoardStore(server: server)
        var other = board()
        server.rows[user] = other
        await phone.load(userId: user)
        phone.beginEditing(challenge)
        let editor = BoardSession(challengeId: challenge, store: phone)
        editor.change { $0.items[0].rotation = 20 }
        other.items.append(.init(size: CGSize(width: 50, height: 60), kind: .photo(.init(aspect: 1))))
        other.changedAt = .now.addingTimeInterval(60)
        server.rows[user] = other
        await phone.retry()
        #expect(phone.board(for: challenge)?.photos.isEmpty == true)
        editor.add(.star)
        editor.step(redo: false)
        editor.add(.tape)
        await phone.retry()
        #expect(server.rows[user] == other)
        phone.endEditing(challenge)
        let joined = try #require(phone.board(for: challenge))
        #expect(joined.photos == other.photos && joined.items[0].rotation == 20)
        #expect(joined.items.count == 3 && joined.items.contains { $0.kind == .sticker(.tape) })
        let reopened = BoardSession(challengeId: challenge, store: phone)
        reopened.add(.heart)
        reopened.step(redo: false)
        await phone.retry()
        #expect(server.rows[user]?.items == joined.items)
    }

    @Test func movingAPhotoRemovedOnAnotherPhoneSendsFreshFiles() async throws {
        let server = BoardServerDouble(), storage = BoardMediaDouble()
        let phone = VisionBoardStore(server: server, storage: storage)
        phone.open(for: user)
        var page = board()
        let photo = try phone.keep(.init(kind: .image, data: Data([1]), thumbnailData: Data([2]), aspectRatio: 1), seconds: nil)
        page.items.append(.init(size: CGSize(width: 80, height: 80), kind: .photo(photo)))
        phone.save(page)
        await phone.retry()
        await phone.retry()
        let original = try #require(server.rows[user]?.photos.first)
        page.items[1].center.x += 20
        phone.save(page)
        page.items.removeLast()
        page.changedAt = .now.addingTimeInterval(60)
        server.rows[user] = page
        await phone.retry()
        let restored = try #require(server.rows[user]?.photos.first)
        #expect(restored.id == original.id)
        #expect(restored.full != nil && restored.full != original.full)
        #expect(restored.thumbnail != nil && restored.thumbnail != original.thumbnail)
    }

    @Test func undoEmptyWordsLeavesTheStickerInPlace() {
        let phone = VisionBoardStore()
        phone.open(for: user)
        let editor = BoardSession(challengeId: challenge, store: phone)
        editor.add(.star)
        let sticker = editor.board.items
        editor.choose(.text)
        editor.text.wrappedValue = "Strong by March"
        editor.text.wrappedValue = ""
        editor.step(redo: false)
        #expect(phone.board(for: challenge)?.items == sticker)
        editor.step(redo: false)
        #expect(phone.board(for: challenge) == nil)
    }

    @Test func setupKeepsPhotosPrivateUntilStartAndCleansUpOnBackOrRestart() async throws {
        let server = BoardServerDouble(), files = BoardFiles(root: nil), storage = BoardMediaDouble()
        let phone = VisionBoardStore(server: server, storage: storage, files: files)
        phone.open(for: user)
        func draft(_ store: VisionBoardStore) throws -> String {
            store.beginDraft(for: challenge)
            let photo = try store.keep(.init(kind: .image, data: Data([1]), thumbnailData: Data([2]), aspectRatio: 1),
                                       seconds: nil, for: challenge)
            var page = board()
            page.items.append(.init(size: CGSize(width: 50, height: 60), kind: .photo(photo)))
            store.save(page)
            return photo.id.uuidString
        }
        let abandoned = try draft(phone)
        await phone.retry()
        #expect(!phone.hasUnsent && files.read(abandoned + "-image", user) != nil)
        phone.discardDraft(for: challenge)
        #expect(phone.boards.isEmpty && files.read(abandoned + "-thumb", user) == nil)
        #expect(files.read(abandoned + "-image", user) == nil)

        let interrupted = try draft(phone)
        phone.delete(try #require(phone.board(for: challenge)))
        let current = try draft(phone)
        phone.flush()
        let restarted = VisionBoardStore(server: server, storage: storage, files: files)
        await restarted.load(userId: user)
        #expect(restarted.boards.isEmpty && storage.uploads.isEmpty && server.rows[user] == nil)
        for id in [interrupted, current] {
            #expect(files.read(id + "-image", user) == nil && files.read(id + "-thumb", user) == nil)
        }
        _ = try draft(restarted)
        restarted.publishDraft(for: challenge)
        await restarted.retry()
        await restarted.retry()
        #expect(server.rows[user]?.photos.first?.full != nil && !restarted.hasUnsent)
    }

    @Test func newWordsDontLandOnOtherWords() {
        let store = VisionBoardStore(server: BoardServerDouble())
        store.open(for: user)
        let session = BoardSession(challengeId: challenge, store: store)
        for text in ["Strong by March", "Morning walks"] {
            session.choose(.text)
            session.text.wrappedValue = text
            session.finishWriting()
        }
        let words = session.board.items
        #expect(words.count == 2 && !words[0].bounds.intersects(words[1].bounds))
    }

    @Test func deletingBeforeFirstFetchSurvivesRestartAndStaleCopies() async throws {
        let server = BoardServerDouble(), files = BoardFiles(root: nil), storage = BoardMediaDouble()
        let folder = user.uuidString.lowercased()
        let photo = ChallengeDay.Photo(full: .init(provider: "memory", path: "\(folder)/board-image"),
                                       thumbnail: .init(provider: "memory", path: "\(folder)/board-thumb"), aspect: 1)
        var stale = board()
        stale.items.append(.init(size: CGSize(width: 80, height: 80), kind: .photo(photo)))
        server.rows[user] = stale
        let phone = VisionBoardStore(server: server, storage: storage, files: files)
        phone.open(for: user)
        server.offline = true
        phone.deleteBoard(for: challenge)
        await phone.retry()
        #expect(phone.hasUnsent && storage.deleted.isEmpty)
        phone.resetForUserChange()

        server.offline = false
        server.conflicts = 1
        storage.failDelete = true
        let restarted = VisionBoardStore(server: server, storage: storage, files: files)
        await restarted.load(userId: user)
        #expect(server.rows[user]?.deletedAt != nil && server.rows[user]?.isEmpty == true)
        #expect(restarted.board(for: challenge) == nil && restarted.hasUnsent)
        restarted.resetForUserChange()
        storage.failDelete = false
        let back = VisionBoardStore(server: server, storage: storage, files: files)
        await back.load(userId: user)
        #expect(storage.deleted == [photo.full, photo.thumbnail].compactMap { $0 })
        #expect(!back.hasUnsent)
        server.rows[user] = stale
        await back.retry()
        back.save(stale)
        #expect(back.board(for: challenge) == nil && server.rows[user]?.deletedAt != nil)
    }

    @Test func newestPhoneWinsIncludingDeletion() async throws {
        let server = BoardServerDouble()
        let a = VisionBoardStore(server: server), b = VisionBoardStore(server: server)
        a.open(for: user)
        a.save(board())
        await a.retry()
        await b.load(userId: user)
        var older = try #require(b.board(for: challenge))
        older.background = 0x123456
        b.save(older)
        try await Task.sleep(for: .milliseconds(2))
        var latest = try #require(a.board(for: challenge))
        latest.background = 0x654321
        a.save(latest)
        await a.retry()
        await b.retry()
        #expect(b.board(for: challenge)?.background == 0x654321)
        #expect(!b.hasUnsent)
        b.delete(latest)
        await b.retry()
        await a.retry()
        #expect(a.board(for: challenge) == nil)
        #expect(server.rows[user]?.deletedAt != nil)
    }

    @Test func partialUploadResumesAndUndoKeepsTheFiles() async throws {
        let files = BoardFiles(root: nil), server = BoardServerDouble(), storage = BoardMediaDouble()
        let a = VisionBoardStore(server: server, storage: storage, files: files)
        a.open(for: user)
        var draft = board()
        let photo = try a.keep(.init(kind: .image, data: Data([1]), thumbnailData: Data([2]), aspectRatio: 1), seconds: nil)
        draft.items.append(.init(size: CGSize(width: 100, height: 120), kind: .photo(photo)))
        a.save(draft)
        await a.retry()
        #expect(a.hasUnsent && server.rows[user] == nil)
        #expect(a.board(for: challenge)?.photos.first?.thumbnail != nil)
        a.resetForUserChange()
        let b = VisionBoardStore(server: server, storage: storage, files: files)
        await b.load(userId: user)
        #expect(!b.hasUnsent)
        #expect(storage.uploads == [2, 1, 1])
        #expect(server.rows[user]?.photos.first?.full != nil)
        let other = VisionBoardStore(server: server, storage: storage)
        await other.load(userId: user)
        b.beginEditing(draft.id)
        b.delete(draft)
        await b.retry()
        await other.retry()
        #expect(other.board(for: challenge) == nil)
        #expect(storage.deleted.isEmpty)
        b.save(draft)
        await b.retry()
        #expect(storage.uploads.count == 3)
        b.delete(draft)
        b.endEditing(draft.id)
        server.offline = true
        await b.retry()
        #expect(storage.deleted.isEmpty)
        server.offline = false
        await b.retry()
        #expect(storage.deleted.count == 2)
        #expect(!b.hasUnsent)
    }

    @Test func unknownItemIsSkippedButWrittenBackInOrder() throws {
        let data = try JSONEncoder().encode(board())
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var items = try #require(object["items"] as? [[String: Any]])
        items.insert(["kind": "future", "extra": ["one", "two"]], at: 0)
        object["items"] = items
        var copy = try JSONDecoder().decode(VisionBoard.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(copy.items.count == 1)
        copy.items[0].rotation += 10
        let saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(copy)) as? [String: Any])
        let result = try #require(saved["items"] as? [[String: Any]])
        #expect(result.first?["extra"] as? [String] == ["one", "two"])
        #expect(result.last?["rotation"] as? Double == 10)
    }

    @Test func collageCellsCoverThePageWithoutOverlap() {
        let page = CGRect(x: 0, y: 0, width: VisionBoard.width, height: VisionBoard.height)
        for count in 2...30 {
            let cells = VisionBoard.grid(count)
            #expect(cells.count == count)
            for (i, cell) in cells.enumerated() {
                #expect((0.45...1.9).contains(cell.width / cell.height))
                #expect(page.insetBy(dx: -0.001, dy: -0.001).contains(cell))
                #expect(cells.prefix(i).allSatisfy { $0.intersection(cell.insetBy(dx: 0.001, dy: 0.001)).isEmpty })
            }
            let area = cells.reduce(0.0) { $0 + $1.width * $1.height }
            #expect(abs(area - page.width * page.height) < 0.001)
        }
    }

    @Test func layoutsFitAndUndoRestoresTheOriginalPositions() {
        let page = CGRect(x: -0.001, y: -0.001, width: 390.002, height: 844.002)
        for count in [1, 2, 3, 4, 12, 26, 30, 40, 75] {
            var draft = board()
            for _ in 0..<count {
                draft.items.append(.init(size: CGSize(width: 150, height: 100), kind: .photo(.init(aspect: 1.5))))
            }
            for layout in VisionBoard.Layout.allCases {
                var history = BoardHistory(draft)
                history.change { $0.arrange(layout) }
                let placed = history.board
                #expect(placed.photos == draft.photos)
                #expect(placed.items.first == draft.items.first)
                #expect(placed.items.dropFirst().allSatisfy { page.contains($0.bounds) })
                history.undo()
                #expect(history.board == draft)
                history.redo()
                #expect(history.board == placed)
            }
        }
    }

    @Test func turningAroundAFingerAndErasingAcrossASmoothedStroke() throws {
        let item = try #require(VisionBoard.Item.drawing([CGPoint(x: 0, y: 10), CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 10)],
                                                        color: 0xFFFFFF, width: 4))
        // A slow line has many close points. Most go, and both ends stay.
        let slow = try #require(VisionBoard.Item.drawing((0...100).map { CGPoint(x: Double($0), y: 0) }, color: 0, width: 4))
        guard case .stroke(let line) = slow.kind else { return }
        #expect(line.points.count <= 41 && line.points.first?.x == 2 && line.points.last?.x == 102)
        var tilted = item
        tilted.rotation = 88
        _ = tilted.snap(turning: true)
        #expect(tilted.rotation == 90)
        let moved = item.transformed(from: .zero, to: CGPoint(x: 100, y: 100), zoom: 2, degrees: 90)
        #expect(abs(moved.center.x - 80) < 0.001 && abs(moved.center.y - 120) < 0.001)
        var draft = board()
        draft.items.append(moved)
        #expect(draft.erased(by: [CGPoint(x: 10, y: 120), CGPoint(x: 180, y: 120)]) == [item.id])
        #expect(draft.erased(by: [CGPoint(x: 10, y: 120)]).isEmpty)
        var near = moved
        near.center.x = 193
        let snapped = near.snap()
        #expect(snapped && near.center.x == 195)
    }
}

@MainActor
private final class BoardServerDouble: VisionBoardServer {
    var rows: [UUID: VisionBoard] = [:]
    var offline = false
    var conflicts = 0

    func fetchBoards(userId: UUID) async throws -> [VisionBoard] {
        if offline { throw URLError(.notConnectedToInternet) }
        return rows[userId].map { [$0] } ?? []
    }

    func save(_ board: VisionBoard, userId: UUID) async throws {
        if conflicts > 0 { conflicts -= 1; throw VisionBoardRepository.Conflict() }
        rows[userId] = board
    }
}

@MainActor
private final class BoardMediaDouble: MediaStorage {
    let providerId = "memory"
    private(set) var uploads: [UInt8] = []
    private(set) var deleted: [MediaRef] = []

    func upload(_ data: Data, contentType: String, userId: UUID, filename: String) async throws -> MediaRef {
        uploads.append(data[0])
        if uploads.count == 2 { throw URLError(.networkConnectionLost) }
        return MediaRef(provider: providerId, path: "\(userId.uuidString.lowercased())/\(filename)")
    }

    func signedURL(for ref: MediaRef, ttlSeconds: Int) async throws -> URL { throw URLError(.unsupportedURL) }
    var failDelete = false
    func delete(_ ref: MediaRef) async throws {
        if failDelete { throw URLError(.networkConnectionLost) }
        deleted.append(ref)
    }
}
