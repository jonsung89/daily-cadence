import Foundation
import Observation
import UIKit
import ImageIO
import Synchronization

/// The user's vision boards. The file holds both edits and work left to send.
@Observable
final class VisionBoardStore {
    static let shared: VisionBoardStore = {
        #if DEBUG
        if ChallengeExample.page != nil {
            let store = VisionBoardStore(root: nil)
            store.open(for: UUID())
            if let challenge = ChallengeStore.shared.challenges.first, VisionBoardExample.showsBoard {
                store.boards = [VisionBoardExample.make(for: challenge.id)]
            }
            return store
        }
        #endif
        guard !BoardFiles.inMemory else { return VisionBoardStore() }
        return VisionBoardStore(root: URL.applicationSupportDirectory.appending(path: "VisionBoards"),
                                server: VisionBoardRepository(), storage: MediaStorageProvider.current)
    }()

    private(set) var boards: [VisionBoard] = []
    private(set) var userId: UUID?
    private(set) var saveFailed = false
    private(set) var refresh = 0
    var loading: Bool { server != nil && refresh == 0 }
    private let files: BoardFiles
    private let server: VisionBoardServer?
    private let storage: (any MediaStorage)?
    private let decoder = BoardImageDecoder()
    @ObservationIgnored private var waiting = Set<UUID>()
    @ObservationIgnored private var removed: [UUID: [ChallengeDay.Photo]] = [:]
    /// Started here, with no server copy seen or acknowledged yet.
    @ObservationIgnored private var local = Set<UUID>()
    @ObservationIgnored private var agreed: [UUID: VisionBoard] = [:]
    @ObservationIgnored private var drafts = Set<UUID>()
    @ObservationIgnored private var deferred: [UUID: VisionBoard] = [:]
    @ObservationIgnored private var editing = Set<UUID>()
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private var sending: Task<Void, Never>?

    init(root: URL? = nil, server: VisionBoardServer? = nil, storage: (any MediaStorage)? = nil, files: BoardFiles? = nil) {
        self.files = files ?? BoardFiles(root: root)
        self.server = server
        self.storage = storage
    }

