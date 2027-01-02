import SwiftUI
import AVKit

struct ChallengePhotosScreen: View {
    let challengeId: UUID

    var body: some View {
        ChallengePage(id: challengeId) { challenge, today in
            ChallengePhotos(challenge: challenge, today: today)
        }
    }
}

/// Photos stay with their date, including those from before a restart.
struct ChallengePicture: Identifiable {
    let day: CalendarDay
    let photo: ChallengeDay.Photo
    var id: UUID { photo.id }

    func title(in challenge: Challenge) -> String {
        if challenge.contains(day) { return "Day \(challenge.number(of: day))" }
        return day.date().formatted(.dateTime.month(.abbreviated).day().year())
    }

    static func all(_ days: [ChallengeDay]) -> [Self] {
        days.flatMap { day in day.photos.map { Self(day: day.day, photo: $0) } }
    }

    func remove(from challengeId: UUID, task: UUID?, in store: ChallengeStore) {
        guard let challenge = store.challenge(challengeId), !challenge.isPast(today: store.today(for: challenge)),
              store.day(challengeId, on: day).photos.contains(where: { $0.id == id }) else { return }
        store.removePhoto(id, challenge: challengeId, on: day)
        // The store clears automatic checks. Only clear a manual check for the task the user opened.
        let remaining = store.day(challengeId, on: day)
        if let task, remaining.photos.isEmpty, remaining.isDone(task) {
            store.setDone(false, task: task, challenge: challengeId, on: day)
        }
    }

    var length: String? {
        guard let seconds = photo.videoSeconds, seconds.isFinite else { return nil }
        return String(format: "0:%02d", max(1, Int(seconds.rounded())))
    }
}

private struct ChallengePhotos: View {
    let challenge: Challenge
    let today: CalendarDay
    @State private var presentation = ChallengeDayPresentation()
    @Environment(\.dynamicTypeSize) private var typeSize
    private var color: ChallengeColor { challenge.color }
    private var store: ChallengeStore { .shared }

    var body: some View {
        let pictures = ChallengePicture.all(store.allDays(challenge.id))
        let record = store.day(challenge.id, on: today)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Photos").font(.DS.serif(size: 33, weight: .bold)).accessibilityAddTraits(.isHeader)
                    Label("Only you can see these", systemImage: "lock")
                        .font(.DS.sans(size: 15)).foregroundStyle(color.secondary)
                }
                if let first = pictures.first, let last = pictures.last {
                    HStack(alignment: .top, spacing: 10) {
                        featured(first)
                        if last.id != first.id { featured(last) }
                    }
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                    layout {
                        Text("Every day").font(.DS.sans(size: 15, weight: .bold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if pictures.count > 1 {
                            Button("Play", systemImage: "play.fill") {
                                presentation.page = .viewer(first, playing: true)
                            }
                            .buttonStyle(.glassProminent).controlSize(.large)
                            .foregroundStyle(color.onAccent)
                        }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 4), spacing: 3) {
                        ForEach(pictures) { picture in
                            Button { open(picture) } label: {
                                tile(picture, aspect: 0.92)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(label(picture))
                        }
                    }
                    .clipShape(.rect(cornerRadius: 20))
                } else {
                    ContentUnavailableView("No photos yet", systemImage: "photo",
                                           description: Text(challenge.canCheck(today, today: today) ? "Add a photo or a video up to 10 seconds long." : ""))
                }
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(20).frame(maxWidth: .infinity)
        }
        .safeAreaBar(edge: .bottom) {
            if challenge.canCheck(today, today: today) {
                Button { presentation.page = .photo(today) } label: {
                    Label("Add photo or video", systemImage: "camera").frame(maxWidth: .infinity)
                }
                .font(.DS.sans(size: 17, weight: .semibold))
                .buttonStyle(.glassProminent).controlSize(.large)
                .foregroundStyle(color.onAccent)
                .frame(maxWidth: 620).padding(.horizontal, 20).padding(.bottom, 8)
            }
        }
        .modifier(ChallengeDayActions(challenge: challenge, record: record, today: today, presentation: $presentation))
    }

    private func open(_ picture: ChallengePicture) {
        presentation.page = .viewer(picture, playing: false)
    }

    private func label(_ picture: ChallengePicture) -> String {
        let kind = picture.length.map { "Video, \($0)" } ?? "Photo"
        return "\(picture.title(in: challenge)), \(kind)"
    }

