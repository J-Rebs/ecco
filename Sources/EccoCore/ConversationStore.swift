import Foundation

public final class ConversationStore {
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
        return loaded.sorted(by: { $0.updatedAt > $1.updatedAt })
    }

    public func saveConversation(_ conversation: ChatConversation) throws {
        try ensureDirs()
        let data = try encoder.encode(conversation)
        try data.write(to: conversationURL(for: conversation.id), options: .atomic)
    }

    public func deleteConversation(id: UUID) throws {
        let url = conversationURL(for: id)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}
