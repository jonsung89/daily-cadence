import SwiftUI

/// Example notes to browse. Picking one starts a new note that looks like it.
struct IdeasScreen: View {
    let onStart: (NoteIdea) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var topic: NoteIdea.Topic?
    @State private var path: [NoteIdea]

    /// `first` opens with that one up close.
    init(first: NoteIdea? = nil, onStart: @escaping (NoteIdea) -> Void) {
        self.onStart = onStart
        _path = State(initialValue: first.map { [$0] } ?? [])
    }

    private var ideas: [NoteIdea] { NoteIdea.all.filter { topic == nil || $0.topic == topic } }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                topics
                grid
                    .padding(.horizontal, 16)
                    .padding(.bottom, 32)
            }
            .background(Color.DS.bg1)
            .navigationTitle("Ideas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .navigationDestination(for: NoteIdea.self) { idea in
                IdeaDetailScreen(idea: idea) {
                    onStart(idea)
                    dismiss()
                }
            }
        }
    }

    private var topics: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip("All", topic: nil)
                ForEach(NoteIdea.Topic.allCases) { chip($0.title, topic: $0) }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ title: String, topic: NoteIdea.Topic?) -> some View {
        let isOn = self.topic == topic
        return Button {
            self.topic = topic
        } label: {
            Text(title)
                .font(.DS.sans(size: 15, weight: .semibold))
                .foregroundStyle(isOn ? Color.DS.bg2 : Color.DS.ink)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(isOn ? Color.DS.sageDeep : Color.DS.bg2, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var grid: some View {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return HStack(alignment: .top, spacing: 10) {
            ForEach(0..<count, id: \.self) { column in
                VStack(spacing: 10) {
                    ForEach(Array(ideas.enumerated()).filter { $0.offset % count == column }, id: \.element.id) { _, idea in
                        NavigationLink(value: idea) { IdeaCard(idea: idea) }
                            .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct IdeaDetailScreen: View {
    let idea: NoteIdea
    let onStart: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                IdeaCard(idea: idea, minHeight: 440)
                Text("Keeps the look and the layout. The words are yours.")
                    .font(.DS.sans(size: 15, weight: .regular))
                    .foregroundStyle(Color.DS.fg2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .padding(16)
        }
        .background(Color.DS.bg1)
        .safeAreaInset(edge: .bottom) {
            Button(action: onStart) {
                Text("Start from this")
                    .font(.DS.sans(size: 17, weight: .semibold))
                    .foregroundStyle(Color.DS.bg2)
                    .frame(maxWidth: 480, minHeight: 56)
                    .background(Color.DS.sageDeep, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .navigationTitle(idea.note.timelineTitle.isEmpty ? idea.note.type.title : idea.note.timelineTitle)
        .navigationBarTitleDisplayMode(.inline)
    }
}
