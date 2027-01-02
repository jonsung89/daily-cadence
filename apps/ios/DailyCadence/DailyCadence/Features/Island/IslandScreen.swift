import SwiftUI

/// The whole island. It moves like a map, and a tree, a thing or your little
/// person can be tapped. Only its X closes it: a pinch or a swipe down belongs
/// to the map.
struct IslandScreen: View {
    let onOpenGoal: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sheet: Sheet?
    /// Opens once the sheet before it is gone.
    @State private var buildsNext = false
    @State private var tapped: IslandWorld.Tapped?
    @State private var finished: IslandItem?
    @State private var isRenaming = false
    @State private var width: CGFloat = 0
    @State private var name = ""
    /// The year being looked back on.
    @State private var review: Int?
    /// The camera is staying with the little person.
    @State private var isWithPerson = false
    /// Just sailed here.
    @State private var hasArrived = false

    enum Sheet: Identifiable {
        case look, build
        var id: Self { self }
    }

    private var stage: IslandStage { .shared }
    private var store: IslandStore { .shared }

    var body: some View {
        ZStack {
            Color(red: 0.55, green: 0.8, blue: 0.86).ignoresSafeArea()
            if stage.isOpen {
                IslandView(stage: stage, onlyTurns: sheet == .look, onTap: tap) { if isWithPerson { isWithPerson = false } }
                    .ignoresSafeArea()
                    .opacity(stage.isReady ? 1 : 0)
                    .animation(.easeOut(duration: 0.3), value: stage.isReady)
                    .accessibilityElement()
                    .accessibilityLabel(stage.island?.spoken ?? "")
                    .accessibilityAddTraits(.isImage)
            }
            let island = stage.island
            VStack(spacing: 0) {
                // The way out, so it's there even without an island.
                if sheet == nil { top(island).transition(.opacity) }
                Spacer()
                if sheet == nil, let island {
                    findPerson.frame(maxWidth: .infinity, alignment: .trailing).padding(.bottom, 10)
                    // In a corner on a wide screen, so the island shows.
                    bottom(island)
                        .frame(maxWidth: isWide ? 420 : .infinity)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .accessibilityAction(.escape) { if sheet == nil { dismiss() } else { sheet = nil } }
        .overlay(alignment: .trailing) {
            if isWide, let sheet {
                editor(sheet)
                    .islandPanel()
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .onChange(of: isWide) { if let sheet { cover(sheet == .look ? LookEditor.height : BuildSheet.height) } }
        .sheet(item: Binding(get: { isWide ? nil : sheet }, set: { if !isWide { sheet = $0 } }), onDismiss: closeSheet) { editor($0) }
        .onChange(of: sheet) { if isWide { closeSheet() } }
        .sheet(isPresented: Binding(get: { review != nil }, set: { if !$0 { review = nil } })) {
            if let review {
                YearReviewScreen(year: review, next: review == store.current?.year ? store.nextYear() : nil) { coming in
                    guard await store.moveOn(with: coming) else { return false }
                    hasArrived = store.current?.hasLook == true
                    look(.far)
                    Task {
                        try? await Task.sleep(for: .seconds(1.6))
                        // Unless they're already looking around.
                        if !isWithPerson, !stage.world.camera.isTaken { look(.home) }
                    }
                    return true
                }
            }
        }
        .alert("Name your island", isPresented: $isRenaming) {
            TextField("Name", text: $name)
            Button("Save") { store.rename(name) }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear {
            stage.isOpen = true
            stage.world.camera.covered = 0
            stage.world.camera.coveredSide = 0
            stage.world.camera.look(.home)
            stage.sync()
            showFinished()
        }
        .onDisappear {
            stage.visiting = nil
            stage.isOpen = false
        }
        .onChange(of: store.activities) { stage.sync() }
        .onChange(of: store.shown) { stage.sync() }
        .onChange(of: store.justBuilt) { showFinished() }
        .task { await stage.keepTime() }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.3), value: tapped)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.3), value: finished)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.3), value: sheet)
    }

    /// Both show their changes on the island right away, so on a wide screen
    /// they open beside it instead of over it.
    private var isWide: Bool { WideLayout.hasRoomForTwo(width) }

    @ViewBuilder
    private func editor(_ sheet: Sheet) -> some View {
        switch sheet {
        case .look: LookEditor(island: stage.island ?? .empty, onDone: finishLook) { self.sheet = nil }
        case .build: BuildSheet(onCover: cover) { self.sheet = nil }
        }
    }

