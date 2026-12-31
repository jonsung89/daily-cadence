import Foundation
import SwiftUI

/// One block in a note's body: a stretch of styled text, or a photo or video.
/// The body is a list of these from top to bottom.
///
/// The id stays the same while a block is edited.
struct TextBlock: Hashable, Identifiable, Codable {
    let id: UUID
    var kind: Kind
    /// How a photo sits with the ones next to it and the text. `nil` for text,
    /// and for photos from before there was a choice.
    var placement: MediaPlacement?

    enum Kind: Hashable, Codable {
        case paragraph(RichText)
        case media(MediaPayload, size: MediaBlockSize)
        /// Something a newer version of the app added, as it was saved. It's
        /// kept so that editing the note here doesn't delete it.
        case unsupported(Data)
    }

    init(id: UUID = UUID(), kind: Kind, placement: MediaPlacement? = nil) {
        self.id = id
        self.kind = kind
        self.placement = placement
    }

    static func paragraph(_ text: RichText = RichText()) -> TextBlock {
        TextBlock(kind: .paragraph(text))
    }

    static func media(
        _ payload: MediaPayload, size: MediaBlockSize = .medium, placement: MediaPlacement? = nil
    ) -> TextBlock {
        TextBlock(kind: .media(payload, size: size), placement: placement)
    }

    var text: RichText? {
        if case .paragraph(let text) = kind { return text }
        return nil
    }

    var media: MediaPayload? {
        if case .media(let payload, _) = kind { return payload }
        return nil
    }

    var isEmptyParagraph: Bool { text?.isEmpty == true }
    var isParagraph: Bool { text != nil }
    var isMedia: Bool { media != nil }

    /// Photo or video, for a media block.
    var mediaKind: MediaPayload.Kind? { media?.kind }
}

/// How a photo sits in a note.
struct MediaPlacement: Hashable, Codable {
    /// Photos next to each other with the same group are laid out together.
    var group: UUID?
    var layout: Layout
    /// Which side the photo is on, for `wrap`.
    var side: Side?

    enum Layout: String, Codable, CaseIterable {
        /// One below the other, as wide as its size says.
        case full
        /// A row that scrolls sideways.
        case scroll
        case grid
        /// Beside the text that comes after it.
        case wrap
    }

    enum Side: String, Codable {
        case left, right
    }
}

/// A note's body as it's shown: text, and photos that belong together.
enum BodySegment: Hashable, Identifiable {
    /// With `beside`, those photos sit next to it and the text flows around.
    case text(TextBlock, beside: Group? = nil)
    case media(Group)

    /// Photos laid out together. There's at least one.
    struct Group: Hashable {
        var blocks: [TextBlock]
        var placement: MediaPlacement
    }

    var id: UUID {
        switch self {
        case .text(let block, _): block.id
        case .media(let group): group.blocks[0].id
        }
    }
}

extension [TextBlock] {
    /// Its checkboxes alone, nothing checked. `nil` when there are none.
    var checklist: RichText? {
        let items = compactMap(\.text).flatMap(\.rows).filter { $0.line.kind == .check }
        guard !items.isEmpty else { return nil }
        return RichText(items: items.map { ($0.text.text, RichText.Line(kind: .check, indent: $0.line.indent)) })
    }

    /// For the next time a repeating note comes around.
    var unchecked: [TextBlock] {
        map { block in
            guard let text = block.text, text.lines.contains(where: \.isChecked) else { return block }
            var block = block
            block.kind = .paragraph(text.unchecked)
            return block
        }
    }

    /// Leaves out blocks this version can't show. Without `wrapsText`, photos
    /// meant to sit beside text go above it, for narrow cards and large text.
    func segments(wrapsText: Bool = true) -> [BodySegment] {
        reduce(into: []) { result, block in
            switch block.kind {
            case .paragraph:
                if wrapsText, case .media(let group)? = result.last, group.placement.layout == .wrap {
                    result[result.count - 1] = .text(block, beside: group)
                } else {
                    result.append(.text(block))
                }
            case .media:
                if let group = block.placement?.group, case .media(var last)? = result.last,
                   last.placement.group == group {
                    last.blocks.append(block)
                    result[result.count - 1] = .media(last)
                } else {
                    result.append(.media(.init(blocks: [block], placement: block.placement ?? MediaPlacement(layout: .full))))
                }
            case .unsupported:
                break
            }
        }
    }
}

/// User-controlled display size for an inline media block. Mirrors
/// Apple Notes' "View as Small / Medium / Large Image" menu — coarse
/// presets give meaningful control without the fiddly precision of
/// per-pixel resize handles. The Phase 1 sweet spot for a one-handed
/// journaling flow.
///
/// `widthFraction` is multiplied by the card's content width when
/// rendering. Heights remain proportional to the asset's aspect ratio.
enum MediaBlockSize: String, Hashable, Codable, CaseIterable, Identifiable {
    case small
    case medium
    case large

    var id: String { rawValue }

    /// Fraction of the card's content width.
    var widthFraction: CGFloat {
        switch self {
        case .small:  return 0.45
        case .medium: return 0.75
        case .large:  return 1.0
        }
    }

    /// How the block aligns within the card's content width when its
    /// rendered width is less than the full content width. Small + medium
    /// center for visual balance; large naturally fills the row.
    var horizontalAlignment: Alignment {
        switch self {
        case .small, .medium: return .center
        case .large:          return .leading  // fills the row anyway
        }
    }

    var title: String {
        switch self {
        case .small:  return "Small"
        case .medium: return "Medium"
        case .large:  return "Large"
        }
    }
}

extension [TextBlock] {
    /// Stands in for a title where a note has none, in lists and alerts.
    var firstWords: String {
        guard let line = lazy.compactMap(\.text?.trimmed.text).first(where: { !$0.isEmpty })?.prefix(while: { $0 != "\n" }) else {
            return switch lazy.compactMap(\.mediaKind).first {
            case .video: "Video"
            case .image: "Photo"
            case nil: ""
            }
        }
        guard line.count > 80 else { return line.trimmingCharacters(in: .whitespaces) }
        let start = line.prefix(60)
        return start[..<(start.lastIndex(of: " ") ?? start.endIndex)] + "…"
    }
}
