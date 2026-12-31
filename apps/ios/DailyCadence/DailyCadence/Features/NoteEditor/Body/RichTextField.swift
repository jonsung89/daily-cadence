import SwiftUI

/// Room a photo takes at the top of a text, on one side. The text flows beside
/// it and then below.
struct TextCutout: Hashable {
    var side: MediaPlacement.Side
    /// Of the text's own width.
    var widthFraction: CGFloat
    /// Width divided by height.
    var aspectRatio: CGFloat
    var spacing: CGFloat = 14
}

/// One stretch of a note's text while it's being written. UIKit, because
/// SwiftUI's editor can't flow text round a photo or keep lists.
struct RichTextField: UIViewRepresentable {
    let id: UUID
    let text: RichText
    let controller: RichTextController
    /// Shown while the whole text is empty.
    var placeholder = ""
    /// Shown in the empty lines, one each.
    var linePrompts: [String] = []
    /// How the first words look, before there are any to go by.
    var startingLook: RichText.Look?
    var cutout: TextCutout?
    let onChange: (RichText) -> Void
    /// Backspace at the very start.
    var onDeleteAtStart: () -> Void = {}

    func makeUIView(context: Context) -> RichTextEditor {
        RichTextEditor(controller: controller)
    }

    func updateUIView(_ view: RichTextEditor, context: Context) {
        view.id = id
        view.onChange = onChange
        view.onDeleteAtStart = onDeleteAtStart
        view.placeholder = placeholder
        view.linePrompts = linePrompts
        view.startingLook = startingLook
        view.cutout = cutout
        view.tintColor = UIColor(Color.DS.sageDeep)
        view.textView.styler = RichTextStyler(textSize: context.environment.dynamicTypeSize)
        view.show(text)
        view.setNeedsLayout()
        controller.register(view)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: RichTextEditor, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        return CGSize(width: width, height: max(44, uiView.height(for: width)))
    }

    static func dismantleUIView(_ view: RichTextEditor, coordinator: ()) {
        view.controller.unregister(view)
    }
}
