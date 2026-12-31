import SwiftUI

/// An example, drawn as the real card would look.
struct IdeaCard: View {
    let idea: NoteIdea
    let onStart: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    /// Photos in a row can be swiped here too.
    private var swipes: Bool { idea.prompts.photoLayout == .scroll }

    var body: some View {
        Button(action: onStart) {
            KeepCard(
                note: idea.note,
                mediaTapHandler: MediaTapHandler(activeID: nil, visibleID: nil) { _, _ in onStart() },
                showsActions: false, wrapsText: !typeSize.isAccessibilitySize, minDrawingHeight: 180
            )
            .fixedSize(horizontal: false, vertical: true)
            .allowsHitTesting(swipes)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: idea.note.isMediaNote ? .ignore : .combine)
        .accessibilityLabel("Photo without words", isEnabled: idea.note.isMediaNote)
        // Words around a photo aren't read out with the rest.
        .accessibilityValue(idea.prompts.photoLayout == .wrap ? idea.note.textBodyBlocks.compactMap(\.text?.text).joined(separator: " ") : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onStart)
        .accessibilityHint("Starts a new note that looks like this.")
    }
}
