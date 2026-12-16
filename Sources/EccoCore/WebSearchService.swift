import Foundation

public enum WebSearchError: LocalizedError {
    case invalidQuery
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .invalidQuery:
            return "Search query could not be formed."
        case .invalidResponse:
            return "Web search returned an unexpected response."
        }
    }
}

public enum WebSearchService {
    private static let explicitPrefixes: [String] = [
        "can you please search the web for ",
        "please search the web for ",
        "search the web for ",
        "search online for ",
        "web search for ",
        "web search ",
        "can you search for ",
        "search for ",
        "please look up ",
        "can you look up ",
        "look up ",
        "google ",
        "find online ",
        "check online "
    ]

    private static let explicitCues: [String] = [
        "search the web", "search online", "web search", "search for",
        "look up", "google", "find online", "check online"
    ]

    private static let freshnessCues: [String] = [
        "latest news", "recent news", "news about", "who won",
        "release date", "current price", "right now", "what happened",
        "earnings", "trending", "score of", "scores for",
        "in 2025", "in 2026", "in 2027", "currently"
    ]

    private static func containsPhrase(_ haystack: String, phrase: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: phrase)
        let pattern = "(?<![a-z0-9])" + escaped + "(?![a-z0-9])"
        return haystack.range(of: pattern, options: .regularExpression) != nil
    }

    public static func extractSearchQuery(from text: String, hasAttachedDocuments: Bool = false) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()

        let hasExplicit = explicitCues.contains { containsPhrase(lower, phrase: $0) }
        let hasFreshness = !hasAttachedDocuments && freshnessCues.contains { containsPhrase(lower, phrase: $0) }
        guard hasExplicit || hasFreshness else { return nil }

        var cleaned = trimmed
        for prefix in explicitPrefixes {
            if cleaned.lowercased().hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count))
                break
            }
        }
        cleaned = cleaned
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "?!.")))
        return cleaned.isEmpty ? trimmed : cleaned
    }

    public static func search(query: String, limit: Int = 5) async throws -> [WebSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://html.duckduckgo.com/html/?q=\(encoded)") else {
            throw WebSearchError.invalidQuery
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw WebSearchError.invalidResponse
        }
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw WebSearchError.invalidResponse
        }
        return parseDuckDuckGoHTML(html, limit: limit)
    }

    public static func parseDuckDuckGoHTML(_ html: String, limit: Int = 5) -> [WebSearchResult] {
        guard limit > 0, !html.isEmpty else { return [] }

        let anchorPattern = #"<a\b[^>]*class="[^"]*\bresult__a\b[^"]*"[^>]*href="([^"]+)"[^>]*>(.*?)</a>|<a\b[^>]*href="([^"]+)"[^>]*class="[^"]*\bresult__a\b[^"]*"[^>]*>(.*?)</a>"#
        let snippetPattern = #"<(?:a|div)\b[^>]*class="[^"]*\bresult__snippet\b[^"]*"[^>]*>(.*?)</(?:a|div)>"#

        guard let anchorRegex = try? NSRegularExpression(pattern: anchorPattern, options: [.dotMatchesLineSeparators, .caseInsensitive]),
              let snippetRegex = try? NSRegularExpression(pattern: snippetPattern, options: [.dotMatchesLineSeparators, .caseInsensitive]) else {
            return []
        }

        let ns = html as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        let anchorMatches = anchorRegex.matches(in: html, range: fullRange)
        let snippetMatches = snippetRegex.matches(in: html, range: fullRange)

        var results: [WebSearchResult] = []
        var seenURLs: Set<String> = []

        for idx in 0..<anchorMatches.count {
            if results.count >= limit { break }
            let match = anchorMatches[idx]

            let rawHref: String
            let rawTitle: String
            if match.range(at: 1).location != NSNotFound {
                rawHref = ns.substring(with: match.range(at: 1))
                rawTitle = ns.substring(with: match.range(at: 2))
            } else if match.range(at: 3).location != NSNotFound {
                rawHref = ns.substring(with: match.range(at: 3))
                rawTitle = ns.substring(with: match.range(at: 4))
            } else {
                continue
            }

            let decodedHref = decodeHTMLEntities(rawHref)
            guard let finalURL = unwrapDuckDuckGoURL(decodedHref) else { continue }
            guard !seenURLs.contains(finalURL) else { continue }

            let title = cleanHTMLText(rawTitle)
            guard !title.isEmpty else { continue }

            let anchorEnd = match.range.location + match.range.length
            let nextAnchorStart = (idx + 1 < anchorMatches.count) ? anchorMatches[idx + 1].range.location : ns.length

            var snippet = ""
            if let snipMatch = snippetMatches.first(where: { $0.range.location >= anchorEnd && $0.range.location < nextAnchorStart }) {
                snippet = cleanHTMLText(ns.substring(with: snipMatch.range(at: 1)))
            }

            let host = URL(string: finalURL)?.host ?? finalURL
            let domain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host

            seenURLs.insert(finalURL)
            results.append(WebSearchResult(
                title: title,
                urlString: finalURL,
                domain: domain,
                snippet: snippet
            ))
        }

        return results
    }

    public static func formatContext(query: String, results: [WebSearchResult]) -> String {
        guard !results.isEmpty else { return "" }
        let lines = results.enumerated().map { idx, res in
            let snip = res.snippet.isEmpty ? "" : "\n   \(res.snippet)"
            return "\(idx + 1). \(res.title) (\(res.domain)) — \(res.urlString)\(snip)"
        }.joined(separator: "\n")

        return """
        [Live Web Search Results for "\(query)"]
        \(lines)
        """
    }

    private static func unwrapDuckDuckGoURL(_ raw: String) -> String? {
        var normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.hasPrefix("//") {
            normalized = "https:" + normalized
        }
        if normalized.contains("duckduckgo.com/y.js") {
            return nil
        }
        if let components = URLComponents(string: normalized),
           components.host?.contains("duckduckgo.com") == true,
           let uddg = components.queryItems?.first(where: { $0.name == "uddg" })?.value,
           let target = URL(string: uddg),
           let scheme = target.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return target.absoluteString
        }
        if let url = URL(string: normalized),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https",
           url.host?.contains("duckduckgo.com") != true {
            return url.absoluteString
        }
        return nil
    }

    private static func cleanHTMLText(_ raw: String) -> String {
        let noTags = raw.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        let decoded = decodeHTMLEntities(noTags)
        return decoded
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    public static func decodeHTMLEntities(_ input: String) -> String {
        var s = input
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")

        if let numRegex = try? NSRegularExpression(pattern: #"&#(x?[0-9A-Fa-f]+);"#) {
            let ns = s as NSString
            let matches = numRegex.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed()
            for m in matches {
                let codeStr = ns.substring(with: m.range(at: 1))
                let value: UInt32? = codeStr.lowercased().hasPrefix("x")
                    ? UInt32(codeStr.dropFirst(), radix: 16)
                    : UInt32(codeStr, radix: 10)
                if let value, let scalar = UnicodeScalar(value) {
                    s = (s as NSString).replacingCharacters(in: m.range, with: String(Character(scalar)))
                }
            }
        }
        return s
    }
}
