import SwiftUI

struct BoardTools: View {
    let session: BoardSession
    let color: ChallengeColor
    @ScaledMetric private var stickerWidth: CGFloat = 104

    var body: some View {
        VStack(spacing: 8) {
            if session.writing || session.tool != nil {
                ViewThatFits(in: .vertical) { panel; ScrollView { panel } }
                .padding(10).glassEffect(in: .rect(cornerRadius: 28))
            }
            if !session.writing {
                ViewThatFits(in: .horizontal) { tools; ScrollView(.horizontal) { tools }.scrollIndicators(.hidden) }
                .padding(5).glassEffect(in: .rect(cornerRadius: 28))
            }
        }
        .buttonStyle(.plain)
    }

    private var tools: some View {
        HStack(spacing: 0) {
            ForEach(BoardTool.allCases, id: \.self) { tool in
                let on = session.tool == tool
                Button { session.choose(tool) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tool.symbol).font(.body).frame(minHeight: 24)
                        Text(tool.rawValue).font(.DS.sans(size: 12, weight: .medium)).fixedSize()
                    }
                    .frame(minWidth: 52, maxWidth: .infinity, minHeight: 56)
                    .padding(.horizontal, 3)
                    .foregroundStyle(on ? color.accent : color.ink)
                    .background(on ? color.tint : .clear, in: .rect(cornerRadius: 23))
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var panel: some View {
        VStack(spacing: 6) {
            if session.writing, let words = session.words {
                row {
                    ForEach(VisionBoard.Look.allCases, id: \.self) { look in
                        pill(look.rawValue.capitalized, words.look == look, font: Font(look.uiFont(17))) {
                            session.style { $0.look = look }
                        }
                    }
                }
                row {
                    palette(words.color) { value in session.style { $0.color = value } }
                    pill("Box", words.box) { session.style { $0.box.toggle() } }
                }
            } else {
                switch session.tool {
                case .stickers:
                    ViewThatFits(in: .horizontal) { stickers; ScrollView(.horizontal) { stickers } }
                case .draw:
                    row {
                        palette(session.pen.erasing ? nil : session.pen.color) { session.pen.color = $0; session.pen.erasing = false }
                    }
                    row {
                        pill("Thin", !session.pen.erasing && session.pen.width == 4) { brush(4) }
                        pill("Thick", !session.pen.erasing && session.pen.width == 13) { brush(13) }
                        pill("Eraser", session.pen.erasing) { session.pen.erasing.toggle() }
                    }
                case .layout:
                    row {
                        ForEach(VisionBoard.Layout.allCases, id: \.self) { layout in
                            pill(layout.rawValue.capitalized, session.board.layout == layout) {
                                session.change { $0.arrange(layout) }
                            }
                        }
                    }
                    Text("Background").font(.DS.sans(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6)
                    row {
                        swatch("Challenge color", color.top, session.board.background == nil) {
                            session.change { $0.background = nil }
                        }
                        palette(session.board.background) { value in session.change { $0.background = value } }
                    }
                default: EmptyView()
                }
            }
        }
    }

    private var stickers: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 6) {
            ForEach(VisionBoard.Sticker.allCases, id: \.self) { sticker in
                pill(sticker.rawValue, false) { session.add(sticker) }
            }
        }
        .frame(minWidth: stickerWidth * 3 + 10)
    }

    private func brush(_ width: Double) {
        session.pen.width = width
        session.pen.erasing = false
    }

    private func row<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let choices = HStack(spacing: 3) { content() }.padding(2)
        return ViewThatFits(in: .horizontal) { choices; ScrollView(.horizontal) { choices } }
    }

    private func pill(_ name: String, _ selected: Bool, font: Font = .DS.sans(size: 15, weight: .medium),
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).font(font).fixedSize()
                .padding(.horizontal, 6).frame(minWidth: 44, minHeight: 44)
                .frame(maxWidth: .infinity)
                .foregroundStyle(selected ? color.onAccent : color.ink)
                .background(selected ? color.accent : color.card, in: Capsule())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func palette(_ selection: UInt32?, pick: @escaping (UInt32) -> Void) -> some View {
        let colors: [(String, UInt32)] = [("Cream", 0xFFF8F6), ("Plum", 0x3B1A26), ("Berry", 0x8F2848),
                                          ("Pink", 0xF0A9BB), ("Green", 0xB9D071), ("Blue", 0x8FD0D8)]
        return ForEach(colors, id: \.1) { name, value in
            swatch(name, Color(hex: value), selection == value) { pick(value) }
        }
    }

    private func swatch(_ name: String, _ fill: Color, _ selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle().fill(fill).stroke(.black.opacity(0.15), lineWidth: 1)
                .frame(width: 36, height: 36)
                .overlay { if selected { Circle().stroke(color.accent, lineWidth: 3).padding(-3) } }
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
