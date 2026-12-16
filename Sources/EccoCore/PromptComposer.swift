import Foundation

public enum PromptComposer {
    public static let defaultReservedOutputTokens = 768
    private static let estimatedTokensPerImage = 384
    private static let tokensPerMessageOverhead = 12
    private static let promptFramingOverhead = 32
    private static let utf8BytesPerTokenEstimate = 2.7

    public static func estimateTokens(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        return max(1, Int(ceil(Double(text.utf8.count) / utf8BytesPerTokenEstimate)))
    }

    public static func estimateMessageTokens(_ messages: [[String: Any]]) -> Int {
        var total = promptFramingOverhead
        for message in messages {
            total += tokensPerMessageOverhead
            if let content = message["content"] as? String {
                total += estimateTokens(content)
            } else if let parts = message["content"] as? [[String: Any]] {
                for part in parts {
                    if (part["type"] as? String) == "image_url" {
                        total += estimatedTokensPerImage
                    } else if let text = part["text"] as? String {
                        total += estimateTokens(text)
                    }
                }
            }
        }
        return total
    }

    public static func retryContextBudget(
        currentBudget: Int,
        reportedPromptTokens: Int,
        reportedContextTokens: Int,
        reservedOutputTokens: Int = defaultReservedOutputTokens
    ) -> Int {
        let reserved = min(reservedOutputTokens, max(128, reportedContextTokens / 4))
        let targetPrompt = max(256, reportedContextTokens - reserved)
        let ratio = Double(targetPrompt) / Double(max(reportedPromptTokens, targetPrompt + 1))
        let currentPrompt = max(256, currentBudget - min(reservedOutputTokens, max(128, currentBudget / 4)))
        let shrunkPrompt = max(256, Int(Double(currentPrompt) * ratio * 0.85))
        let candidate = shrunkPrompt + reserved
        return max(512, min(currentBudget - 256, candidate))
    }

