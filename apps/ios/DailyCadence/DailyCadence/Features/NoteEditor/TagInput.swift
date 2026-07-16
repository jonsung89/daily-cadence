import SwiftUI

/// Token-style chip row + add-tag affordance for a note's `tags` field.
///
/// Tap a chip to remove the tag. Tap the add button to open
/// `TagPickerSheet`, which surfaces ranked suggestions and a
/// "Create '#foo'" row when the typed input doesn't match an existing
/// tag.
///
/// The component is binding-driven, so it works equally well plugged
/// into `NoteDraftStore` (text-note editor) and a local `@State` array
/// (media-note editor). Disables the add button at `Tag.maxPerNote` —
/// the schema enforces the same cap, and feedback at the input layer
/// is friendlier than a server-side rejection.
///
/// Spec: §5 (Tags), §7.1 (Tag input slot).
struct TagInput: View {
    @Binding var tags: [String]

    /// Used by `TagPickerSheet` for the type-aware suggestion boost
    /// (an `appointment` note weights prior `appointment` tags higher).
    let noteType: NoteType

    @State private var isPickerPresented = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "tag")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color.DS.ink.opacity(0.55))
                Text("Tags")
                    .font(.DS.body)
                    .foregroundStyle(Color.DS.ink)
                Spacer(minLength: 8)
            }
            FlowLayout(spacing: 8, rowSpacing: 8, alignment: .leading) {
                ForEach(tags, id: \.self) { tag in
                    chip(for: tag)
                }
                addButton
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.DS.bg2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.DS.border1, lineWidth: 0.5)
        )
        .sheet(isPresented: $isPickerPresented) {
            TagPickerSheet(currentTags: $tags, noteType: noteType)
        }
    }

    @ViewBuilder
    private func chip(for tag: String) -> some View {
        Button {
            tags.removeAll { $0 == tag }
        } label: {
            HStack(spacing: 4) {
                Text(Tag.display(tag))
                    .font(.DS.sans(size: 14, weight: .medium))
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .opacity(0.7)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(Color.DS.ink)
            .background(
                Capsule().fill(Color.DS.taupe)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove tag \(Tag.display(tag))")
    }

    private var addButton: some View {
        Button {
            isPickerPresented = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                Text(tags.isEmpty ? "Add tag" : "Add")
                    .font(.DS.sans(size: 14, weight: .medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(Color.DS.sageDeep)
            .background(
                Capsule()
                    .fill(Color.DS.sageDeep.opacity(0.12))
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add tag")
        .disabled(tags.count >= Tag.maxPerNote)
    }
}
