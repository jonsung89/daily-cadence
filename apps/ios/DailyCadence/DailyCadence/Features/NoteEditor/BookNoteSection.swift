import SwiftUI

struct BookNoteSection: View {
    @Binding var details: NoteDetails

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Author", text: Binding(
                get: { details.author ?? "" },
                set: { details.author = $0.isEmpty ? nil : $0 }
            ))
            .frame(minHeight: 44)

            TextField("Pages read", text: Binding(
                get: { details.pagesRead.map { String($0) } ?? "" },
                set: { details.pagesRead = Int($0.filter(\.isNumber)) }
            ))
            .keyboardType(.numberPad)
            .frame(minHeight: 44)

            FlowLayout(spacing: 6, rowSpacing: 0, alignment: .leading) {
                ForEach(NoteDetails.BookStatus.allCases) { status in
                    EditorChoiceChip(status.title, isSelected: details.bookStatus == status, tint: NoteType.book.color) {
                        details.bookStatus = details.bookStatus == status ? nil : status
                    }
                }
            }
        }
        .font(.DS.body)
        .foregroundStyle(Color.DS.ink)
    }
}