    private nonisolated struct Saved: Codable, Sendable {
        var boards: [VisionBoard]
        var waiting: Set<UUID>
        var local: Set<UUID>?
        var removed: [UUID: [ChallengeDay.Photo]]
        var agreed: [UUID: VisionBoard]
        var drafts: Set<UUID>

        @MainActor init(_ store: VisionBoardStore) {
            (boards, waiting, local, removed) = (store.boards, store.waiting, store.local, store.removed)
            (agreed, drafts) = (store.agreed, store.drafts)
        }

        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            boards = try box.decode([VisionBoard].self, forKey: .boards)
            waiting = try box.decode(Set<UUID>.self, forKey: .waiting)
            local = try box.decodeIfPresent(Set<UUID>.self, forKey: .local)
            removed = try box.decode([UUID: [ChallengeDay.Photo]].self, forKey: .removed)
            agreed = (try? box.decode([UUID: VisionBoard].self, forKey: .agreed)) ?? [:]
            drafts = try box.decodeIfPresent(Set<UUID>.self, forKey: .drafts) ?? []
        }
    }

    var hasUnsent: Bool { !waiting.isEmpty || removed.keys.contains { !drafts.contains($0) } }

    func board(for challengeId: UUID) -> VisionBoard? { boards.first { $0.challengeId == challengeId && $0.deletedAt == nil } }

    func open(for userId: UUID) {
        flush()
        guard self.userId != userId else { return }
        if self.userId != nil { resetForUserChange() }
        self.userId = userId
        guard let data = files.read("boards.json", userId) else { return }
        do {
            let saved = try JSONDecoder().decode(Saved.self, from: data)
            (boards, waiting, removed) = (saved.boards, saved.waiting, saved.removed)
            local = saved.local ?? saved.waiting
            (agreed, drafts) = (saved.agreed, saved.drafts)
            for id in drafts { discardDraft(for: id) }
        } catch { files.setAside(userId) }
    }

    func load(userId: UUID) async {
        open(for: userId)
        await retry()
    }

    func resetForUserChange() {
        flush()
        if let userId, !hasUnsent, !files.hasSetAside(userId) { files.erase(userId) }
        session += 1
        scheduled?.cancel()
        sending?.cancel()
        (scheduled, sending, userId) = (nil, nil, nil)
        (boards, waiting, editing, removed, local) = ([], [], [], [:], [])
        (agreed, drafts, deferred) = ([:], [], [:])
        (refresh, saveFailed) = (0, false)
    }

    func erase(userId: UUID) {
        if self.userId == userId { resetForUserChange() }
        files.erase(userId)
    }

    func beginEditing(_ id: UUID) { editing.insert(id) }

    func endEditing(_ id: UUID) {
        editing.remove(id)
        if let other = deferred.removeValue(forKey: id) {
            receive(other)
            persist()
        }
        if hasUnsent { schedule() }
    }

    // Setup uses the new challenge's id for its board.
    func beginDraft(for id: UUID) {
        guard userId != nil, !boards.contains(where: { $0.id == id }) else { return }
        drafts.insert(id)
    }

    func publishDraft(for id: UUID) {
        guard drafts.contains(id) else { return }
        guard board(for: id) != nil else { discardDraft(for: id); return }
        drafts.remove(id)
        waiting.insert(id)
        persist()
        flush()
        schedule()
    }

    /// Setup was left without starting. One that's still open in the editor goes at the next launch.
    func discardDrafts() {
        for id in drafts where !editing.contains(id) { discardDraft(for: id) }
    }

    func discardDraft(for id: UUID) {
        guard let userId, drafts.remove(id) != nil else { return }
        let photos = (board(for: id)?.photos ?? []) + (removed.removeValue(forKey: id) ?? [])
        for photo in photos {
            files.remove(photo.file(false), userId)
            files.remove(photo.file(true), userId)
        }
        boards.removeAll { $0.id == id }
        local.remove(id)
        persist()
    }

    func delete(_ board: VisionBoard) { save(VisionBoard(id: board.id, challengeId: board.challengeId)) }

    /// Even before the first fetch, leave a permanent marker for the other phones.
    func deleteBoard(for challenge: UUID) {
        guard userId != nil else { return }
        let ids = boards.filter { $0.challengeId == challenge }.map(\.id)
        for id in ids.isEmpty ? [challenge] : ids { markDeleted(id, challenge: challenge) }
        persist()
        flush()
        schedule()
    }

    private func markDeleted(_ id: UUID, challenge: UUID) {
        let date = Date.now
        var marker = VisionBoard(id: id, challengeId: challenge, deletedAt: date, changedAt: date)
        marker.challengeDeleted = true
        replace(marker)
        waiting.insert(id)
        local.remove(id)
        deferred[id] = nil
    }

    func save(_ draft: VisionBoard) {
        guard userId != nil, !boards.contains(where: {
            $0.challengeDeleted && ($0.id == draft.id || $0.challengeId == draft.challengeId)
        }) else { return }
        let previous = boards.first { $0.id == draft.id }
        if draft.isEmpty, previous == nil || previous?.deletedAt != nil { return }
        if previous == nil { local.insert(draft.id) }
        var board = draft
        // A history entry may predate the upload. Keep the refs we have now.
        let known = (previous?.photos ?? []) + (removed[board.id] ?? [])
        for index in board.items.indices {
            if let photo = board.items[index].photo, let sent = known.first(where: { $0.id == photo.id }) {
                board.items[index].kind = .photo(sent)
            }
        }
        board.changedAt = max(.now, (previous?.changedAt ?? .distantPast).addingTimeInterval(0.001))
        board.deletedAt = board.isEmpty ? board.changedAt : nil
        replace(board)
        if drafts.contains(board.id) {
            persist()
            return
        }
        waiting.insert(board.id)
        persist()
        if !local.contains(board.id) || !editing.contains(board.id) { schedule() }
    }

    private func replace(_ board: VisionBoard, fromServer: Bool = false) {
        let ids = Set(board.photos.map(\.id))
        var discarded = removed[board.id, default: []].filter { !ids.contains($0.id) }
        if let index = boards.firstIndex(where: { $0.id == board.id }) {
            for var photo in boards[index].photos where !ids.contains(photo.id) {
                // Only the phone that sent a removal knows when undo is gone.
                // A phone receiving it should clear just its local copies.
                if fromServer, photo.full != nil { (photo.full, photo.thumbnail) = (nil, nil) }
                discarded.append(photo)
            }
            boards[index] = board
        } else {
            boards.append(board)
        }
        removed[board.id] = discarded.isEmpty ? nil : discarded
    }

    func flush() { files.queue.sync {} }

    private func writeNow(_ user: UUID) throws {
        let saved = Saved(self)
        try files.queue.sync { try files.write(JSONEncoder().encode(saved), "boards.json", user) }
    }

    private func persist() {
        guard let userId else { return }
        let saved = Saved(self)
        files.queue.async { [files, session, weak self] in
            let failed = (try? files.write(JSONEncoder().encode(saved), "boards.json", userId)) == nil
            DispatchQueue.main.async { [weak self] in
                if self?.session == session { self?.saveFailed = failed }
            }
        }
    }

    private func schedule() {
        guard server != nil else { return }
        scheduled?.cancel()
        scheduled = Task {
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            await retry()
        }
    }

    /// Sends what's waiting, for pull to refresh and coming back online.
    func retry() async {
        guard let userId, let server else { return }
        let session = session
        if let sending {
            await sending.value
            guard session == self.session, hasUnsent, self.sending == nil else { return }
        }
        let task = Task {
            for _ in 0..<2 {
                guard await sync(userId, session, server), session == self.session else { break }
            }
            if session == self.session { self.sending = nil }
        }
        sending = task
        await task.value
    }

    /// Only a write conflict asks for another pass.
    private func sync(_ user: UUID, _ session: Int, _ server: VisionBoardServer) async -> Bool {
        let remote = try? await server.fetchBoards(userId: user)
        guard self.session == session else { return false }
        refresh += 1
        guard let remote else { return false }
        for other in remote where !drafts.contains(other.id) { receive(other) }
        persist()
        var conflict = false
        for id in waiting.subtracting(deferred.keys) {
            guard self.session == session, let board = boards.first(where: { $0.id == id }) else { return false }
            do {
                for photo in board.photos where photo.full == nil || photo.thumbnail == nil {
                    guard canSend(board, session) else { break }
                    try await upload(photo, board: id, user: user, session: session)
                }
                guard canSend(board, session), let ready = boards.first(where: { $0.id == id }) else { continue }
                if ready.challengeDeleted {
                    // After this write, our file may be the only copy of the media paths.
                    try writeNow(user)
                }
                try await server.save(ready, userId: user)
                guard self.session == session else { return false }
                local.remove(id)
                agreed[id] = ready
                if boards.first(where: { $0.id == id })?.changedAt == ready.changedAt { waiting.remove(id) }
                persist()
            } catch is VisionBoardRepository.Conflict { conflict = true }
            catch { continue }
        }
        await cleanUp(user, session)
        return conflict
    }

    private func receive(_ other: VisionBoard) {
        let id = other.id
        let mine = boards.first { $0.id == id }
        let base = agreed[id]
        if !other.challengeDeleted, let challenge = other.challengeId ?? mine?.challengeId,
           boards.contains(where: { $0.challengeId == challenge && $0.challengeDeleted }) {
            // A stale fetch or another phone may still have pictures we never saw.
            markDeleted(id, challenge: challenge)
            for photo in other.photos where removed[id]?.contains(photo) != true {
                removed[id, default: []].append(photo)
            }
            return
        }

        // The editor owns its undo pages until Done. Don't send a stale page
        // against a version we haven't joined yet.
        if editing.contains(id), !other.challengeDeleted {
            deferred[id] = other == base ? nil : other
            return
        }
        deferred[id] = nil
        local.remove(id)
        agreed[id] = other
        guard let mine, waiting.contains(id), !other.challengeDeleted, mine != other else {
            if mine != other { replace(other, fromServer: !other.challengeDeleted) }
            waiting.remove(id)
            return
        }
        if other == base { return }
        // A first meeting has no common items. Keep additions from both phones.
        let original = base ?? VisionBoard(id: id, challengeId: other.challengeId)
        var joined = mine.joined(with: other, since: original)
        // An edit can keep a layer whose old files were already removed on
        // the other phone. Send fresh copies of the originals we still have.
        let lost = Set(original.photos.map(\.id)).subtracting(other.photos.map(\.id))
        if let userId, !lost.isEmpty {
            for index in joined.items.indices {
                guard var photo = joined.items[index].photo, lost.contains(photo.id) else { continue }
                if files.read(photo.file(false), userId) != nil { photo.full = nil }
                if files.read(photo.file(true), userId) != nil { photo.thumbnail = nil }
                joined.items[index].kind = .photo(photo)
            }
        }
        if joined == other {
            waiting.remove(id)
        } else {
            joined.changedAt = max(.now, max(mine.changedAt, other.changedAt).addingTimeInterval(0.001))
            if joined.isEmpty { joined.deletedAt = joined.changedAt }
        }
        replace(joined, fromServer: true)
    }

    private func canSend(_ board: VisionBoard, _ session: Int) -> Bool {
        self.session == session && !drafts.contains(board.id) && deferred[board.id] == nil
            && !(local.contains(board.id) && editing.contains(board.id))
            && boards.first(where: { $0.id == board.id })?.changedAt == board.changedAt
    }

    // MARK: - Photos and videos

    func keep(_ payload: MediaPayload, seconds: Double?) throws -> ChallengeDay.Photo {
        try keep(payload, seconds: seconds, for: nil)
    }

    func keep(_ payload: MediaPayload, seconds: Double?, for board: UUID?) throws -> ChallengeDay.Photo {
        guard let userId, let full = payload.data, let small = payload.thumbnailData ?? payload.posterData,
              seconds.map({ $0 > 0 && $0 <= 10 }) ?? true else { throw MediaImporter.ImportError.loadFailed }
        let photo = ChallengeDay.Photo(videoSeconds: seconds, aspect: payload.aspectRatio)
        if let board, drafts.contains(board) {
            // If setup closes during import, even a half-written file has an owner.
            // Saving the layer takes it off the removal list.
            removed[board, default: []].append(photo)
            try writeNow(userId)
        }
        do {
            try files.write(full, photo.file(false), userId)
            try files.write(small, photo.file(true), userId)
        } catch {
            files.remove(photo.file(false), userId)
            throw error
        }
        return photo
    }

    /// Save each successful upload even if the next one fails or the item
    /// moves into undo history while the request is in flight.
    private func upload(_ photo: ChallengeDay.Photo, board: UUID, user: UUID, session: Int) async throws {
        for small in [true, false] {
            if (small ? photo.thumbnail : photo.full) != nil { continue }
            guard self.session == session else { throw CancellationError() }
            guard let data = try files.uploadData(photo.file(small), user) else { continue }
            guard let storage else { throw URLError(.notConnectedToInternet) }
            let movie = !small && photo.videoSeconds != nil
            let jpeg = data.starts(with: [0xff, 0xd8])
            let ext = movie ? "mp4" : jpeg ? "jpg" : "heic"
            let type = movie ? "video/mp4" : jpeg ? "image/jpeg" : "image/heic"
            let ref = try await storage.upload(data, contentType: type, userId: user, filename: "board-\(UUID().uuidString).\(ext)")
            guard self.session == session else { throw CancellationError() }
            func fill(_ value: inout ChallengeDay.Photo) {
                if small { value.thumbnail = ref } else { value.full = ref }
            }
            if let b = boards.firstIndex(where: { $0.id == board }),
               let i = boards[b].items.firstIndex(where: { $0.photo?.id == photo.id }),
               var current = boards[b].items[i].photo {
                fill(&current)
                boards[b].items[i].kind = .photo(current)
            } else if let i = removed[board]?.firstIndex(where: { $0.id == photo.id }) {
                fill(&removed[board, default: []][i])
            }
            persist()
        }
    }

    private func cleanUp(_ user: UUID, _ session: Int) async {
        for (board, photos) in removed {
            for photo in photos {
                guard self.session == session else { return }
                guard !drafts.contains(board), !editing.contains(board), !waiting.contains(board),
                      !boards.contains(where: { $0.photos.contains(where: { $0.id == photo.id }) }) else { continue }
                do {
                    for ref in [photo.full, photo.thumbnail].compactMap({ $0 }) {
                        guard self.session == session, !editing.contains(board), !waiting.contains(board) else { return }
                        guard ref.path.hasPrefix("\(user.uuidString.lowercased())/board-") else { continue }
                        guard let storage, ref.provider == storage.providerId else { throw URLError(.unsupportedURL) }
                        try await storage.delete(ref)
                    }
                    guard self.session == session else { return }
                    files.remove(photo.file(false), user)
                    files.remove(photo.file(true), user)
                    removed[board]?.removeAll { $0 == photo }
                    if removed[board]?.isEmpty == true { removed[board] = nil }
                    persist()
                } catch { continue }
            }
        }
    }

    func image(_ photo: ChallengeDay.Photo, pixels: Int, thumbnail: Bool) async -> UIImage? {
        #if DEBUG
        if let picture = VisionBoardExample.image(photo.id) { return picture }
        #endif
        guard let userId else { return nil }
        let session = session, small = thumbnail || photo.videoSeconds != nil
        let file = photo.file(small), local = files.read(file, userId)
        var bytes = local
        if bytes == nil, files.hasDisk, storage != nil, let ref = small ? photo.thumbnail : photo.full {
            bytes = try? await MediaResolver.shared.fetchBytes(for: ref)
        }
        guard let data = bytes, self.session == session else { return nil }
        let image = await decoder.downsample(data, pixels: pixels)
        guard self.session == session else { return nil }
        if image != nil, local == nil,
           boards.contains(where: { $0.photos.contains(where: { $0.id == photo.id }) }) {
            try? files.write(data, file, userId)
        }
        return image
    }

    func video(_ photo: ChallengeDay.Photo) async -> URL? {
        guard let userId else { return nil }
        if let file = files.url(photo.file(false), userId), FileManager.default.fileExists(atPath: file.path) { return file }
        guard files.hasDisk, storage != nil, let ref = photo.full else { return nil }
        let url = try? await MediaResolver.shared.signedURL(for: ref)
        return self.userId == userId ? url : nil
    }
}

