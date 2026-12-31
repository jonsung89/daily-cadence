import SwiftUI
import UIKit

struct AddSheet: View {
    enum Choice {
        case write
        case log(NoteType)
        case again(MockNote)
        case gallery
        case camera
        case goal
        case ideas
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var repeatCardWidth: CGFloat = 168

    @State private var types: [NoteType] = []
    @State private var recent: [MockNote] = []
    @State private var didLoad = false
    @State private var visibleTiles = 0
    @State private var showsAllTypes = false
    @State private var selectedFromMore: NoteType?
    @State private var isPicking = false

    let onPick: (Choice) -> Void

    init(onPick: @escaping (Choice) -> Void) {
        self.onPick = onPick
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                quickEntry
                VStack(alignment: .leading, spacing: 8) {
                    heading("Log something")
                        .padding(.horizontal, 16)
                    typeGrid
                        .padding(.horizontal, 16)
                }
                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        heading("Log again")
                            .padding(.horizontal, 16)
                        repeatCards
                    }
                }
                Group {
                    row("Ideas for a note", symbol: "sparkles.rectangle.stack", choice: .ideas)
                    row("New goal", symbol: "target", choice: .goal)
                }
                .padding(.horizontal, 16)
            }
            .padding(.vertical, 18)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task {
            if !didLoad {
                let entries = LibraryStore.shared.entries
                let notes = entries.isEmpty
                    ? TimelineStore.shared.notesByDay.values.flatMap { $0 }
                    : entries.map(\.note)
                let now = Date.now
                types = LogSuggestions.types(from: notes, now: now)
                recent = LogSuggestions.again(from: notes, now: now)
                didLoad = true
            }
            await revealTiles()
        }
        .sheet(isPresented: $showsAllTypes, onDismiss: {
            guard let type = selectedFromMore else { return }
            selectedFromMore = nil
            pick(.log(type), feedback: false)
        }) {
            NoteTypePickerSheet(selectedType: nil) { type in
                UISelectionFeedbackGenerator().selectionChanged()
                selectedFromMore = type
            }
        }
    }

    private var quickEntry: some View {
        HStack(spacing: 0) {
            Button {
                pick(.write)
            } label: {
                Text("What's on your mind?")
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.fg2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.leading, 14)
                    .contentShape(Rectangle())
            }
            quickAction("Photo library", symbol: "photo.on.rectangle", choice: .gallery)
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                quickAction("Camera", symbol: "camera", choice: .camera)
            }
        }
        .padding(.trailing, 4)
        .buttonStyle(.plain)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .padding(.horizontal, 16)
    }

    private func row(_ title: String, symbol: String, choice: Choice) -> some View {
        Button {
            pick(choice)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .foregroundStyle(Color.DS.sageDeep)
                Text(title)
                    .font(.DS.sans(size: 14, weight: .semibold))
                    .foregroundStyle(Color.DS.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Color.DS.bg2, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(AddTilePressStyle())
    }

    private var typeGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: dynamicTypeSize.isAccessibilitySize ? 2 : 4)
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(Array(types.enumerated()), id: \.element) { index, type in
                tile(type.logTitle, symbol: type == .appointment ? "bell" : type.systemImage, color: type.color, index: index) {
                    pick(.log(type))
                }
            }
            tile("More", symbol: "ellipsis", color: .DS.fg2, index: types.count) {
                UISelectionFeedbackGenerator().selectionChanged()
                showsAllTypes = true
            }
        }
    }

    private var repeatCards: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(recent) { note in
                    Button {
                        pick(.again(note))
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(note.timelineTitle)
                                .font(.DS.sans(size: 14, weight: .semibold))
                                .foregroundStyle(Color.DS.ink)
                                .lineLimit(2)
                            if !note.cardTitle.isEmpty, let message = note.timelineMessage {
                                Text(message)
                                    .font(.DS.caption)
                                    .foregroundStyle(Color.DS.fg2)
                                    .lineLimit(2)
                            } else if let summary = note.details?.summary(for: note.type, title: note.timelineTitle) {
                                Text(summary)
                                    .font(.DS.caption)
                                    .foregroundStyle(Color.DS.fg2)
                                    .lineLimit(2)
                            }
                        }
                        .padding(12)
                        .frame(width: repeatCardWidth, alignment: .leading)
                        .frame(minHeight: 76, alignment: .topLeading)
                        .background(Color.DS.bg2, in: RoundedRectangle(cornerRadius: 14))
                        .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(AddTilePressStyle())
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.DS.sans(size: 15, weight: .semibold))
            .foregroundStyle(Color.DS.ink)
            .accessibilityAddTraits(.isHeader)
    }

    private func quickAction(_ label: String, symbol: String, choice: Choice) -> some View {
        Button {
            pick(choice)
        } label: {
            Image(systemName: symbol)
                .foregroundStyle(Color.DS.sageDeep)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private func tile(_ title: String, symbol: String, color: Color, index: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(color)
                    .frame(height: 26)
                Text(title)
                    .font(.DS.sans(size: 12, weight: .semibold))
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .foregroundStyle(Color.DS.ink)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 66)
            .background(Color.DS.bg2, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(AddTilePressStyle())
        .accessibilityLabel(title)
        .opacity(reduceMotion || index < visibleTiles ? 1 : 0)
        .allowsHitTesting(reduceMotion || index < visibleTiles)
        .accessibilityHidden(!reduceMotion && index >= visibleTiles)
    }

    private func revealTiles() async {
        if reduceMotion {
            visibleTiles = types.count + 1
            return
        }
        while visibleTiles <= types.count && !Task.isCancelled {
            withAnimation(.snappy(duration: 0.2)) { visibleTiles += 1 }
            do {
                try await Task.sleep(for: .milliseconds(28))
            } catch {
                return
            }
        }
    }

    private func pick(_ choice: Choice, feedback: Bool = true) {
        guard !isPicking else { return }
        isPicking = true
        if feedback { UISelectionFeedbackGenerator().selectionChanged() }
        // The presenter opens the destination from its sheet dismissal callback.
        onPick(choice)
        dismiss()
    }
}

private struct AddTilePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: configuration.isPressed)
    }
}
