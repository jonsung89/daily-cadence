import SwiftUI

/// The day's name and the way to its page.
struct CalendarDayHeader: View {
    let day: Date
    let onOpenDay: (Date) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                heading.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                openDayButton
            }
            VStack(alignment: .leading, spacing: 0) {
                heading
                openDayButton
            }
        }
    }

    private var heading: some View {
        Text(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
            .font(.DS.serif(size: 20, weight: .semibold))
            .foregroundStyle(Color.DS.ink)
            .accessibilityAddTraits(.isHeader)
    }

    private var openDayButton: some View {
        CalendarActionButton(title: "Open day") { onOpenDay(day) }
    }
}

private struct CalendarActionButton: View {
    let title: String
    let perform: () -> Void

    var body: some View {
        Button(action: perform) {
            Text(title)
                .font(.DS.sans(size: 14, weight: .semibold))
                .foregroundStyle(Color.DS.sageDeep)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

struct CalendarDayPreview: View {
    let day: Date
    /// Off where the header is somewhere else on the page.
    var showsHeader = true
    let onOpenDay: (Date) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.mediaTapHandler) private var mediaTapHandler
    @State private var editingNote: MockNote?
    @State private var fallbackMediaNote: MockNote?
    @State private var failedLoad: LoadKey?
    @State private var retryCount = 0

    private var loadKey: LoadKey {
        LoadKey(userId: AuthStore.shared.currentUserId, retryCount: retryCount)
    }

    var body: some View {
        let timeline = TimelineStore.shared
        let isTimelineDay = timeline.selectedDate == day
        let hasTimelineNotes = isTimelineDay && (timeline.hasLoaded || !timeline.notes.isEmpty)
        let notes = hasTimelineNotes ? timeline.notes : timeline.notes(for: day)
        let isLoaded = timeline.notesByDay[day] != nil || (isTimelineDay && timeline.hasLoaded)
        let key = loadKey

        VStack(alignment: .leading, spacing: 8) {
            if showsHeader { CalendarDayHeader(day: day, onOpenDay: onOpenDay) }

            if !notes.isEmpty {
                ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
                    noteRow(note)
                        .modifier(RowEntrance(index: index, reduceMotion: reduceMotion))
                }
            } else if isLoaded {
                status("Nothing logged this day", action: "Add something") { onOpenDay(day) }
            } else if failedLoad == key {
                status("Couldn’t load this day", action: "Try again") { retryCount += 1 }
            } else if key.userId != nil {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Loading notes")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .task(id: key) {
            guard let userId = key.userId else { return }
            await timeline.prefetch(userId: userId, day: day)
            guard !Task.isCancelled, key == loadKey else { return }
            let loadedByTimeline = timeline.selectedDate == day && timeline.hasLoaded
            failedLoad = timeline.notesByDay[day] == nil && !loadedByTimeline ? key : nil
        }
        .sheet(item: $editingNote) { note in
            NoteEditorScreen(editing: note)
        }
        .fullScreenCover(item: $fallbackMediaNote) { note in
            if case .media(let media) = note.content {
                MediaViewerScreen(media: media)
            }
        }
    }

    private func status(_ message: String, action: String, perform: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(message)
                .font(.DS.sans(size: 14))
                .foregroundStyle(Color.DS.fg2)
            CalendarActionButton(title: action, perform: perform)
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.DS.bg2, in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private func noteRow(_ note: MockNote) -> some View {
        switch note.content {
        case .text:
            Button {
                Task { editingNote = await TimelineStore.shared.completeNote(note) }
            } label: {
                CalendarNoteRow(note: note)
            }
            .buttonStyle(.plain)
        case .media(let media):
            Button {
                if let handler = mediaTapHandler {
                    handler.onTap(media, note.id)
                } else {
                    fallbackMediaNote = note
                }
            } label: {
                CalendarNoteRow(note: note)
            }
            .buttonStyle(.plain)
        case .stat, .list, .quote:
            CalendarNoteRow(note: note)
        }
    }

    private struct LoadKey: Equatable {
        let userId: UUID?
        let retryCount: Int
    }
}

private struct CalendarNoteRow: View {
    let note: MockNote

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var title: String {
        let title = note.timelineTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? note.type.title : title
    }

    private var summary: String? {
        if let details = note.details?.summary(for: note.type, title: title) {
            return details
        }
        return note.timelineMessage.map { String($0.characters) }
    }

    private var time: String? {
        note.occurredAt?.formatted(.dateTime.hour().minute())
    }

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if note.type == .mood, let mood = note.details?.mood {
                    MoodFace(mood: mood, size: 16)
                } else {
                    Circle()
                        .fill(note.type.color)
                        .frame(width: 8, height: 8)
                }
            }
            .frame(width: 16)
            .accessibilityHidden(true)

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 3) {
                    noteText
                    timeLabel
                }
            } else {
                noteText
                    .frame(maxWidth: .infinity, alignment: .leading)
                timeLabel
                    .fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .background(Color.DS.bg2, in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, note.type.title, time].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(summary ?? "")
    }

    private var noteText: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.DS.sans(size: 15, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
            if let summary, !summary.isEmpty {
                Text(summary)
                    .font(.DS.sans(size: 13))
                    .foregroundStyle(Color.DS.fg2)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var timeLabel: some View {
        if let time {
            Text(time)
                .font(.DS.sans(size: 12))
                .foregroundStyle(Color.DS.fg2)
        }
    }
}

private struct RowEntrance: ViewModifier {
    let index: Int
    let reduceMotion: Bool
    @State private var appeared = false

    func body(content: Content) -> some View {
        content
            .opacity(appeared || reduceMotion ? 1 : 0)
            .offset(y: appeared || reduceMotion ? 0 : 4)
            .onAppear {
                guard !appeared, !reduceMotion else { return }
                withAnimation(.snappy(duration: 0.22).delay(Double(min(index, 6)) * 0.025)) {
                    appeared = true
                }
            }
    }
}
