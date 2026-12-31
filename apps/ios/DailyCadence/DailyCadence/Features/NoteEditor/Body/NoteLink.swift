import Foundation

/// Web and email addresses in a note.
enum NoteLink {
    private static let schemes: Set<String> = ["http", "https", "mailto"]

    /// What someone typed as an address, ready to open. `nil` when it isn't one.
    static func address(from typed: String) -> String? {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains(where: \.isWhitespace) else { return nil }
        if let url = URL(string: typed), let scheme = url.scheme?.lowercased(), schemes.contains(scheme) {
            let rest = scheme == "mailto" ? typed.dropFirst(7).isEmpty : url.host()?.isEmpty != false
            return rest ? nil : url.absoluteString
        }
        guard let found = links(in: typed).first, found.range.length == typed.utf16.count else { return nil }
        return found.address
    }

    /// Addresses in the middle of other words.
    static func links(in words: String) -> [(range: NSRange, address: String)] {
        guard let detector else { return [] }
        let all = NSRange(location: 0, length: words.utf16.count)
        return detector.matches(in: words, range: all).compactMap { match in
            guard let url = match.url, let scheme = url.scheme?.lowercased(), schemes.contains(scheme) else { return nil }
            var address = url.absoluteString
            // "example.com" is found as http.
            let typed = (words as NSString).substring(with: match.range)
            if scheme == "http", !typed.lowercased().hasPrefix("http:") { address = "https" + address.dropFirst(4) }
            return (match.range, address)
        }
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
}
