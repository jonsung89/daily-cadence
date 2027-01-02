import SwiftUI

enum BoardTool: String, CaseIterable {
    case photos = "Photos", text = "Text", stickers = "Stickers", draw = "Draw", layout = "Layout"

    var symbol: String {
        switch self {
        case .photos: "photo"
        case .text: "textformat"
        case .stickers: "face.smiling"
        case .draw: "pencil.tip"
        case .layout: "rectangle.split.2x2"
        }
    }
}

@Observable
final class BoardSession {
    private(set) var history: BoardHistory
    let owner: UUID?
    private let store: VisionBoardStore
    /// Only the selected layer reads this during a gesture.
    var preview: VisionBoard.Item?
    var selection: UUID?
    private(set) var draft: VisionBoard.Item?
    var writing: Bool { draft != nil }
    private var group = UUID()
    private var newWords = false
    var tool: BoardTool?
    var pen = BoardPen()
    var picking = false
    var busy = false
    private var arrangeBatch = false

    convenience init(challengeId: UUID?) {
        self.init(challengeId: challengeId, store: .shared)
    }

    init(challengeId: UUID?, store: VisionBoardStore) {
        self.store = store
        owner = store.userId
        let board = challengeId.flatMap { store.board(for: $0) }
            ?? VisionBoard(id: challengeId ?? UUID(), challengeId: challengeId)
        history = BoardHistory(board)
        #if DEBUG
        if ChallengeExample.page != nil {
            tool = VisionBoardExample.tool
            if VisionBoardExample.selectText {
                selection = board.items.first { if case .words = $0.kind { return true }; return false }?.id
                if VisionBoardExample.writing { draft = selected }
            }
        }
        #endif
    }

    var board: VisionBoard { history.board }
    var selected: VisionBoard.Item? { draft ?? board.items.first { $0.id == selection } }
    var words: VisionBoard.Words? {
        if case .words(let words) = selected?.kind { return words }
        return nil
    }

    func select(_ id: UUID?, tap: Bool = false) {
        let edit = tap && id == selection && words != nil && !writing
        finishWriting()
        selection = id
        if edit { group = UUID(); draft = selected }
        tool = nil
    }

    private var emptyWords: Bool {
        words?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true
    }

    func finishWriting() {
        guard let item = draft else { return }
        let empty = emptyWords
        draft = nil
        newWords = false
        if empty {
            change(group: group) { $0.items.removeAll { $0.id == item.id } }
            selection = nil
        }
    }

    func receive(_ newer: VisionBoard?) {
        guard let newer, !history.canUndo, !history.canRedo, newer != board else { return }
        history = BoardHistory(newer.deletedAt == nil ? newer : VisionBoard(id: newer.id, challengeId: newer.challengeId))
        (draft, selection) = (nil, nil)
    }

    func choose(_ next: BoardTool) {
        let previous = tool
        select(nil)
        switch next {
        case .photos: picking = true
        case .text:
            let words = VisionBoard.Words(text: "")
            newWords = true
            group = UUID()
            draft = VisionBoard.Item(center: freeSpot, size: words.size, kind: .words(words))
            selection = draft?.id
        default: tool = previous == next ? nil : next
        }
    }

    /// The middle of the board, or the nearest spot that isn't on top of other words.
    private var freeSpot: CGPoint {
        let taken = board.items.filter { if case .words = $0.kind { true } else { false } }.map(\.bounds)
        let y = [380.0, 530, 230, 660, 120].first { y in
            let room = CGRect(x: 35, y: y - 60, width: 320, height: 120)
            return !taken.contains { $0.intersects(room) }
        }
        return CGPoint(x: VisionBoard.width / 2, y: y ?? 380)
    }

    func add(_ sticker: VisionBoard.Sticker) {
        let item = VisionBoard.Item(size: sticker.size, rotation: Double(board.items.count * 31 % 13 - 6), kind: .sticker(sticker))
        append(item)
        select(item.id)
    }

    func add(_ photo: ChallengeDay.Photo, first: Bool) {
        if first { arrangeBatch = board.photos.isEmpty; group = UUID() }
        let offset = Double(board.photos.count % 5) * 16
        let item = VisionBoard.Item(center: CGPoint(x: 165 + offset, y: 350 + offset),
                                    size: CGSize(width: 160, height: 190), framed: true, kind: .photo(photo))
        change(group: group) { page in
            if arrangeBatch {
                let index = page.items.lastIndex { $0.photo != nil }.map { $0 + 1 } ?? 0
                page.items.insert(item, at: index)
                page.arrange(page.layout)
            } else {
                page.items.append(item)
            }
        }
        select(arrangeBatch ? nil : item.id)
    }

    func append(_ item: VisionBoard.Item) { change { $0.items.append(item) } }