    /// Moves the view into the part of the screen that's left.
    private func cover(_ height: Float) {
        stage.world.camera.covered = isWide ? 0 : height
        stage.world.camera.coveredSide = isWide ? WideLayout.panelShare(of: width) : 0
    }

    /// Light enough to read over a night sky, and dark enough over snow.
    private static let glass = Glass.regular.tint(Color.DS.bg2.opacity(0.85))

    // MARK: Top

    private func top(_ island: Island?) -> some View {
        HStack(alignment: .top) {
            Button { dismiss() } label: { round("xmark") }
                .accessibilityLabel("Close")
                .glassEffect(Self.glass.interactive(), in: .circle)
            Spacer()
            if let island {
                VStack(spacing: 1) {
                    Text("\(island.name) island")
                        .font(.DS.sans(size: 16, weight: .semibold))
                        .foregroundStyle(Color.DS.ink)
                    if stage.visiting != nil || island.tasks > 0 {
                        Text(stage.visiting != nil ? String(island.year) : island.tasks == 1 ? "1 task done" : "\(island.tasks) tasks done")
                            .font(.DS.sans(size: 12))
                            .foregroundStyle(Color.DS.ink.opacity(0.7))
                            .contentTransition(.numericText())
                    }
                }
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .glassEffect(Self.glass, in: .capsule)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Spacer()
                Menu {
                    if stage.visiting == nil, store.current != nil {
                        Button("Change your look", systemImage: "person.crop.circle") { openLook() }
                        Button("Rename island", systemImage: "pencil") {
                            name = island.name
                            isRenaming = true
                        }
                    }
                    Button("See the whole island", systemImage: "map") { look(.all) }
                    if store.islands.count > 1 {
                        Section("Your islands") {
                            ForEach(store.islands.reversed()) { other in
                                Button("\(other.name), \(String(other.year))", systemImage: other.year == island.year ? "checkmark" : "") {
                                    stage.visiting = other.year == store.current?.year ? nil : other.year
                                    look(.home)
                                }
                            }
                        }
                    }
                } label: {
                    round("ellipsis")
                }
                .accessibilityLabel("More")
                .glassEffect(Self.glass.interactive(), in: .circle)
            }
        }
        .foregroundStyle(Color.DS.ink)
    }

