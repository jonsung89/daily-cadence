import PhotosUI
import SwiftUI

/// The book a note is about: found by its title, or typed in.
struct BookNoteSection: View {
    let title: String
    @Binding var details: NoteDetails
    /// The title is being typed.
    let isTyping: Bool
    /// A photo is on its way, so saving has to wait.
    let onLoading: (Bool) -> Void
    /// The note was saved or thrown away, and `details` are the next one's.
    let isClosed: () -> Bool
    /// Takes the title of the book that was picked.
    let onPick: (String) -> Void

    @State private var finder = BookFinder()
    /// A title that was picked or kept, which needs no looking up.
    @State private var settledTitle: String?
    @State private var photoItem: PhotosPickerItem?
    @State private var isAddingCover = false
    @State private var isPhotoPickerPresented = false
    @State private var isCameraPresented = false
    @State private var cropping: CropRequest?
    @State private var photoFailed = false

    private struct CropRequest: Identifiable {
        let id = UUID()
        let payload: MediaPayload
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isLooking { results }
            HStack(alignment: .top, spacing: 16) {
                if details.cover != nil { coverMenu }
                fields
            }
            if photoFailed {
                Text("Couldn't load that photo. Try another one.").font(.DS.small).foregroundStyle(.red)
            }
            if details.cover != nil { shows }
        }
        .font(.DS.body)
        .foregroundStyle(Color.DS.ink)
        .onChange(of: title) { _, title in
            guard isTyping, title != settledTitle else { return }
            settledTitle = nil
            finder.look(for: title)
        }
        .onDisappear { finder.stop() }
        .photosPicker(isPresented: $isPhotoPickerPresented, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            onLoading(true)
            Task {
                defer { onLoading(false) }
                await use(photo: try? await item.loadTransferable(type: Data.self))
            }
        }
        .fullScreenCover(isPresented: $isCameraPresented) {
            CameraPicker { capture in
                isCameraPresented = false
                guard case .image(let image)? = capture else { return }
                onLoading(true)
                Task {
                    defer { onLoading(false) }
                    // The camera's own sheet has to be gone before the next one.
                    try? await Task.sleep(for: .milliseconds(500))
                    await use(photo: image.jpegData(compressionQuality: 0.9))
                }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $cropping) { request in
            PhotoCropSheet(payload: request.payload) { cropped in
                if let data = cropped.data, let cover = BookCovers.cover(fromPhoto: data) { details.cover = cover }
            }
        }
    }

    // MARK: Looking it up

    private var isLooking: Bool { settledTitle == nil && finder.state != .idle }

