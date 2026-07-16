import SwiftUI

/// Search-and-pick sheet for adding tags to a note.
///
/// Computes ranked suggestions via `TagSuggestion.suggestions(...)`
/// from the user's currently-loaded notes (via `TimelineStore`), the
/// note's type for the type-aware boost, and the typed input.
///
/// Tap an existing-row to add that tag. Tap a "Create '#foo'" row (or
/// hit Return on the search field) to add the typed input as a new
/// canonical tag. Either way, the input clears so the user can chain
/// adds without dismissing.
///
/// Spec §5.3 ranking + §5.4 (auto-suggest from content — Chunk 6, not
/// wired here yet).
struct TagPickerSheet: View {
    @Binding var currentTags: [String]
    let noteType: NoteType

    @Environment(\.dismiss) private var dismiss
    @State private var input: String = ""
    @FocusState private var inputFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
                List {
                    ForEach(suggestions, id: \.self) { item in
                        row(for: item)
                    }
                }
                .listStyle(.plain)
            }
            .navigationTitle("Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { inputFocused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Color.DS.ink.opacity(0.5))
            TextField("Search or type a new tag", text: $input)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($inputFocused)
                .submitLabel(.done)
                .onSubmit(commitTopSuggestion)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.DS.bg2)
        )
    }

    @ViewBuilder
    private func row(for item: TagSuggestion.Item) -> some View {
        Button {
            apply(item)
        } label: {
            switch item {
            case .existing(let tag):
                HStack {
                    Text(Tag.display(tag))
                        .font(.DS.body)
                        .foregroundStyle(Color.DS.ink)
                    Spacer()
                }
                .contentShape(Rectangle())
            case .createNew(let tag):
                HStack {
                    Image(systemName: "plus.circle")
                        .foregroundStyle(Color.DS.sageDeep)
                    Text("Create '\(Tag.display(tag))'")
                        .font(.DS.body)
                        .foregroundStyle(Color.DS.ink)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
    }

    /// Live suggestion list — recomputes per body invocation. Reads
    /// tag history off the in-memory loaded notes (`TimelineStore`'s
    /// per-day cache). Approximate: misses notes from days the user
    /// hasn't navigated to this session, but covers the common case
    /// for v1.
    private var suggestions: [TagSuggestion.Item] {
        let allLoaded = TimelineStore.shared.notesByDay.values.flatMap { $0 }
        let recent = computeRecent(from: allLoaded)
        let history = computeCounts(allLoaded)
        let typeHistory = computeCounts(allLoaded.filter { $0.type == noteType })
        return TagSuggestion.suggestions(
            input: input,
            recent: recent,
            historyCounts: history,
            typeHistoryCounts: typeHistory,
            currentTags: currentTags,
            max: 12
        )
    }

    /// Builds an oldest-first list of distinct tags. We don't track
    /// per-tag application timestamps, so chronological order of the
    /// note itself is the proxy for tag-application order.
    private func computeRecent(from notes: [MockNote]) -> [String] {
        let sorted = notes.sorted {
            ($0.occurredAt ?? .distantPast) < ($1.occurredAt ?? .distantPast)
        }
        var seen: Set<String> = []
        var ordered: [String] = []
        for note in sorted {
            for tag in note.tags where !seen.contains(tag) {
                ordered.append(tag)
                seen.insert(tag)
            }
        }
        return ordered
    }

    private func computeCounts(_ notes: [MockNote]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for note in notes {
            for tag in note.tags {
                counts[tag, default: 0] += 1
            }
        }
        return counts
    }

    private func apply(_ item: TagSuggestion.Item) {
        let tag: String
        switch item {
        case .existing(let t): tag = t
        case .createNew(let t): tag = t
        }
        guard currentTags.count < Tag.maxPerNote, !currentTags.contains(tag) else {
            return
        }
        currentTags.append(tag)
        input = ""
    }

    /// Submit-on-return: apply the top suggestion. No-op if the list
    /// is empty (e.g., user typed a string that normalizes to empty).
    private func commitTopSuggestion() {
        if let top = suggestions.first {
            apply(top)
        }
    }
}