/// A page can ask for dozens of images at once. Decode one at a time off the main actor.
private actor BoardImageDecoder {
    func downsample(_ data: Data, pixels: Int) -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels]
        guard !Task.isCancelled, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

private extension ChallengeDay.Photo {
    func file(_ small: Bool) -> String {
        id.uuidString + (small ? "-thumb" : videoSeconds == nil ? "-image" : ".mp4")
    }
}

/// A nil root keeps the same encoded files in memory, including across
/// simulated restarts in tests.
nonisolated final class BoardFiles: Sendable {
    let queue = DispatchQueue(label: "com.jonsung.DailyCadence.boards", qos: .utility)
    private let root: URL?
    private let memory = Mutex<[UUID: [String: Data]]>([:])

    var hasDisk: Bool { root != nil }

    @MainActor static var inMemory: Bool {
        DevFlags.isUnitTesting || ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    }

    @MainActor init(root: URL?) { self.root = Self.inMemory ? nil : root }

    func url(_ name: String, _ user: UUID) -> URL? { root?.appending(path: user.uuidString).appending(path: name) }
    func read(_ name: String, _ user: UUID) -> Data? { try? uploadData(name, user) }

    /// A missing file can be skipped. A temporary read error should retry.
    func uploadData(_ name: String, _ user: UUID) throws -> Data? {
        guard let file = url(name, user) else { return memory.withLock { $0[user]?[name] } }
        do { return try Data(contentsOf: file, options: .mappedIfSafe) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    func write(_ data: Data, _ name: String, _ user: UUID) throws {
        guard let file = url(name, user) else { return memory.withLock { $0[user, default: [:]][name] = data } }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    func remove(_ name: String, _ user: UUID) {
        if let file = url(name, user) { try? FileManager.default.removeItem(at: file) }
        memory.withLock { $0[user]?[name] = nil }
    }

    func setAside(_ user: UUID) {
        let name = "boards-\(UUID()).json"
        if let file = url("boards.json", user) {
            try? FileManager.default.moveItem(at: file, to: file.deletingLastPathComponent().appending(path: name))
        } else if let data = read("boards.json", user) {
            try? write(data, name, user)
            remove("boards.json", user)
        }
    }

    /// A file that couldn't be read may be the only copy of something.
    func hasSetAside(_ user: UUID) -> Bool {
        let names = root.map { (try? FileManager.default.contentsOfDirectory(atPath: $0.appending(path: user.uuidString).path)) ?? [] }
            ?? memory.withLock { Array(($0[user] ?? [:]).keys) }
        return names.contains { $0.hasPrefix("boards-") }
    }

    func erase(_ user: UUID) {
        if let root { try? FileManager.default.removeItem(at: root.appending(path: user.uuidString)) }
        memory.withLock { $0[user] = nil }
    }
}
