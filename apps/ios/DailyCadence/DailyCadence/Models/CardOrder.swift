import Foundation

/// The order of a day's cards on the Board's Cards layout.
///
/// Each note carries its own place in `MockNote.position`, saved in
/// `notes.position`, so the order comes back after a relaunch and on other
/// devices. `TimelineStore.moveCard` and `resetCardOrder` change it.
enum CardOrder {
    /// By position. Notes without one, like those added after the last move,
    /// go to the end in the order they came. The sort is stable.
    static func sorted(_ notes: [MockNote]) -> [MockNote] {
        notes.sorted { ($0.position ?? .infinity) < ($1.position ?? .infinity) }
    }

    /// Puts one card in another's slot, shifting the ones between: dragged
    /// back it lands before the target, dragged forward after it.
    ///
    /// Returns only the positions that change. The first move on a day gives
    /// every note one; after that it's usually just the dragged note, which
    /// gets a number between its new neighbors.
    static func move(_ draggedId: UUID, onto targetId: UUID, in notes: [MockNote]) -> [UUID: Double] {
        let cards = sorted(notes)
        guard draggedId != targetId,
              let source = cards.firstIndex(where: { $0.id == draggedId }),
              let target = cards.firstIndex(where: { $0.id == targetId }) else { return [:] }

        var last = cards.compactMap(\.position).last ?? 0
        var slots = cards.map { note -> (id: UUID, position: Double) in
            if let position = note.position { return (id: note.id, position: position) }
            last += 1
            return (id: note.id, position: last)
        }

        slots.remove(at: source)
        let before = target > 0 ? slots[target - 1].position : nil
        let after = target < slots.count ? slots[target].position : nil
        let position: Double = switch (before, after) {
        case (let before?, let after?): before + (after - before) / 2
        case (let before?, nil): before + 1
        case (nil, let after?): after - 1
        case (nil, nil): 1
        }
        slots.insert((id: draggedId, position: position), at: target)

        // Two devices can give different notes the same position, and halving
        // a gap many times uses it up. Either way, number them afresh.
        if zip(slots, slots.dropFirst()).contains(where: { $0.position >= $1.position }) {
            for index in slots.indices { slots[index].position = Double(index + 1) }
        }

        let old = Dictionary(cards.map { ($0.id, $0.position) }, uniquingKeysWith: { first, _ in first })
        return slots.reduce(into: [:]) { changed, slot in
            if old[slot.id] != .some(slot.position) { changed[slot.id] = slot.position }
        }
    }
}
