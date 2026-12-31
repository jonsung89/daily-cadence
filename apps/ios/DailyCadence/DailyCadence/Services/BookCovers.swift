import SwiftUI

/// The pictures of book covers. Once fetched, one stays on the phone, so it's
/// there offline and isn't asked for again.
@MainActor
final class BookCovers {
    static let shared = BookCovers(root: DevFlags.isUnitTesting ? nil : URL.cachesDirectory.appending(path: "BookCovers", directoryHint: .isDirectory))

    static let host = DevFlags.bookHost ?? URL(string: "https://covers.openlibrary.org")!

    private let root: URL?
    private let fetch: (URL) async throws -> Data
    private let images = NSCache<NSString, UIImage>()
    private let edges = NSCache<UIImage, UIColor>()
    private var loading: [Int: Task<UIImage?, Never>] = [:]

    init(root: URL?, fetch: ((URL) async throws -> Data)? = nil) {
        self.root = root
        self.fetch = fetch ?? { url in
            let (data, response) = try await BookFinder.session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            return data
        }
        images.countLimit = 80
    }

    /// The picture if it's at hand already.
    func cached(_ cover: BookCover?) -> UIImage? {
        guard let cover, let key = key(cover) else { return nil }
        if let image = images.object(forKey: key) { return image }
        guard let photo = cover.photo, let image = UIImage(data: photo) else { return nil }
        images.setObject(image, forKey: key)
        return image
    }

    /// `nil` when there's none, or no connection to get it.
    func image(_ cover: BookCover?) async -> UIImage? {
        if let image = cached(cover) { return image }
        guard let cover, cover.photo == nil, let id = cover.id else { return nil }
        if let task = loading[id] { return await task.value }
        let task = Task { await load(id) }
        loading[id] = task
        let image = await task.value
        loading[id] = nil
        if let image, !task.isCancelled, let key = key(cover) { images.setObject(image, forKey: key) }
        return image
    }

    /// The color along a cover's spine, a little darker, for the back of it.
    func edge(of image: UIImage) -> Color {
        if let color = edges.object(forKey: image) { return Color(uiColor: color) }
        guard let source = image.cgImage, let strip = source.cropping(to: CGRect(x: 0, y: 0, width: max(1, source.width / 20), height: source.height)),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return .gray }
        context.interpolationQuality = .medium
        context.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let pixel = context.data?.assumingMemoryBound(to: UInt8.self) else { return .gray }
        func shade(_ value: UInt8) -> CGFloat { CGFloat(value) / 255 * 0.8 }
        let color = UIColor(red: shade(pixel[0]), green: shade(pixel[1]), blue: shade(pixel[2]), alpha: 1)
        edges.setObject(color, forKey: image)
        return Color(uiColor: color)
    }

    private func load(_ id: Int) async -> UIImage? {
        let file = root?.appending(path: "\(id).jpg")
        if let file, let data = try? Data(contentsOf: file), let image = UIImage(data: data) { return image }
        // Without this, a missing cover comes back as an empty picture.
        let url = Self.host.appending(path: "b/id/\(id)-L.jpg").appending(queryItems: [.init(name: "default", value: "false")])
        guard let data = try? await fetch(url), let image = UIImage(data: data), image.size.width > 10, image.size.height > 10, !Task.isCancelled else { return nil }
        if let root, let file {
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        return image
    }

    private func key(_ cover: BookCover) -> NSString? {
        // The start of a JPEG is the same in all of them.
        if let photo = cover.photo { return "photo-\(photo.count)-\(photo.suffix(80).hashValue)" as NSString }
        return cover.id.map { "\($0)" as NSString }
    }

    /// Which books someone reads is their own business once they've left.
    func erase() {
        loading.values.forEach { $0.cancel() }
        loading = [:]
        images.removeAllObjects()
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// The user's own picture, small enough to keep with the note.
    nonisolated static func cover(fromPhoto data: Data) -> BookCover? {
        guard let small = MediaImporter.downscale(data, maxDimension: 480), let image = UIImage(data: small),
              let photo = image.jpegData(compressionQuality: 0.6) else { return nil }
        return BookCover(photo: photo, ratio: image.size.width / image.size.height)
    }
}
