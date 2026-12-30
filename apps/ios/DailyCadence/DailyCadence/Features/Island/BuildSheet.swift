import SwiftUI

/// "What should we build?" Tapping something shows it on the island above.
struct BuildSheet: View {
    static let height: Float = 0.56
    /// Told how much of the island the sheet covers.
    let onCover: (Float) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var picked: IslandItem?
    @State private var tint = ""

    var body: some View {
        let store = IslandStore.shared
        NavigationStack {
            ScrollView {
                if let island = store.current { content(island).padding(16) }
            }
            .background(Color.DS.bg1)
            .navigationTitle("What should we build?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) { if let picked, let island = store.current { choice(picked, island) } }
        }
        .presentationDetents([.fraction(CGFloat(Self.height)), .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .fraction(CGFloat(Self.height))))
        .animation(.snappy(duration: 0.25), value: picked)
    }

    @ViewBuilder
    private func content(_ island: Island) -> some View {
        let stage = IslandItem.stage(built: island.builtItems), stages = IslandItem.stages
        let done = stages[stage].items.count(where: island.has), isLast = stage == stages.count - 1
        let left = stages.prefix(stage).flatMap(\.items).filter { !island.has($0) }
        VStack(alignment: .leading, spacing: 18) {
            if let build = island.build {
                HStack(spacing: 12) {
                    IslandPicture(item: build.item, tint: build.tint, seed: island.seed).frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("\(build.item.name), \(island.progress) of \(build.needed)")
                            .font(.DS.sans(size: 15, weight: .semibold))
                            .foregroundStyle(Color.DS.ink)
                        ProgressView(value: Double(island.progress), total: Double(build.needed)).tint(Color.DS.sage)
                    }
                }
                .padding(12)
                .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
                .accessibilityElement(children: .combine)
            }
            HStack(alignment: .center) {
                heading("Stage \(stage + 1): \(stages[stage].name)", isLast ? "Each task you finish adds a piece." : done == 0 ? "Build any \(IslandItem.toOpen) to open stage \(stage + 2)." : "\(IslandItem.toOpen - done) more to open stage \(stage + 2).")
                Spacer()
                if !isLast {
                    HStack(spacing: 5) {
                        ForEach(0..<IslandItem.toOpen, id: \.self) { Circle().fill($0 < done ? Color.DS.sage : Color.DS.border2).frame(width: 8, height: 8) }
                    }
                    .accessibilityHidden(true)
                }
            }
            grid(stages[stage].items, island)
            if !left.isEmpty {
                heading("From earlier stages")
                grid(left, island)
            }
        }
    }

    private func heading(_ title: String, _ detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.DS.sans(size: 16, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
                .accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).font(.DS.sans(size: 13)).foregroundStyle(Color.DS.fg2) }
        }
    }

    private func grid(_ items: [IslandItem], _ island: Island) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
            ForEach(items) { tile($0, island) }
        }
    }

    private func tile(_ item: IslandItem, _ island: Island) -> some View {
        let isBuilt = island.has(item), isBuilding = island.build?.item == item, isPicked = picked == item
        let color = island.built.first { $0.item == item }?.tint ?? (isPicked ? tint : isBuilding ? island.build?.tint : nil) ?? item.usualTint(IslandStyle(seed: island.seed))
        let detail = isBuilt ? "Built" : isBuilding ? "\(island.progress) of \(island.build?.needed ?? 0)" : "\(island.needed(item, perWeek: perWeek)) tasks"
        return Button { pick(item, color, island) } label: {
            VStack(spacing: 2) {
                IslandPicture(item: item, tint: color, seed: island.seed)
                    .frame(height: 74)
                    .opacity(isBuilt ? 0.55 : 1)
                    .frame(maxWidth: .infinity)
                    .background(Color.DS.sageSoft.opacity(0.55), in: .rect(cornerRadius: 11))
                    .padding(.bottom, 4)
                Text(item.name)
                    .font(.DS.sans(size: 14, weight: .semibold))
                    .foregroundStyle(Color.DS.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                HStack(spacing: 3) {
                    if isBuilt { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)) }
                    Text(detail).font(.DS.sans(size: 12))
                }
                .foregroundStyle(Color.DS.fg2)
            }
            .padding(6)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity)
            .background(Color.DS.bg2, in: .rect(cornerRadius: 16))
            .overlay { if isPicked { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.DS.sage, lineWidth: 2) } }
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .disabled(isBuilt)
        .sensoryFeedback(.selection, trigger: isPicked)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityValue(detail)
        .accessibilityHint(isBuilt ? "" : item.info.line)
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
    }

    private func choice(_ item: IslandItem, _ island: Island) -> some View {
        let isBuilding = island.build?.item == item, kept = island.progress
        return VStack(alignment: .leading, spacing: 10) {
            Text(!isBuilding && kept > 0 ? "\(item.info.line) The \(kept == 1 ? "task" : "\(kept) tasks") you've done \(kept == 1 ? "counts" : "count") toward this instead." : item.info.line)
                .font(.DS.sans(size: 14))
                .foregroundStyle(Color.DS.fg2)
                .fixedSize(horizontal: false, vertical: true)
            if !item.tints.isEmpty {
                TintPicker(tints: item.tints, selected: tint) {
                    tint = $0
                    preview(item, island)
                }
            }
            Button {
                IslandStore.shared.pick(item, tint: tint)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            } label: {
                Text(isBuilding ? "Keep building" : "Start building")
                    .font(.DS.sans(size: 16, weight: .semibold))
                    .foregroundStyle(Color.DS.fgOnAccent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.DS.sage, in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var perWeek: Int { max(1, GoalStore.shared.active.reduce(0) { $0 + $1.target }) }

    private func pick(_ item: IslandItem, _ color: String, _ island: Island) {
        picked = item
        tint = color
        preview(item, island)
        onCover(Self.height)
        IslandStage.shared.world.camera.look(.item(item, hasLand: island.has(.land) || item == .land))
    }

    private func preview(_ item: IslandItem, _ island: Island) {
        IslandStage.shared.preview = .init(item: item, tint: tint, done: 1, needed: 1, isPreview: true)
    }
}
