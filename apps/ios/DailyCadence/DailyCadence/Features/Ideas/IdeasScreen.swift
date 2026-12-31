import SwiftUI

/// Example notes to browse. Picking one starts a new note that looks like it.
struct IdeasScreen: View {
    let onStart: (NoteIdea) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var topic: NoteIdea.Topic?

    private var ideas: [NoteIdea] { NoteIdea.all.filter { topic == nil || $0.topic == topic } }

    var body: some View {
        NavigationStack {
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
                LazyVStack(spacing: 10) {
                    ForEach(Array(ideas.enumerated()).filter { $0.offset % count == column }, id: \.element.id) { _, idea in
                        IdeaCard(idea: idea) {
                            onStart(idea)
                            dismiss()
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