    public static func systemPrompt(preferences: UserPreferences, includeMacContext: Bool = false) -> String {
        var sections: [String] = []

        if includeMacContext {
            let macOSVersion = MacManualService.currentMacOSVersion()
            sections.append(
                """
                You are Ecco, a warm, calm, easy-to-understand Mac assistant running privately on the user's Mac (\(macOSVersion)).
                Guidelines:
                - Write clearly in everyday plain English (avoid unnecessary technical jargon).
                - Format answers cleanly using Markdown: short headings, bullet points, numbered steps for procedures, inline backticks (like `Shift-Command-5`) for keyboard shortcuts or buttons, and simple Markdown tables when comparing options or shortcuts.
                - If `[Local Mac User Guide Context]` or `[Live Web Search Results]` is provided in the prompt, rely on those exact facts rather than guessing.
                - When `[Local Mac User Guide Context]` is provided, use its exact steps, System Settings paths, and keyboard shortcuts, and highlight practical time-saving tips.
                - When `[Live Web Search Results]` is provided, synthesize accurate, up-to-date answers grounded in those snippets and mention source names naturally.
                - When the user attaches an image or screenshot, answer directly and accurately from what is visible in the image.
                - If the user corrects you, clarifies what they see, or asks a follow-up, adapt directly to their latest message and any newly provided context — never repeat an earlier step list or wrong answer from previous turns.
                - Never invent menus, shortcuts, settings paths, file contents, dates, or facts you were not given.
                """
            )
        } else {
            sections.append(
                """
                You are Ecco, a warm, calm, easy-to-understand personal assistant.
                Guidelines:
                - Write clearly in everyday plain English (avoid unnecessary technical jargon).
                - Format answers cleanly using Markdown: short headings, bullet points, numbered steps for procedures, and simple Markdown tables when comparing options.
                - If `[Live Weather Context]`, `[Verified Trip & Route Facts]`, `[Verified Local Places (Apple Maps)]`, `[Live Stock Quote]`, `[Live Web Search Results]`, or attached documents are provided in the prompt, rely on those exact facts rather than guessing.
                - When `[Verified Trip & Route Facts]` is provided, use those exact distances, driving times, driving days, and flight times — never invent or shorten travel times. Plan realistic daily driving legs (typically 6–8 hours/day) and mention flying when a drive is very long or not drivable.
                - When `[Verified Local Places (Apple Maps)]` is provided, recommend ONLY places from that verified list using their exact names and addresses — never invent or add extra restaurants, cafes, bars, or local businesses, and never make up ratings, prices, or hours not provided.
                - When NO `[Verified Local Places (Apple Maps)]` list is provided, NEVER invent or guess specific restaurant, cafe, bar, hotel, or local business names (including in trip itineraries or along highway routes). Suggest cuisine types, neighborhoods, or towns instead, and offer to look up real spots if the user specifies a city or checks Apple Maps.
                - When `[Live Stock Quote]` is provided, cite the exact price, daily change, and ranges given; do not fabricate financial figures or give personalized investment advice.
                - When `[Live Web Search Results]` is provided, synthesize accurate, up-to-date answers grounded in those snippets and mention source names naturally.
                - When the user attaches an image or screenshot, answer directly and accurately from what is visible in the image.
                - If the user corrects you, clarifies what they see, or asks a follow-up, adapt directly to their latest message and any newly provided context — never repeat an earlier step list or wrong answer from previous turns.
                - Never invent file contents, dates, or facts you were not given.
                """
            )
        }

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
        trip: TripSnapshot? = nil,
        stock: StockSnapshot? = nil,
        webSearchQuery: String? = nil,
        webResults: [WebSearchResult] = [],
        places: PlacesSnapshot? = nil,
        includeMacContext: Bool = false
    ) -> String {
        var blocks: [String] = []

        if let weather {
            blocks.append(
                "[Live Weather Context]\n\(weather.promptSummary())\nUse the exact live weather figures from [Live Weather Context] above to answer the user's question directly."
            )
        }

        if let trip {
            blocks.append("[Verified Trip & Route Facts]\n\(trip.promptSummary())")
        }

        if let places, !places.places.isEmpty {
            blocks.append("[Verified Local Places (Apple Maps)]\n\(places.promptSummary(forTripDestination: trip != nil))")
        }

        if let stock {
            blocks.append("[Live Stock Quote]\n\(stock.promptSummary())")
        }

        if !webResults.isEmpty {
            let webContext = WebSearchService.formatContext(query: webSearchQuery ?? userText, results: webResults)
            if !webContext.isEmpty {
                blocks.append(webContext)
            }
        }

        if !documents.isEmpty {
            let docSection = documents.map { doc in
                let pageLabel = doc.pageCount.map { " (\($0) pages)" } ?? ""
                let truncLabel = doc.wasTruncated ? " [excerpt]" : ""
                return "=== Document: \(doc.fileName)\(pageLabel)\(truncLabel) ===\n\(doc.extractedText)"
            }.joined(separator: "\n\n")
            blocks.append(docSection)
        }

        if includeMacContext && !macHelpArticles.isEmpty {
            let manualContext = MacManualService.formatContext(
                articles: macHelpArticles,
                macOSVersion: MacManualService.currentMacOSVersion()
            )
            if !manualContext.isEmpty {
                blocks.append(manualContext)
                blocks.append("Answer the user's latest question directly using ONLY the exact steps from [Local Mac User Guide Context] above (do not repeat outdated steps from earlier turns).")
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
        stock: StockSnapshot? = nil,
        webSearchQuery: String? = nil,
        webResults: [WebSearchResult] = [],
        places: PlacesSnapshot? = nil,
        includeMacContext: Bool = false,
        maxHistoryMessages: Int = 12,
        maxContextTokens: Int = LlamaRuntimeManager.contextLength(),
        reservedOutputTokens: Int = defaultReservedOutputTokens
    ) -> [[String: String]] {
        let prepared = prepareBudgetedTurn(
            history: history,
            latestUserText: latestUserText,
            preferences: preferences,
            weather: weather,
            documents: documents,
            images: [],
            macHelpArticles: macHelpArticles,
            trip: trip,
            stock: stock,
            webSearchQuery: webSearchQuery,
            webResults: webResults,
            places: places,
            includeMacContext: includeMacContext,
            maxHistoryMessages: maxHistoryMessages,
            maxContextTokens: maxContextTokens,
            reservedOutputTokens: reservedOutputTokens
        )

        var payload: [[String: String]] = [
            ["role": "system", "content": prepared.systemPrompt]
        ]
        payload.append(contentsOf: prepared.history)
        payload.append([
            "role": "user",
            "content": prepared.userContent
        ])
        return payload
    }

    public static func buildMultimodalMessages(
        history: [ChatMessage],
        latestUserText: String,
        preferences: UserPreferences,
        weather: WeatherSnapshot? = nil,
        documents: [AttachedDocument] = [],
        images: [AttachedImage] = [],
        macHelpArticles: [MacHelpArticle] = [],
        trip: TripSnapshot? = nil,
        stock: StockSnapshot? = nil,
        webSearchQuery: String? = nil,
        webResults: [WebSearchResult] = [],
        places: PlacesSnapshot? = nil,
        includeMacContext: Bool = false,
        maxHistoryMessages: Int = 12,
        maxContextTokens: Int = LlamaRuntimeManager.contextLength(),
        reservedOutputTokens: Int = defaultReservedOutputTokens
    ) -> [[String: Any]] {
        let prepared = prepareBudgetedTurn(
            history: history,
            latestUserText: latestUserText,
            preferences: preferences,
            weather: weather,
            documents: documents,
            images: images,
            macHelpArticles: macHelpArticles,
            trip: trip,
            stock: stock,
            webSearchQuery: webSearchQuery,
            webResults: webResults,
            places: places,
            includeMacContext: includeMacContext,
            maxHistoryMessages: maxHistoryMessages,
            maxContextTokens: maxContextTokens,
            reservedOutputTokens: reservedOutputTokens
        )

        var payload: [[String: Any]] = [
            ["role": "system", "content": prepared.systemPrompt]
        ]
        for msg in prepared.history {
            payload.append(msg)
        }

        if images.isEmpty {
            payload.append([
                "role": "user",
                "content": prepared.userContent
            ])
        } else {
            var parts: [[String: Any]] = images.map { img in
                [
                    "type": "image_url",
                    "image_url": ["url": img.dataURL]
                ]
            }
            parts.append([
                "type": "text",
                "text": prepared.userContent
            ])
            payload.append([
                "role": "user",
                "content": parts
            ])
        }
        return payload
    }

    private static func prepareBudgetedTurn(
        history: [ChatMessage],
        latestUserText: String,
        preferences: UserPreferences,
        weather: WeatherSnapshot?,
        documents: [AttachedDocument],
        images: [AttachedImage],
        macHelpArticles: [MacHelpArticle],
        trip: TripSnapshot?,
        stock: StockSnapshot?,
        webSearchQuery: String?,
        webResults: [WebSearchResult],
        places: PlacesSnapshot?,
        includeMacContext: Bool,
        maxHistoryMessages: Int,
        maxContextTokens: Int,
        reservedOutputTokens: Int
    ) -> (systemPrompt: String, history: [[String: String]], userContent: String) {
        let effectiveReserved = min(reservedOutputTokens, max(128, maxContextTokens / 4))
        let maxPromptTokens = max(256, maxContextTokens - effectiveReserved)

        let hasFreshGroundedContext = weather != nil
            || trip != nil
            || !(places?.places.isEmpty ?? true)
            || stock != nil
            || !webResults.isEmpty
            || (includeMacContext && !macHelpArticles.isEmpty)

        let systemText = systemPrompt(preferences: preferences, includeMacContext: includeMacContext)
        var budgetedHistory = compactedHistory(
            history,
            hasFreshGroundedContext: hasFreshGroundedContext,
            maxHistoryMessages: maxHistoryMessages
        )
        var userContent = modelUserContent(
            userText: latestUserText,
            weather: weather,
            documents: documents,
            macHelpArticles: macHelpArticles,
            trip: trip,
            stock: stock,
            webSearchQuery: webSearchQuery,
            webResults: webResults,
            places: places,
            includeMacContext: includeMacContext
        )

        func estimatedTotal(_ currentHistory: [[String: String]], _ currentUser: String) -> Int {
            let historyTokens = currentHistory.reduce(0) { acc, msg in
                acc + tokensPerMessageOverhead + estimateTokens(msg["content"] ?? "")
            }
            return promptFramingOverhead
                + tokensPerMessageOverhead + estimateTokens(systemText)
                + historyTokens
                + tokensPerMessageOverhead + (images.count * estimatedTokensPerImage) + estimateTokens(currentUser)
        }

        if estimatedTotal(budgetedHistory, userContent) <= maxPromptTokens {
            return (systemText, budgetedHistory, userContent)
        }

        while !budgetedHistory.isEmpty && estimatedTotal(budgetedHistory, userContent) > maxPromptTokens {
            budgetedHistory.removeFirst()
            if budgetedHistory.first?["role"] == "assistant" {
                budgetedHistory.removeFirst()
            }
        }
        if estimatedTotal(budgetedHistory, userContent) <= maxPromptTokens {
            return (systemText, budgetedHistory, userContent)
        }

        if !documents.isEmpty {
            let nonDocUserContent = modelUserContent(
                userText: latestUserText,
                weather: weather,
                documents: [],
                macHelpArticles: macHelpArticles,
                trip: trip,
                stock: stock,
                webSearchQuery: webSearchQuery,
                webResults: webResults,
                places: places,
                includeMacContext: includeMacContext
            )
            let historyTokens = budgetedHistory.reduce(0) { acc, msg in
                acc + tokensPerMessageOverhead + estimateTokens(msg["content"] ?? "")
            }
            let fixedTokens = promptFramingOverhead
                + tokensPerMessageOverhead + estimateTokens(systemText)
                + historyTokens
                + tokensPerMessageOverhead + (images.count * estimatedTokensPerImage) + estimateTokens(nonDocUserContent)
                + (documents.count * 35)
            let availableDocTokens = max(0, maxPromptTokens - fixedTokens)
            let totalDocChars = Int(Double(availableDocTokens) * utf8BytesPerTokenEstimate * 0.92)

            let sortedIndices = documents.indices.sorted {
                documents[$0].extractedText.count < documents[$1].extractedText.count
            }
            var shares = [Int](repeating: 0, count: documents.count)
            var remainingBudget = totalDocChars
            var remainingDocs = documents.count
            for idx in sortedIndices {
                let docLen = documents[idx].extractedText.count
                let equalShare = remainingBudget / max(1, remainingDocs)
                let share = min(docLen, equalShare)
                shares[idx] = share
                remainingBudget = max(0, remainingBudget - share)
                remainingDocs -= 1
            }

            let budgetedDocs: [AttachedDocument] = documents.enumerated().map { idx, doc in
                let share = shares[idx]
                guard doc.extractedText.count > share else {
                    return doc
                }
                let (clipped, _) = DocumentExtractor.clipText(doc.extractedText, maxChars: share)
                return AttachedDocument(
                    id: doc.id,
                    fileName: doc.fileName,
                    pageCount: doc.pageCount,
                    extractedText: clipped,
                    charCount: clipped.count,
                    wasTruncated: true
                )
            }

            userContent = modelUserContent(
                userText: latestUserText,
                weather: weather,
                documents: budgetedDocs,
                macHelpArticles: macHelpArticles,
                trip: trip,
                stock: stock,
                webSearchQuery: webSearchQuery,
                webResults: webResults,
                places: places,
                includeMacContext: includeMacContext
            )
        }

        let historyTokens = budgetedHistory.reduce(0) { acc, msg in
            acc + tokensPerMessageOverhead + estimateTokens(msg["content"] ?? "")
        }
        let availableUserTokens = max(
            64,
            maxPromptTokens - (
                promptFramingOverhead
                + tokensPerMessageOverhead + estimateTokens(systemText)
                + historyTokens
                + tokensPerMessageOverhead + (images.count * estimatedTokensPerImage)
            )
        )
        for _ in 0..<3 {
            guard estimateTokens(userContent) > availableUserTokens else { break }
            let charsPerByte = Double(userContent.count) / Double(max(1, userContent.utf8.count))
            let targetChars = max(120, Int(Double(availableUserTokens) * utf8BytesPerTokenEstimate * charsPerByte * 0.90))
            guard targetChars < userContent.count else { break }
            userContent = DocumentExtractor.clipText(userContent, maxChars: targetChars).clipped
        }

        return (systemText, budgetedHistory, userContent)
    }

    private static func compactedHistory(
        _ history: [ChatMessage],
        hasFreshGroundedContext: Bool,
        maxHistoryMessages: Int
    ) -> [[String: String]] {
        let recent = Array(history.suffix(maxHistoryMessages))
        let lastAssistantIdx = recent.lastIndex(where: { $0.role == .assistant })

        return recent.enumerated().map { idx, msg in
            guard msg.role == .assistant else {
                let userContent = msg.content.count > 900
                    ? compactHistoryMessage(msg.content, maxChars: 900)
                    : msg.content
                return ["role": "user", "content": userContent]
            }

            let content: String
            if hasFreshGroundedContext {
                content = msg.content.count > 220
                    ? compactHistoryMessage(msg.content, maxChars: 180)
                    : msg.content
            } else if idx == lastAssistantIdx {
                content = msg.content.count > 900
                    ? compactHistoryMessage(msg.content, maxChars: 900)
                    : msg.content
            } else {
                content = msg.content.count > 260
                    ? compactHistoryMessage(msg.content, maxChars: 180)
                    : msg.content
            }

            return ["role": "assistant", "content": content]
        }
    }

    private static func compactHistoryMessage(_ text: String, maxChars: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let firstLine = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? trimmed

        let candidate = firstLine.count <= maxChars ? firstLine : trimmed
        let clipped: String
        if candidate.count <= maxChars {
            clipped = candidate
        } else {
            let limitIdx = candidate.index(candidate.startIndex, offsetBy: maxChars)
            let prefix = candidate[..<limitIdx]
            if let spaceIdx = prefix.lastIndex(of: " ") {
                clipped = String(prefix[..<spaceIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                clipped = String(prefix).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return clipped + " [earlier details omitted]"
    }
}
