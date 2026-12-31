import SwiftUI

/// Adds a link, or changes the one the cursor is in.
struct LinkPanel: View {
    let controller: RichTextController
    let onClose: () -> Void

    @State private var words = ""
    @State private var address = ""
    @State private var isExisting = false
    @State private var error: String?
    @FocusState private var field: Field?

    private enum Field { case words, address }

    var body: some View {
        NotePanelCard(title: "Link", onClose: onClose) {
            VStack(alignment: .leading, spacing: 12) {
                input("Words", text: $words, prompt: "", field: .words)
                    .submitLabel(.next)
                    .onSubmit { field = .address }
                VStack(alignment: .leading, spacing: 6) {
                    input("Web address", text: $address, prompt: "example.com", field: .address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit(save)
                    if let error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.DS.small)
                            .foregroundStyle(Color.DS.alert)
                    }
                }
                buttons
                Text("Web addresses you type or paste turn into links on their own.")
                    .font(.DS.small)
                    .foregroundStyle(PanelMetrics.label)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            controller.choose()
            fill()
            field = words.isEmpty ? .words : .address
        }
        // The cursor can move to other words while this is open.
        .onChange(of: controller.position) { if controller.isEditing { fill() } }
        .onChange(of: controller.selectedText) { if controller.isEditing { fill() } }
        .onChange(of: address) { error = nil }
    }

    private func input(_ label: String, text: Binding<String>, prompt: String, field: Field) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.DS.small)
                .foregroundStyle(PanelMetrics.label)
                .accessibilityHidden(true)
            TextField(label, text: text, prompt: Text(prompt))
                .font(.DS.body)
                .foregroundStyle(Color.DS.ink)
                .focused($field, equals: field)
                .padding(.horizontal, 15)
                .frame(minHeight: 50)
                .background(PanelMetrics.fill, in: .rect(cornerRadius: PanelMetrics.radius))
                .contentShape(.rect)
                .onTapGesture { self.field = field }
        }
    }

    private var buttons: some View {
        VStack(spacing: 4) {
            Button(action: save) {
                Text(isExisting ? "Save" : "Add link")
                    .font(.DS.sans(size: 16, weight: .semibold))
                    .foregroundStyle(Color.DS.fgOnAccent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.DS.sageDeep, in: .capsule)
                    .contentShape(.capsule)
            }
            if isExisting {
                Button {
                    controller.setLink(nil, words: words)
                    onClose()
                } label: {
                    Text("Remove link")
                        .font(.DS.sans(size: 16, weight: .medium))
                        .foregroundStyle(Color.DS.alert)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func fill() {
        if let link = controller.currentLink {
            words = link.words
            address = link.address
            isExisting = true
            return
        }
        // What was filled in from a link doesn't belong to the next words.
        if isExisting {
            words = ""
            address = ""
            isExisting = false
        }
        if !controller.selectedText.isEmpty { words = controller.selectedText }
    }

    private func save() {
        guard let link = LinkAddress.complete(address) ?? NoteLink.address(from: address) else {
            let message = "That doesn't look like a web address. Try something like example.com."
            error = message
            AccessibilityNotification.Announcement(message).post()
            field = .address
            return
        }
        controller.setLink(link, words: words.isBlank ? address.trimmingCharacters(in: .whitespacesAndNewlines) : words)
        onClose()
    }
}

private extension String {
    var isBlank: Bool { allSatisfy(\.isWhitespace) }
}
