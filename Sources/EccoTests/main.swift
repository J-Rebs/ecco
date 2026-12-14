import AppKit
import CoreGraphics
import EccoCore
import Foundation

func check(_ condition: Bool, _ message: String) throws {
    if !condition {
        throw NSError(domain: "EccoTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "ASSERTION FAILED: \(message)"])
    }
}

func makeSamplePDF(at url: URL, text: String) throws {
    var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
    guard let consumer = CGDataConsumer(url: url as CFURL),
          let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
        throw NSError(domain: "EccoTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create PDF context"])
    }
    ctx.beginPDFPage(nil)
    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 14),
        .foregroundColor: NSColor.black
    ]
    (text as NSString).draw(at: NSPoint(x: 50, y: 700), withAttributes: attrs)
    NSGraphicsContext.restoreGraphicsState()
    ctx.endPDFPage()
    ctx.closePDF()
}

func runAllTests() throws {
    var passed = 0

    // 1. Weather query extraction
    try check(
        WeatherService.extractWeatherQuery(from: "What's the weather in Chicago today?", defaultCity: "Madison") == "Chicago",
        "Explicit city extraction"
    )
    try check(
        WeatherService.extractWeatherQuery(from: "Should I bring an umbrella outside?", defaultCity: "Madison") == "Madison",
        "Home city fallback"
    )
    try check(
        WeatherService.extractWeatherQuery(from: "Plan 5 vegetarian dinners for this week", defaultCity: "Madison") == nil,
        "Non-weather query returns nil"
    )
    passed += 1
    print("[PASS] test_weather_query_extraction")

    // 2. Open-Meteo JSON decoding & WMO symbol mapping
    let sampleJSON = """
    {
      "current": { "temperature_2m": 64.6, "weather_code": 2 },
      "daily": {
        "time": ["2026-12-14", "2026-12-15", "2026-12-16"],
        "temperature_2m_max": [68.2, 55.4, 49.0],
        "temperature_2m_min": [48.1, 41.0, 35.8],
        "weather_code": [2, 61, 0]
      }
    }
    """.data(using: .utf8)!
    let snapshot = try WeatherService.decodeForecast(data: sampleJSON, locationName: "Chicago, Illinois")
    try check(snapshot.temperatureF == 65, "Rounded current temp")
    try check(snapshot.conditionText == "Partly Cloudy", "WMO code 2 label")
    try check(snapshot.sfSymbol == "cloud.sun.fill", "WMO code 2 SF symbol")
    try check(snapshot.dailyForecast.count == 3, "3-day forecast count")
    try check(snapshot.dailyForecast[1].sfSymbol == "cloud.rain.fill", "Rain symbol mapped")
    passed += 1
    print("[PASS] test_weather_forecast_decoding")

    // 3. Document extraction (.txt, .pdf, and head+tail clipping)
    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("ecco_tests_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let txtURL = tmpDir.appendingPathComponent("grocery.txt")
    try "Milk\nEggs\nFresh basil".write(to: txtURL, atomically: true, encoding: .utf8)
    let txtDoc = try DocumentExtractor.extract(from: txtURL)
    try check(txtDoc.fileName == "grocery.txt" && txtDoc.extractedText.contains("Fresh basil"), "Text extraction")

    let pdfURL = tmpDir.appendingPathComponent("recipe.pdf")
    try makeSamplePDF(at: pdfURL, text: "Grandma Tomato Soup Recipe: simmer for 20 minutes.")
    let pdfDoc = try DocumentExtractor.extract(from: pdfURL)
    try check(pdfDoc.pageCount == 1 && pdfDoc.extractedText.contains("Tomato Soup"), "PDFKit extraction")

    let huge = String(repeating: "A", count: 8000) + String(repeating: "B", count: 6000) + String(repeating: "Z", count: 3000)
    let clipped = DocumentExtractor.clipText(huge, maxChars: 10000)
    try check(clipped.wasTruncated && clipped.clipped.hasPrefix("AAA") && clipped.clipped.hasSuffix("ZZZ"), "Head+tail truncation")
    passed += 1
    print("[PASS] test_document_extractor_and_clip")

    // 4. PromptComposer context injection
    let prefs = UserPreferences(selectedModelId: "balanced", homeCity: "Madison", dietaryNotes: "No peanuts; 30-min dinners")
    let msgs = PromptComposer.buildMessages(
        history: [],
        latestUserText: "Suggest dinner tonight",
        preferences: prefs,
        weather: snapshot,
        documents: [txtDoc]
    )
    try check(msgs[0]["content"]?.contains("Madison") == true, "Home city in system prompt")
    try check(msgs[0]["content"]?.contains("No peanuts") == true, "Dietary notes in system prompt")
    try check(msgs[1]["content"]?.contains("65°F") == true, "Weather summary injected")
    try check(msgs[1]["content"]?.contains("Fresh basil") == true, "Document excerpt injected")
    passed += 1
    print("[PASS] test_prompt_composer")

    // 5. ConversationStore + UserPreferences persistence
    let store = ConversationStore(baseDir: tmpDir.appendingPathComponent("store", isDirectory: true))
    try store.savePreferences(prefs)
    let loadedPrefs = store.loadPreferences()
    try check(loadedPrefs == prefs, "Preferences round-trip")

    let conv = ChatConversation(
        title: "Dinner Ideas",
        messages: [ChatMessage(role: .user, content: "What should I cook?")]
    )
    try store.saveConversation(conv)
    let loadedConvs = store.loadConversations()
    try check(loadedConvs.count == 1 && loadedConvs[0].title == "Dinner Ideas", "Conversation round-trip")
    try store.deleteConversation(id: conv.id)
    try check(store.loadConversations().isEmpty, "Conversation delete")
    passed += 1
    print("[PASS] test_conversation_store")

    // 6. ChatClient SSE parsing & <think> stripping
    let stripped = ChatClient.stripThinking("<think>internal notes</think>\nHere is your meal plan.\n<think>unclosed")
    try check(stripped == "Here is your meal plan.", "Iterative think stripping")
    let delta = ChatClient.parseSSEDelta(from: "data: {\"choices\":[{\"delta\":{\"content\":\"Hello\"}}]}")
    try check(delta == "Hello", "SSE delta parse")
    try check(ChatClient.parseSSEDelta(from: "data: [DONE]") == nil, "SSE DONE ignored")
    passed += 1
    print("[PASS] test_chat_client_sse_and_think_strip")

    // 7. Default model catalog presets (LFM & Ministral defaults, plus custom GGUF support)
    try check(ModelCatalog.presets.count == 3, "Expected 3 default model presets")
    try check(ModelCatalog.presets.allSatisfy(\.recommendedFor8GB), "Default presets must be 8 GB compatible")
    try check(ModelCatalog.preset(for: "fast").fileName == "LFM2.5-1.2B-Instruct-Q4_K_M.gguf", "Fast default uses LFM2.5-1.2B")
    try check(ModelCatalog.preset(for: "balanced").fileName == "LFM2-2.6B-Q4_K_M.gguf", "Balanced default uses LFM2-2.6B")
    try check(ModelCatalog.preset(for: "capable").fileName == "Ministral-3-3B-Instruct-2512-Q4_K_M.gguf", "Capable default uses Ministral-3-3B")
    let customModel = tmpDir.appendingPathComponent("custom-model.gguf")
    try Data("gguf".utf8).write(to: customModel)
    let customPrefs = UserPreferences(selectedModelId: "custom", customModelPath: customModel.path)
    try check(ModelCatalog.activeModelURL(for: customPrefs) == customModel, "Any custom .gguf file can be selected")
    passed += 1
    print("[PASS] test_default_model_catalog_presets")

    // 8. MarkdownParser block & streaming parsing
    let mdSample = """
    # Quick Mac Tips
    Here is how to work faster:

    - Open Spotlight with `Command-Space`
      - Type an app name
    - [ ] Try window tiling
    - [x] Learn screenshot shortcuts

    1. Press `Shift-Command-5`
    2. Click **Capture**

    > Tip: Hold Control to copy to clipboard.

    | Action | Shortcut |
    | --- | --- |
    | Full Screen | `Shift-Command-3` |
    | Selection | `Shift-Command-4` |

    ```zsh
    ls -la ~/Desktop
    ```

    ---
    """
    let mdBlocks = MarkdownParser.parse(mdSample)
    try check(mdBlocks.contains(.heading(level: 1, text: "Quick Mac Tips")), "Markdown H1 parsed")
    try check(mdBlocks.contains(.paragraph(text: "Here is how to work faster:")), "Markdown paragraph parsed")
    try check(mdBlocks.contains(.bulletList(items: [
        MarkdownListItem(indent: 0, text: "Open Spotlight with `Command-Space`", checked: nil),
        MarkdownListItem(indent: 1, text: "Type an app name", checked: nil),
        MarkdownListItem(indent: 0, text: "Try window tiling", checked: false),
        MarkdownListItem(indent: 0, text: "Learn screenshot shortcuts", checked: true)
    ])), "Markdown nested & checklist bullets parsed")
    try check(mdBlocks.contains(.orderedList(items: [
        MarkdownOrderedItem(indent: 0, number: "1", text: "Press `Shift-Command-5`"),
        MarkdownOrderedItem(indent: 0, number: "2", text: "Click **Capture**")
    ])), "Markdown ordered list parsed")
    try check(mdBlocks.contains(.blockquote(text: "Tip: Hold Control to copy to clipboard.")), "Markdown blockquote parsed")
    try check(mdBlocks.contains(.table(
        headers: ["Action", "Shortcut"],
        rows: [["Full Screen", "`Shift-Command-3`"], ["Selection", "`Shift-Command-4`"]]
    )), "Markdown table parsed")
    try check(mdBlocks.contains(.codeBlock(language: "zsh", code: "ls -la ~/Desktop")), "Markdown fenced code block parsed")
    try check(mdBlocks.contains(.thematicBreak), "Markdown thematic break parsed")

    // Unclosed code fence mid-stream
    let unclosed = MarkdownParser.parse("```swift\nlet x = 42")
    try check(unclosed == [.codeBlock(language: "swift", code: "let x = 42")], "Unclosed code fence handled mid-stream")

    // Streaming inline closer
    try check(MarkdownParser.prepareInlineForStreaming("Press `Shift-Command", isStreaming: true) == "Press `Shift-Command`", "Unclosed inline code balanced while streaming")
    try check(MarkdownParser.prepareInlineForStreaming("Use **Spotlight", isStreaming: true) == "Use **Spotlight**", "Unclosed bold balanced while streaming")
    try check(MarkdownParser.prepareInlineForStreaming("Press `Shift-Command", isStreaming: false) == "Press `Shift-Command", "Non-streaming inline left untouched")
    passed += 1
    print("[PASS] test_markdown_parser")

    // 9. MacManualService intent detection, search ranking, cleaning, PromptComposer, and ChatMessage compatibility
    try check(MacManualService.shouldConsultManual(for: "How do I take a screenshot on my Mac?"), "Positive: screenshot on Mac")
    try check(MacManualService.shouldConsultManual(for: "What are good keyboard shortcuts to work faster?"), "Positive: keyboard shortcuts")
    try check(MacManualService.shouldConsultManual(for: "How do I put two windows side by side?"), "Positive: split screen / side by side")
    try check(MacManualService.shouldConsultManual(for: "How do I use AirDrop?"), "Positive: AirDrop")
    try check(MacManualService.shouldConsultManual(for: "How do I sign a PDF in Preview?"), "Positive: Preview PDF")
    try check(!MacManualService.shouldConsultManual(for: "Plan 5 vegetarian dinners for this week"), "Negative: meal planning")
    try check(!MacManualService.shouldConsultManual(for: "Help me write a warm birthday note to Mom"), "Negative: birthday note")
    try check(!MacManualService.shouldConsultManual(for: "What's the weather in Chicago?"), "Negative: weather")
    try check(!MacManualService.shouldConsultManual(for: "Summarize this PDF", hasAttachedDocuments: true), "Negative: plain PDF summary")

    let rawBody = "On your Mac, take pictures of the screen. screenshot, capture Take screenshots or screen recordings on Mac Press Shift-Command-5 to open Screenshot. See also Mac keyboard shortcuts"
    let cleanedBody = MacManualService.cleanArticleBody(
        raw: rawBody,
        title: "Take screenshots or screen recordings on Mac",
        summary: "On your Mac, take pictures of the screen."
    )
    try check(cleanedBody == "Press Shift-Command-5 to open Screenshot.", "Article body strips duplicate header/keywords/See also")

    let mockArticles = [
        MacHelpArticle(
            id: "1",
            title: "Take screenshots or screen recordings on Mac",
            bookName: "Mac User Guide",
            bookIdentifier: "com.apple.machelp*15.2",
            summary: "On your Mac, take pictures or recordings of the screen.",
            keywords: ["screenshot", "screen capture", "Shift-Command-5"],
            body: "Press Shift-Command-5 to open Screenshot, or Shift-Command-3 for the full screen."
        ),
        MacHelpArticle(
            id: "2",
            title: "Tile windows on Mac",
            bookName: "Mac User Guide",
            bookIdentifier: "com.apple.machelp*15.2",
            summary: "Arrange open app windows side by side or into quarters.",
            keywords: ["window tiling", "split view", "tile"],
            body: "Drag a window to the edge of the screen or use Window > Move & Resize to tile windows."
        ),
        MacHelpArticle(
            id: "3",
            title: "Use Tabs in Safari on Mac",
            bookName: "Safari Guide",
            bookIdentifier: "com.apple.safari.help*18.2",
            summary: "Organize websites in tabs and tab groups in Safari.",
            keywords: ["safari", "tabs", "shortcuts"],
            body: "Press Command-T to open a new tab in Safari."
        )
    ]
    let mockManual = MacManualService(articles: mockArticles)

    let splitResults = mockManual.search(query: "How do I do split screen side by side?")
    try check(splitResults.first?.title == "Tile windows on Mac", "Synonym search maps split screen to Tile windows")

    let ssResults = mockManual.search(query: "take a screenshot")
    try check(ssResults.first?.title == "Take screenshots or screen recordings on Mac", "Direct title search finds Screenshot article")

    let safariResults = mockManual.search(query: "How do I open tabs in Safari?")
    try check(safariResults.first?.bookName == "Safari Guide", "App-specific query boosts Safari Guide")

    let manualMsgs = PromptComposer.buildMessages(
        history: [],
        latestUserText: "How do I take a screenshot?",
        preferences: prefs,
        macHelpArticles: ssResults
    )
    try check(manualMsgs[1]["content"]?.contains("[Local Mac User Guide Context") == true, "PromptComposer injects Mac User Guide context")
    try check(manualMsgs[1]["content"]?.contains("Shift-Command-5") == true, "PromptComposer includes article body")

    // ChatMessage backwards compatibility
    let legacyJSON = """
    {
      "id": "00000000-0000-0000-0000-000000000001",
      "role": "assistant",
      "content": "Hello!",
      "timestamp": 0,
      "documentNames": []
    }
    """.data(using: .utf8)!
    let decoder = JSONDecoder()
    let legacyMsg = try decoder.decode(ChatMessage.self, from: legacyJSON)
    try check(legacyMsg.macHelpReferences == nil && legacyMsg.content == "Hello!", "Legacy ChatMessage JSON decodes cleanly")

    let msgWithRefs = ChatMessage(
        role: .assistant,
        content: "Use `Shift-Command-5`.",
        macHelpReferences: [ssResults[0].reference]
    )
    let encodedMsg = try JSONEncoder().encode(msgWithRefs)
    let decodedMsg = try decoder.decode(ChatMessage.self, from: encodedMsg)
    try check(decodedMsg.macHelpReferences?.count == 1 && decodedMsg.macHelpReferences?.first?.title == "Take screenshots or screen recordings on Mac", "ChatMessage with macHelpReferences round-trips")

    // Optional live smoke check on this Mac if Apple Help cache exists
    let helpDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/com.apple.helpd/Generated")
    if FileManager.default.fileExists(atPath: helpDir.path) {
        let liveManual = MacManualService()
        let liveStatus = liveManual.status()
        try check(liveStatus.articleCount > 100, "Live Mac User Guide loaded >100 articles (loaded \(liveStatus.articleCount))")
        let liveSS = liveManual.search(query: "how do I take a screenshot on my mac?")
        try check(liveSS.contains(where: { $0.title.lowercased().contains("screenshot") }), "Live search finds Screenshot guide")
    }
    passed += 1
    print("[PASS] test_mac_manual_service")

    // 10. TripService query extraction, geocoding, snapshot builder, PromptComposer, and ChatMessage compatibility
    let q1 = TripService.extractTripQuery(from: "Plan a road trip from Dallas to California", defaultOrigin: "")
    try check(q1 == TripQuery(origin: "Dallas", destination: "California"), "Extract Dallas to California")

    let q2 = TripService.extractTripQuery(from: "How long is the drive from Dallas to California?", defaultOrigin: "")
    try check(q2 == TripQuery(origin: "Dallas", destination: "California"), "Extract drive duration query")

    let q3 = TripService.extractTripQuery(from: "Plan a 5-day trip from Chicago to Denver next week", defaultOrigin: "")
    try check(q3 == TripQuery(origin: "Chicago", destination: "Denver"), "Extract trip with trailing time clause")

    let q4 = TripService.extractTripQuery(from: "Distance between New York and Miami", defaultOrigin: "")
    try check(q4 == TripQuery(origin: "New York", destination: "Miami"), "Extract between X and Y")

    let q5 = TripService.extractTripQuery(from: "Plan a Dallas to California road trip", defaultOrigin: "")
    try check(q5 == TripQuery(origin: "Dallas", destination: "California"), "Extract X to Y road trip")

    let q6 = TripService.extractTripQuery(from: "Plan a road trip to California", defaultOrigin: "Dallas")
    try check(q6 == TripQuery(origin: "Dallas", destination: "California"), "Destination-only uses defaultOrigin")

    try check(TripService.extractTripQuery(from: "Plan 5 dinners", defaultOrigin: "Dallas") == nil, "Negative: dinner plan")
    try check(TripService.extractTripQuery(from: "Move file from Desktop to Documents", defaultOrigin: "Dallas") == nil, "Negative: file move")
    try check(TripService.extractTripQuery(from: "What's the weather in Dallas?", defaultOrigin: "Dallas") == nil, "Negative: weather")
    try check(TripService.extractTripQuery(from: "How do I take a screenshot?", defaultOrigin: "Dallas") == nil, "Negative: screenshot")
    try check(TripService.extractTripQuery(from: "How do I back up my Mac to an external drive?", defaultOrigin: "Dallas") == nil, "Negative: external drive")

    let dallas = TripService.resolveBuiltInPlace("Dallas")
    let california = TripService.resolveBuiltInPlace("California")
    let austin = TripService.resolveBuiltInPlace("Austin")
    let hawaii = TripService.resolveBuiltInPlace("Hawaii")
    try check(dallas?.displayName == "Dallas, TX" && dallas?.isRegion == false, "Built-in Dallas resolved")
    try check(california != nil && california!.displayName.contains("California") && california!.isRegion == true && abs(california!.latitude - 34.0522) < 0.1, "Built-in California resolves to California hub, not Missouri")
    try check(hawaii != nil && abs(hawaii!.latitude - 21.3069) < 0.1, "Built-in Hawaii resolved")

    // Dallas -> California with OSRM values
    let dcOSRM = TripService.buildSnapshot(
        origin: dallas!,
        destination: california!,
        osrmDistanceMeters: 2_313_612,
        osrmDurationSeconds: 89_153,
        osrmNoRoute: false
    )
    try check(dcOSRM.isDrivable && !dcOSRM.isEstimated, "Dallas->CA OSRM drivable")
    try check((dcOSRM.drivingDistanceMiles ?? 0) >= 1430 && (dcOSRM.drivingDistanceMiles ?? 0) <= 1445, "Dallas->CA driving miles ~1438")
    try check((dcOSRM.drivingDurationMinutes ?? 0) > 1400, "Dallas->CA driving time >23h")
    try check((dcOSRM.recommendedDrivingDays ?? 0) >= 3, "Dallas->CA takes >= 3 driving days")
    try check((dcOSRM.estimatedFlightMinutes ?? 0) >= 165 && (dcOSRM.estimatedFlightMinutes ?? 0) <= 195, "Dallas->CA flight ~3h")

    // Dallas -> California offline fallback
    let dcOffline = TripService.buildSnapshot(
        origin: dallas!,
        destination: california!,
        osrmDistanceMeters: nil,
        osrmDurationSeconds: nil,
        osrmNoRoute: false
    )
    try check(dcOffline.isDrivable && dcOffline.isEstimated, "Dallas->CA offline estimated")
    try check((dcOffline.drivingDistanceMiles ?? 0) > 1300 && (dcOffline.drivingDurationMinutes ?? 0) > 1200, "Dallas->CA offline estimate realistic")

    // Dallas -> Austin offline fallback
    let daOffline = TripService.buildSnapshot(
        origin: dallas!,
        destination: austin!,
        osrmDistanceMeters: nil,
        osrmDurationSeconds: nil,
        osrmNoRoute: false
    )
    try check(daOffline.isDrivable && daOffline.recommendedDrivingDays == 1 && daOffline.recommendedMode == "Drive", "Dallas->Austin is a single-day drive")

    // Dallas -> Hawaii (not drivable)
    let dhNoRoute = TripService.buildSnapshot(
        origin: dallas!,
        destination: hawaii!,
        osrmDistanceMeters: nil,
        osrmDurationSeconds: nil,
        osrmNoRoute: true
    )
    try check(!dhNoRoute.isDrivable && dhNoRoute.drivingDistanceMiles == nil && dhNoRoute.estimatedFlightMinutes != nil, "Dallas->Hawaii requires flight")

    let tripMsgs = PromptComposer.buildMessages(
        history: [],
        latestUserText: "Plan a road trip from Dallas to California",
        preferences: prefs,
        trip: dcOSRM
    )
    try check(tripMsgs[1]["content"]?.contains("[Verified Trip & Route Facts]") == true, "PromptComposer injects Verified Trip & Route Facts")
    try check(tripMsgs[1]["content"]?.contains("1438 miles") == true, "PromptComposer injects exact driving miles")

    let tripMsgEncoded = try JSONEncoder().encode(ChatMessage(role: .assistant, content: "Plan:", trip: dcOSRM))
    let tripMsgDecoded = try decoder.decode(ChatMessage.self, from: tripMsgEncoded)
    try check(tripMsgDecoded.trip?.drivingDistanceMiles == dcOSRM.drivingDistanceMiles, "ChatMessage with trip round-trips")
    try check(legacyMsg.trip == nil, "Legacy ChatMessage JSON decodes trip as nil")
    passed += 1
    print("[PASS] test_trip_service")

    // 11. 30-chat retention limit and old chat deletion
    try check(ConversationStore.maxConversations == 30, "Max conversations limit is 30")

    let retentionStore = ConversationStore(baseDir: tmpDir.appendingPathComponent("retention_store", isDirectory: true))
    let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
    var savedIDs: [UUID] = []
    for i in 1...30 {
        let timestamp = baseDate.addingTimeInterval(TimeInterval(i * 60))
        let chat = ChatConversation(
            title: "Chat \(i)",
            createdAt: timestamp,
            updatedAt: timestamp,
            messages: [ChatMessage(role: .user, content: "Message \(i)")]
        )
        savedIDs.append(chat.id)
        try retentionStore.saveConversation(chat)
    }

    let initialLoaded = retentionStore.loadConversations()
    try check(initialLoaded.count == 30, "Store keeps 30 conversations")
    try check(initialLoaded.first?.title == "Chat 30" && initialLoaded.last?.title == "Chat 1", "Newest is Chat 30 and oldest is Chat 1")

    let chat31Time = baseDate.addingTimeInterval(TimeInterval(31 * 60))
    let chat31 = ChatConversation(
        title: "Chat 31",
        createdAt: chat31Time,
        updatedAt: chat31Time,
        messages: [ChatMessage(role: .user, content: "Message 31")]
    )
    let prunedOnSave = try retentionStore.saveConversation(chat31)
    try check(prunedOnSave.count == 1 && prunedOnSave[0].title == "Chat 1", "Saving 31st chat prunes oldest Chat 1")

    let afterSave31 = retentionStore.loadConversations()
    try check(afterSave31.count == 30, "Store still has 30 chats after 31st save")
    try check(afterSave31.first?.title == "Chat 31" && afterSave31.last?.title == "Chat 2", "Chat 31 is newest and Chat 2 is oldest")
    try check(!afterSave31.contains(where: { $0.title == "Chat 1" }), "Chat 1 was deleted")

    for i in 32...36 {
        let timestamp = baseDate.addingTimeInterval(TimeInterval(i * 60))
        let chat = ChatConversation(
            title: "Chat \(i)",
            createdAt: timestamp,
            updatedAt: timestamp,
            messages: [ChatMessage(role: .user, content: "Message \(i)")]
        )
        try retentionStore.saveConversation(chat, maxCount: 100)
    }
    try check(retentionStore.loadConversations().count == 35, "35 chats exist on disk before prune")
    let prunedExcess = retentionStore.pruneExcessConversations()
    try check(prunedExcess.count == 5, "pruneExcessConversations removes 5 oldest chats")
    try check(retentionStore.loadConversations().count == 30, "30 chats remain after pruneExcessConversations")

    let keptLatest10 = retentionStore.deleteOldestConversations(keepingLatest: 10)
    try check(keptLatest10.count == 20 && retentionStore.loadConversations().count == 10, "deleteOldestConversations(keepingLatest: 10) keeps 10 newest")

    let ageStore = ConversationStore(baseDir: tmpDir.appendingPathComponent("age_store", isDirectory: true))
    let now = Date()
    let chat45Days = ChatConversation(
        title: "45 Days Old",
        createdAt: now.addingTimeInterval(-45 * 86_400),
        updatedAt: now.addingTimeInterval(-45 * 86_400),
        messages: [ChatMessage(role: .user, content: "Old")]
    )
    let chat31Days = ChatConversation(
        title: "31 Days Old",
        createdAt: now.addingTimeInterval(-31 * 86_400),
        updatedAt: now.addingTimeInterval(-31 * 86_400),
        messages: [ChatMessage(role: .user, content: "Also old")]
    )
    let chat5Days = ChatConversation(
        title: "5 Days Old",
        createdAt: now.addingTimeInterval(-5 * 86_400),
        updatedAt: now.addingTimeInterval(-5 * 86_400),
        messages: [ChatMessage(role: .user, content: "Recent")]
    )
    try ageStore.saveConversation(chat45Days)
    try ageStore.saveConversation(chat31Days)
    try ageStore.saveConversation(chat5Days)

    let deletedOld = ageStore.deleteConversationsOlderThan(days: 30, referenceDate: now)
    let remainingAfterAge = ageStore.loadConversations()
    try check(deletedOld.count == 2, "Deletes 2 chats older than 30 days")
    try check(remainingAfterAge.count == 1 && remainingAfterAge[0].title == "5 Days Old", "5-day-old chat remains")

    try retentionStore.deleteConversations(ids: Array(retentionStore.loadConversations().prefix(3).map(\.id)))
    try check(retentionStore.loadConversations().count == 7, "deleteConversations(ids:) deletes multiple chats")
    passed += 1
    print("[PASS] test_conversation_retention_limit_and_old_chat_deletion")

    // 12. Appearance preferences + backward-compatible JSON + relative time
    let defaultPrefs = UserPreferences()
    try check(defaultPrefs.appearance == .light, "Default appearance is Azulejo Light")

    let legacyPrefsJSON = #"{"selectedModelId":"fast","homeCity":"Lisbon","dietaryNotes":"Pastel de nata"}"#.data(using: .utf8)!
    let decodedLegacy = try JSONDecoder().decode(UserPreferences.self, from: legacyPrefsJSON)
    try check(decodedLegacy.appearance == .light, "Legacy preferences JSON without appearance defaults to .light")
    try check(decodedLegacy.homeCity == "Lisbon", "Legacy preferences fields still decode")

    let themeStore = ConversationStore(baseDir: tmpDir.appendingPathComponent("theme_store", isDirectory: true))
    try themeStore.savePreferences(UserPreferences(selectedModelId: "balanced", appearance: .dark))
    try check(themeStore.loadPreferences().appearance == .dark, "Dark appearance persists round-trip")
    try themeStore.savePreferences(UserPreferences(selectedModelId: "balanced", appearance: .system))
    try check(themeStore.loadPreferences().appearance == .system, "System appearance persists round-trip")

    var comps = DateComponents(year: 2026, month: 12, day: 14, hour: 15, minute: 30, second: 0)
    let fixedNow = Calendar.current.date(from: comps)!
    try check(EccoRelativeTime.string(for: fixedNow.addingTimeInterval(-30), relativeTo: fixedNow) == "Just now", "30s ago -> Just now")
    try check(EccoRelativeTime.string(for: fixedNow.addingTimeInterval(-15 * 60), relativeTo: fixedNow) == "15m ago", "15m ago")
    try check(EccoRelativeTime.string(for: fixedNow.addingTimeInterval(-3 * 3600), relativeTo: fixedNow) == "3h ago", "3h ago same day")
    try check(EccoRelativeTime.string(for: fixedNow.addingTimeInterval(-20 * 3600), relativeTo: fixedNow) == "Yesterday", "Previous calendar day -> Yesterday")
    try check(EccoRelativeTime.string(for: fixedNow.addingTimeInterval(-3 * 86_400), relativeTo: fixedNow) == "3d ago", "3 days ago -> 3d ago")
    comps.day = 1
    let olderDate = Calendar.current.date(from: comps)!
    let olderLabel = EccoRelativeTime.string(for: olderDate, relativeTo: fixedNow)
    try check(!olderLabel.isEmpty && !olderLabel.hasSuffix("ago"), "Older dates format as short calendar date")
    passed += 1
    print("[PASS] test_appearance_preferences_and_relative_time")

    print("ALL \(passed) TESTS PASSED")
}

do {
    try runAllTests()
} catch {
    fputs("\(error.localizedDescription)\n", stderr)
    exit(1)
}
