import SwiftUI

/// Every note, newest first, with search and filters that narrow the list as
/// you type. Also the way to Recently Deleted.
struct LibraryScreen: View {
    /// Opens a day on the Today tab.
    var onOpenDay: (Date) -> Void = { _ in }

    @State private var filter = LibraryFilter()
    @State private var editingNote: MockNote?
    @State private var editingMediaDetails: MockNote?
    @State private var pendingDelete: MockNote?
    @Environment(\.mediaTapHandler) private var mediaTapHandler

    private var store: LibraryStore { .shared }

    var body: some View {
        NavigationStack {
            content
                .background(Color.DS.bg1)
                .navigationTitle("Library")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink {
                            RecentlyDeletedScreen()
                        } label: {
                            Label("Recently Deleted", systemImage: "trash")
                        }
                    }
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    ToolbarItem(placement: .topBarTrailing) { ProfileButton() }
                }
                .searchable(text: $filter.query, prompt: "Search notes")
        }
        .noticeToast()
        .task(id: AuthStore.shared.currentUserId) { await load() }
        .sheet(item: $editingNote) { NoteEditorScreen(editing: $0) }
        .sheet(item: $editingMediaDetails) { note in
            MediaDetailsEditSheet(
                initialCaption: note.mediaPayload?.caption,
                initialOccurredAt: note.occurredAt,
                initialCapturedAt: note.mediaPayload?.capturedAt,
                onSave: { caption, occurredAt in
                    TimelineStore.shared.updateMediaDetails(
                        noteId: note.id, caption: caption, occurredAt: occurredAt
                    )
                }
            )
        }
        .alert(
            "Delete this note?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            presenting: pendingDelete
        ) { note in
            Button("Delete", role: .destructive) {
                withAnimation(.easeOut(duration: 0.2)) { TimelineStore.shared.delete(noteId: note.id) }
            }
            Button("Keep", role: .cancel) {}
        } message: { _ in
            Text("You can bring it back from Recently Deleted in Library.")
        }
    }

    private func load(force: Bool = false) async {
        guard let userId = AuthStore.shared.currentUserId else { return }
        await store.load(userId: userId, force: force)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if !store.entries.isEmpty {
            notes
        } else if store.loadFailed {
            ContentUnavailableView {
                Label("Couldn't load your notes", systemImage: "icloud.slash")
            } description: {
                Text("Check your connection and try again.")
            } actions: {
                Button("Try again") { Task { await load(force: true) } }
                    .buttonStyle(.bordered)
            }
        } else if store.hasLoaded {
            ContentUnavailableView(
                "No notes yet",
                systemImage: "square.grid.2x2",
                description: Text("Everything you write shows up here, ready to search.")
            )
        } else {
            ProgressView("Loading your notes…")
                .tint(Color.DS.sage)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var notes: some View {
        let results = filter.results(in: store.entries)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                filters(results)
                if store.loadFailed {
                    Label("Offline. These are the notes saved on this iPhone.", systemImage: "icloud.slash")
                        .font(.DS.small)
                        .foregroundStyle(Color.DS.fg2)
                        .padding(.horizontal, 16)
                }
                if results.notes.isEmpty {
                    if filter.query.isEmpty {
                        ContentUnavailableView(
                            "No notes with these filters",
                            systemImage: "line.3.horizontal.decrease"
                        )
                    } else {
                        ContentUnavailableView.search(text: filter.query)
                    }
                }
                ForEach(LibraryRow.rows(for: results.notes)) { row in
                    switch row.kind {
                    case .month(let title, let count):
                        monthHeader(title, count: count)
                    case .notes(let notes):
                        KeepGrid(items: notes, content: card)
                            .padding(.horizontal, 12)
                    }
                }
            }
            .padding(.bottom, 24)
        }
        .refreshable { await load(force: true) }
        .scrollDismissesKeyboard(.immediately)
    }

    private func filters(_ results: LibraryFilter.Results) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if filter.isActive {
                    Button {
                        filter.types = []
                        filter.tags = []
                        filter.query = ""
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.DS.fg2)
                            .frame(width: 32, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear filters")
                }
                ForEach(results.types) { type in
                    FilterChip(title: type.title, dot: type.color, isOn: filter.types.contains(type)) {
                        filter.types.formSymmetricDifference([type])
                    }
                }
                ForEach(results.tags.prefix(20), id: \.self) { tag in
                    FilterChip(title: Tag.display(tag), isOn: filter.tags.contains(tag)) {
                        filter.tags.formSymmetricDifference([tag])
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func monthHeader(_ title: String, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.DS.h3)
                .foregroundStyle(Color.DS.ink)
            Spacer()
            Text("^[\(count) note](inflect: true)")
                .font(.DS.small)
                .foregroundStyle(Color.DS.fg2)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func card(_ note: MockNote) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            KeepCard(
                note: note,
                onRequestDelete: { pendingDelete = $0 },
                onTap: tapHandler(for: note),
                mediaTapHandler: mediaTapHandler,
                onRequestEditMediaDetails: { editingMediaDetails = $0 },
                onOpenDay: { note in
                    if let date = note.occurredAt { onOpenDay(date) }
                }
            )
            if let date = note.occurredAt {
                Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    .font(.DS.sans(size: 11, weight: .medium))
                    .foregroundStyle(Color.DS.fg2)
                    .padding(.horizontal, 4)
            }
        }
    }

    /// The editor handles text notes; photos open in the viewer.
    private func tapHandler(for note: MockNote) -> (() -> Void)? {
        guard case .text = note.content else { return nil }
        return {
            Task {
                // Library loads without background photos. Get the whole
                // note, so the editor shows the one it has.
                editingNote = await TimelineStore.shared.completeNote(note)
            }
        }
    }
}

/// Library's list as rows the lazy stack can load one at a time: a header per
/// month, then its notes in batches. The two-column grid lays out all of its
/// cards at once, so one grid for years of notes would be slow.
struct LibraryRow: Identifiable {
    enum Kind {
        case month(String, count: Int)
        case notes([MockNote])
    }

    let id: String
    let kind: Kind

    static func rows(for notes: [MockNote], batch: Int = 12, calendar: Calendar = .current) -> [LibraryRow] {
        var rows: [LibraryRow] = []
        var rest = notes[...]
        while let first = rest.first {
            let month = first.occurredAt.flatMap { calendar.dateInterval(of: .month, for: $0) }
            let inMonth = rest.prefix { note in
                guard let month, let date = note.occurredAt else { return month == nil && note.occurredAt == nil }
                return date >= month.start && date < month.end
            }
            rest = rest.dropFirst(inMonth.count)

            let title = month?.start.formatted(.dateTime.month(.wide).year()) ?? "No date"
            rows.append(LibraryRow(id: title, kind: .month(title, count: inMonth.count)))
            var left = inMonth
            var index = 0
            while !left.isEmpty {
                rows.append(LibraryRow(id: "\(title) \(index)", kind: .notes(Array(left.prefix(batch)))))
                left = left.dropFirst(batch)
                index += 1
            }
        }
        return rows
    }
}

#Preview {
    LibraryScreen()
}
