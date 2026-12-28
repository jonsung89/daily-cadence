import SwiftUI

/// Notes the user deleted, most recently deleted first, each with a way back.
/// They're deleted for good after 30 days, or here if the user asks.
struct RecentlyDeletedScreen: View {
    @State private var notes: [NotesRepository.DeletedNote]?
    @State private var loadFailed = false
    /// What the user asked to delete for good, waiting for their OK.
    @State private var pendingDelete: [NotesRepository.DeletedNote]?
    @State private var isDeleting = false
    @State private var deleteFailed = false

    var body: some View {
        content
            .background(Color.DS.bg1)
            .navigationTitle("Recently Deleted")
            .navigationBarTitleDisplayMode(.inline)
            .task { await load() }
            .toolbar {
                if let notes, !notes.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Delete All", role: .destructive) { pendingDelete = notes }
                            .disabled(isDeleting)
                    }
                }
            }
            .alert(
                pendingDelete?.count == 1 ? "Delete this note forever?" : "Delete \(pendingDelete?.count ?? 0) notes forever?",
                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                presenting: pendingDelete
            ) { chosen in
                Button("Delete Forever", role: .destructive) { Task { await deleteForever(chosen) } }
                Button("Keep", role: .cancel) {}
            } message: { _ in
                Text("Photos and videos in it go too. This can't be undone.")
            }
            .alert("Couldn't delete", isPresented: $deleteFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Check your connection and try again.")
            }
    }

    private func deleteForever(_ chosen: [NotesRepository.DeletedNote]) async {
        guard let userId = AuthStore.shared.currentUserId, !isDeleting else { return }
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await TimelineStore.shared.deleteForever(chosen.map(\.id), userId: userId)
        } catch {
            deleteFailed = true
        }
        // Shows what's really left, also when only part of it worked.
        await load()
    }

    @ViewBuilder
    private var content: some View {
        if let notes, !notes.isEmpty {
            List {
                Section {
                    ForEach(notes) { row($0) }
                        .listRowBackground(Color.DS.bg2)
                } footer: {
                    Text("A restored note goes back to its own day. After \(TimelineStore.daysDeletedNotesAreKept) days, deleted notes are removed for good.")
                }
            }
            .scrollContentBackground(.hidden)
            .refreshable { await load() }
        } else if loadFailed {
            ContentUnavailableView {
                Label("Couldn't load deleted notes", systemImage: "icloud.slash")
            } description: {
                Text("Check your connection and try again.")
            } actions: {
                Button("Try again") { Task { await load() } }
                    .buttonStyle(.bordered)
            }
        } else if notes != nil {
            ContentUnavailableView(
                "Nothing deleted",
                systemImage: "trash",
                description: Text("Notes you delete are kept here for \(TimelineStore.daysDeletedNotesAreKept) days, in case you want one back.")
            )
        } else {
            ProgressView()
                .tint(Color.DS.sage)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func row(_ deleted: NotesRepository.DeletedNote) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(deleted.note.type.color)
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(deleted.note.timelineTitle)
                    .font(.DS.body)
                    .foregroundStyle(Color.DS.ink)
                    .lineLimit(2)
                Text(details(of: deleted.note))
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.fg2)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button("Restore") { restore(deleted) }
                .buttonStyle(.bordered)
                .accessibilityLabel("Restore \(deleted.note.timelineTitle)")
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button("Restore", systemImage: "arrow.uturn.backward") { restore(deleted) }
                .tint(Color.DS.sage)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = [deleted] }
                .tint(.red)
        }
        .disabled(isDeleting)
    }

    private func details(of note: MockNote) -> String {
        guard let date = note.occurredAt else { return note.type.title }
        return "\(note.type.title) · \(date.formatted(.dateTime.month(.abbreviated).day().year()))"
    }

    private func load() async {
        guard let userId = AuthStore.shared.currentUserId else { return }
        do {
            notes = try await NotesRepository.shared.fetchDeleted(userId: userId)
            loadFailed = false
        } catch {
            loadFailed = !Task.isCancelled
        }
    }

    private func restore(_ deleted: NotesRepository.DeletedNote) {
        withAnimation { notes?.removeAll { $0.id == deleted.id } }
        TimelineStore.shared.restore(deleted.note)
        // The row leaving the list says it. A "Saved to…" message on the
        // Today tab later on would only confuse.
        TimelineStore.shared.notice = nil
    }
}

#Preview {
    NavigationStack { RecentlyDeletedScreen() }
}
