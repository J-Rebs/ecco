import AppKit
import EccoCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppViewModel: ObservableObject {
    @Published var conversations: [ChatConversation] = []
    @Published var selectedConversationID: UUID?
    @Published var searchText: String = ""
    @Published var draftText: String = ""
    @Published var pendingDocuments: [AttachedDocument] = []
    @Published var preferences: UserPreferences

    @Published var isGenerating: Bool = false
    @Published var isCheckingWeather: Bool = false
    @Published var isDownloadingModel: Bool = false
    @Published var downloadFraction: Double = 0
    @Published var downloadStatusText: String = ""
    @Published var runtimeStatusText: String = ""
    @Published var bannerError: String?

    let store: ConversationStore
    let runtimeManager: LlamaRuntimeManager
    let chatClient: ChatClient
    private let downloader = ModelDownloader()
    private var generationTask: Task<Void, Never>?

    init(
        store: ConversationStore = ConversationStore(),
        runtimeManager: LlamaRuntimeManager = LlamaRuntimeManager(),
        chatClient: ChatClient = ChatClient()
    ) {
        self.store = store
        self.runtimeManager = runtimeManager
        self.chatClient = chatClient
        let loadedPrefs = store.loadPreferences()
        self.preferences = loadedPrefs

        var loadedConvs = store.loadConversations()
        if loadedConvs.isEmpty {
            let starter = ChatConversation(title: "New Chat")
            loadedConvs = [starter]
        }
        self.conversations = loadedConvs
        self.selectedConversationID = loadedConvs.first?.id
    }

    var hasInstalledModel: Bool {
        ModelCatalog.activeModelURL(for: preferences) != nil
    }

    var activeModelDisplayName: String {
        if preferences.selectedModelId == "custom",
           let path = preferences.customModelPath,
           !path.isEmpty {
            return URL(fileURLWithPath: path).lastPathComponent
        }
        return ModelCatalog.preset(for: preferences.selectedModelId).displayName
    }

    var filteredConversations: [ChatConversation] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return conversations }
        return conversations.filter { conv in
            conv.title.lowercased().contains(query)
                || conv.messages.contains(where: { $0.content.lowercased().contains(query) })
        }
    }

    var activeConversation: ChatConversation? {
        guard let id = selectedConversationID else { return nil }
        return conversations.first(where: { $0.id == id })
    }

    func shutdownRuntime() {
        generationTask?.cancel()
        downloader.cancel()
        runtimeManager.stop()
    }

    func savePreferences() {
        do {
            try store.savePreferences(preferences)
        } catch {
            bannerError = "Could not save preferences: \(error.localizedDescription)"
        }
    }

    func startNewChat() {
        if isGenerating {
            stopGenerating()
        }
        if let current = activeConversation, current.messages.isEmpty {
            pendingDocuments.removeAll()
            draftText = ""
            return
        }
        let conv = ChatConversation(title: "New Chat")
        conversations.insert(conv, at: 0)
        selectedConversationID = conv.id
        pendingDocuments.removeAll()
        draftText = ""
        bannerError = nil
    }

    func deleteConversation(id: UUID) {
        try? store.deleteConversation(id: id)
        conversations.removeAll(where: { $0.id == id })
        if conversations.isEmpty {
            let fresh = ChatConversation(title: "New Chat")
            conversations = [fresh]
            selectedConversationID = fresh.id
        } else if selectedConversationID == id {
            selectedConversationID = conversations.first?.id
        }
    }

    func pickDocuments() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Attach"
        panel.message = "Choose a PDF, recipe, bill, or text document for Ecco to read"
        panel.allowedContentTypes = [.pdf, .plainText, .rtf, .html, .commaSeparatedText, .json]

        if panel.runModal() == .OK {
            attachFiles(panel.urls)
        }
    }

    func attachFiles(_ urls: [URL]) {
        bannerError = nil
        for url in urls {
            do {
                let doc = try DocumentExtractor.extract(from: url)
                if !pendingDocuments.contains(where: { $0.fileName == doc.fileName && $0.charCount == doc.charCount }) {
                    pendingDocuments.append(doc)
                }
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func removePendingDocument(id: UUID) {
        pendingDocuments.removeAll(where: { $0.id == id })
    }

    func chooseCustomGGUF() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Model"
        panel.message = "Select a local .gguf model file stored on your Mac"
        if let ggufType = UTType(filenameExtension: "gguf") {
            panel.allowedContentTypes = [ggufType]
        }

        if panel.runModal() == .OK, let url = panel.url {
            preferences.customModelPath = url.path
            preferences.selectedModelId = "custom"
            savePreferences()
            bannerError = nil
        }
    }

    func downloadModel(_ preset: ModelPreset) {
        guard !isDownloadingModel else { return }
        bannerError = nil
        isDownloadingModel = true
        downloadFraction = 0
        downloadStatusText = "Starting download for \(preset.displayName)..."

        let dest = ModelCatalog.modelURL(for: preset)
        Task {
            do {
                _ = try await downloader.download(from: preset.downloadURL, to: dest) { [weak self] prog in
                    Task { @MainActor in
                        guard let self else { return }
                        self.downloadFraction = prog.fractionCompleted
                        let gotMB = Double(prog.downloadedBytes) / 1_048_576.0
                        if prog.totalBytes > 0 {
                            let totMB = Double(prog.totalBytes) / 1_048_576.0
                            let pct = Int((prog.fractionCompleted * 100).rounded())
                            self.downloadStatusText = String(format: "Downloading %@ — %.0f / %.0f MB (%d%%)", preset.displayName, gotMB, totMB, pct)
                        } else {
                            self.downloadStatusText = String(format: "Downloading %@ — %.0f MB", preset.displayName, gotMB)
                        }
                    }
                }
                preferences.selectedModelId = preset.id
                preferences.customModelPath = nil
                savePreferences()
                isDownloadingModel = false
                downloadStatusText = ""
            } catch is CancellationError {
                isDownloadingModel = false
                downloadStatusText = ""
            } catch {
                isDownloadingModel = false
                downloadStatusText = ""
                if (error as NSError).code != NSURLErrorCancelled {
                    bannerError = "Could not download model: \(error.localizedDescription)"
                }
            }
        }
    }

    func cancelDownload() {
        downloader.cancel()
        isDownloadingModel = false
        downloadStatusText = ""
    }

    func selectModel(_ preset: ModelPreset) {
        if ModelCatalog.isInstalled(preset) {
            preferences.selectedModelId = preset.id
            preferences.customModelPath = nil
            savePreferences()
            bannerError = nil
        } else {
            downloadModel(preset)
        }
    }

    func useStarterPrompt(_ prompt: String) {
        draftText = prompt
    }

    func sendQuickPrompt(_ prompt: String) {
        draftText = prompt
        sendCurrentMessage()
    }

    func stopGenerating() {
        generationTask?.cancel()
        generationTask = nil
        isGenerating = false
        isCheckingWeather = false
        runtimeStatusText = ""
    }

    func sendCurrentMessage() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !pendingDocuments.isEmpty else { return }
        guard !isGenerating else { return }

        let actualText = trimmed.isEmpty
            ? "Please summarize what is in the attached document(s) in simple, clear bullet points."
            : trimmed
        let docsToSend = pendingDocuments
        draftText = ""
        pendingDocuments.removeAll()
        bannerError = nil

        guard let convID = ensureSelectedConversationID() else { return }

        let userMsg = ChatMessage(
            role: .user,
            content: actualText,
            documentNames: docsToSend.map(\.fileName)
        )
        let priorHistory = conversation(for: convID)?.messages ?? []
        appendMessage(userMsg, to: convID, updateTitleIfNeededFrom: actualText)

        let assistantMsg = ChatMessage(role: .assistant, content: "")
        appendMessage(assistantMsg, to: convID, updateTitleIfNeededFrom: nil)
        let assistantID = assistantMsg.id

        isGenerating = true
        generationTask = Task {
            await runAssistantTurn(
                conversationID: convID,
                assistantMessageID: assistantID,
                history: priorHistory,
                userText: actualText,
                documents: docsToSend
            )
        }
    }

    private func runAssistantTurn(
        conversationID: UUID,
        assistantMessageID: UUID,
        history: [ChatMessage],
        userText: String,
        documents: [AttachedDocument]
    ) async {
        defer {
            isGenerating = false
            isCheckingWeather = false
            runtimeStatusText = ""
            generationTask = nil
        }

        do {
            var weatherSnapshot: WeatherSnapshot? = nil
            if let city = WeatherService.extractWeatherQuery(from: userText, defaultCity: preferences.homeCity) {
                isCheckingWeather = true
                runtimeStatusText = "Checking weather for \(city)..."
                if let fetched = try? await WeatherService.fetchWeather(for: city) {
                    weatherSnapshot = fetched
                    updateAssistantMessage(
                        conversationID: conversationID,
                        messageID: assistantMessageID,
                        content: "",
                        weather: fetched
                    )
                }
                isCheckingWeather = false
            } else if userText.lowercased().contains("weather") && preferences.homeCity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // Mention gently in reply or let user ask with a city; model handles if no city saved.
            }

            guard let modelURL = ModelCatalog.activeModelURL(for: preferences) else {
                throw RuntimeError.launchFailed("No local model is installed yet.")
            }

            runtimeStatusText = "Starting Ecco on your Mac..."
            let port = try await runtimeManager.ensureRunning(modelURL: modelURL)
            runtimeStatusText = "Thinking..."

            let messages = PromptComposer.buildMessages(
                history: history,
                latestUserText: userText,
                preferences: preferences,
                weather: weatherSnapshot,
                documents: documents
            )

            let finalReply = try await chatClient.streamCompletion(port: port, messages: messages) { [weak self] partial in
                self?.updateAssistantMessage(
                    conversationID: conversationID,
                    messageID: assistantMessageID,
                    content: partial,
                    weather: weatherSnapshot
                )
            }

            if finalReply.isEmpty {
                let fallback = weatherSnapshot != nil
                    ? "Here is the current forecast for \(weatherSnapshot!.locationName)."
                    : "I'm ready whenever you'd like to ask another question."
                updateAssistantMessage(
                    conversationID: conversationID,
                    messageID: assistantMessageID,
                    content: fallback,
                    weather: weatherSnapshot
                )
            }
            persistConversation(id: conversationID)
        } catch is CancellationError {
            persistConversation(id: conversationID)
        } catch {
            bannerError = error.localizedDescription
            updateAssistantMessage(
                conversationID: conversationID,
                messageID: assistantMessageID,
                content: "I ran into a problem: \(error.localizedDescription)",
                weather: nil
            )
            persistConversation(id: conversationID)
        }
    }

    private func ensureSelectedConversationID() -> UUID? {
        if let id = selectedConversationID, conversations.contains(where: { $0.id == id }) {
            return id
        }
        let fresh = ChatConversation(title: "New Chat")
        conversations.insert(fresh, at: 0)
        selectedConversationID = fresh.id
        return fresh.id
    }

    private func conversation(for id: UUID) -> ChatConversation? {
        conversations.first(where: { $0.id == id })
    }

    private func appendMessage(_ msg: ChatMessage, to conversationID: UUID, updateTitleIfNeededFrom userText: String?) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[idx].messages.append(msg)
        conversations[idx].updatedAt = Date()
        if let text = userText, conversations[idx].title == "New Chat" {
            let oneLine = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !oneLine.isEmpty {
                conversations[idx].title = oneLine.count > 38 ? String(oneLine.prefix(35)) + "..." : oneLine
            }
        }
        let updated = conversations.remove(at: idx)
        conversations.insert(updated, at: 0)
    }

    private func updateAssistantMessage(
        conversationID: UUID,
        messageID: UUID,
        content: String,
        weather: WeatherSnapshot?
    ) {
        guard let cIdx = conversations.firstIndex(where: { $0.id == conversationID }),
              let mIdx = conversations[cIdx].messages.firstIndex(where: { $0.id == messageID }) else { return }
        conversations[cIdx].messages[mIdx].content = content
        if let weather {
            conversations[cIdx].messages[mIdx].weather = weather
        }
        conversations[cIdx].updatedAt = Date()
    }

    private func persistConversation(id: UUID) {
        guard let conv = conversation(for: id), !conv.messages.isEmpty else { return }
        try? store.saveConversation(conv)
    }

    func openSettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
    }

    func openDataFolder() {
        try? EccoPaths.ensureDirectories()
        NSWorkspace.shared.open(EccoPaths.appSupportDir)
    }
}