    private var results: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch finder.state {
            case .idle: EmptyView()
            case .searching:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Looking for the book").font(.DS.small).foregroundStyle(Color.DS.fg2)
                }
                .frame(minHeight: 48)
                .padding(.horizontal, 12)
            case .failed:
                HStack {
                    Text("Couldn't look it up.").font(.DS.small).foregroundStyle(Color.DS.fg2)
                    Spacer(minLength: 8)
                    Button("Try again") { finder.retry() }.font(.DS.label).foregroundStyle(Color.DS.sageDeep).frame(minHeight: 44)
                }
                .padding(.horizontal, 12)
            case .found(let books):
                if books.isEmpty {
                    Text("No book found with that title.").font(.DS.small).foregroundStyle(Color.DS.fg2).frame(minHeight: 48).padding(.horizontal, 12)
                }
                ForEach(books.prefix(4)) { book in
                    row(book)
                    Divider().padding(.leading, 64)
                }
            }
            Button {
                settle(title)
                if details.cover == nil { details.cover = BookCover() }
            } label: {
                Text("Use “\(title.trimmingCharacters(in: .whitespacesAndNewlines))” as the title")
                    .font(.DS.label)
                    .foregroundStyle(Color.DS.sageDeep)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("useTypedTitle")
            if case .found(let books) = finder.state, !books.isEmpty {
                Link("Books from Open Library", destination: URL(string: "https://openlibrary.org")!)
                    .font(.DS.caption)
                    .foregroundStyle(Color.DS.fg2)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.DS.border1) }
    }

    private func row(_ book: BookMatch) -> some View {
        Button { pick(book) } label: {
            HStack(spacing: 12) {
                BookCoverView(title: book.title, cover: BookCover(id: book.coverId), height: 54, maxWidth: 40)
                    .frame(width: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title).font(.DS.sans(size: 15, weight: .semibold)).foregroundStyle(Color.DS.ink).lineLimit(2)
                    if !book.detail.isEmpty { Text(book.detail).font(.DS.sans(size: 13)).foregroundStyle(Color.DS.fg2).lineLimit(1) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
    }

    private func settle(_ title: String) {
        settledTitle = title
        finder.stop()
    }

    private func pick(_ book: BookMatch) {
        settle(book.title)
        onPick(book.title)
        details.author = book.author
        details.pageCount = book.pages
        let cover = BookCover(id: book.coverId)
        details.cover = cover
        Task {
            // Keeps its shape, so the card has the right size before the
            // picture is there.
            guard let image = await BookCovers.shared.image(cover), !isClosed(), details.cover == cover else { return }
            details.cover?.ratio = image.size.width / image.size.height
        }
    }

    // MARK: The book

    private var coverMenu: some View {
        Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Take a photo of the cover", systemImage: "camera") { isCameraPresented = true }
            }
            Button("Choose a photo", systemImage: "photo") { isPhotoPickerPresented = true }
            if !title.isEmpty {
                Button("Look it up again", systemImage: "magnifyingglass") {
                    settledTitle = nil
                    finder.stop()
                    finder.look(for: title)
                }
            }
            Button("Remove the cover", systemImage: "trash", role: .destructive) {
                details.cover = nil
                details.cardShows = nil
            }
        } label: {
            BookCoverView(title: title, author: details.author, cover: details.cover, height: 132, maxWidth: 124)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Book cover")
        .accessibilityHint("Shows ways to change it.")
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Author", text: Binding(
                get: { details.author ?? "" },
                set: { details.author = $0.isEmpty ? nil : $0 }
            ))
            .frame(minHeight: 44)

            HStack(spacing: 6) {
                TextField("Pages read", text: Binding(
                    get: { details.pagesRead.map { String($0) } ?? "" },
                    set: { details.pagesRead = Int($0.filter(\.isNumber)) }
                ))
                .keyboardType(.numberPad)
                if let pages = details.pageCount { Text("of \(pages)").foregroundStyle(Color.DS.fg2) }
            }
            .frame(minHeight: 44)

            FlowLayout(spacing: 6, rowSpacing: 0, alignment: .leading) {
                ForEach(NoteDetails.BookStatus.allCases) { status in
                    EditorChoiceChip(status.title, isSelected: details.bookStatus == status, tint: NoteType.book.color) {
                        details.bookStatus = details.bookStatus == status ? nil : status
                    }
                }
                if details.cover == nil {
                    EditorChoiceChip("Add a cover") {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) { isAddingCover = true } else { isPhotoPickerPresented = true }
                    }
                    .confirmationDialog("Add a cover", isPresented: $isAddingCover) {
                        Button("Take a photo of the cover") { isCameraPresented = true }
                        Button("Choose a photo") { isPhotoPickerPresented = true }
                    }
                }
            }
        }
    }

    private var shows: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Show on the card").font(.DS.small).foregroundStyle(Color.DS.ink.opacity(0.65))
            Picker("Show on the card", selection: Binding(
                get: { details.cardShows ?? .both },
                set: { details.cardShows = $0 == .both ? nil : $0 }
            )) {
                ForEach(BookCover.Shows.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private func use(photo data: Data?) async {
        guard !isClosed() else { return }
        guard let data, let cover = BookCovers.cover(fromPhoto: data) else {
            photoFailed = true
            return
        }
        photoFailed = false
        details.cover = cover
        // There's usually a table around the book. Cut from a bigger picture,
        // so what's left of it is still sharp.
        cropping = CropRequest(payload: MediaPayload(kind: .image, data: MediaImporter.downscale(data, maxDimension: 1600) ?? data, aspectRatio: CGFloat(cover.ratio ?? 1)))
    }
}
