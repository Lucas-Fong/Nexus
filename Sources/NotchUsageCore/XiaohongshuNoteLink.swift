import Foundation

public enum XiaohongshuNoteLink {
    private static let linkPattern = try? NSRegularExpression(
        pattern: #"(?i)https?://[^\s<>"'，。；！、？【】（）「」]+"#
    )

    public static func parse(_ shareText: String) -> URL? {
        let text = shareText.replacingOccurrences(of: #"\://"#, with: "://")
            .replacingOccurrences(of: #"\&"#, with: "&")
        guard let linkPattern else { return nil }
        let matches = linkPattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard matches.count == 1, let match = matches.first, let range = Range(match.range, in: text) else { return nil }
        let value = text[range].trimmingCharacters(in: CharacterSet(charactersIn: ".,;!)]}"))
        guard var address = URLComponents(string: value) else { return nil }
        if address.scheme?.lowercased() == "http", address.port == nil || address.port == 80 {
            address.scheme = "https"
            address.port = nil
        }
        guard let url = address.url, isNoteSource(url) else { return nil }
        return url
    }

    public static func isNoteSource(_ url: URL) -> Bool {
        guard let address = httpsAddress(url) else { return false }
        if address.host?.lowercased() == "xhslink.com" {
            return address.percentEncodedPath.range(
                of: #"\A/(?:(?:a|m|o)/)?[A-Za-z0-9_-]+/?\z"#, options: .regularExpression
            ) != nil
        }
        return noteID(in: url) != nil
    }

    public static func noteID(in url: URL) -> String? {
        guard let address = httpsAddress(url), isWebsiteHost(address.host),
              address.percentEncodedPath.range(
                of: #"\A/(?:explore|discovery/item)/[a-fA-F0-9]{24}/?\z"#,
                options: .regularExpression
              ) != nil else { return nil }
        return url.lastPathComponent.lowercased()
    }

    public static func isLoginPage(_ url: URL) -> Bool {
        guard let address = httpsAddress(url), isWebsiteHost(address.host) else { return false }
        return address.path == "/login" || address.path == "/login/"
    }

    public static func loginDestinationNoteID(in url: URL) -> String? {
        guard isLoginPage(url),
              let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "redirectPath" })?.value,
              var destination = URLComponents(string: target) else { return nil }
        // The official login page can return the note URL with the older HTTP scheme.
        if destination.scheme?.lowercased() == "http" { destination.scheme = "https" }
        return destination.url.flatMap(noteID(in:))
    }

    public static func isWebsite(_ url: URL) -> Bool {
        isWebsiteHost(httpsAddress(url)?.host)
    }

    private static func isWebsiteHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return host == "www.xiaohongshu.com" || host == "xiaohongshu.com"
    }

    private static func httpsAddress(_ url: URL) -> URLComponents? {
        guard let address = URLComponents(url: url, resolvingAgainstBaseURL: false),
              address.scheme?.lowercased() == "https",
              address.user == nil, address.password == nil, address.port == nil || address.port == 443 else {
            return nil
        }
        return address
    }
}
