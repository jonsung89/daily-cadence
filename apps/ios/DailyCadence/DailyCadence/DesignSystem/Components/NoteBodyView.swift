import SwiftUI

/// The text and photos of a note on a card.
struct NoteBodyView: View {
    let segments: [BodySegment]
    let foreground: CardForeground
    /// Lets the checkboxes be tapped.
    var noteId: UUID?
    var mediaTapHandler: MediaTapHandler?
    var onOpen: (() -> Void)?
    /// The card's own side padding, for photos that scroll to its edges.
    var bleed: CGFloat = 0

    /// Long lists and long paragraphs are cut short, so one note can't fill
    /// the screen.
    private let maxRows = 8
    private let maxLines = 6

    var body: some View {
        ForEach(segments) { segment in
            switch segment {
            case .text(let block, let beside):
                if let text = block.text, !text.isBlank || beside != nil {
                    textView(text, of: block.id, beside: beside)
                }
            case .media(let group):
                media(group)
            }
        }
    }

    private func textView(_ text: RichText, of id: UUID, beside: BodySegment.Group?) -> some View {
        let cutout = beside.map { MediaGroupView.cutout(for: $0.blocks, placement: $0.placement) }
        return RichTextView(
            text: text, foreground: foreground.primary, maxRows: maxRows, cutout: cutout,
            onToggle: noteId.map { noteId in
                { TimelineStore.shared.toggleCheck(noteId: noteId, block: id, line: $0) }
            }
        )
        .lineLimit(beside == nil ? maxLines : maxLines * 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { onOpen?() }
        .overlay(alignment: .topLeading) {
            if let beside, let cutout {
                GeometryReader { geometry in
                    media(beside)
                        .frame(width: geometry.size.width * cutout.widthFraction)
                        .frame(maxWidth: .infinity, alignment: cutout.side == .left ? .leading : .trailing)
                }
            }
        }
    }

    private func media(_ group: BodySegment.Group) -> some View {
        MediaGroupView(blocks: group.blocks, placement: group.placement, mediaTapHandler: mediaTapHandler,
                       maxShown: 4, gridSpacing: 3, bleed: bleed)
    }
}