    private var findPerson: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if finished == nil { tapped = nil }
            goToPerson()
        } label: {
            round("figure.stand").foregroundStyle(isWithPerson ? Color.DS.fgOnAccent : Color.DS.ink)
        }
        .buttonStyle(.plain)
        .glassEffect(isWithPerson ? Glass.regular.tint(Color.DS.sage).interactive() : Self.glass.interactive(), in: .circle)
        .accessibilityLabel("Find your little person")
        .accessibilityAddTraits(isWithPerson ? .isSelected : [])
    }

    private func goToPerson() {
        let life = stage.world.life
        stage.world.camera.follow { [weak life] in (life?.middle ?? .zero, life?.fun.now?.far ?? 1) }
        isWithPerson = true
    }

    private func round(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 44, height: 44)
            .contentShape(.circle)
    }

    // MARK: Bottom

    @ViewBuilder
    private func bottom(_ island: Island) -> some View {
        if stage.visiting != nil {
            panel {
                detail("\(island.name) island, \(String(island.year))", summary(island))
                wide("Look back at \(String(island.year))") { review = island.year }
            }
        } else if store.current == nil {
            panel {
                if GoalStore.shared.goals.isEmpty && ChallengeStore.shared.challenges.isEmpty {
                    detail("Welcome to your island", "Pick a goal or challenge to plant your first tree. Each task you finish adds a flower.")
                    wide("See goals and challenges") { dismiss() }
                } else {
                    detail("Welcome to your island", "Your first tree gets planted when you start.")
                }
            }
        } else if store.nextYear() != nil {
            panel {
                detail("\(String(island.year)) is done", "Look back at your year, then start a new island. This one stays.")
                wide("See your year") { review = island.year }
            }
        } else if !island.hasLook {
            panel {
                detail("Welcome to your island", "Each goal or challenge gets a tree. Every task you finish adds a flower and helps you build something.")
                wide("Make your little person") { openLook() }
            }
        } else if hasArrived {
            panel {
                detail("Welcome to \(island.name) island", arrival)
                wide("Look around") { hasArrived = false }
            }
        } else if let finished {
            panel {
                detail("\(finished.name) finished", finished.info.line)
                HStack(spacing: 10) {
                    wide("Build something else") {
                        self.finished = nil
                        openBuild()
                    }
                    quiet("Later") { closeDetail() }
                }
            }
        } else {
            switch tapped {
            case .tree(let index): tree(island, index)
            case .thing(let item): thing(island, item)
            case .person: person
            case nil: building(island)
            }
        }
    }

    private var arrival: String {
        if let current = store.current, !current.challengeMonths.isEmpty {
            return "Your challenges have a spot here. Each task you finish grows a flower."
        }
        return switch GoalStore.shared.active.count {
        case 0: "Add a goal whenever you like, and something will start to grow."
        case 1: "1 goal came with you. It has a spot ready to grow."
        case let count: "\(count) goals came with you. Each one has a spot ready to grow."
        }
    }

    private func building(_ island: Island) -> some View {
        Button { openBuild() } label: {
            HStack(spacing: 12) {
                if let build = island.build {
                    IslandPicture(item: build.item, tint: build.tint, seed: island.seed)
                        .frame(width: 48, height: 48)
                } else {
                    Image(systemName: "hammer")
                        .font(.system(size: 19))
                        .foregroundStyle(Color.DS.sageDeep)
                        .frame(width: 44, height: 44)
                        .background(Color.DS.sageSoft, in: .circle)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(island.build.map { "\($0.item.name), \(island.progress) of \($0.needed)" } ?? "What should we build?")
                        .font(.DS.sans(size: 16, weight: .semibold))
                        .foregroundStyle(Color.DS.ink)
                        .contentTransition(.numericText())
                    if let build = island.build {
                        ProgressView(value: Double(island.progress), total: Double(build.needed)).tint(Color.DS.sage)
                    } else {
                        Text("Each task you finish adds a piece.")
                            .font(.DS.sans(size: 13))
                            .foregroundStyle(Color.DS.ink.opacity(0.7))
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.DS.ink.opacity(0.7))
                    .accessibilityHidden(true)
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassEffect(Self.glass.interactive(), in: .rect(cornerRadius: 24))
        .accessibilityHint("Shows what you can build.")
    }

    @ViewBuilder
    private func tree(_ island: Island, _ index: Int) -> some View {
        if island.plots.indices.contains(index) {
            let plot = island.plots[index], goal = GoalStore.shared.goal(plot.goalId), today = CalendarDay(TimelineStore.shared.currentDay)
            let start = goal?.startNote(today: today)
            let times = plot.tasks == 0 ? "Just planted" : plot.tasks == 1 ? "Done once" : "Done \(plot.tasks) times"
            panel {
                if let goal {
                    HStack(spacing: 12) {
                        if goal.isPaused || start != nil { GoalIcon(symbol: goal.symbol, color: goal.color) } else { GoalRing(goal: goal, day: today, size: 46) }
                        detail(goal.name, goal.isPaused ? "Paused. \(times)" : start ?? "\(times). \(GoalStore.shared.doneCount(goal.id, inWeekOf: today)) of \(goal.target) this week")
                    }
                    HStack(spacing: 10) {
                        wide("Open goal") {
                            dismiss()
                            onOpenGoal(goal.id)
                        }
                        quiet("Close") { closeDetail() }
                    }
                } else if island.challengeMonths[plot.goalId.uuidString] != nil {
                    let name = ChallengeStore.shared.challenges.first { $0.id == plot.goalId }?.name
                    detail(name ?? "Past challenge", plot.tasks == 1 ? "1 task done" : "\(plot.tasks) tasks done")
                    quiet("Close") { closeDetail() }
                } else {
                    detail("A goal you've moved on from", "\(times). The tree stays.")
                    quiet("Close") { closeDetail() }
                }
            }
        }
    }

    private func thing(_ island: Island, _ item: IslandItem) -> some View {
        let tint = island.built.first { $0.item == item }?.tint ?? ""
        return panel {
            detail(item.name, item.info.line)
            if !item.tints.isEmpty { TintPicker(tints: item.tints, selected: tint) { store.paint(item, $0) } }
            quiet("Done") { closeDetail() }
        }
    }

    private var person: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            panel {
                detail(stage.world.life?.fun.now?.title ?? "Having a look around", "They get up to different things depending on the weather and the time of day.")
                HStack(spacing: 10) {
                    wide("Change your look") { openLook() }
                    quiet("Close") { closeDetail() }
                }
            }
        }
    }

    private func panel(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) { content() }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(Self.glass, in: .rect(cornerRadius: 24))
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
    }

    private func detail(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.DS.sans(size: 17, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
            Text(text)
                .font(.DS.sans(size: 14))
                .foregroundStyle(Color.DS.ink.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func wide(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.DS.sans(size: 16, weight: .semibold))
                .foregroundStyle(Color.DS.fgOnAccent)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Color.DS.sage, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }

    private func quiet(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.DS.sans(size: 16, weight: .semibold))
            .foregroundStyle(Color.DS.sageDeep)
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
    }

    private func summary(_ island: Island) -> String {
        YearReview.counts(island).map { "\($0.number) \($0.label)" }.joined(separator: ", ")
    }

    // MARK: Moving around

    private func look(_ view: IslandCamera.View) {
        tapped = nil
        isWithPerson = false
        stage.world.camera.look(view)
    }

    private func tap(_ what: IslandWorld.Tapped) {
        guard sheet == nil, finished == nil, let island = stage.island else { return }
        let camera = stage.world.camera, life = stage.world.life
        isWithPerson = false
        switch what {
        case .tree(let index):
            guard index < island.plots.count else { return }
            let grown = IslandTrees.Tree(grown: IslandTrees.Tree.grown(after: island.plots[index].tasks), leaves: "", fruit: "", isBig: index == 0, seed: 0)
            camera.look(.plot(index, top: grown.top))
        case .thing(let item): camera.look(.item(item, hasLand: island.has(.land)))
        case .person:
            life?.hop()
            goToPerson()
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if stage.visiting == nil { tapped = what }
    }

    private func closeDetail() {
        finished = nil
        look(.home)
    }

    private func showFinished() {
        guard let item = store.justBuilt else { return }
        store.justBuilt = nil
        tapped = nil
        finished = item
        isWithPerson = false
        stage.world.camera.look(.item(item, hasLand: store.current?.has(.land) == true))
    }

    private func openLook() {
        tapped = nil
        stage.isQuiet = true
        isWithPerson = false
        stage.world.life?.standForPicture()
        cover(LookEditor.height)
        stage.world.camera.look(.person)
        sheet = .look
    }

    private func finishLook(_ look: IslandLook) {
        let isFirst = store.current?.hasLook == false
        store.setLook(look)
        buildsNext = isFirst
        sheet = nil
    }

    private func openBuild() {
        tapped = nil
        stage.isQuiet = true
        isWithPerson = false
        cover(BuildSheet.height)
        stage.world.camera.look(.home)
        sheet = .build
    }

    private func closeSheet() {
        guard sheet == nil else { return }
        stage.trying = nil
        stage.preview = nil
        stage.isQuiet = false
        stage.world.life?.isFree = true
        stage.world.camera.covered = 0
        stage.world.camera.coveredSide = 0
        stage.world.camera.look(.home)
        if buildsNext {
            buildsNext = false
            openBuild()
        }
    }
}

extension Island {
    static let empty = Island(year: 0, start: .today, name: "", seed: 1)
}

/// A picture of something to build, once it's drawn.
struct IslandPicture: View {
    let item: IslandItem
    let tint: String
    let seed: Int
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image = image ?? IslandPictures.shared.ready(item, tint: tint, seed: seed) {
                Image(uiImage: image).resizable().scaledToFit().transition(.opacity)
            } else {
                Color.clear
            }
        }
        .task(id: "\(item.rawValue)\(tint)\(seed)") {
            let made = await IslandPictures.shared.picture(item, tint: tint, seed: seed)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { image = made }
        }
        .accessibilityHidden(true)
    }
}

struct TintPicker: View {
    let tints: [IslandItem.Tint]
    let selected: String
    let onPick: (String) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                ForEach(tints) { tint in
                    Button { onPick(tint.hex) } label: { ColorDot(color: Color(uiColor: IslandColor(tint.hex).ui), isSelected: tint.hex == selected) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(tint.name)
                        .accessibilityAddTraits(tint.hex == selected ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .accessibilityLabel("Color")
    }
}

struct ColorDot: View {
    let color: Color
    let isSelected: Bool

    var body: some View {
        Circle()
            .fill(color)
            .overlay { Circle().strokeBorder(.black.opacity(0.1), lineWidth: 1) }
            .frame(width: 30, height: 30)
            .padding(4)
            .overlay { if isSelected { Circle().strokeBorder(Color.DS.sageDeep, lineWidth: 2.5) } }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}
