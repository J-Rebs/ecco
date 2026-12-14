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

    print("ALL \(passed) TESTS PASSED")
}

do {
    try runAllTests()
} catch {
    fputs("\(error.localizedDescription)\n", stderr)
    exit(1)
}
