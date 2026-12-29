import Testing
import UIKit
@testable import DailyCadence

struct ChecklistFieldTests {
    /// Fast typing right after Return belongs to the next item, not this one.
    @Test func typingBeforeTheNextRowIsReadyMovesToIt() {
        let registry = ChecklistField.Registry()
        var returns = 0
        func row(_ text: String) -> (ChecklistField.Coordinator, UITextView) {
            let field = ChecklistField(
                id: UUID(), registry: registry, text: text, isDone: false, startsEditing: false,
                onChange: { _ in }, onReturn: { returns += 1 }, onPasteLines: { _ in }, onDeleteEmpty: {}
            )
            let view = UITextView()
            view.text = text
            return (field.makeCoordinator(), view)
        }
        func type(_ text: String, in row: (ChecklistField.Coordinator, UITextView)) -> Bool {
            let end = NSRange(location: (row.1.text as NSString).length, length: 0)
            return row.0.textView(row.1, shouldChangeTextIn: end, replacementText: text)
        }

        let first = row("Milk")
        #expect(!type("\n", in: first))
        for key in ["E", "g", "g", "s", "\n", "T"] { #expect(!type(key, in: first)) }
        #expect(first.1.text == "Milk")
        #expect(returns == 1)

        let second = row("")
        second.0.textViewDidBeginEditing(second.1)
        #expect(second.1.text == "Eggs")
        #expect(returns == 2)

        let third = row("")
        third.0.textViewDidBeginEditing(third.1)
        #expect(third.1.text == "T")
        #expect(registry.heldText == nil)

        // Return in an empty item ends the list, so nothing is held.
        #expect(!type("\n", in: row("")))
        #expect(registry.heldText == nil)
    }
}
