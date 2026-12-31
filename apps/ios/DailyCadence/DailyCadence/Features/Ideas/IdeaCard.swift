import SwiftUI

/// An example, drawn as the real card would look.
struct IdeaCard: View {
    let idea: NoteIdea
    /// For cards with a drawing on them.
    var minHeight: CGFloat = 180

    var body: some View {
        KeepCard(note: idea.note, showsActions: false, minDrawingHeight: minHeight)
            .fixedSize(horizontal: false, vertical: true)
            .allowsHitTesting(false)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }
}
