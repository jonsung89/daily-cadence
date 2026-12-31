import Foundation

enum LinkAddress {
    /// The full address for what the user typed, like `https://example.com` for
    /// `example.com`. `nil` when it isn't a web address.
    static func complete(_ typed: String) -> String? {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains(where: \.isWhitespace) else { return nil }
        guard let url = URLComponents(string: typed.contains("://") ? typed : "https://" + typed),
              ["http", "https"].contains(url.scheme?.lowercased()),
              // An email address reads as a user name at a site.
              url.user == nil, url.password == nil,
              let host = url.host, isSite(host) else { return nil }
        return url.url?.absoluteString
    }

    private static func isSite(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count > 1, parts.allSatisfy({ !$0.isEmpty }), let ending = parts.last else { return false }
        let isIP = parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
        return isIP || ending.count > 1 && ending.contains(where: \.isLetter)
    }
}
