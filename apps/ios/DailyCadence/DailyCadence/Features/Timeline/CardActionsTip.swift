import SwiftUI
import TipKit

struct CardActionsTip: Tip {
    static let userDidUseContextMenu = Event(id: "card.actions.userDidUseContextMenu")

    var title: Text { Text("Pin or delete a card") }
    var message: Text? { Text("Touch and hold any card to see options.") }
    var image: Image? { Image(systemName: "hand.tap.fill") }
    var options: [any TipOption] { [Tips.MaxDisplayCount(1)] }

    var rules: [Rule] {
        [
            #Rule(Self.userDidUseContextMenu) { event in
                event.donations.count == 0
            }
        ]
    }

    static func usedCardActions() {
        Task { await userDidUseContextMenu.donate() }
    }
}
