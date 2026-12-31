import SwiftUI

/// Finished books, floating next to each other, newest first. Swipe through
/// them, or jump to a year.
struct BookShelf: View {
    let books: [LookBack.Book]
    var onOpen: ((LookBack.Book) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current: LookBack.Book.ID?
    @State private var width: CGFloat = 0

    // Closer together than a book is wide, so the middle one covers the inner
    // edges of the two beside it.
    private static let height: CGFloat = 156, maxWidth: CGFloat = 122, step: CGFloat = 88

    private var index: Int { books.firstIndex { $0.id == current } ?? 0 }

    var body: some View {
        let index = index
        VStack(spacing: 10) {
            ScrollView(.horizontal) {
                // Not a lazy one: that keeps books in the order they first
                // came in, so the middle one could end up behind another.
                HStack(spacing: 0) {
                    ForEach(Array(books.enumerated()), id: \.element.id) { place, book in
                        item(book, place, index: index)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, max(0, (width - Self.step) / 2), for: .scrollContent)
            .scrollPosition(id: $current, anchor: .center)
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .frame(height: Self.height + 54)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .sensoryFeedback(.selection, trigger: index)

            if books.indices.contains(index) { caption(books[index]) }
            if years.count > 1 { yearChips }
        }
        .frame(maxWidth: .infinity)
    }

    private func item(_ book: LookBack.Book, _ place: Int, index: Int) -> some View {
        let isFlat = reduceMotion
        return Button {
            if place == index { onOpen?(book) } else { withAnimation(.snappy) { current = book.id } }
        } label: {
            ZStack {
                // The rest are out of sight, and their covers can wait.
                if abs(place - index) <= 5 {
                    BookCoverView(title: book.title, author: book.author, cover: book.cover, height: Self.height, maxWidth: Self.maxWidth, isThick: true)
                        .background(alignment: .bottom) {
                            Ellipse().fill(.black.opacity(0.28)).frame(height: 12).blur(radius: 9).offset(y: 18)
                        }
                }
            }
            .frame(width: Self.step, height: Self.height + 54)
        }
        .buttonStyle(.plain)
        .visualEffect { content, box in
            let middle = box.bounds(of: .scrollView(axis: .horizontal))?.midX ?? 0
            let away: CGFloat = (box.size.width / 2 - middle) / max(1, box.size.width)
            let near: CGFloat = min(1, abs(away))
            let turn: Double = isFlat ? 0 : -8 - 24 * Double(away < 0 ? -near : near)
            let fade: Double = min(1, max(0, Double(abs(away)) - 1.15) * 1.6)
            return content
                .scaleEffect(1 - 0.16 * near)
                .rotation3DEffect(.degrees(turn), axis: (0, 1, 0), perspective: 0.45)
                .opacity(1 - fade)
        }
        .zIndex(Double(-abs(place - index)))
        .accessibilityLabel([book.title, book.author, finished(book)].compactMap(\.self).joined(separator: ", "))
    }

    private func caption(_ book: LookBack.Book) -> some View {
        VStack(spacing: 2) {
            Text(book.title).font(.DS.sans(size: 16, weight: .semibold)).foregroundStyle(Color.DS.ink)
            Text([book.author, finished(book)].compactMap(\.self).joined(separator: " · ")).font(.DS.small).foregroundStyle(Color.DS.fg2)
        }
        .multilineTextAlignment(.center)
        .accessibilityHidden(true)
    }

    private func finished(_ book: LookBack.Book) -> String {
        let isThisYear = CalendarDay(book.day).year == CalendarDay(TimelineStore.shared.currentDay).year
        let day = Date.FormatStyle.dateTime.month(.wide).day()
        return "Finished \(book.day.formatted(isThisYear ? day : day.year()))"
    }

    // MARK: Years

    private var years: [Int] {
        var seen: Set<Int> = []
        return books.map { CalendarDay($0.day).year }.filter { seen.insert($0).inserted }
    }

    private var yearChips: some View {
        ViewThatFits(in: .horizontal) {
            yearRow
            ScrollView(.horizontal) { yearRow }.scrollIndicators(.hidden)
        }
    }

    private var yearRow: some View {
        let shown = CalendarDay(books[index].day).year
        return HStack(spacing: 8) {
            ForEach(years, id: \.self) { year in
                let isOn = year == shown
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { current = books.first { CalendarDay($0.day).year == year }?.id }
                } label: {
                    Text(String(year))
                        .font(.DS.sans(size: 14, weight: .semibold))
                        .foregroundStyle(isOn ? Color.DS.fgOnAccent : Color.DS.fg2)
                        .fixedSize()
                        .padding(.horizontal, 15)
                        .padding(.vertical, 8)
                        .background(isOn ? GoalColor.dusk.main : Color.DS.bg1, in: .capsule)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}
