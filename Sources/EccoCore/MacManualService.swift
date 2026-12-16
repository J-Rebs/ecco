import Compression
import CoreSpotlight
import Foundation

public struct MacHelpArticle: Identifiable, Equatable, Hashable {
    public let id: String
    public let title: String
    public let bookName: String
    public let bookIdentifier: String
    public let summary: String
    public let keywords: [String]
    public let body: String

    public init(
        id: String,
        title: String,
        bookName: String,
        bookIdentifier: String,
        summary: String,
        keywords: [String],
        body: String
    ) {
        self.id = id
        self.title = title
        self.bookName = bookName
        self.bookIdentifier = bookIdentifier
        self.summary = summary
        self.keywords = keywords
        self.body = body
    }

    public var reference: MacHelpReference {
        MacHelpReference(id: id, title: title, bookName: bookName, summary: summary)
    }
}

public struct MacManualStatus: Equatable {
    public let articleCount: Int
    public let bookCount: Int
    public let macOSVersion: String

    public var isAvailable: Bool {
        articleCount > 0
    }

    public init(articleCount: Int, bookCount: Int, macOSVersion: String) {
        self.articleCount = articleCount
        self.bookCount = bookCount
        self.macOSVersion = macOSVersion
    }
}

public final class MacManualService {
    private let helpCacheDirectory: URL?
    private let lock = NSLock()
    private var hasLoaded: Bool = false
    private var cachedArticles: [MacHelpArticle] = []
    private var cachedBookCount: Int = 0

    public init(helpCacheDirectory: URL? = nil) {
        if let helpCacheDirectory {
            self.helpCacheDirectory = helpCacheDirectory
        } else {
            self.helpCacheDirectory = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Caches/com.apple.helpd/Generated", isDirectory: true)
        }
    }

    public init(articles: [MacHelpArticle]) {
        self.helpCacheDirectory = nil
        self.hasLoaded = true
        self.cachedArticles = articles
        self.cachedBookCount = Set(articles.map(\.bookIdentifier)).count
    }

