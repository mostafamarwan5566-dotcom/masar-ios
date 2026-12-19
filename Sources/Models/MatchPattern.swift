import Foundation

/// Chrome-style match pattern used by content_scripts (`matches`,
/// `exclude_matches`).
struct MatchPattern: Hashable {
    let raw: String
    private let schemes: [String]
    private let hostPattern: String
    private let pathRegex: NSRegularExpression?
    private let matchesAllSchemes: Bool

    init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        self.raw = trimmed

        if trimmed == "<all_urls>" {
            self.schemes = ["http", "https", "file"]
            self.hostPattern = "*"
            self.pathRegex = nil
            self.matchesAllSchemes = true
            return
        }

        guard let separator = trimmed.range(of: "://") else { return nil }
        let schemePart = String(trimmed[..<separator.lowerBound]).lowercased()
        let rest = String(trimmed[separator.upperBound...])

        switch schemePart {
        case "*":
            self.schemes = ["http", "https"]
        case "http", "https", "file":
            self.schemes = [schemePart]
        default:
            return nil
        }
        self.matchesAllSchemes = false

        var hostPart = ""
        var pathPart = "/*"
        if let slash = rest.firstIndex(of: "/") {
            hostPart = String(rest[..<slash]).lowercased()
            pathPart = String(rest[slash...])
        } else {
            hostPart = rest.lowercased()
        }

        if let colon = hostPart.firstIndex(of: ":") {
            hostPart = String(hostPart[..<colon])
        }
        self.hostPattern = hostPart

        let regexString = "^" + MatchPattern.wildcardPattern(pathPart) + "$"
        self.pathRegex = try? NSRegularExpression(pattern: regexString, options: [.caseInsensitive])
    }

    func matches(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        if !matchesAllSchemes {
            guard schemes.contains(scheme) else { return false }
        } else if scheme != "http" && scheme != "https" && scheme != "file" {
            return false
        }

        if hostPattern != "*" {
            let host = (url.host ?? "").lowercased()
            if scheme == "file" && (hostPattern.isEmpty || hostPattern == "*") {
                // file:// patterns don't constrain host
            } else if hostPattern.hasPrefix("*.") {
                let base = String(hostPattern.dropFirst(2))
                if host != base && !host.hasSuffix("." + base) {
                    return false
                }
            } else if hostPattern.isEmpty {
                if scheme != "file" { return false }
            } else if host != hostPattern {
                return false
            }
        }

        if let regex = pathRegex {
            let path = url.path.isEmpty ? "/" : url.path
            let range = NSRange(location: 0, length: path.utf16.count)
            if regex.firstMatch(in: path, options: [], range: range) == nil {
                return false
            }
        }
        return true
    }

    static func matchesAny(_ url: URL, patterns: [MatchPattern]) -> Bool {
        patterns.contains { $0.matches(url) }
    }

    static func wildcardPattern(_ pattern: String) -> String {
        var out = ""
        for character in pattern {
            if character == "*" {
                out += ".*"
            } else {
                out += NSRegularExpression.escapedPattern(for: String(character))
            }
        }
        return out
    }
}
