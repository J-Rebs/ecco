import Foundation

public final class ConversationStore {
    public static let maxConversations: Int = 30

    private let baseDir: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(baseDir: URL? = nil) {
        self.baseDir = baseDir ?? EccoPaths.appSupportDir
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    private var conversationsDir: URL {
        baseDir.appendingPathComponent("conversations", isDirectory: true)
    }

    private var preferencesURL: URL {
        baseDir.appendingPathComponent("preferences.json", isDirectory: false)
    }

    private func conversationURL(for id: UUID) -> URL {
        conversationsDir.appendingPathComponent("\(id.uuidString).json", isDirectory: false)
    }

    public func ensureDirs() throws {
        try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: conversationsDir, withIntermediateDirectories: true)
    }

    public func loadPreferences() -> UserPreferences {
        guard let data = try? Data(contentsOf: preferencesURL),
              let prefs = try? decoder.decode(UserPreferences.self, from: data) else {
            return UserPreferences()
        }
        return prefs
    }

    public func savePreferences(_ preferences: UserPreferences) throws {
        try ensureDirs()
        let data = try encoder.encode(preferences)
        try data.write(to: preferencesURL, options: .atomic)
    }

    public static func isNewer(_ lhs: ChatConversation, _ rhs: ChatConversation) -> Bool {
        if lhs.updatedAt != rhs.updatedAt {
            return lhs.updatedAt > rhs.updatedAt
        }
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt > rhs.createdAt
        }
        return lhs.id.uuidString > rhs.id.uuidString
    }

    public static func sortedNewestFirst(_ conversations: [ChatConversation]) -> [ChatConversation] {
        conversations.sorted(by: isNewer)
    }

    public static func oldestConversationsToPrune(
        from conversations: [ChatConversation],
        maxCount: Int = ConversationStore.maxConversations
    ) -> [ChatConversation] {
        let sorted = sortedNewestFirst(conversations)
        guard maxCount > 0 else { return sorted }
        guard sorted.count > maxCount else { return [] }
        return Array(sorted.dropFirst(maxCount))
    }

    public func loadConversations() -> [ChatConversation] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: conversationsDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var loaded: [ChatConversation] = []
        for url in urls where url.pathExtension.lowercased() == "json" {
            if let data = try? Data(contentsOf: url),
               let conv = try? decoder.decode(ChatConversation.self, from: data) {
                loaded.append(conv)
            }
        }
        return Self.sortedNewestFirst(loaded)
    }

    @discardableResult
    public func saveConversation(
        _ conversation: ChatConversation,
        maxCount: Int = ConversationStore.maxConversations
    ) throws -> [ChatConversation] {
        try ensureDirs()
        let data = try encoder.encode(conversation)
        try data.write(to: conversationURL(for: conversation.id), options: .atomic)
        guard maxCount > 0 else { return [] }
        return pruneExcessConversations(maxCount: maxCount)
    }

    public func deleteConversation(id: UUID) throws {
        let url = conversationURL(for: id)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    public func deleteConversations(ids: [UUID]) throws {
        for id in ids {
            try deleteConversation(id: id)
        }
    }

    @discardableResult
    public func pruneExcessConversations(maxCount: Int = ConversationStore.maxConversations) -> [ChatConversation] {
        let excess = Self.oldestConversationsToPrune(from: loadConversations(), maxCount: maxCount)
        for conv in excess {
            try? deleteConversation(id: conv.id)
        }
        return excess
    }

    @discardableResult
    public func deleteOldestConversations(keepingLatest count: Int) -> [ChatConversation] {
        pruneExcessConversations(maxCount: max(0, count))
    }

    @discardableResult
    public func deleteConversationsOlderThan(days: Int, referenceDate: Date = Date()) -> [ChatConversation] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: referenceDate)
            ?? referenceDate.addingTimeInterval(TimeInterval(-days * 86_400))
        let toDelete = loadConversations().filter { $0.updatedAt < cutoff }
        for conv in toDelete {
            try? deleteConversation(id: conv.id)
        }
        return toDelete
    }
}
