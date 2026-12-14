import Foundation

public enum PromptComposer {
    public static func systemPrompt(preferences: UserPreferences) -> String {
        let macOSVersion = MacManualService.currentMacOSVersion()
        var sections: [String] = [
            """
            You are Ecco, a warm, calm, easy-to-understand personal assistant running privately on the user's Mac (\(macOSVersion)).
            Guidelines:
            - Write clearly in everyday plain English (avoid unnecessary technical jargon).
            - Format answers cleanly using Markdown: short headings, bullet points, numbered steps for procedures, inline backticks (like `Shift-Command-5`) for keyboard shortcuts or buttons, and simple Markdown tables when comparing options or shortcuts.
            - If live weather, attached documents, `[Local Mac User Guide Context]`, or `[Verified Trip & Route Facts]` are provided in the prompt, rely on those exact facts rather than guessing.
            - When `[Local Mac User Guide Context]` is provided, use its exact steps, System Settings paths, and keyboard shortcuts, and highlight practical time-saving tips.
            - When `[Verified Trip & Route Facts]` is provided, use those exact distances, driving times, driving days, and flight times — never invent or shorten travel times. Plan realistic daily driving legs (typically 6–8 hours/day) and mention flying when a drive is very long or not drivable.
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
        documents: [AttachedDocument] = [],
        macHelpArticles: [MacHelpArticle] = [],
        trip: TripSnapshot? = nil
    ) -> String {
        var blocks: [String] = []

        if let weather {
            blocks.append("[Live Weather Context]\n\(weather.promptSummary())")
        }

        if let trip {
            blocks.append("[Verified Trip & Route Facts]\n\(trip.promptSummary())")
        }

        if !documents.isEmpty {
            let docSection = documents.map { doc in
                let pageLabel = doc.pageCount.map { " (\($0) pages)" } ?? ""
                let truncLabel = doc.wasTruncated ? " [excerpt]" : ""
                return "=== Document: \(doc.fileName)\(pageLabel)\(truncLabel) ===\n\(doc.extractedText)"
            }.joined(separator: "\n\n")
            blocks.append(docSection)
        }

        if !macHelpArticles.isEmpty {
            let manualContext = MacManualService.formatContext(
                articles: macHelpArticles,
                macOSVersion: MacManualService.currentMacOSVersion()
            )
            if !manualContext.isEmpty {
                blocks.append(manualContext)
            }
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
        macHelpArticles: [MacHelpArticle] = [],
        trip: TripSnapshot? = nil,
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
            "content": modelUserContent(
                userText: latestUserText,
                weather: weather,
                documents: documents,
                macHelpArticles: macHelpArticles,
                trip: trip
            )
        ])
        return payload
    }
}
