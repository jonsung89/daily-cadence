import SwiftUI

/// The terms or the privacy policy. Pushed from Settings, and shown in a
/// sheet from the sign-in page.
struct LegalScreen: View {
    let kind: LegalDocument.Kind

    var body: some View {
        ScrollView {
            if let library = LegalLibrary.shared, let document = library.document(kind) {
                VStack(alignment: .leading, spacing: Spacing.s5) {
                    VStack(alignment: .leading, spacing: Spacing.s2) {
                        if let day = library.updatedDay {
                            Text("Last updated \(day.formatted(date: .long, time: .omitted))")
                                .font(.DS.small)
                                .foregroundStyle(Color.DS.fg2)
                        }
                        Text(document.intro)
                    }
                    ForEach(document.sections, id: \.heading, content: section)
                }
                .font(.DS.body)
                .foregroundStyle(Color.DS.ink)
                .lineSpacing(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Spacing.s5)
                .padding(.top, Spacing.s4)
                .padding(.bottom, Spacing.s7)
                .readableWidth()
            } else {
                ContentUnavailableView("Couldn't open this page", systemImage: "doc.text", description: Text("Close the app and try again."))
            }
        }
        .background(Color.DS.bg1)
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(_ section: LegalDocument.Section) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s3) {
            Text(section.heading)
                .font(.DS.h3)
                .accessibilityAddTraits(.isHeader)
            ForEach(section.paragraphs ?? [], id: \.self) { Text($0) }
            ForEach(section.points ?? [], id: \.self) { point in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
                    Text("•").accessibilityHidden(true)
                    Text(point)
                }
            }
            if let closing = section.closing { Text(closing) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The line under the sign-in buttons. Each document opens in a sheet.
struct LegalAgreementLine: View {
    @State private var opened: LegalDocument.Kind?

    private static let scheme = "dailycadence-legal"
    private static let words: AttributedString = {
        var words = AttributedString("By continuing you agree to our ")
        words += link("terms", to: .terms)
        words += AttributedString(" and ")
        words += link("privacy policy", to: .privacy)
        words += AttributedString(".")
        return words
    }()

    private static func link(_ text: String, to kind: LegalDocument.Kind) -> AttributedString {
        var link = AttributedString(text)
        link.link = URL(string: "\(scheme):\(kind.rawValue)")
        link.underlineStyle = .single
        return link
    }

    var body: some View {
        Text(Self.words)
            .font(.DS.caption)
            .foregroundStyle(Color.DS.fg2)
            .tint(Color.DS.fg2)
            .environment(\.openURL, OpenURLAction { url in
                guard url.scheme == Self.scheme,
                      let kind = LegalDocument.Kind(rawValue: String(url.absoluteString.dropFirst(Self.scheme.count + 1))) else { return .systemAction }
                opened = kind
                return .handled
            })
            .sheet(item: $opened) { kind in
                NavigationStack {
                    LegalScreen(kind: kind)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { opened = nil } }
                        }
                }
            }
    }
}

#Preview("Privacy") {
    NavigationStack { LegalScreen(kind: .privacy) }
}

#Preview("Terms, dark") {
    NavigationStack { LegalScreen(kind: .terms) }.preferredColorScheme(.dark)
}