    public static func currentMacOSVersion() -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        if v.patchVersion > 0 {
            return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        }
        return "macOS \(v.majorVersion).\(v.minorVersion)"
    }

    public func loadIfNeeded() {
        lock.lock()
        let alreadyLoaded = hasLoaded
        lock.unlock()
        if alreadyLoaded { return }

        let (loadedArticles, bookCount) = Self.loadFromHelpCache(directory: helpCacheDirectory)
        lock.lock()
        if !hasLoaded {
            cachedArticles = loadedArticles
            cachedBookCount = bookCount
            hasLoaded = true
        }
        lock.unlock()
    }

    public func status() -> MacManualStatus {
        loadIfNeeded()
        lock.lock()
        let count = cachedArticles.count
        let books = cachedBookCount
        lock.unlock()
        return MacManualStatus(
            articleCount: count,
            bookCount: books,
            macOSVersion: Self.currentMacOSVersion()
        )
    }

    public func search(query: String, limit: Int = 3) -> [MacHelpArticle] {
        loadIfNeeded()
        lock.lock()
        let articles = cachedArticles
        lock.unlock()
        return Self.rankArticles(articles, query: query, limit: limit)
    }

    // MARK: - Intent Detection

    private static let explicitMacTerms: [String] = [
        "macbook", "macos", "imac", "finder", "spotlight", "dock",
        "mission control", "stage manager", "time machine", "airdrop",
        "icloud", "system settings", "system preferences", "control center",
        "menu bar", "trackpad", "touch id", "launchpad", "handoff",
        "universal clipboard", "quick look", "keychain", "filevault",
        "gatekeeper", "disk utility", "activity monitor", "preview",
        "safari", "facetime", "imessage", "airplay", "hot corners",
        "split view", "window tiling", "tile windows", "focus mode",
        "screen time", "voiceover", "dictation", "automator", "shortcuts",
        "apple intelligence", "passwords app", "terminal", "screenshot",
        "screen recording", "force quit", "keyboard shortcut", "keyboard shortcuts",
        "hotkey", "hotkeys"
    ]

    private static let standaloneMacWords: Set<String> = ["mac"]

    private static let howToCues: [String] = [
        "how do i", "how to", "how can i", "where is", "where do i",
        "tips", "faster", "efficient", "efficiently", "productive",
        "productivity", "shortcut", "shortcuts", "turn on", "turn off",
        "enable", "disable", "customize", "set up", "setup", "change",
        "fix", "won't", "wont", "can't", "cant"
    ]

    private static let macTaskNouns: [String] = [
        "window", "windows", "split screen", "side by side", "desktop",
        "folder", "folders", "file", "files", "battery", "wi-fi", "wifi",
        "bluetooth", "printer", "print", "display", "monitor", "dark mode",
        "night shift", "storage", "space", "backup", "sleep", "gesture",
        "gestures", "swipe", "right click", "right-click", "clipboard",
        "copy", "paste", "rename", "compress", "zip", "pdf", "notifications",
        "sound", "volume", "brightness", "screenshot", "record screen",
        "password", "passwords", "calendar", "reminders", "notes", "mail",
        "photos", "messages", "app", "apps", "keyboard", "mouse"
    ]

    public static func shouldConsultManual(for text: String, hasAttachedDocuments: Bool = false) -> Bool {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }

        let words = lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" })
            .map(String.init)
        let hasStandaloneMac = words.contains(where: { standaloneMacWords.contains($0) })
        let hasExplicitTerm = hasStandaloneMac || explicitMacTerms.contains(where: { lower.contains($0) })

        if hasAttachedDocuments {
            let hasHowTo = howToCues.contains(where: { lower.contains($0) })
            return hasExplicitTerm && (hasHowTo || lower.contains("shortcut") || lower.contains("preview") || lower.contains("finder"))
        }

        if hasExplicitTerm {
            return true
        }

        let hasHowTo = howToCues.contains(where: { lower.contains($0) })
        let hasTaskNoun = macTaskNouns.contains(where: { lower.contains($0) })
        return hasHowTo && hasTaskNoun
    }

    // MARK: - Search & Ranking

    private static let stopwords: Set<String> = [
        "how", "do", "i", "the", "my", "on", "a", "an", "to", "for", "in",
        "with", "can", "what", "is", "are", "please", "more", "use", "using",
        "help", "me", "macos", "apple", "computer", "work", "best", "way",
        "ways", "make", "get", "does", "it", "you", "your", "of", "and", "or",
        "that", "this", "from", "into", "up", "at", "by", "be", "about"
    ]

    private static let synonymPhrases: [(trigger: String, expansions: [String])] = [
        ("split screen", ["tile", "tiling", "window", "split", "view"]),
        ("side by side", ["tile", "tiling", "window", "split", "view"]),
        ("snap windows", ["tile", "tiling", "window"]),
        ("hotkey", ["keyboard", "shortcuts"]),
        ("hotkeys", ["keyboard", "shortcuts"]),
        ("shortcut", ["keyboard", "shortcuts"]),
        ("shortcuts", ["keyboard", "shortcuts"]),
        ("efficient", ["keyboard", "shortcuts", "spotlight", "tiling", "trackpad", "gestures"]),
        ("efficiently", ["keyboard", "shortcuts", "spotlight", "tiling", "trackpad", "gestures"]),
        ("productive", ["keyboard", "shortcuts", "spotlight", "tiling", "trackpad", "gestures"]),
        ("productivity", ["keyboard", "shortcuts", "spotlight", "tiling", "trackpad", "gestures"]),
        ("tips", ["keyboard", "shortcuts", "spotlight", "tiling", "trackpad", "gestures"]),
        ("faster", ["keyboard", "shortcuts", "spotlight", "tiling", "trackpad", "gestures"]),
        ("force close", ["force", "quit", "activity", "monitor"]),
        ("frozen", ["force", "quit", "unresponsive"]),
        ("unresponsive", ["force", "quit", "activity", "monitor"]),
        ("task manager", ["activity", "monitor", "force", "quit"]),
        ("right click", ["secondary", "click", "control-click"]),
        ("right-click", ["secondary", "click", "control-click"]),
        ("wifi", ["wi-fi"]),
        ("file explorer", ["finder"]),
        ("control panel", ["system", "settings"]),
        ("preferences", ["system", "settings"]),
        ("screen capture", ["screenshot"]),
        ("print screen", ["screenshot"]),
        ("copy paste", ["clipboard", "copy", "paste"]),
        ("photo", ["photos"]),
        ("picture", ["photos"]),
        ("pictures", ["photos"]),
        ("onto my desktop", ["export", "desktop"]),
        ("on my desktop", ["export", "desktop"])
    ]

    private static let appBookBoosts: [(term: String, bookKey: String)] = [
        ("photo", "photos"),
        ("picture", "photos"),
        ("safari", "safari"),
        ("mail", "mail"),
        ("email", "mail"),
        ("preview", "preview"),
        ("note", "notes"),
        ("terminal", "terminal"),
        ("calendar", "ical"),
        ("reminder", "reminders"),
        ("shortcut", "shortcuts"),
        ("password", "passwords"),
        ("disk utility", "diskutility"),
        ("activity monitor", "activitymonitor"),
        ("facetime", "facetime"),
        ("message", "mobilesms"),
        ("imessage", "mobilesms"),
        ("contact", "addressbook")
    ]

    static func rankArticles(_ articles: [MacHelpArticle], query: String, limit: Int = 3) -> [MacHelpArticle] {
        guard limit > 0, !articles.isEmpty else { return [] }
        let lowerQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lowerQuery.isEmpty else { return [] }

        let rawWords = lowerQuery
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" })
            .map(String.init)

        var primaryTokens: [String] = []
        for word in rawWords where word.count >= 2 && !stopwords.contains(word) && word != "mac" {
            if !primaryTokens.contains(word) {
                primaryTokens.append(word)
            }
        }
        if primaryTokens.isEmpty {
            for word in rawWords where word.count >= 2 && !stopwords.contains(word) {
                if !primaryTokens.contains(word) {
                    primaryTokens.append(word)
                }
            }
        }

        var expandedTokens: [String] = []
        for (trigger, expansions) in synonymPhrases {
            let matchedTrigger: Bool
            if trigger.contains(" ") || trigger.contains("-") {
                matchedTrigger = lowerQuery.contains(trigger)
            } else {
                matchedTrigger = rawWords.contains(trigger)
            }
            if matchedTrigger {
                for exp in expansions where !primaryTokens.contains(exp) && !expandedTokens.contains(exp) {
                    expandedTokens.append(exp)
                }
            }
        }

        guard !primaryTokens.isEmpty || !expandedTokens.isEmpty else { return [] }

        let cleanedPhrase = primaryTokens.joined(separator: " ")
        let activeAppBoosts = Array(Set(appBookBoosts.compactMap { entry in
            lowerQuery.contains(entry.term) ? entry.bookKey : nil
        }))

        var scored: [(score: Int, article: MacHelpArticle)] = []
        scored.reserveCapacity(64)

        for article in articles {
            let tl = article.title.lowercased()
            let sl = article.summary.lowercased()
            let kl = article.keywords.joined(separator: " ").lowercased()
            let bl = article.body.lowercased()
            let bookLower = article.bookIdentifier.lowercased()

            var score = 0
            var matchedPrimaryCount = 0

            if cleanedPhrase.count >= 4 && tl.contains(cleanedPhrase) {
                score += 25
            }

            for token in primaryTokens {
                var matchedThis = false
                if tl.contains(token) {
                    score += 12
                    matchedThis = true
                }
                if kl.contains(token) {
                    score += 6
                    matchedThis = true
                }
                if sl.contains(token) {
                    score += 5
                    matchedThis = true
                }
                if bl.contains(token) {
                    score += 2
                    matchedThis = true
                }
                if matchedThis {
                    matchedPrimaryCount += 1
                }
            }

            if matchedPrimaryCount > 1 {
                score += (matchedPrimaryCount - 1) * 4
            }

            for token in expandedTokens {
                if tl.contains(token) { score += 6 }
                if kl.contains(token) { score += 3 }
                if sl.contains(token) { score += 2 }
                if bl.contains(token) { score += 1 }
            }

            if score >= 8 {
                if !activeAppBoosts.isEmpty {
                    if activeAppBoosts.contains(where: { bookLower.contains($0) }) {
                        score += 15
                    }
                } else if bookLower.contains("machelp") {
                    score += 4
                }
                scored.append((score, article))
            }
        }

        scored.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.article.title < $1.article.title
        }

        var seenTitles = Set<String>()
        var results: [MacHelpArticle] = []
        for entry in scored {
            let key = entry.article.title.lowercased()
            if seenTitles.insert(key).inserted {
                results.append(entry.article)
                if results.count >= limit { break }
            }
        }
        return results
    }

    // MARK: - Prompt Formatting

    public static func formatContext(
        articles: [MacHelpArticle],
        macOSVersion: String,
        maxTotalChars: Int = 2400
    ) -> String {
        guard !articles.isEmpty else { return "" }
        let header = "[Local Mac User Guide Context (\(macOSVersion))]\n"
        var remaining = max(200, maxTotalChars - header.count)
        let perArticleBudget = max(600, remaining / max(articles.count, 1))

        var chunks: [String] = []
        for article in articles {
            let prefix = "### \(article.title) (\(article.bookName))\n"
            let bodyBudget = min(perArticleBudget, remaining) - prefix.count
            guard bodyBudget > 80 else { break }

            let snippet = clipAtSentenceBoundary(article.body, maxChars: bodyBudget)
            let chunk = prefix + snippet
            chunks.append(chunk)
            remaining -= (chunk.count + 2)
            if remaining < 120 { break }
        }

        return header + chunks.joined(separator: "\n\n")
    }

    private static func clipAtSentenceBoundary(_ text: String, maxChars: Int) -> String {
        guard text.count > maxChars else { return text }
        let idx = text.index(text.startIndex, offsetBy: maxChars)
        let slice = String(text[..<idx])
        if let period = slice.lastIndex(of: ".") {
            let dist = slice.distance(from: period, to: slice.endIndex)
            if dist < slice.count / 2 {
                return String(slice[...period])
            }
        }
        if let space = slice.lastIndex(of: " ") {
            return String(slice[..<space]) + "..."
        }
        return slice + "..."
    }

    // MARK: - Cleaning & LZFSE Loading

    public static func cleanArticleBody(raw: String, title: String, summary: String) -> String {
        var working = raw.replacingOccurrences(of: "\u{00A0}", with: " ")
        working = collapseWhitespace(working)

        if !title.isEmpty {
            let searchLimit = min(working.count, 700)
            let searchEnd = working.index(working.startIndex, offsetBy: searchLimit)
            let searchRegion = working[..<searchEnd]

            // Skip past the summary if it sits right at the start
            var searchStart = working.startIndex
            let cleanSummary = collapseWhitespace(summary)
            if !cleanSummary.isEmpty && working.hasPrefix(cleanSummary) {
                searchStart = working.index(working.startIndex, offsetBy: min(cleanSummary.count, searchLimit))
            }

            if let titleRange = searchRegion[searchStart...].range(of: title, options: .caseInsensitive) {
                working = String(working[titleRange.upperBound...])
            } else if !cleanSummary.isEmpty && working.hasPrefix(cleanSummary) {
                working = String(working.dropFirst(cleanSummary.count))
            }
        }

        working = working.trimmingCharacters(in: .whitespacesAndNewlines)

        // Trim trailing "See also ..." cross-reference block when it sits at the end
        if let seeAlsoRange = working.range(of: " See also ", options: .backwards) {
            let tailLen = working.distance(from: seeAlsoRange.lowerBound, to: working.endIndex)
            if tailLen <= 450 && working.distance(from: working.startIndex, to: seeAlsoRange.lowerBound) > 20 {
                working = String(working[..<seeAlsoRange.lowerBound])
            }
        }

        return working.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func collapseWhitespace(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func friendlyBookName(for folderName: String) -> String {
        let lower = folderName.lowercased()
        if lower.hasPrefix("com.apple.machelp") { return "Mac User Guide" }
        if lower.hasPrefix("com.apple.mobilesms.help") { return "Messages Guide" }
        if lower.hasPrefix("com.apple.ical.help") { return "Calendar Guide" }
        if lower.hasPrefix("com.apple.addressbook.help") { return "Contacts Guide" }
        if lower.hasPrefix("com.apple.safari.help") { return "Safari Guide" }
        if lower.hasPrefix("com.apple.mail.help") { return "Mail Guide" }
        if lower.hasPrefix("com.apple.preview.help") { return "Preview Guide" }
        if lower.hasPrefix("com.apple.photos.help") { return "Photos Guide" }
        if lower.hasPrefix("com.apple.notes.help") { return "Notes Guide" }
        if lower.hasPrefix("com.apple.terminal.help") { return "Terminal Guide" }
        if lower.hasPrefix("com.apple.diskutility.help") { return "Disk Utility Guide" }
        if lower.hasPrefix("com.apple.activitymonitor.help") { return "Activity Monitor Guide" }
        if lower.hasPrefix("com.apple.shortcuts") { return "Shortcuts Guide" }
        if lower.hasPrefix("com.apple.passwords.help") { return "Passwords Guide" }
        if lower.hasPrefix("com.apple.reminders.help") { return "Reminders Guide" }
        if lower.hasPrefix("com.apple.facetime.help") { return "FaceTime Guide" }

        let base = folderName.split(separator: "*").first.map(String.init) ?? folderName
        let cleaned = base
            .replacingOccurrences(of: "com.apple.", with: "")
            .replacingOccurrences(of: ".remote.help", with: "")
            .replacingOccurrences(of: ".help", with: "")
        return "\(cleaned) Guide"
    }

    private static func loadFromHelpCache(directory: URL?) -> ([MacHelpArticle], Int) {
        guard let directory, FileManager.default.fileExists(atPath: directory.path) else {
            return ([], 0)
        }
        guard let subdirs = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ([], 0)
        }

        let candidateDirs = subdirs.filter { url in
            let name = url.lastPathComponent.lowercased()
            if name.hasPrefix("com.apple.offline") { return false }
            return name.hasPrefix("com.apple.machelp")
                || (name.hasPrefix("com.apple.") && (name.contains(".help") || name.contains("shortcuts") || name.contains("iwork")))
        }

        let allowedClasses: [AnyClass] = [
            NSDictionary.self, NSArray.self, NSString.self, NSNumber.self,
            CSSearchableItem.self, CSSearchableItemAttributeSet.self,
            NSURL.self, NSDate.self, NSData.self, NSSet.self
        ]

        var allArticles: [MacHelpArticle] = []
        var bookCount = 0

        for dir in candidateDirs {
            guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
                continue
            }
            let indexFiles = files.filter { $0.pathExtension == "cshelpindex" }
            guard let chosen = indexFiles.first(where: { $0.lastPathComponent == "en_US.cshelpindex" })
                ?? indexFiles.first(where: { $0.lastPathComponent.hasPrefix("en") })
                ?? indexFiles.first else {
                continue
            }

            guard let compressed = try? Data(contentsOf: chosen),
                  let raw = decompressLZFSE(compressed),
                  let root = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: allowedClasses, from: raw) as? NSDictionary,
                  let items = root["CS_INDEXABLE_ITEMS"] as? [CSSearchableItem] else {
                continue
            }

            let bookID = dir.lastPathComponent
            let bookName = friendlyBookName(for: bookID)
            var loadedForBook = 0

            for item in items {
                let attrs = item.attributeSet
                guard let title = attrs.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !title.isEmpty,
                      let rawText = attrs.textContent?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawText.isEmpty else {
                    continue
                }

                let summary = (attrs.contentDescription ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let body = cleanArticleBody(raw: rawText, title: title, summary: summary)
                guard !body.isEmpty else { continue }

                let article = MacHelpArticle(
                    id: item.uniqueIdentifier,
                    title: title,
                    bookName: bookName,
                    bookIdentifier: bookID,
                    summary: summary,
                    keywords: attrs.keywords ?? [],
                    body: body
                )
                allArticles.append(article)
                loadedForBook += 1
            }

            if loadedForBook > 0 {
                bookCount += 1
            }
        }

        return (allArticles, bookCount)
    }

    private static func decompressLZFSE(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        let maxCapacity = 64 * 1024 * 1024
        var capacity = max(data.count * 8, 65536)

        while capacity <= maxCapacity {
            var output = Data(count: capacity)
            let decodedCount = output.withUnsafeMutableBytes { dst -> Int in
                guard let dstPtr = dst.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return data.withUnsafeBytes { src -> Int in
                    guard let srcPtr = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(
                        dstPtr,
                        capacity,
                        srcPtr,
                        data.count,
                        nil,
                        COMPRESSION_LZFSE
                    )
                }
            }

            if decodedCount > 0 && decodedCount < capacity {
                output.count = decodedCount
                return output
            }
            if decodedCount == 0 {
                return nil
            }
            capacity *= 2
        }
        return nil
    }
}
