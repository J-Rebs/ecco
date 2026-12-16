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
        WeatherService.extractWeatherQuery(from: "What's the weather like today in Dallas and what should I wear?", defaultCity: "Madison") == "Dallas",
        "Starter card clause extraction strips trailing question"
    )
    try check(
        WeatherService.extractWeatherQuery(from: "What's the weather in Seattle right now?", defaultCity: "Madison") == "Seattle",
        "Strips multi-word 'right now' noise"
    )
    try check(
        WeatherService.extractWeatherQuery(from: "What's the weather in Austin this weekend?", defaultCity: "Madison") == "Austin",
        "Strips 'this weekend' noise"
    )
    try check(
        WeatherService.extractWeatherQuery(from: "What's the weather in Dallas on Friday?", defaultCity: "Madison") == "Dallas",
        "Strips 'on Friday' noise"
    )
    try check(
        WeatherService.extractWeatherQuery(from: "What's the weather in New York like?", defaultCity: "Madison") == "New York",
        "Strips trailing 'like'"
    )
    try check(
        WeatherService.extractWeatherQuery(from: "What's the weather for the next 5 days?", defaultCity: "Madison") == "Madison",
        "Time-range phrase falls back to home city"
    )
    try check(
        WeatherService.extractWeatherQuery(from: "What's the weather in Chicago, should I bring a jacket?", defaultCity: "Madison") == "Chicago",
        "Cuts trailing comma question clause"
    )
    try check(
        WeatherService.extractWeatherQuery(from: "What's the weather in Seattle, Washington?", defaultCity: "Madison") == "Seattle, Washington",
        "Preserves City, State format"
    )
    try check(
        WeatherService.extractWeatherQuery(from: "What's the weather there?", defaultCity: "Dallas", recentLocation: "Austin, TX") == "Austin, TX",
        "Uses recentLocation when user asks 'there'"
    )
    try check(
        WeatherService.extractWeatherQuery(from: "What about New York?", defaultCity: "Dallas", previousTurnHadWeather: true) == "New York",
        "Follow-up city without keyword triggers weather when prior turn had weather"
    )
    try check(
        WeatherService.extractWeatherQuery(from: "What about New York?", defaultCity: "Dallas", previousTurnHadWeather: false) == nil,
        "Non-weather follow-up does not trigger weather without prior weather context"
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

    // 7. Unified Ecco Omni model catalog preset (LFM3-Omni-2B + multimodal projector)
    try check(ModelCatalog.presets.count == 1, "Expected unified single Ecco Omni model preset")
    try check(ModelCatalog.presets.allSatisfy(\.recommendedFor8GB), "Default preset must be 8 GB compatible")
    try check(ModelCatalog.omniPreset.id == "omni", "Unified preset id is omni")
    try check(ModelCatalog.omniPreset.fileName == "LFM3-Omni-2B-Q4_K_M.gguf", "Omni uses LFM3-Omni-2B-Q4_K_M.gguf")
    try check(ModelCatalog.omniPreset.mmprojFileName == "mmproj-LFM3-Omni-2B-Q8_0.gguf", "Omni includes mmproj-LFM3-Omni-2B-Q8_0.gguf")
    try check(ModelCatalog.mmprojURL(for: ModelCatalog.omniPreset)?.lastPathComponent == "mmproj-LFM3-Omni-2B-Q8_0.gguf", "mmprojURL resolves cleanly")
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
        ),
        MacHelpArticle(
            id: "4",
            title: "Export photos, videos, slideshows, and memories on Mac",
            bookName: "Photos Guide",
            bookIdentifier: "com.apple.photos.help*10.0",
            summary: "Export photos from the Photos app onto your desktop or a folder.",
            keywords: ["photos", "export", "desktop"],
            body: "Select a photo in Photos, then drag it to your Desktop or choose File > Export."
        ),
        MacHelpArticle(
            id: "5",
            title: "Perform quick actions in the Finder on Mac",
            bookName: "Mac User Guide",
            bookIdentifier: "com.apple.machelp*15.2",
            summary: "Quickly find a file on your Mac desktop or in Finder.",
            keywords: ["finder", "desktop", "actions"],
            body: "Open Finder from the Dock to browse files on your Mac."
        )
    ]
    let mockManual = MacManualService(articles: mockArticles)

    let splitResults = mockManual.search(query: "How do I do split screen side by side?")
    try check(splitResults.first?.title == "Tile windows on Mac", "Synonym search maps split screen to Tile windows")

    let ssResults = mockManual.search(query: "take a screenshot")
    try check(ssResults.first?.title == "Take screenshots or screen recordings on Mac", "Direct title search finds Screenshot article")

    let safariResults = mockManual.search(query: "How do I open tabs in Safari?")
    try check(safariResults.first?.bookName == "Safari Guide", "App-specific query boosts Safari Guide")

    let singularPhotoResults = mockManual.search(query: "How do I find a photo on my Mac and move it onto my desktop?")
    try check(singularPhotoResults.first?.bookName == "Photos Guide", "Singular photo query boosts Photos Guide over Mac User Guide")

    let manualMsgs = PromptComposer.buildMessages(
        history: [],
        latestUserText: "How do I take a screenshot?",
        preferences: prefs,
        macHelpArticles: ssResults,
        includeMacContext: true
    )
    try check(manualMsgs[1]["content"]?.contains("[Local Mac User Guide Context") == true, "PromptComposer injects Mac User Guide context")
    try check(manualMsgs[1]["content"]?.contains("Shift-Command-5") == true, "PromptComposer includes article body")

    let verboseOldReply = "To find a photo in Finder, follow these outdated steps: " + String(repeating: "Click Finder and browse folders. ", count: 10)
    let multiTurnHistory = [
        ChatMessage(role: .user, content: "How do I find a photo?"),
        ChatMessage(role: .assistant, content: verboseOldReply)
    ]
    let compactedMsgs = PromptComposer.buildMessages(
        history: multiTurnHistory,
        latestUserText: "How do I export from the Photos app?",
        preferences: prefs,
        macHelpArticles: singularPhotoResults,
        includeMacContext: true
    )
    try check(compactedMsgs[1]["content"] == "How do I find a photo?", "PromptComposer preserves prior user turns verbatim")
    try check(compactedMsgs[2]["content"]?.contains("[earlier details omitted]") == true, "PromptComposer compacts verbose prior assistant turns when fresh grounded context arrives")

    let ungroundedMsgs = PromptComposer.buildMessages(
        history: multiTurnHistory,
        latestUserText: "Tell me more about that.",
        preferences: prefs,
        macHelpArticles: [],
        includeMacContext: false
    )
    try check(ungroundedMsgs[2]["content"] == verboseOldReply, "PromptComposer preserves latest assistant turn intact when no fresh grounded context is injected")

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

    // 13. Rich Weather decoding (hourly, 7-day precip/UV, feels-like, humidity, wind, night symbols) + legacy compatibility
    let richWeatherJSON = """
    {
      "current": {
        "time": "2026-12-14T20:15",
        "temperature_2m": 34.4,
        "apparent_temperature": 25.6,
        "relative_humidity_2m": 82,
        "wind_speed_10m": 12.7,
        "weather_code": 0,
        "is_day": 0
      },
      "hourly": {
        "time": ["2026-12-14T19:00", "2026-12-14T20:00", "2026-12-14T21:00", "2026-12-14T22:00"],
        "temperature_2m": [36.0, 34.4, 33.1, 31.8],
        "weather_code": [0, 0, 2, 61],
        "precipitation_probability": [5, 10, 25, 65],
        "is_day": [0, 0, 0, 0]
      },
      "daily": {
        "time": ["2026-12-14", "2026-12-15", "2026-12-16", "2026-12-17", "2026-12-18", "2026-12-19", "2026-12-20"],
        "temperature_2m_max": [40.2, 38.0, 42.5, 44.0, 46.1, 41.3, 39.8],
        "temperature_2m_min": [28.1, 25.0, 29.4, 31.2, 33.0, 28.5, 24.1],
        "precipitation_probability_max": [20, 60, 10, 5, 15, 45, 70],
        "uv_index_max": [2.4, 1.8, 3.1, 3.2, 3.5, 2.0, 1.5],
        "weather_code": [0, 61, 1, 0, 2, 71, 61]
      }
    }
    """.data(using: .utf8)!
    let richWeather = try WeatherService.decodeForecast(data: richWeatherJSON, locationName: "Chicago, Illinois", latitude: 41.8781, longitude: -87.6298)
    try check(richWeather.isDay == false && richWeather.sfSymbol == "moon.stars.fill", "Night clear sky maps to moon.stars.fill")
    try check(richWeather.feelsLikeF == 26 && richWeather.humidityPercent == 82 && richWeather.windMph == 13, "Feels like, humidity, wind decoded")
    try check(richWeather.uvIndex == 2.4 && richWeather.dailyForecast.count == 7, "7-day forecast and UV decoded")
    try check(richWeather.dailyForecast[1].precipChance == 60, "Daily precip probability decoded")
    try check(richWeather.hourlyForecast.count == 3 && richWeather.hourlyForecast[0].hourLabel == "Now", "Hourly strip starts at current hour")
    try check(richWeather.hourlyForecast[2].precipChance == 65, "Hourly precip probability decoded")

    let legacyWeatherJSON = """
    {
      "locationName": "Madison",
      "temperatureF": 50,
      "conditionText": "Sunny",
      "sfSymbol": "sun.max.fill",
      "highF": 55,
      "lowF": 40,
      "dailyForecast": [{"dateISO":"2026-12-14","dayLabel":"Today","sfSymbol":"sun.max.fill","highF":55,"lowF":40}],
      "fetchedAt": 0
    }
    """.data(using: .utf8)!
    let legacyWeatherDecoded = try decoder.decode(WeatherSnapshot.self, from: legacyWeatherJSON)
    try check(legacyWeatherDecoded.hourlyForecast.isEmpty && legacyWeatherDecoded.isDay == true && legacyWeatherDecoded.feelsLikeF == nil, "Legacy WeatherSnapshot JSON decodes cleanly")
    passed += 1
    print("[PASS] test_rich_weather_and_backward_compat")

    // 14. Trip map data: coordinates, downsampling, milestones, routeSource, and backward compatibility
    let rawRoute = (0..<250).map { i in
        TripCoordinate(latitude: 41.8781 - Double(i) * 0.01, longitude: -87.6298 - Double(i) * 0.07)
    }
    let sampledRoute = TripService.downsampleCoordinates(rawRoute, maxPoints: 100)
    try check(sampledRoute.count == 100 && sampledRoute.first == rawRoute.first && sampledRoute.last == rawRoute.last, "Downsample caps at 100 points and preserves endpoints")

    let chicago = TripService.resolveBuiltInPlace("Chicago")!
    let denver = TripService.resolveBuiltInPlace("Denver")!
    let mappedTrip = TripService.buildSnapshot(
        origin: chicago,
        destination: denver,
        osrmDistanceMeters: 1_617_554,
        osrmDurationSeconds: 63_931,
        osrmNoRoute: false,
        routeCoordinates: sampledRoute,
        routeSource: "Apple Maps"
    )
    try check(mappedTrip.originCoordinate != nil && mappedTrip.destinationCoordinate != nil, "Origin/destination coordinates populated")
    try check(mappedTrip.routeCoordinates.count == 100 && mappedTrip.routeSource == "Apple Maps", "Route polyline and source populated")
    try check((mappedTrip.recommendedDrivingDays ?? 0) >= 2 && mappedTrip.milestones.count == (mappedTrip.recommendedDrivingDays! - 1), "Multi-day milestones generated")

    let tripMsgMapEncoded = try JSONEncoder().encode(ChatMessage(role: .assistant, content: "Route", trip: mappedTrip))
    let tripMsgMapDecoded = try decoder.decode(ChatMessage.self, from: tripMsgMapEncoded)
    try check(tripMsgMapDecoded.trip?.routeCoordinates.count == 100 && tripMsgMapDecoded.trip?.milestones.count == mappedTrip.milestones.count, "TripSnapshot map fields round-trip")

    let legacyTripJSON = """
    {
      "originName":"Chicago, IL","destinationName":"Denver, CO","originIsRegion":false,"destinationIsRegion":false,
      "airDistanceMiles":920,"drivingDistanceMiles":1005,"drivingDistanceKm":1618,"drivingDurationMinutes":900,
      "isDrivable":true,"isEstimated":false,"estimatedFlightMinutes":140,"recommendedDrivingDays":2,
      "recommendedMode":"Fly (or 2-day road trip)","fetchedAt":0
    }
    """.data(using: .utf8)!
    let legacyTripDecoded = try decoder.decode(TripSnapshot.self, from: legacyTripJSON)
    try check(legacyTripDecoded.routeCoordinates.isEmpty && legacyTripDecoded.originCoordinate == nil, "Legacy TripSnapshot JSON decodes cleanly")
    passed += 1
    print("[PASS] test_trip_map_data_and_compat")

    // 15. StockService query extraction, Yahoo chart decoding, PromptComposer, and ChatMessage compatibility
    try check(StockService.extractStockQuery(from: "How is Apple stock ($AAPL) doing today?") == "AAPL", "Dollar ticker extracted")
    try check(StockService.extractStockQuery(from: "What is Nvidia's stock price?") == "NVDA", "Built-in company mapped to NVDA")
    try check(StockService.extractStockQuery(from: "How is the S&P 500 doing?") == "^GSPC", "Built-in index mapped to ^GSPC")
    try check(StockService.extractStockQuery(from: "What is Rivian stock trading at?") == "Rivian", "Unknown company extracted cleanly")
    try check(StockService.extractStockQuery(from: "How do I make chicken stock from scratch?") == nil, "Negative: chicken stock")
    try check(StockService.extractStockQuery(from: "Is the new iPhone out of stock?") == nil, "Negative: out of stock")
    try check(StockService.shouldSupplementWithWebSearch(for: "Why is NVDA stock down today?"), "News cue triggers web search supplement")
    try check(!StockService.shouldSupplementWithWebSearch(for: "What is Apple's stock price?"), "Plain quote does not force web search")

    let sampleChartJSON = """
    {
      "chart": {
        "result": [{
          "meta": {
            "currency": "USD",
            "symbol": "AAPL",
            "shortName": "Apple Inc.",
            "fullExchangeName": "NasdaqGS",
            "regularMarketPrice": 332.67,
            "chartPreviousClose": 356.27,
            "regularMarketDayHigh": 340.46,
            "regularMarketDayLow": 331.28,
            "regularMarketVolume": 46435656,
            "fiftyTwoWeekHigh": 360.83,
            "fiftyTwoWeekLow": 243.42
          },
          "indicators": {
            "quote": [{
              "close": [350.0, 341.43, 338.65, 332.67]
            }]
          }
        }]
      }
    }
    """.data(using: .utf8)!
    let stockSnap = try StockService.decodeChart(data: sampleChartJSON, fallbackSymbol: "AAPL")
    try check(stockSnap.symbol == "AAPL" && stockSnap.companyName == "Apple Inc.", "Stock symbol & name decoded")
    try check(abs(stockSnap.previousClose - 338.65) < 0.01, "Uses prior daily close (338.65), not 1M chartPreviousClose (356.27)")
    try check(stockSnap.change < 0 && abs(stockSnap.change - (332.67 - 338.65)) < 0.02, "Daily dollar change accurate")
    try check(stockSnap.recentCloses.count == 4 && stockSnap.formattedVolume == "46.44M", "Sparkline closes & formatted volume")

    let stockMsgs = PromptComposer.buildMessages(
        history: [],
        latestUserText: "How is Apple stock doing?",
        preferences: prefs,
        stock: stockSnap
    )
    try check(stockMsgs[1]["content"]?.contains("[Live Stock Quote]") == true && stockMsgs[1]["content"]?.contains("$332.67") == true, "PromptComposer injects Live Stock Quote")

    let stockMsgEncoded = try JSONEncoder().encode(ChatMessage(role: .assistant, content: "Quote", stock: stockSnap))
    let stockMsgDecoded = try decoder.decode(ChatMessage.self, from: stockMsgEncoded)
    try check(stockMsgDecoded.stock?.symbol == "AAPL" && legacyMsg.stock == nil, "ChatMessage stock round-trips and legacy decodes nil")
    passed += 1
    print("[PASS] test_stock_service_and_prompt")

    // 16. WebSearchService query extraction, DuckDuckGo HTML parsing, preferences, PromptComposer, and ChatMessage compatibility
    try check(WebSearchService.extractSearchQuery(from: "Search the web for Swift 6 concurrency changes") == "Swift 6 concurrency changes", "Explicit web search prefix stripped")
    try check(WebSearchService.extractSearchQuery(from: "What happened in the latest news about SpaceX?") != nil, "Freshness cue triggers web search")
    try check(WebSearchService.extractSearchQuery(from: "Summarize this PDF", hasAttachedDocuments: true) == nil, "Document summary does not trigger web search")
    try check(WebSearchService.extractSearchQuery(from: "How do I bake sourdough bread?") == nil, "Evergreen cooking question does not trigger web search")

    let sampleDDGHTML = """
    <div class="result">
      <a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Ffinance.yahoo.com%2Fquote%2FAAPL%2Fnews%2F&amp;rut=123">Apple Inc. (AAPL) Latest Stock News &amp; Headlines</a>
      <a class="result__snippet" href="#">Get the latest Apple Inc. (AAPL) news &amp; headlines.</a>
    </div>
    <div class="result">
      <a class="result__a" href="https://duckduckgo.com/y.js?ad_domain=example.com">Sponsored Ad Link</a>
      <div class="result__snippet">Ad snippet</div>
    </div>
    <div class="result">
      <a class="result__a" href="https://investor.apple.com/news/">Apple Investor Newsroom &#x27;26</a>
      <div class="result__snippet">Official Apple press releases &amp; earnings reports.</div>
    </div>
    """
    let parsedWeb = WebSearchService.parseDuckDuckGoHTML(sampleDDGHTML, limit: 5)
    try check(parsedWeb.count == 2, "Skips ad links and keeps 2 organic results")
    try check(parsedWeb[0].urlString == "https://finance.yahoo.com/quote/AAPL/news/" && parsedWeb[0].domain == "finance.yahoo.com", "Unwraps DDG uddg redirect URL and strips www")
    try check(parsedWeb[0].title.contains("& Headlines") && parsedWeb[1].title.contains("'26"), "Decodes HTML entities cleanly")

    let webMsgs = PromptComposer.buildMessages(
        history: [],
        latestUserText: "Search the web for Apple stock news",
        preferences: prefs,
        webSearchQuery: "Apple stock news",
        webResults: parsedWeb
    )
    try check(webMsgs[1]["content"]?.contains("[Live Web Search Results") == true && webMsgs[1]["content"]?.contains("finance.yahoo.com") == true, "PromptComposer injects Live Web Search Results")

    try check(decodedLegacy.webSearchEnabled == true, "Legacy UserPreferences without webSearchEnabled defaults to true")
    let webDisabledStore = ConversationStore(baseDir: tmpDir.appendingPathComponent("web_pref_store", isDirectory: true))
    try webDisabledStore.savePreferences(UserPreferences(selectedModelId: "balanced", webSearchEnabled: false))
    try check(webDisabledStore.loadPreferences().webSearchEnabled == false, "webSearchEnabled=false persists round-trip")

    let webMsgEncoded = try JSONEncoder().encode(ChatMessage(role: .assistant, content: "Results", webSources: parsedWeb))
    let webMsgDecoded = try decoder.decode(ChatMessage.self, from: webMsgEncoded)
    try check(webMsgDecoded.webSources?.count == 2 && legacyMsg.webSources == nil, "ChatMessage webSources round-trips and legacy decodes nil")
    passed += 1
    print("[PASS] test_web_search_service_and_prompt")

    // 17. Liquid VoiceCatalog, WAVEncoder, Multimodal PromptComposer, SpeechTextFormatter, and StreamingSpeechChunker
    try check(decodedLegacy.voiceReplyMode == .whenSpeaking, "Legacy UserPreferences defaults voiceReplyMode to .whenSpeaking")
    try check(decodedLegacy.selectedVoiceIdentifier == nil, "Legacy UserPreferences defaults selectedVoiceIdentifier to nil")
    try check(decodedLegacy.voiceAutoSend == true, "Legacy UserPreferences defaults voiceAutoSend to true")
    try check(decodedLegacy.voiceVerboseMode == false, "Legacy UserPreferences defaults voiceVerboseMode to false")

    let voiceStore = ConversationStore(baseDir: tmpDir.appendingPathComponent("voice_pref_store", isDirectory: true))
    try voiceStore.savePreferences(UserPreferences(
        selectedModelId: "omni",
        voiceReplyMode: .always,
        selectedVoiceIdentifier: "male",
        voiceAutoSend: false,
        voiceVerboseMode: true
    ))
    let loadedVoicePrefs = voiceStore.loadPreferences()
    try check(loadedVoicePrefs.voiceReplyMode == .always, "voiceReplyMode persists round-trip")
    try check(loadedVoicePrefs.selectedVoiceIdentifier == "male", "selectedVoiceIdentifier persists round-trip")
    try check(loadedVoicePrefs.voiceAutoSend == false, "voiceAutoSend persists round-trip")
    try check(loadedVoicePrefs.voiceVerboseMode == true, "voiceVerboseMode persists round-trip")

    let liquidDefaults = VoiceCatalog.defaultVoices
    try check(liquidDefaults.map(\.id) == ["female", "male"], "Liquid VoiceCatalog defaults to female and male")
    let serverVoices = VoiceCatalog.voices(fromServerIDs: ["female", "male", "warm_narrator"])
    try check(serverVoices.count == 3 && serverVoices[2].name == "Ecco · Warm Narrator", "Server voice IDs map cleanly")
    let legacyAppleMigrated = VoiceCatalog.resolvedVoice(selectedIdentifier: "com.apple.voice.premium.en-US.Ava", available: liquidDefaults)
    try check(legacyAppleMigrated.id == "female", "Legacy Apple voice identifier cleanly resolves to Liquid female")
    let maleSelected = VoiceCatalog.resolvedVoice(selectedIdentifier: "male", available: liquidDefaults)
    try check(maleSelected.id == "male", "Selected Liquid voice resolves accurately")

    // WAVEncoder header + PCM16 byte count verification
    let wavData = WAVEncoder.encodeFloatMono(samples: [0.0, 0.5, -0.5, 1.0], sampleRate: 16_000)
    try check(wavData.count == 44 + 8, "WAVEncoder produces 44-byte header + 2 bytes per sample")
    try check(String(data: wavData.subdata(in: 0..<4), encoding: .ascii) == "RIFF", "WAV starts with RIFF")
    try check(String(data: wavData.subdata(in: 8..<12), encoding: .ascii) == "WAVE", "WAV includes WAVE chunk")

    // Multimodal image prompt + ChatMessage imageNames compatibility
    let sampleImg = AttachedImage(fileName: "photo.jpg", mimeType: "image/jpeg", base64Data: "AAAA", width: 100, height: 100)
    let mmMsgs = PromptComposer.buildMultimodalMessages(
        history: [],
        latestUserText: "What is in this photo?",
        preferences: prefs,
        images: [sampleImg]
    )
    if let parts = mmMsgs.last?["content"] as? [[String: Any]] {
        try check(parts.count == 2 && (parts[0]["type"] as? String) == "image_url" && (parts[1]["type"] as? String) == "text", "Multimodal message embeds image_url and text parts")
    } else {
        try check(false, "Expected multimodal array content when images attached")
    }
    let imgMsgEncoded = try JSONEncoder().encode(ChatMessage(role: .user, content: "Check this", imageNames: ["photo.jpg"]))
    let imgMsgDecoded = try decoder.decode(ChatMessage.self, from: imgMsgEncoded)
    try check(imgMsgDecoded.imageNames == ["photo.jpg"] && legacyMsg.imageNames.isEmpty, "ChatMessage imageNames round-trips and legacy decodes empty")

    let sampleMarkdown = """
    ### Tonight's Forecast
    - **Temperature:** `58°F` with light breeze.
    - Check [Apple Weather](https://weather.apple.com) or https://example.com for radar.

    | Day | High |
    | --- | --- |
    | Mon | 62°F |

    ```swift
    let x = 42
    ```
    Enjoy your evening!
    """
    let spoken = SpeechTextFormatter.spokenText(from: sampleMarkdown)
    try check(!spoken.contains("###") && !spoken.contains("**") && !spoken.contains("`"), "Spoken text strips markdown headings, bold, and backticks")
    try check(!spoken.contains("https://"), "Spoken text strips URLs")
    try check(spoken.contains("Apple Weather"), "Spoken text keeps markdown link label")
    try check(spoken.contains("Code snippet shown in chat."), "Spoken text replaces fenced code block with spoken summary")
    try check(!spoken.contains("let x = 42"), "Spoken text omits raw code inside fences")
    try check(spoken.contains("Mon, sixty-two degrees."), "Spoken text formats table row and spells out °F cleanly")

    let shortcutNormalized = SpeechTextFormatter.spokenText(from: "Press ⌘C · 72°F")
    try check(shortcutNormalized.contains("Command C") && shortcutNormalized.contains("seventy-two degrees"), "Neural TTS normalization expands Command symbol and spells out degrees")

    let shortSummary = SpeechTextFormatter.spokenSummary(from: "It's 68°F and sunny today.")
    try check(shortSummary == "It's sixty-eight degrees and sunny today.", "Short reply speaks directly without suffix")

    let nyWeather = "Today in New York is rainy and cool. It's 59°F with a high of 63°F and a low of 47°F. The humidity is 94% and it's feeling like 51°F. Wind is 24 mph with a max UV index of 2."
    let nySpoken = SpeechTextFormatter.spokenText(from: nyWeather)
    try check(nySpoken.contains("fifty-nine degrees") && nySpoken.contains("sixty-three degrees") && nySpoken.contains("forty-seven degrees") && nySpoken.contains("fifty-one degrees"), "Normalizes all temperatures to plain spelled-out degrees")
    try check(nySpoken.contains("ninety-four percent") && nySpoken.contains("twenty-four miles per hour") && nySpoken.contains("U V index of two"), "Expands %, mph, UV, and integers for clear speech")
    try check(!nySpoken.contains("°") && !nySpoken.contains("%") && !nySpoken.contains("mph") && !nySpoken.contains("Fahrenheit"), "Removes raw weather symbols")

    let seattleWeather = "Today in Seattle is 48°F and cloudy. The high is 52°F and the low is 45°F, with 97% chance of precipitation. It feels like 41°F and humidity is 78%."
    let seattleSpoken = SpeechTextFormatter.spokenText(from: seattleWeather)
    try check(seattleSpoken.contains("forty-eight degrees") && seattleSpoken.contains("fifty-two degrees") && seattleSpoken.contains("forty-five degrees") && seattleSpoken.contains("ninety-seven percent") && seattleSpoken.contains("forty-one degrees") && seattleSpoken.contains("seventy-eight percent"), "Spells out all Seattle weather numbers clearly")
    try check(!seattleSpoken.contains(where: \.isNumber), "Seattle spoken text leaves zero raw ASCII digits")

    let techNormalized = SpeechTextFormatter.spokenText(from: "Choose Share → Send to Finder or File > Export as .jpg or .png by 7:30 PM or 7:00 AM. Temp is -5°F, pi is 3.14 in 2026.")
    try check(techNormalized.contains("Share, then Send to Finder") && techNormalized.contains("File, then Export"), "Expands menu arrows cleanly")
    try check(techNormalized.contains("JPEG") && techNormalized.contains("P N G"), "Expands common file extensions")
    try check(techNormalized.contains("seven thirty P M") && techNormalized.contains("seven A M"), "Spells out clock times")
    try check(techNormalized.contains("minus five degrees") && techNormalized.contains("three point one four") && techNormalized.contains("twenty twenty-six"), "Spells out negative temps, decimals, and years")

    try check(!ChatClient.shouldGenerateLLMSummary(for: "Sure, happy to help!"), "Short reply skips extra LLM summary call")
    try check(!ChatClient.shouldGenerateLLMSummary(for: seattleWeather), "Short single-paragraph Seattle weather skips extra summary roundtrip")
    try check(ChatClient.shouldGenerateLLMSummary(for: nyWeather), "Longer multi-metric reply triggers true LLM summary")
    let cleanedSummary = ChatClient.cleanGeneratedSpokenSummary("\"It's rainy and cool in New York around 59°F with 94% humidity and 24 mph wind.\"")
    try check(cleanedSummary == "It's rainy and cool in New York around fifty-nine degrees with ninety-four percent humidity and twenty-four miles per hour wind.", "cleanGeneratedSpokenSummary strips quotes and spells out units")

    let fastChunks = SpeechTextFormatter.splitIntoSpokenChunks("First sentence here. Second sentence follows quickly.", maxChunkLength: 170, firstChunkMaxLength: 95)
    try check(fastChunks.count == 2 && fastChunks[0] == "First sentence here.", "firstChunkMaxLength emits sentence 1 immediately for faster first audio")

    let longReplyMarkdown = """
    ### Weekend Trip Overview
    The drive from Dallas to Austin takes about 3 hours and 10 minutes along I-35.

    - Stop in Waco for lunch and coffee before continuing south.
    - Check Zilker Park and Barton Springs in the afternoon when temperatures warm up to 78°F.
    - Reserve dinner near South Congress ahead of time because Friday nights fill up fast.
    """
    let longSummary = SpeechTextFormatter.spokenSummary(from: longReplyMarkdown)
    try check(longSummary.contains("The drive from Dallas to Austin takes about three hours and ten minutes along I thirty-five."), "Summary preserves key opening sentence")
    try check(longSummary.contains("The full details are in the chat."), "Summary cues user that full details are in chat")
    try check(longSummary.count < SpeechTextFormatter.spokenText(from: longReplyMarkdown).count, "Summary is shorter than full spoken text")

    let austinPlacesMarkdown = """
    Here are some restaurants near Austin, TX that you can check on Apple Maps:
    - **Roaring Fork** — 701 Congress Ave, Austin, TX · +1 (512) 287-8011
    - **Arriba Abajo** — 506 San Jacinto Blvd, Austin, TX · +1 (737) 787-1234
    - **Caroline** — 621 Congress Ave, Austin, TX · +1 (512) 982-6766
    - **Corner Restaurant** — 110 E 2nd St, Austin, TX · +1 (512) 608-4488
    - **Perry's Steakhouse & Grille** — 114 W 7th St, Austin, TX · +1 (512) 474-6300
    - **Red Ash** — 303 Colorado St, Austin, TX · +1 (512) 379-2906
    Let me know if you'd like help finding something specific!
    """
    let austinSummary = SpeechTextFormatter.spokenSummary(from: austinPlacesMarkdown)
    try check(austinSummary.contains("Austin, Texas") && austinSummary.contains("Roaring Fork") && austinSummary.contains("Arriba Abajo") && austinSummary.contains("Caroline"), "List summary names top places clearly")
    try check(austinSummary.contains("in the chat."), "List summary directs user to chat for full details")
    try check(!austinSummary.contains("701") && !austinSummary.contains("512") && !austinSummary.contains("287") && !austinSummary.contains("Blvd") && !austinSummary.contains("Ave"), "List summary omits raw street addresses and phone numbers")

    let austinFullSpoken = SpeechTextFormatter.spokenText(from: austinPlacesMarkdown)
    try check(austinFullSpoken.contains("Avenue") && austinFullSpoken.contains("Boulevard"), "Full Read All expands Ave and Blvd")
    try check(austinFullSpoken.contains("one hundred ten East second Street") && austinFullSpoken.contains("one hundred fourteen West seventh Street") && austinFullSpoken.contains("three hundred three Colorado Street"), "Full Read All spells out numbers, compass directionals, ordinals, and Street")
    try check(austinFullSpoken.contains("Austin, Texas") && !austinFullSpoken.contains(", TX"), "Full Read All expands state code TX to Texas")
    try check(!austinFullSpoken.contains("512") && !austinFullSpoken.contains("287-8011"), "Full Read All strips phone numbers")
    try check(SpeechTextFormatter.spokenText(from: "St. Louis, MO · 120 Main St").contains("St. Louis"), "St. Louis stays intact while Main St expands")

    var chunker = StreamingSpeechChunker(minimumChunkCharacters: 15)
    let streamSteps = [
        "Apple closed at $332.",
        "Apple closed at $332.67 today. Dr.",
        "Apple closed at $332.67 today. Dr. Smith checked the forecast! It looks ",
        "Apple closed at $332.67 today. Dr. Smith checked the forecast! It looks sunny.\n\n```python\nprint(1",
        "Apple closed at $332.67 today. Dr. Smith checked the forecast! It looks sunny.\n\n```python\nprint(1)\n```\nHave a great day"
    ]
    var emittedChunks: [String] = []
    for step in streamSteps {
        emittedChunks.append(contentsOf: chunker.consume(fullMarkdown: step))
    }
    emittedChunks.append(contentsOf: chunker.flush(fullMarkdown: streamSteps.last!))
    let joinedSpoken = emittedChunks.joined(separator: " ")
    try check(emittedChunks.count >= 3, "StreamingSpeechChunker emits incremental sentence chunks during streaming")
    try check(!emittedChunks[0].hasSuffix("$332."), "Does not split inside decimal $332.67")
    try check(joinedSpoken.contains("Apple closed at three hundred thirty-two dollars and sixty-seven cents today."), "Preserves decimal price in spelled-out currency form")
    try check(joinedSpoken.contains("Dr. Smith checked the forecast!"), "Does not split on Dr. abbreviation")
    try check(joinedSpoken.contains("Code snippet shown in chat."), "Emits code fence summary once closed")
    try check(joinedSpoken.contains("Have a great day"), "Flushes trailing sentence on completion")
    passed += 1
    print("[PASS] test_voice_catalog_preferences_and_speech_formatter")

    // 18. LlamaRuntimeManager 8 GB memory arguments, mmproj flags, and safe orphaned PID reaping
    let args8GB = LlamaRuntimeManager.runtimeArguments(
        modelPath: "/tmp/model.gguf",
        mmprojPath: "/tmp/mmproj.gguf",
        port: 8080,
        physicalMemoryBytes: 8_589_934_592
    )
    try check(args8GB.contains("-mm") && args8GB.contains("/tmp/mmproj.gguf"), "Runtime passes mmproj path")
    try check(args8GB.contains("--reasoning") && args8GB.contains("off"), "Runtime disables reasoning tags for LFM3-Omni")
    try check(args8GB.contains("--tts-lang") && args8GB.contains("--tts-voice"), "Runtime sets TTS flags")
    try check(args8GB.contains("-np") && args8GB.contains("1"), "Runtime pins single server slot (-np 1)")
    try check(LlamaRuntimeManager.contextLength(forPhysicalMemoryBytes: 8_589_934_592) == 8192, "8 GB Mac defaults to 8192 context")
    try check(args8GB.contains("-c") && args8GB.contains("8192"), "8 GB Mac sets context to 8192")
    try check(args8GB.contains("-fa") && args8GB.contains("on"), "Runtime enables Flash Attention")
    try check(args8GB.contains("-ctk") && args8GB.contains("q8_0") && args8GB.contains("-ctv"), "Runtime quantizes KV cache to q8_0")
    try check(args8GB.contains("-b") && args8GB.contains("512") && args8GB.contains("-ub") && args8GB.contains("256"), "Runtime caps Metal batch scratch buffers")

    let args16GB = LlamaRuntimeManager.runtimeArguments(
        modelPath: "/tmp/model.gguf",
        mmprojPath: nil,
        port: 8080,
        physicalMemoryBytes: 17_179_869_184
    )
    try check(LlamaRuntimeManager.contextLength(forPhysicalMemoryBytes: 17_179_869_184) == 16384, "16 GB+ Mac defaults to 16384 context")
    try check(args16GB.contains("-c") && args16GB.contains("16384"), "16 GB+ Mac uses 16384 context")
    try check(args16GB.contains("-np") && args16GB.contains("1"), "16 GB+ Mac still uses single server slot")

    let testPIDFile = tmpDir.appendingPathComponent("runtime.pid")
    try "\(ProcessInfo.processInfo.processIdentifier)\n".write(to: testPIDFile, atomically: true, encoding: .utf8)
    LlamaRuntimeManager.reapOrphanedRuntime(pidFileURL: testPIDFile)
    try check(!FileManager.default.fileExists(atPath: testPIDFile.path), "Non-llama-server stale PID file is removed without killing unrelated process")
    passed += 1
    print("[PASS] test_llama_runtime_memory_args_and_pid_tracking")

    // 19. Context budgeting, water-fill document clipping, and overflow error parsing/recovery
    let smallClip = DocumentExtractor.clipText(String(repeating: "X", count: 500), maxChars: 50)
    try check(smallClip.wasTruncated && smallClip.clipped.count <= 50, "clipText respects small maxChars strictly")

    let largeSource = String(repeating: "H", count: 14_000) + String(repeating: "T", count: 8_000)
    let largeClip = DocumentExtractor.clipText(largeSource, maxChars: 16_000)
    try check(largeClip.wasTruncated && largeClip.clipped.count <= 16_000, "clipText respects 16000 maxChars strictly")
    try check(largeClip.clipped.hasPrefix(String(repeating: "H", count: 9_000)), "clipText keeps ~2/3 head instead of capping at 6000")
    try check(largeClip.clipped.hasSuffix(String(repeating: "T", count: 4_000)), "clipText keeps ~1/3 tail")

    let longHistory: [ChatMessage] = (1...6).flatMap { turn in
        [
            ChatMessage(role: .user, content: "Older question \(turn): " + String(repeating: "word ", count: 80)),
            ChatMessage(role: .assistant, content: "Older answer \(turn): " + String(repeating: "reply ", count: 80))
        ]
    }
    let largePDFDoc = AttachedDocument(
        fileName: "statement.pdf",
        pageCount: 12,
        extractedText: String(repeating: "Section A 1234.56 ", count: 780),
        charCount: 14_040,
        wasTruncated: false
    )
    let budgetedMsgs = PromptComposer.buildMultimodalMessages(
        history: longHistory,
        latestUserText: "Summarize this PDF",
        preferences: prefs,
        documents: [largePDFDoc],
        maxContextTokens: 3072
    )
    let budgetedTokens = PromptComposer.estimateMessageTokens(budgetedMsgs)
    try check(budgetedTokens <= 3072 - 768, "Budgeted prompt stays within 3072 - 768 output reserve (got \(budgetedTokens))")
    let finalUserMsg = budgetedMsgs.last?["content"] as? String ?? ""
    try check(finalUserMsg.contains("statement.pdf") && finalUserMsg.contains("[excerpt]"), "Large PDF is marked [excerpt] when clipped to fit")
    try check(!budgetedMsgs.contains { ($0["content"] as? String)?.contains("Older question 1:") == true }, "Oldest history turns are dropped before clipping document")

    let shortNote = AttachedDocument(
        fileName: "note.txt",
        pageCount: nil,
        extractedText: "Remember to check the total due date on page 1.",
        charCount: 49,
        wasTruncated: false
    )
    let hugePDF = AttachedDocument(
        fileName: "manual.pdf",
        pageCount: 30,
        extractedText: String(repeating: "Paragraph detail 98765. ", count: 850),
        charCount: 20_400,
        wasTruncated: false
    )
    let multiDocMsgs = PromptComposer.buildMultimodalMessages(
        history: [],
        latestUserText: "Compare both files",
        preferences: prefs,
        documents: [shortNote, hugePDF],
        maxContextTokens: 4096
    )
    let multiDocUser = multiDocMsgs.last?["content"] as? String ?? ""
    try check(PromptComposer.estimateMessageTokens(multiDocMsgs) <= 4096 - 768, "Multi-doc prompt fits within 4096 - 768")
    try check(multiDocUser.contains("Remember to check the total due date on page 1."), "Water-fill keeps short document intact")
    try check(multiDocUser.contains("manual.pdf (30 pages) [excerpt]"), "Water-fill clips only the huge document")

    let sampleImages = [
        AttachedImage(fileName: "page1.jpg", base64Data: "AAAA", width: 800, height: 600),
        AttachedImage(fileName: "page2.jpg", base64Data: "BBBB", width: 800, height: 600)
    ]
    let multimodalMsgs = PromptComposer.buildMultimodalMessages(
        history: [],
        latestUserText: "What do these show?",
        preferences: prefs,
        documents: [hugePDF],
        images: sampleImages,
        maxContextTokens: 4096
    )
    try check(PromptComposer.estimateMessageTokens(multimodalMsgs) <= 4096 - 768, "Multimodal prompt with 2 images + PDF fits within 4096 - 768")

    let giantUserText = String(repeating: "Pasted text block 42. ", count: 950)
    let pastedMsgs = PromptComposer.buildMultimodalMessages(
        history: [],
        latestUserText: giantUserText,
        preferences: prefs,
        maxContextTokens: 3072
    )
    try check(PromptComposer.estimateMessageTokens(pastedMsgs) <= 3072 - 768, "Oversized pasted user message is clipped to fit 3072 - 768")

    let serverErrorJSON = #"{"error":{"code":400,"message":"request (3501 tokens) exceeds the available context size (3072 tokens), try increasing it","type":"exceed_context_size_error","n_prompt_tokens":3501,"n_ctx":3072}}"#
    let parsedOverflow = ChatClient.parseContextOverflowError(from: serverErrorJSON)
    try check(parsedOverflow?.promptTokens == 3501 && parsedOverflow?.contextTokens == 3072, "Parses llama-server context overflow JSON")
    try check(ChatClient.parseContextOverflowError(from: #"{"error":{"code":400,"message":"bad request"}}"#) == nil, "Ignores unrelated HTTP 400 JSON")

    let friendlyErr = ChatClientError.contextLengthExceeded(promptTokens: 3501, contextTokens: 3072).localizedDescription
    try check(friendlyErr.contains("3501") && friendlyErr.contains("3072") && !friendlyErr.contains("exceed_context_size_error"), "Friendly error avoids raw JSON")

    let shrunkBudget = PromptComposer.retryContextBudget(
        currentBudget: 3072,
        reportedPromptTokens: 3501,
        reportedContextTokens: 3072
    )
    try check(shrunkBudget < 3072 && shrunkBudget >= 512, "retryContextBudget shrinks strictly below 3072 (got \(shrunkBudget))")

    passed += 1
    print("[PASS] test_context_budgeting_and_overflow_recovery")

    print("ALL \(passed) TESTS PASSED")
}

do {
    try runAllTests()
} catch {
    fputs("\(error.localizedDescription)\n", stderr)
    exit(1)
}
