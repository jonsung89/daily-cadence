import Foundation
import UIKit

/// Phase F.1.2.bgcache — process-wide cache of decoded `UIImage`s for
/// note background photos. Keyed by the `backgrounds.id` UUID-string
/// (stable across app launches, RLS-scoped to the user). Solves the
/// "image-bg card flickers when re-rendered" problem: without a cache,
/// every body re-evaluation calls `UIImage(data:)` which re-decodes the
/// JPEG bytes — even when the underlying photo is unchanged. The
/// re-decode is sub-perceptible at typical sizes but stacks visibly when
/// the parent view re-renders (e.g., when `hasLoaded` flips during a
/// post-navigation refetch and cascades through `TimelineScreen`).
///
/// **Pattern**: identical shape to what `SDWebImage` / `Kingfisher` /
/// `Nuke` use internally for their decoded-image tier, and to what
/// `URLCache` + `NSCache` provide for SwiftUI's own `AsyncImage`. Apple's
/// UIKit uses NSCache extensively for the same reason.
///
/// **Why NSCache** (not a plain `[String: UIImage]`): NSCache automatic
/// eviction under memory pressure means we don't have to manage size or
/// reason about cap policies. Concurrency-safe by design.
///
/// **Cache key contract**: caller-provided `key` is the
/// `backgrounds.id.uuidString`. A photo that isn't uploaded yet has no key.
/// Those are found by their bytes, and only a few are kept.
///
/// **No invalidation method needed**: each `backgrounds` row is
/// immutable once written (we always INSERT a new row on edit rather
/// than UPDATE — see Phase F.1.2.bgpersist). So a given key always
/// resolves to the same bytes; once cached, it stays correct until
/// memory eviction.
final class BackgroundImageCache {
    static let shared = BackgroundImageCache()

    private let cache = NSCache<NSString, UIImage>()

    private let unsaved = NSCache<NSData, UIImage>()

    private init() { unsaved.countLimit = 6 }

    /// Returns `nil` only for bytes that aren't an image.
    func image(forKey key: String?, data: Data) -> UIImage? {
        if let key, let cached = cache.object(forKey: key as NSString) {
            return cached
        }
        if key == nil, let image = unsaved.object(forKey: data as NSData) { return image }
        guard let image = UIImage(data: data) else { return nil }
        if let key {
            cache.setObject(image, forKey: key as NSString)
        } else {
            unsaved.setObject(image, forKey: data as NSData)
        }
        return image
    }
}