    func change(group id: UUID? = nil, _ edit: (inout VisionBoard) -> Void) {
        if history.change(group: id, edit) { save() }
    }

    private func save() { if owner == store.userId { store.save(board) } }

    func step(redo: Bool) {
        let droppingDraft = newWords && emptyWords
        select(nil)
        // Dropping empty new words already undid this run of typing.
        if droppingDraft && !redo { return }
        if redo { history.redo() } else { history.undo() }
        save()
    }

    func replace(_ item: VisionBoard.Item) {
        guard let index = board.items.firstIndex(where: { $0.id == item.id }) else { return }
        change { $0.items[index] = item }
    }

    func remove(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        if let selection, ids.contains(selection) { select(nil) }
        change { $0.items.removeAll { ids.contains($0.id) } }
    }

    func layer(_ direction: Int) -> Int? {
        guard let index = board.items.firstIndex(where: { $0.id == selection }) else { return nil }
        let item = board.items[index]
        return stride(from: index + direction, to: direction > 0 ? board.items.count : -1, by: direction)
            .first { item.overlaps(board.items[$0]) }
    }

    func moveLayer(_ direction: Int) {
        guard let from = board.items.firstIndex(where: { $0.id == selection }), let to = layer(direction) else { return }
        change { page in page.items.move(fromOffsets: [from], toOffset: to + (direction > 0 ? 1 : 0)) }
    }

    func style(_ edit: (inout VisionBoard.Words) -> Void) {
        guard var item = selected, var words else { return }
        edit(&words)
        item.kind = .words(words)
        item.size = words.size
        if writing { draft = item }
        guard !words.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        change(group: writing ? group : nil) { page in
            if let i = page.items.firstIndex(where: { $0.id == item.id }) { page.items[i] = item }
            else { page.items.append(item) }
        }
    }

    var text: Binding<String> {
        Binding(get: { self.words?.text ?? "" }, set: { text in self.style { $0.text = text } })
    }
}

/// Makes or changes a board. Shown over the whole screen.
struct VisionBoardEditor: View {
    let challengeId: UUID?
    let facts: VisionBoardFacts
    var onDone: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var session: BoardSession
    @State private var space = CGRect.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let store = VisionBoardStore.shared

    init(challengeId: UUID?, facts: VisionBoardFacts, onDone: @escaping () -> Void = {}) {
        (self.challengeId, self.facts, self.onDone) = (challengeId, facts, onDone)
        _session = State(initialValue: BoardSession(challengeId: challengeId))
    }

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let now = challengeId.flatMap { ChallengeStore.shared.challenge($0)?.boardFacts } ?? facts
            ZStack {
                now.color.background.ignoresSafeArea()
                BoardViewport(writing: session.draft?.bounds, space: space) { scale in canvas(now, scale: scale) }
                if session.board.isEmpty && !session.writing && session.tool == nil && !session.busy {
                    Button { session.choose(.photos) } label: {
                        VStack(spacing: 10) {
                            Image(systemName: "photo.badge.plus").font(.title)
                            Text("Add photos to start").font(.DS.serif(size: 24, weight: .semibold))
                        }
                        .multilineTextAlignment(.center).padding(20)
                    }
                    .buttonStyle(.glass).padding()
                }
                VStack(spacing: 8) {
                    controls.disabled(session.busy)
                    if store.saveFailed {
                        Text("Couldn’t save on this device. Free up some space and try again.")
                            .font(.DS.body).padding().background(now.color.card, in: .rect(cornerRadius: 16))
                    }
                    Spacer(minLength: 0).frame(maxWidth: .infinity)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { space = $0 }
                    if session.busy {
                        HStack {
                            ProgressView("Adding photos and videos")
                            Button("Cancel") { session.busy = false }.frame(minHeight: 44)
                        }.padding(.horizontal).glassEffect()
                    } else {
                        BoardTools(session: session, color: now.color)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: session.tool)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 4).frame(maxWidth: 560)
            }
            .tint(now.color.accent)
            .foregroundStyle(now.color.ink)
        }
        .toolbar(.hidden, for: .navigationBar, .tabBar)
        .interactiveDismissDisabled()
        .modifier(BoardImport(session: session))
        .onAppear {
            store.beginEditing(session.board.id)
            session.receive(store.boards.first { $0.id == session.board.id })
        }
        .onChange(of: store.userId) { _, user in if session.owner != user { finish() } }
    }

    private func finish() {
        session.finishWriting()
        if session.owner == store.userId { store.endEditing(session.board.id) }
        onDone()
        dismiss()
    }

    private var controls: some View {
        HStack(spacing: 6) {
            control("Undo", "arrow.uturn.backward") { session.step(redo: false) }
                .disabled(!session.history.canUndo)
            if session.history.canRedo { control("Redo", "arrow.uturn.forward") { session.step(redo: true) } }
            if let id = session.selection, !session.writing {
                control("Remove", "trash") { session.remove([id]) }
                if session.words != nil {
                    control("Edit words", "pencil") { session.select(id, tap: true) }
                }
                Menu {
                    Button("Bring forward", systemImage: "square.2.layers.3d.top.filled") { session.moveLayer(1) }
                        .disabled(session.layer(1) == nil)
                    Button("Send backward", systemImage: "square.2.layers.3d.bottom.filled") { session.moveLayer(-1) }
                        .disabled(session.layer(-1) == nil)
                } label: {
                    Image(systemName: "square.2.layers.3d").frame(width: 44, height: 44)
                }
                .glassEffect().accessibilityLabel("Layers")
            }
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                Button("Done", action: finish).font(.DS.sans(size: 15, weight: .semibold))
                    .controlSize(.large).buttonStyle(.glass).fixedSize()
                control("Done", "checkmark", action: finish)
            }
        }
    }

    private func control(_ name: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 44, height: 44) }
            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel(name)
    }

    private func canvas(_ facts: VisionBoardFacts, scale: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            session.board.paper(facts.color)
            ForEach(session.board.items) { item in
                let selected = item.id == session.selection
                EditablePiece(item: item, facts: facts, session: session, selected: selected, scale: scale)
                    .opacity(!session.writing ? 1 : selected ? 0 : 0.3)
            }
            BoardTouches(session: session, scale: scale)
                .accessibilityHidden(true).allowsHitTesting(!session.busy && !session.writing)
        }
        .overlay {
            if let item = session.draft, let words = session.words {
                Color.clear.contentShape(Rectangle()).onTapGesture { session.finishWriting() }
                BoardWords(words: words, session: session)
                    .scaleEffect(item.scale).rotationEffect(.degrees(item.rotation)).position(item.center)
            }
        }
        .dynamicTypeSize(.large).clipped()
    }
}

