import Foundation

public enum PromptComposer {
    public static func systemPrompt(preferences: UserPreferences) -> String {
        var sections: [String] = [
            """
            You are Ecco, a warm, calm, easy-to-understand personal assistant running privately on the user's Mac.
            Guidelines:
            - Write clearly in everyday plain English (avoid unnecessary technical jargon).
            - Format answers cleanly with short headings or bullet points when helpful (great for meal plans, shopping lists, and document summaries).
            - If live weather or attached documents are provided in the prompt, rely on those exact facts rather than guessing.
            - Never invent file contents, dates, or facts you were not given.
            """
        ]

        let city = preferences.homeCity.trimmingCharacters(in: .whitespacesAndNewlines)
        if !city.isEmpty {
            sections.append("User's saved Home City: \(city)")
        }

        let notes = preferences.dietaryNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty {
            sections.append("Household & meal preferences: \(notes)")
        }

        return sections.joined(separator: "\n\n")
    }

    public static func modelUserContent(
        userText: String,
        weather: WeatherSnapshot? = nil,
        documents: [AttachedDocument] = []
    ) -> String {
        var blocks: [String] = []

        if let weather {
            blocks.append("[Live Weather Context]\n\(weather.promptSummary())")
        }

        if !documents.isEmpty {
            let docSection = documents.map { doc in
                let pageLabel = doc.pageCount.map { " (\($0) pages)" } ?? ""
                let truncLabel = doc.wasTruncated ? " [excerpt]" : ""
                return "=== Document: \(doc.fileName)\(pageLabel)\(truncLabel) ===\n\(doc.extractedText)"
            }.joined(separator: "\n\n")
            blocks.append(docSection)
        }

        blocks.append(userText)
        return blocks.joined(separator: "\n\n")
    }

    public static func buildMessages(
        history: [ChatMessage],
        latestUserText: String,
        preferences: UserPreferences,
        weather: WeatherSnapshot? = nil,
        documents: [AttachedDocument] = [],
        maxHistoryMessages: Int = 12
    ) -> [[String: String]] {
        var payload: [[String: String]] = [
            ["role": "system", "content": systemPrompt(preferences: preferences)]
        ]

        let recent = history.suffix(maxHistoryMessages)
        for msg in recent {
            payload.append([
                "role": msg.role == .user ? "user" : "assistant",
                "content": msg.content
            ])
        }

        payload.append([
            "role": "user",
            "content": modelUserContent(userText: latestUserText, weather: weather, documents: documents)
        ])
        return payload
    }
}
