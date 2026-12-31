import PhotosUI
import SwiftUI

/// Pick a photo, crop it, fade it or take it away.
struct BackgroundPhotoTab: View {
    @Binding var selection: MockNote.Background?
    let fading: Binding<MockNote.Background?>
    let onLoading: (Bool) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var pickedItem: PhotosPickerItem?
    @State private var isLoading = false
    @State private var didFail = false
    @State private var cropState: PhotoCropState?

    /// Sharp enough behind a whole page without a large upload.
    private static let maxDimension: CGFloat = 1600
    /// A new photo starts faded so the words on it stay readable.
    private static let startingOpacity = 0.4

    private var photo: MockNote.ImageBackground? {
        if case .image(let photo) = selection { return photo }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PhotosPicker(selection: $pickedItem, matching: .images) { pickerRow }
                .buttonStyle(.plain)
                .disabled(isLoading)
            if didFail {
                Text("That photo couldn't be opened. Try another one.")
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.alert)
            }
            if let photo {
                fadeSlider(photo)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { photoActions(photo) }
                    VStack(spacing: 10) { photoActions(photo) }
                }
            }
        }
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            Task { await load(item) }
        }
        .sheet(isPresented: Binding(get: { cropState != nil }, set: { if !$0 { cropState = nil } })) { cropSheet }
    }

    private var pickerRow: some View {
        HStack(spacing: 14) {
            // Large text needs the width more.
            if !typeSize.isAccessibilitySize {
                thumbnail
            } else if isLoading {
                ProgressView()
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(photo == nil ? "Choose a photo" : "Choose another photo")
                    .font(.DS.sans(size: 16, weight: .semibold))
                Text("It fills the page behind your words. You can fade it so they stay easy to read.")
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.ink.opacity(0.75))
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
        }
        .foregroundStyle(Color.DS.ink)
        .padding(14)
        .background(Color.DS.bg3, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
    }

    private var thumbnail: some View {
        Group {
            if let photo, let image = BackgroundImageCache.shared.image(forKey: photo.cacheKey, data: photo.imageData) {
                Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }
            } else {
                Color.DS.bg2.overlay {
                    Image(systemName: "photo").font(.system(size: 24)).foregroundStyle(Color.DS.sageDeep)
                }
            }
        }
        .frame(width: 84, height: 84)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { if isLoading { ProgressView() } }
        .accessibilityHidden(true)
    }

    private func fadeSlider(_ photo: MockNote.ImageBackground) -> some View {
        let percent = "\(Int((photo.opacity * 100).rounded()))%"
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Photo strength")
                Spacer()
                Text(percent).monospacedDigit()
            }
            .font(.DS.label)
            .foregroundStyle(Color.DS.ink)
            .accessibilityHidden(true)
            Slider(
                value: Binding(
                    get: { photo.opacity },
                    set: { fading.wrappedValue = .image(.init(imageData: photo.imageData, opacity: $0)) }
                ),
                in: 0.1...1
            )
            .tint(Color.DS.sageDeep)
            .frame(minHeight: 44)
            .accessibilityLabel("Photo strength")
            .accessibilityValue(percent)
        }
    }

    @ViewBuilder
    private func photoActions(_ photo: MockNote.ImageBackground) -> some View {
        Button { cropState = PhotoCropState(data: photo.imageData) } label: {
            actionLabel("Crop", systemImage: "crop")
        }
        .buttonStyle(.plain)
        Button { selection = nil } label: {
            actionLabel("Remove", systemImage: "trash")
        }
        .buttonStyle(.plain)
    }

    private func actionLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.DS.sans(size: 15, weight: .medium))
            .foregroundStyle(Color.DS.ink)
            .fixedSize()
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.DS.bg3, in: RoundedRectangle(cornerRadius: Radius.lg))
            .contentShape(Rectangle())
    }

    @ViewBuilder
    private var cropSheet: some View {
        if let cropState {
            NavigationStack {
                PhotoCropView(state: cropState)
                    .padding(.top, 8)
                    .navigationTitle("Crop photo")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { self.cropState = nil }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done", action: confirmCrop)
                                .fontWeight(.semibold)
                                .tint(Color.DS.sageDeep)
                        }
                    }
            }
            // Dragging a crop corner down shouldn't close the sheet.
            .interactiveDismissDisabled()
        }
    }

    private func confirmCrop() {
        if let photo, let result = cropState?.commitCrop() {
            selection = .image(.init(imageData: result.data, opacity: photo.opacity))
        }
        cropState = nil
    }

    private func load(_ item: PhotosPickerItem) async {
        isLoading = true
        didFail = false
        onLoading(true)
        // Cleared so the same photo can be picked again.
        defer { isLoading = false; pickedItem = nil; onLoading(false) }

        let maxDimension = Self.maxDimension
        guard let raw = try? await item.loadTransferable(type: Data.self),
              let data = await Task.detached(priority: .userInitiated, operation: {
                  MediaImporter.downscale(raw, maxDimension: maxDimension)
              }).value
        else {
            didFail = true
            return
        }
        selection = .image(.init(imageData: data, opacity: photo?.opacity ?? Self.startingOpacity))
        cropState = PhotoCropState(data: data)
    }
}