private struct EditablePiece: View {
    let item: VisionBoard.Item
    let facts: VisionBoardFacts
    let session: BoardSession
    let selected: Bool
    let scale: CGFloat

    var body: some View {
        let current = selected ? session.preview ?? item : item
        let width = current.size.width * current.scale, height = current.size.height * current.scale
        BoardPiece(item: item, facts: facts, editor: true, scale: scale)
            .scaleEffect(current.scale)
            .frame(width: width, height: height)
            .overlay {
                if selected {
                    Rectangle().stroke(facts.color.noteMark.opacity(0.65), lineWidth: 9)
                        .overlay(Rectangle().stroke(.white, lineWidth: 2.5))
                        .overlay(alignment: .bottomTrailing) {
                            Circle().fill(facts.color.noteMark).stroke(.white, lineWidth: 4)
                                .frame(width: 26, height: 26).offset(x: 13, y: 13)
                        }
                }
            }
            .rotationEffect(.degrees(current.rotation))
            .frame(minWidth: 44 / max(0.1, scale), minHeight: 44 / max(0.1, scale))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { session.select(item.id, tap: true) }
            .accessibilityAction(named: "Move left") { adjust(x: -10) }
            .accessibilityAction(named: "Move right") { adjust(x: 10) }
            .accessibilityAction(named: "Move up") { adjust(y: -10) }
            .accessibilityAction(named: "Move down") { adjust(y: 10) }
            .accessibilityAction(named: "Bigger") { adjust(zoom: 1.1) }
            .accessibilityAction(named: "Smaller") { adjust(zoom: 1 / 1.1) }
            .accessibilityAction(named: "Turn") { adjust(degrees: 15) }
            .accessibilityAction(named: "Remove") { session.remove([item.id]) }
            .position(current.center)
    }

    private var label: String {
        switch item.kind {
        case .photo(let photo): photo.videoSeconds == nil ? "Photo" : "Video"
        case .words(let words): words.text.isEmpty ? "Words" : words.text
        case .stroke: "Drawing"
        case .sticker(.day): "Day \(facts.dayNumber) of \(facts.length)"
        case .sticker(.ring): "\(facts.tasksDone) of \(facts.tasks) tasks done"
        case .sticker(.torn): "\(facts.name), \(facts.dates)"
        case .sticker(let sticker): sticker.rawValue
        }
    }

    private func adjust(x: Double = 0, y: Double = 0, zoom: Double = 1, degrees: Double = 0) {
        let end = CGPoint(x: item.center.x + x, y: item.center.y + y)
        var changed = item.transformed(from: item.center, to: end, zoom: zoom, degrees: degrees)
        changed.keepReachable()
        session.replace(changed)
    }
}
