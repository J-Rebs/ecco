import Foundation

public struct VoiceOption: Identifiable, Codable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let subtitle: String

    public init(id: String, name: String, subtitle: String) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
    }

    public var displayName: String {
        name
    }
}

public enum VoiceCatalog {
    public static let defaultVoices: [VoiceOption] = [
        VoiceOption(
            id: "female",
            name: "Ecco · Female",
            subtitle: "Warm natural voice · LFM3-Omni"
        ),
        VoiceOption(
            id: "male",
            name: "Ecco · Male",
            subtitle: "Calm natural voice · LFM3-Omni"
        )
    ]

    public static func voices(fromServerIDs ids: [String]) -> [VoiceOption] {
        let cleaned = ids
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleaned.isEmpty else {
            return defaultVoices
        }

        var seen = Set<String>()
        var result: [VoiceOption] = []
        for rawID in cleaned {
            let lower = rawID.lowercased()
            guard seen.insert(lower).inserted else { continue }
            if lower == "female" {
                result.append(defaultVoices[0])
            } else if lower == "male" {
                result.append(defaultVoices[1])
            } else {
                let formattedName = rawID
                    .replacingOccurrences(of: "_", with: " ")
                    .replacingOccurrences(of: "-", with: " ")
                    .capitalized
                result.append(
                    VoiceOption(
                        id: rawID,
                        name: "Ecco · \(formattedName)",
                        subtitle: "Natural voice · LFM3-Omni"
                    )
                )
            }
        }
        return result.isEmpty ? defaultVoices : result
    }

    public static func resolvedVoice(
        selectedIdentifier: String?,
        available: [VoiceOption] = defaultVoices
    ) -> VoiceOption {
        let pool = available.isEmpty ? defaultVoices : available
        if let selectedIdentifier,
           let match = pool.first(where: { $0.id.caseInsensitiveCompare(selectedIdentifier) == .orderedSame }) {
            return match
        }
        return pool[0]
    }
}