    private func featured(_ picture: ChallengePicture) -> some View {
        Button { open(picture) } label: {
            VStack(alignment: .leading, spacing: 7) {
                tile(picture, aspect: 0.75).clipShape(.rect(cornerRadius: 20))
                Text(picture.title(in: challenge)).font(.DS.sans(size: 15, weight: .bold))
                    .multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label(picture))
    }

    private func tile(_ picture: ChallengePicture, aspect: CGFloat) -> some View {
        Color.clear.aspectRatio(aspect, contentMode: .fit)
            .overlay { ChallengeThumbnail(photo: picture.photo, color: color) }
            .overlay(alignment: .bottomTrailing) {
                if let time = picture.length {
                    Label(time, systemImage: "play.fill")
                        .font(.DS.sans(size: 12, weight: .semibold))
                        .dynamicTypeSize(...DynamicTypeSize.large)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.black.opacity(0.7), in: Capsule())
                        .padding(4)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .contentShape([.interaction, .accessibility], Rectangle())
    }
}

struct ChallengeThumbnail: View {
    let photo: ChallengeDay.Photo
    let color: ChallengeColor
    @State private var image: UIImage?
    @State private var missing = false

    var body: some View {
        color.tint.overlay {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if missing {
                Image(systemName: "icloud.slash").foregroundStyle(color.accent)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: photo) {
            image = nil
            missing = false
            let data = await ChallengeStore.shared.imageData(photo, thumbnail: true)
            guard !Task.isCancelled else { return }
            image = data.flatMap { UIImage(data: $0) }
            missing = image == nil
        }
    }
}

struct ChallengePhotoViewer: View {
    let challenge: Challenge
    let pictures: [ChallengePicture]
    @State var selection: UUID
    @State var playing: Bool
    var task: UUID? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: ChallengePicture?

    var body: some View {
        NavigationStack {
            if let picture = pictures.first(where: { $0.id == selection }) {
                VStack(spacing: 12) {
                    Text(picture.title(in: challenge)).font(.DS.serif(size: 24, weight: .bold))
                    TabView(selection: $selection) {
                        ForEach(pictures) { item in
                            ChallengePhotoPage(picture: item, active: item.id == selection, slideshow: playing) {
                                guard playing, item.id == selection else { return }
                                if let index = pictures.firstIndex(where: { $0.id == selection }), index + 1 < pictures.count {
                                    selection = pictures[index + 1].id
                                } else {
                                    playing = false
                                }
                            }
                            .tag(item.id)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .accessibilityLabel("Progress photos")
                }
                .foregroundStyle(.white)
                .background(Color.black.ignoresSafeArea())
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { dismiss() }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if pictures.count > 1 {
                            Button(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill") {
                                if !playing && selection == pictures.last?.id { selection = pictures[0].id }
                                playing.toggle()
                            }
                        }
                        if !challenge.isPast(today: ChallengeStore.shared.today(for: challenge)) {
                            Button("Delete", systemImage: "trash") {
                                playing = false
                                deleting = picture
                            }
                        }
                    }
                }
            } else {
                Color.black.onAppear { dismiss() }
            }
        }
        .preferredColorScheme(.dark)
        .alert(deleting?.length == nil ? "Delete this photo?" : "Delete this video?",
               isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
            Button("Delete", role: .destructive) {
                item.remove(from: challenge.id, task: task, in: .shared)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

private struct ChallengePhotoPage: View {
    let picture: ChallengePicture
    let active: Bool
    let slideshow: Bool
    let advance: () -> Void
    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var video: URL?
    @State private var saving = false
    @State private var saved = false
    @State private var saveFailed = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player).onDisappear { player.pause() }
            } else if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else if failed {
                VStack {
                    Text("Couldn’t open this. Check your connection and try again.").multilineTextAlignment(.center)
                    Button("Try again") { retry += 1 }.buttonStyle(.glass).controlSize(.large)
                }
                .padding()
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom) {
            if active && !slideshow {
                actions
            }
        }
        .alert("Couldn’t save to Photos", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Check that DailyCadence can add to Photos in Settings, then try again.")
        }
        .task(id: [active ? 1 : 0, slideshow ? 1 : 0, retry]) {
            player?.pause()
            player = nil
            video = nil
            image = nil
            failed = false
            guard active else { return }
            let store = ChallengeStore.shared
            if picture.photo.videoSeconds != nil && !slideshow {
                let url = await store.videoURL(picture.photo)
                guard !Task.isCancelled else { return }
                if let url {
                    video = url
                    player = AVPlayer(url: url)
                }
            } else {
                let data = await store.imageData(picture.photo, thumbnail: slideshow)
                guard !Task.isCancelled else { return }
                image = data.flatMap { UIImage(data: $0) }
            }
            failed = image == nil && player == nil
            if slideshow && !failed {
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                advance()
            }
        }
    }

    private var actions: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            if let video {
                saveButton { try await PhotoLibrarySaver.save(video: video) }
                ShareLink(item: video) { shareLabel }
            } else if let image {
                let picture = Image(uiImage: image)
                saveButton { try await PhotoLibrarySaver.save(image) }
                ShareLink(item: picture, preview: SharePreview("DailyCadence", image: picture)) { shareLabel }
            }
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .padding(.horizontal, 20)
        .frame(maxWidth: 580)
    }

    private var shareLabel: some View {
        Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
    }

    private func saveButton(_ save: @escaping () async throws -> Void) -> some View {
        Button {
            saving = true
            Task {
                defer { saving = false }
                do {
                    try await save()
                    saved = true
                } catch { saveFailed = true }
            }
        } label: {
            Text(saved ? "Saved to Photos" : "Save").frame(maxWidth: .infinity)
        }
        .disabled(saving || saved)
    }
}
