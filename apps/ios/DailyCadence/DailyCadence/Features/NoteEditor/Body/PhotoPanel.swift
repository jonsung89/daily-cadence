import SwiftUI

/// How the photos laid out with `id` sit in the note.
struct PhotoPanel: View {
    let draft: NoteDraftStore
    let id: UUID
    let onAdd: () -> Void
    let onClose: () -> Void

    @State private var isReordering = false
    @State private var isCropping = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var group: [TextBlock] { draft.mediaGroup(of: id) }
    private var placement: MediaPlacement { draft.placement(of: id) }

    var body: some View {
        let group = group
        NotePanelCard(title: isReordering ? "Reorder photos" : "Photos", onClose: onClose) {
            if isReordering {
                PhotoReorderRow(blocks: group, picked: id, onMove: move, onDone: { isReordering = false })
            } else {
                options(for: group)
            }
        }
        .onChange(of: group.isEmpty, initial: true) { _, isEmpty in
            if isEmpty { onClose() }
        }
        .onChange(of: group.count) { _, count in
            if count < 2 { isReordering = false }
        }
        .sheet(isPresented: $isCropping) {
            if let payload = group.first(where: { $0.id == id })?.media {
                PhotoCropSheet(payload: payload) { cropped in
                    change { draft.replaceMedia(id: id, with: cropped) }
                }
            }
        }
    }

    private func options(for group: [TextBlock]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(MediaPlacement.Layout.choices, id: \.self, content: layoutButton)
            }
            .padding(.bottom, 4)
            PanelRow(label: "Size") {
                PanelSegments(options: MediaBlockSize.allCases.map { ($0, $0.title) }, selection: size(of: group)) { size in
                    guard size != self.size(of: group) else { return }
                    change { draft.setSize(size, forGroupOf: id) }
                }
            }
            if placement.layout == .wrap {
                PanelRow(label: "Side") {
                    PanelSegments(options: [(.left, "Left"), (.right, "Right")], selection: side) { side in
                        guard side != self.side else { return }
                        change { draft.setLayout(.wrap, side: side, forGroupOf: id) }
                    }
                }
            }
            LazyVGrid(columns: columns, spacing: 8) {
                action("Add", symbol: "plus", action: onAdd)
                action("Crop", symbol: "crop") { isCropping = true }
                    .disabled(group.first { $0.id == id }?.mediaKind != .image)
                action("Reorder", symbol: "arrow.left.arrow.right") { isReordering = true }
                    .disabled(group.count < 2)
                action("Remove", symbol: "trash") {
                    change { draft.removeBlock(id: id) }
                    onClose()
                }
            }
        }
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: typeSize.isAccessibilitySize ? 2 : 4)
    }

    private func layoutButton(_ layout: MediaPlacement.Layout) -> some View {
        let isSelected = placement.layout == layout
        return Button {
            guard !isSelected else { return }
            change { draft.setLayout(layout, forGroupOf: id) }
        } label: {
            VStack(spacing: 6) {
                PhotoLayoutDrawing(layout: layout)
                    .frame(maxWidth: .infinity)
                    .frame(height: 72)
                    .background(PanelMetrics.fill, in: .rect(cornerRadius: PanelMetrics.radius))
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: PanelMetrics.radius + 2)
                                .strokeBorder(Color.DS.sageDeep, lineWidth: 2.5)
                                .padding(-2)
                        }
                    }
                Text(layout.title)
                    .font(.DS.sans(size: 13, weight: .medium))
                    .foregroundStyle(Color.DS.ink)
                    .multilineTextAlignment(.center)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func action(_ name: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 16))
                    .frame(height: 20)
                Text(name)
                    .font(.DS.sans(size: 13, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.vertical, 8)
        }
        .buttonStyle(PanelButtonStyle(minHeight: 56))
    }

    private func size(of group: [TextBlock]) -> MediaBlockSize {
        guard case .media(_, let size)? = group.first?.kind else { return .medium }
        return size
    }

    private var side: MediaPlacement.Side { placement.side ?? .right }

    private func move(_ block: UUID, to place: Int) {
        change { draft.moveMedia(id: block, to: place) }
    }

    private func change(_ make: () -> Void) {
        draft.willChange()
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22), make)
    }
}

private extension MediaPlacement.Layout {
    static let choices: [Self] = [.scroll, .grid, .wrap, .full]

    var title: String {
        switch self {
        case .scroll: "Side scroll"
        case .grid: "Grid"
        case .wrap: "Beside text"
        case .full: "Full width"
        }
    }
}
