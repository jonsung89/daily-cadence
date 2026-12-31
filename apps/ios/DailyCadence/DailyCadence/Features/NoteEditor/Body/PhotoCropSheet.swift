import SwiftUI

/// Crops a photo that's already in the note.
struct PhotoCropSheet: View {
    let payload: MediaPayload
    let onCrop: (MediaPayload) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var crop: PhotoCropState?
    @State private var didFail = false

    var body: some View {
        NavigationStack {
            ScrollView {
                if let crop {
                    PhotoCropView(state: crop)
                } else if didFail {
                    ContentUnavailableView {
                        Label("Couldn't load this photo", systemImage: "photo")
                    } description: {
                        Text("Check your connection and try again.")
                    } actions: {
                        Button("Try again") { Task { await load() } }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 360)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Color.DS.bg1)
            .navigationTitle("Crop photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: save).disabled(crop == nil)
                }
            }
        }
        // Dragging the crop down shouldn't close the page.
        .interactiveDismissDisabled()
        .task { await load() }
    }

    private func load() async {
        didFail = false
        var data = payload.data
        if data == nil { data = try? await MediaResolver.shared.bytes(for: payload) }
        guard !Task.isCancelled else { return }
        crop = data.flatMap(PhotoCropState.init)
        didFail = crop == nil
    }

    private func save() {
        // Nothing was cropped, so there's no reason to save the photo again.
        if let crop, crop.imageScale > 1 || crop.cropRect != crop.imageRect, let result = crop.commitCrop() {
            onCrop(MediaImporter.croppedPayload(result.data, aspectRatio: result.aspectRatio, from: payload))
        }
        dismiss()
    }
}
