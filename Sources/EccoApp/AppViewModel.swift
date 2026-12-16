import AppKit
import EccoCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers

enum AppTab: String, CaseIterable, Identifiable {
    case chat
    case mac

    var id: String { rawValue }

    var scope: ConversationScope {
        self == .mac ? .mac : .general
    }
}

@MainActor
final class AppViewModel: ObservableObject {
    @Published var activeTab: AppTab = .chat
    @Published var conversations: [ChatConversation] = []
    @Published var selectedConversationID: UUID?
    @Published var searchText: String = ""
    @Published var draftText: String = ""
    @Published var pendingDocuments: [AttachedDocument] = []
    @Published var pendingImages: [AttachedImage] = []
    @Published var preferences: UserPreferences

    @Published var isGenerating: Bool = false
    @Published var isCheckingWeather: Bool = false
    @Published var isDownloadingModel: Bool = false
    @Published var isVoiceModeActive: Bool = false
    @Published var downloadFraction: Double = 0
    @Published var downloadStatusText: String = ""
    @Published var runtimeStatusText: String = ""
    @Published var bannerError: String?
    @Published var bannerNotice: String?
    @Published var showChatLimitAlert: Bool = false
    @Published var pendingOldestChatTitleToDelete: String = ""
    @Published var macManualStatus: MacManualStatus = MacManualStatus(
        articleCount: 0,
        bookCount: 0,
        macOSVersion: MacManualService.currentMacOSVersion()
    )
    @Published var availableVoices: [VoiceOption] = VoiceCatalog.defaultVoices

    let store: ConversationStore
    let runtimeManager: LlamaRuntimeManager
    let chatClient: ChatClient
    let macManualService: MacManualService
    let voiceController = VoiceController()
    private let downloader = ModelDownloader()
    private var generationTask: Task<Void, Never>?
    private var transcriptionTask: Task<Void, Never>?
    private var lastSelectedIDByTab: [AppTab: UUID] = [:]
    private var hasLoadedMacManualStatus: Bool = false
    private var hasRefreshedServerVoices: Bool = false
    private var draftBeforeListening: String = ""
    private var draftCapturedViaVoice: Bool = false

    init(
        store: ConversationStore = ConversationStore(),
        runtimeManager: LlamaRuntimeManager = LlamaRuntimeManager(),
        chatClient: ChatClient = ChatClient(),
        macManualService: MacManualService = MacManualService()
    ) {
        self.store = store
        self.runtimeManager = runtimeManager
        self.chatClient = chatClient
        self.macManualService = macManualService
        let loadedPrefs = store.loadPreferences()
        self.preferences = loadedPrefs

        var loadedConvs = store.loadConversations()
        if loadedConvs.count > ConversationStore.maxConversations {
            let pruned = store.pruneExcessConversations(maxCount: ConversationStore.maxConversations)
            loadedConvs = store.loadConversations()
            if !pruned.isEmpty {
                let noun = pruned.count == 1 ? "chat" : "chats"
                self.bannerNotice = "Ecco keeps up to \(ConversationStore.maxConversations) chats at once. Removed \(pruned.count) oldest \(noun) to stay within the limit."
            }
        }
        if loadedConvs.isEmpty {
            let starter = ChatConversation(title: "New Chat", scope: .general)
            loadedConvs = [starter]
        }
        self.conversations = loadedConvs
        self.selectedConversationID = loadedConvs.first(where: { $0.scope == .general })?.id
        self.availableVoices = VoiceCatalog.defaultVoices
        runtimeManager.reapOrphanedRuntime()
        configureVoiceController()
    }

    private func configureVoiceController() {
        voiceController.onRecordedWAV = { [weak self] wavData, shouldAutoSend in
            self?.handleRecordedAudio(wavData: wavData, shouldAutoSend: shouldAutoSend)
        }
        voiceController.onVoiceError = { [weak self] message, _ in
            self?.bannerError = message
        }
        voiceController.onVoiceNotice = { [weak self] message in
            self?.bannerNotice = message
        }
    }

    private func handleRecordedAudio(wavData: Data, shouldAutoSend: Bool) {
        transcriptionTask?.cancel()
        voiceController.phase = .transcribing
        runtimeStatusText = "Understanding your voice..."

        transcriptionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.runtimeStatusText = ""
                self.transcriptionTask = nil
            }
            do {
                guard let bundle = ModelCatalog.activeModelBundle() else {
                    throw RuntimeError.launchFailed("Ecco Omni is not installed yet.")
                }
                let port = try await self.runtimeManager.ensureRunning(
                    modelURL: bundle.modelURL,
                    mmprojURL: bundle.mmprojURL
                )
                await self.refreshVoicesFromServerIfNeeded(port: port)
                try Task.checkCancellation()

                let transcript = try await self.chatClient.transcribeAudio(port: port, wavData: wavData)
                try Task.checkCancellation()

                let combined = self.combinedVoiceDraft(base: self.draftBeforeListening, transcript: transcript)
                self.draftBeforeListening = ""

                if combined.isEmpty {
                    self.voiceController.phase = .idle
                    self.bannerNotice = "Didn't catch any words — tap Ecco to try again."
                    return
                }

                self.draftText = combined
                self.draftCapturedViaVoice = true
                if shouldAutoSend {
                    self.sendCurrentMessage(initiatedByVoice: true)
                } else {
                    self.voiceController.phase = .idle
                }
            } catch is CancellationError {
                if self.voiceController.phase == .transcribing {
                    self.voiceController.phase = .idle
                }
            } catch {
                self.voiceController.phase = .idle
                self.bannerError = error.localizedDescription
            }
        }
    }

    private func combinedVoiceDraft(base: String, transcript: String) -> String {
        let trimmedBase = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedBase.isEmpty {
            return trimmedTranscript
        }
        if trimmedTranscript.isEmpty {
            return trimmedBase
        }
        return "\(trimmedBase) \(trimmedTranscript)"
    }

    func loadMacManualStatusIfNeeded() {
        guard !hasLoadedMacManualStatus else { return }
        hasLoadedMacManualStatus = true
        Task.detached(priority: .utility) { [macManualService] in
            let status = macManualService.status()
            await MainActor.run { [weak self] in
                self?.macManualStatus = status
            }
        }
    }

    func selectTab(_ tab: AppTab) {
        guard activeTab != tab else { return }
        if let currentID = selectedConversationID,
           conversations.contains(where: { $0.id == currentID && $0.scope == activeTab.scope }) {
            lastSelectedIDByTab[activeTab] = currentID
        }
        activeTab = tab
        if tab == .mac {
            loadMacManualStatusIfNeeded()
        }
        if let rememberedID = lastSelectedIDByTab[tab],
           conversations.contains(where: { $0.id == rememberedID && $0.scope == tab.scope }) {
            selectedConversationID = rememberedID
        } else {
            selectedConversationID = conversations.first(where: { $0.scope == tab.scope })?.id
        }
        bannerError = nil
    }

    func openMacTab() {
        selectTab(.mac)
    }

    var hasInstalledModel: Bool {
        ModelCatalog.activeModelBundle() != nil
    }

    var activeModelDisplayName: String {
        "Ecco Omni"
    }

    var filteredConversations: [ChatConversation] {
        let scoped = conversations.filter { $0.scope == activeTab.scope }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return scoped }
        return scoped.filter { conv in
            conv.title.lowercased().contains(query)
                || conv.messages.contains(where: { $0.content.lowercased().contains(query) })
        }
    }

    var activeConversation: ChatConversation? {
        guard let id = selectedConversationID else { return nil }
        return conversations.first(where: { $0.id == id && $0.scope == activeTab.scope })
    }

    var maxConversations: Int {
        ConversationStore.maxConversations
    }

    var conversationCount: Int {
        conversations.count
    }

    var isAtConversationLimit: Bool {
        conversations.count >= maxConversations
    }

    var oldestConversation: ChatConversation? {
        ConversationStore.sortedNewestFirst(conversations).last
    }

    var wouldDeleteOldestOnNewChat: Bool {
        conversations.count >= maxConversations
            && !conversations.contains(where: { $0.scope == activeTab.scope && $0.messages.isEmpty })
    }

    var olderThan30DaysCount: Int {
        let cutoff = cutoffDate(daysAgo: 30)
        return conversations.filter { !$0.messages.isEmpty && $0.updatedAt < cutoff }.count
    }

    var hasAnyDeletableHistory: Bool {
        conversations.count > 1 || !(activeConversation?.messages.isEmpty ?? true)
    }

    func shutdownRuntime() {
        transcriptionTask?.cancel()
        voiceController.cancelListening()
        voiceController.stopSpeaking()
        generationTask?.cancel()
        downloader.cancel()
        runtimeManager.stop()
    }

    var hasMultipleVoices: Bool {
        availableVoices.count > 1
    }

    var activeVoiceOption: VoiceOption {
        VoiceCatalog.resolvedVoice(
            selectedIdentifier: preferences.selectedVoiceIdentifier,
            available: availableVoices
        )
    }

    func refreshAvailableVoices() {
        if let port = runtimeManager.currentPort {
            Task { @MainActor [weak self] in
                await self?.refreshVoicesFromServerIfNeeded(port: port, force: true)
            }
        } else if availableVoices.isEmpty {
            availableVoices = VoiceCatalog.defaultVoices
        }
    }

    private func refreshVoicesFromServerIfNeeded(port: UInt16, force: Bool = false) async {
        guard force || !hasRefreshedServerVoices else { return }
        hasRefreshedServerVoices = true
        let serverIDs = await chatClient.fetchServerVoices(port: port)
        let mapped = VoiceCatalog.voices(fromServerIDs: serverIDs)
        if !mapped.isEmpty {
            availableVoices = mapped
        }
    }

    func selectVoice(_ option: VoiceOption) {
        preferences.selectedVoiceIdentifier = option.id
        savePreferences()
    }

    func previewVoice(_ option: VoiceOption) {
        guard let bundle = ModelCatalog.activeModelBundle() else {
            bannerError = "Download Ecco Omni first to preview its voice."
            return
        }
        bannerError = nil
        let voiceID = option.id
        let sample = "Hi, I'm Ecco. Ready to help right here on your Mac."
        voiceController.speakChunks([sample], messageID: nil) { [runtimeManager, chatClient] chunk in
            let port = try await runtimeManager.ensureRunning(
                modelURL: bundle.modelURL,
                mmprojURL: bundle.mmprojURL
            )
            return try await chatClient.synthesizeSpeech(port: port, text: chunk, voice: voiceID)
        }
    }

    func previewSelectedVoice() {
        previewVoice(activeVoiceOption)
    }

    func toggleVoiceInput() {
        isVoiceModeActive = true
        if voiceController.isListening {
            voiceController.stopListening(commit: true)
            return
        }
        startVoiceListening()
    }

    func handleEccoOrbTap() {
        switch voiceController.phase {
        case .listening:
            voiceController.stopListening(commit: true)
        case .speaking:
            voiceController.stopSpeaking()
            startVoiceListening()
        case .transcribing, .thinking:
            if voiceController.isPreparingSpeech {
                voiceController.stopSpeaking()
            } else {
                stopGenerating()
            }
        case .idle:
            startVoiceListening()
        }
    }

    func exitVoiceMode() {
        cancelVoiceInput()
        voiceController.stopSpeaking()
        isVoiceModeActive = false
    }

    private func startVoiceListening() {
        if isGenerating {
            stopGenerating()
        }
        transcriptionTask?.cancel()
        transcriptionTask = nil
        voiceController.stopSpeaking()
        bannerError = nil
        bannerNotice = nil
        isVoiceModeActive = true
        draftBeforeListening = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        draftCapturedViaVoice = false
        voiceController.startListening(autoSend: preferences.voiceAutoSend)
    }

    func cancelVoiceInput() {
        transcriptionTask?.cancel()
        transcriptionTask = nil
        voiceController.cancelListening()
        draftText = draftBeforeListening
        draftBeforeListening = ""
        draftCapturedViaVoice = false
        if voiceController.phase == .transcribing {
            voiceController.phase = .idle
        }
    }

    func toggleSpeakMessage(_ message: ChatMessage) {
        if voiceController.isSpeaking && voiceController.speakingMessageID == message.id {
            voiceController.stopSpeaking()
            return
        }
        guard let bundle = ModelCatalog.activeModelBundle() else {
            bannerError = "Download Ecco Omni first to hear messages aloud."
            return
        }
        let spoken = SpeechTextFormatter.spokenText(from: message.content)
        let chunks = SpeechTextFormatter.splitIntoSpokenChunks(spoken, maxChunkLength: 170, firstChunkMaxLength: 95)
        guard !chunks.isEmpty else { return }

        let voiceID = activeVoiceOption.id
        voiceController.speakChunks(chunks, messageID: message.id) { [runtimeManager, chatClient] chunk in
            let port = try await runtimeManager.ensureRunning(
                modelURL: bundle.modelURL,
                mmprojURL: bundle.mmprojURL
            )
            return try await chatClient.synthesizeSpeech(port: port, text: chunk, voice: voiceID)
        }
    }

    func stopSpeaking() {
        voiceController.stopSpeaking()
    }

    func savePreferences() {
        do {
            try store.savePreferences(preferences)
        } catch {
            bannerError = "Could not save preferences: \(error.localizedDescription)"
        }
    }

    func startNewChat() {
        if voiceController.isListening {
            cancelVoiceInput()
        }
        voiceController.stopSpeaking()
        if isGenerating {
            stopGenerating()
        }
        if let current = activeConversation, current.messages.isEmpty {
            pendingDocuments.removeAll()
            pendingImages.removeAll()
            draftText = ""
            return
        }
        if let existingEmpty = conversations.first(where: { $0.scope == activeTab.scope && $0.messages.isEmpty }) {
            selectedConversationID = existingEmpty.id
            pendingDocuments.removeAll()
            pendingImages.removeAll()
            draftText = ""
            bannerError = nil
            return
        }
        if conversations.count >= maxConversations {
            pendingOldestChatTitleToDelete = oldestConversation?.title ?? "your oldest chat"
            showChatLimitAlert = true
            return
        }
        createAndSelectNewChat(pruningOldestIfNeeded: false)
    }

    func confirmStartNewChatAtLimit() {
        showChatLimitAlert = false
        pendingOldestChatTitleToDelete = ""
        createAndSelectNewChat(pruningOldestIfNeeded: true)
    }

    private func createAndSelectNewChat(pruningOldestIfNeeded: Bool) {
        if isGenerating {
            stopGenerating()
        }
        if pruningOldestIfNeeded {
            let targetKeep = max(0, maxConversations - 1)
            let toPrune = ConversationStore.oldestConversationsToPrune(from: conversations, maxCount: targetKeep)
            _ = removeConversations(toPrune, ensureFallbackChat: false)
            if !toPrune.isEmpty {
                if toPrune.count == 1 {
                    bannerNotice = "Deleted oldest chat \"\(toPrune[0].title)\" to stay within the \(maxConversations)-chat limit."
                } else {
                    bannerNotice = "Deleted \(toPrune.count) oldest chats to stay within the \(maxConversations)-chat limit."
                }
            }
        }
        let defaultTitle = activeTab == .mac ? "New Mac Chat" : "New Chat"
        let conv = ChatConversation(title: defaultTitle, scope: activeTab.scope)
        conversations.insert(conv, at: 0)
        selectedConversationID = conv.id
        pendingDocuments.removeAll()
        pendingImages.removeAll()
        draftText = ""
        bannerError = nil
    }

    func deleteConversation(id: UUID) {
        if selectedConversationID == id {
            if voiceController.isListening {
                cancelVoiceInput()
            }
            voiceController.stopSpeaking()
        }
        if isGenerating && selectedConversationID == id {
            stopGenerating()
        }
        try? store.deleteConversation(id: id)
        conversations.removeAll(where: { $0.id == id })
        if conversations.isEmpty {
            let defaultTitle = activeTab == .mac ? "New Mac Chat" : "New Chat"
            let fresh = ChatConversation(title: defaultTitle, scope: activeTab.scope)
            conversations = [fresh]
            selectedConversationID = fresh.id
        } else if selectedConversationID == id {
            selectedConversationID = conversations.first(where: { $0.scope == activeTab.scope })?.id
        }
    }

    func deleteOldestConversation() {
        guard conversations.count > 1, let oldest = oldestConversation else { return }
        let removed = removeConversations([oldest])
        if removed > 0 {
            bannerNotice = "Deleted oldest chat \"\(oldest.title)\"."
        }
    }

    func deleteOldestConversations(keepingLatest count: Int) {
        let keep = max(1, count)
        let toPrune = ConversationStore.oldestConversationsToPrune(from: conversations, maxCount: keep)
        let removed = removeConversations(toPrune)
        if removed > 0 {
            let noun = removed == 1 ? "chat" : "chats"
            bannerNotice = "Deleted \(removed) oldest \(noun), keeping your latest \(keep)."
        }
    }

    func deleteConversationsOlderThan(days: Int) {
        let cutoff = cutoffDate(daysAgo: days)
        let toDelete = conversations.filter { !$0.messages.isEmpty && $0.updatedAt < cutoff }
        let removed = removeConversations(toDelete)
        if removed > 0 {
            let noun = removed == 1 ? "chat" : "chats"
            bannerNotice = "Deleted \(removed) \(noun) older than \(days) days."
        } else {
            bannerNotice = "No chats older than \(days) days found."
        }
    }

    func deleteAllOtherConversations() {
        guard let activeID = selectedConversationID else { return }
        let toDelete = conversations.filter { $0.id != activeID }
        let removed = removeConversations(toDelete)
        if removed > 0 {
            let noun = removed == 1 ? "chat" : "chats"
            bannerNotice = "Deleted \(removed) other \(noun)."
        }
    }

    func deleteAllConversations() {
        if voiceController.isListening {
            cancelVoiceInput()
        }
        voiceController.stopSpeaking()
        if isGenerating {
            stopGenerating()
        }
        let all = conversations
        let removed = removeConversations(all, ensureFallbackChat: true)
        pendingDocuments.removeAll()
        pendingImages.removeAll()
        draftText = ""
        bannerError = nil
        if removed > 0 {
            bannerNotice = "Deleted all saved chats."
        }
    }

    private func cutoffDate(daysAgo days: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -days, to: Date())
            ?? Date().addingTimeInterval(TimeInterval(-days * 86_400))
    }

    @discardableResult
    private func removeConversations(_ toRemove: [ChatConversation], ensureFallbackChat: Bool = true) -> Int {
        guard !toRemove.isEmpty else { return 0 }
        let idsToRemove = Set(toRemove.map(\.id))
        if isGenerating, let selectedID = selectedConversationID, idsToRemove.contains(selectedID) {
            stopGenerating()
        }
        try? store.deleteConversations(ids: Array(idsToRemove))
        let before = conversations.count
        conversations.removeAll(where: { idsToRemove.contains($0.id) })
        let removed = before - conversations.count
        if ensureFallbackChat && conversations.isEmpty {
            let defaultTitle = activeTab == .mac ? "New Mac Chat" : "New Chat"
            let fresh = ChatConversation(title: defaultTitle, scope: activeTab.scope)
            conversations = [fresh]
            selectedConversationID = fresh.id
        } else if let selectedID = selectedConversationID, idsToRemove.contains(selectedID) {
            selectedConversationID = conversations.first(where: { $0.scope == activeTab.scope })?.id
        }
        return removed
    }

    func pickDocuments() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Attach"
        panel.message = "Choose an image, PDF, recipe, bill, or text document for Ecco"
        panel.allowedContentTypes = [.image, .pdf, .plainText, .rtf, .html, .commaSeparatedText, .json]

        if panel.runModal() == .OK {
            attachFiles(panel.urls)
        }
    }

    func attachFiles(_ urls: [URL]) {
        bannerError = nil
        for url in urls {
            do {
                if DocumentExtractor.isImageURL(url) {
                    let img = try DocumentExtractor.extractImage(from: url)
                    if !pendingImages.contains(where: { $0.fileName == img.fileName && $0.base64Data.count == img.base64Data.count }) {
                        pendingImages.append(img)
                    }
                } else {
                    let doc = try DocumentExtractor.extract(from: url)
                    if !pendingDocuments.contains(where: { $0.fileName == doc.fileName && $0.charCount == doc.charCount }) {
                        pendingDocuments.append(doc)
                    }
                }
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func removePendingDocument(id: UUID) {
        pendingDocuments.removeAll(where: { $0.id == id })
    }

    func removePendingImage(id: UUID) {
        pendingImages.removeAll(where: { $0.id == id })
    }

    func downloadOmniModel() {
        guard !isDownloadingModel else { return }
        let preset = ModelCatalog.omniPreset
        bannerError = nil
        isDownloadingModel = true
        downloadFraction = 0
        downloadStatusText = "Preparing download for \(preset.displayName)..."

        let needMain = !ModelCatalog.isMainModelInstalled(preset)
        let needMMProj = !ModelCatalog.isMMProjInstalled(preset) && preset.mmprojDownloadURL != nil

        Task {
            do {
                if needMain {
                    let dest = ModelCatalog.modelURL(for: preset)
                    _ = try await downloader.download(from: preset.downloadURL, to: dest) { [weak self] prog in
                        Task { @MainActor in
                            guard let self else { return }
                            let overall = needMMProj ? (prog.fractionCompleted * 0.68) : prog.fractionCompleted
                            self.downloadFraction = overall
                            let gotMB = Double(prog.downloadedBytes) / 1_048_576.0
                            if prog.totalBytes > 0 {
                                let totMB = Double(prog.totalBytes) / 1_048_576.0
                                let pct = Int((prog.fractionCompleted * 100).rounded())
                                self.downloadStatusText = String(format: "Downloading Ecco Omni (1/2) — %.0f / %.0f MB (%d%%)", gotMB, totMB, pct)
                            } else {
                                self.downloadStatusText = String(format: "Downloading Ecco Omni (1/2) — %.0f MB", gotMB)
                            }
                        }
                    }
                }

                if needMMProj, let mmURL = preset.mmprojDownloadURL, let mmDest = ModelCatalog.mmprojURL(for: preset) {
                    _ = try await downloader.download(from: mmURL, to: mmDest) { [weak self] prog in
                        Task { @MainActor in
                            guard let self else { return }
                            let base = needMain ? 0.68 : 0.0
                            let span = needMain ? 0.32 : 1.0
                            self.downloadFraction = base + (prog.fractionCompleted * span)
                            let gotMB = Double(prog.downloadedBytes) / 1_048_576.0
                            let stepLabel = needMain ? "(2/2)" : ""
                            if prog.totalBytes > 0 {
                                let totMB = Double(prog.totalBytes) / 1_048_576.0
                                let pct = Int((prog.fractionCompleted * 100).rounded())
                                self.downloadStatusText = String(format: "Downloading Voice & Vision %@ — %.0f / %.0f MB (%d%%)", stepLabel, gotMB, totMB, pct)
                            } else {
                                self.downloadStatusText = String(format: "Downloading Voice & Vision %@ — %.0f MB", stepLabel, gotMB)
                            }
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
                    bannerError = "Could not download Ecco Omni: \(error.localizedDescription)"
                }
            }
        }
    }

    func cancelDownload() {
        downloader.cancel()
        isDownloadingModel = false
        downloadStatusText = ""
    }

    func useStarterPrompt(_ prompt: String) {
        draftText = prompt
    }

    func sendQuickPrompt(_ prompt: String) {
        draftText = prompt
        sendCurrentMessage()
    }

    func stopGenerating() {
        transcriptionTask?.cancel()
        transcriptionTask = nil
        voiceController.stopSpeaking()
        if voiceController.phase == .transcribing || voiceController.phase == .thinking {
            voiceController.phase = .idle
        }
        generationTask?.cancel()
        generationTask = nil
        isGenerating = false
        isCheckingWeather = false
        runtimeStatusText = ""
    }

    func sendCurrentMessage(initiatedByVoice: Bool = false) {
        if voiceController.isListening {
            voiceController.cancelListening()
        }
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !pendingDocuments.isEmpty || !pendingImages.isEmpty else { return }
        guard !isGenerating else { return }

        let spokeThisTurn = initiatedByVoice || draftCapturedViaVoice || isVoiceModeActive
        draftCapturedViaVoice = false
        draftBeforeListening = ""

        let actualText: String
        if !trimmed.isEmpty {
            actualText = trimmed
        } else if !pendingImages.isEmpty && pendingDocuments.isEmpty {
            actualText = "What do you see in this image?"
        } else {
            actualText = "Please summarize what is in the attached document(s) in simple, clear bullet points."
        }
        let docsToSend = pendingDocuments
        let imagesToSend = pendingImages
        draftText = ""
        pendingDocuments.removeAll()
        pendingImages.removeAll()
        bannerError = nil

        guard let convID = ensureSelectedConversationID() else { return }

        let userMsg = ChatMessage(
            role: .user,
            content: actualText,
            documentNames: docsToSend.map(\.fileName),
            imageNames: imagesToSend.map(\.fileName)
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
                documents: docsToSend,
                images: imagesToSend,
                initiatedByVoice: spokeThisTurn
            )
        }
    }

    private func recentLocation(from history: [ChatMessage]) -> String? {
        for msg in history.reversed() {
            if let tripDest = msg.trip?.destinationName, !tripDest.isEmpty {
                return tripDest
            }
            if let placeLoc = msg.places?.locationName, !placeLoc.isEmpty {
                return placeLoc
            }
            if let weatherLoc = msg.weather?.locationName, !weatherLoc.isEmpty {
                return weatherLoc
            }
        }
        return nil
    }

    private func fetchAndAttachWeather(
        for city: String,
        conversationID: UUID,
        assistantMessageID: UUID
    ) async -> WeatherSnapshot? {
        isCheckingWeather = true
        defer { isCheckingWeather = false }
        runtimeStatusText = "Checking weather for \(city)..."
        if let fetched = try? await WeatherService.fetchWeather(for: city) {
            updateAssistantMessage(
                conversationID: conversationID,
                messageID: assistantMessageID,
                content: "",
                weather: fetched
            )
            return fetched
        }
        return nil
    }

    private func runAssistantTurn(
        conversationID: UUID,
        assistantMessageID: UUID,
        history: [ChatMessage],
        userText: String,
        documents: [AttachedDocument],
        images: [AttachedImage],
        initiatedByVoice: Bool
    ) async {
        defer {
            isGenerating = false
            isCheckingWeather = false
            runtimeStatusText = ""
            generationTask = nil
        }

        do {
            let shouldSpeakReply: Bool
            switch preferences.voiceReplyMode {
            case .always:
                shouldSpeakReply = true
            case .whenSpeaking:
                shouldSpeakReply = initiatedByVoice
            case .off:
                shouldSpeakReply = false
            }

            if shouldSpeakReply || isVoiceModeActive {
                voiceController.stopSpeaking()
                voiceController.phase = .thinking
            }

            let scope = conversation(for: conversationID)?.scope ?? activeTab.scope
            let isMacMode = (scope == .mac)
            let recentLoc = recentLocation(from: history)
            let lastAssistantHadWeather = history.last(where: { $0.role == .assistant })?.weather != nil

            var weatherSnapshot: WeatherSnapshot? = nil
            var tripSnapshot: TripSnapshot? = nil
            var placesSnapshot: PlacesSnapshot? = nil
            var stockSnapshot: StockSnapshot? = nil
            var webResults: [WebSearchResult] = []
            var webSearchQuery: String? = nil
            var matchedArticles: [MacHelpArticle] = []
            var macHelpRefs: [MacHelpReference]? = nil

            if isMacMode {
                if !MacManualService.shouldConsultManual(for: userText, hasAttachedDocuments: !documents.isEmpty),
                   let city = WeatherService.extractWeatherQuery(
                       from: userText,
                       defaultCity: preferences.homeCity,
                       recentLocation: recentLoc,
                       previousTurnHadWeather: lastAssistantHadWeather
                   ) {
                    weatherSnapshot = await fetchAndAttachWeather(
                        for: city,
                        conversationID: conversationID,
                        assistantMessageID: assistantMessageID
                    )
                } else {
                    runtimeStatusText = "Checking your Mac's User Guide..."
                    let searchResult = await Task.detached(priority: .userInitiated) { [macManualService] in
                        let matches = macManualService.search(query: userText, limit: 3)
                        let status = macManualService.status()
                        return (matches, status)
                    }.value
                    matchedArticles = searchResult.0
                    if searchResult.1.articleCount > 0 || !macManualStatus.isAvailable {
                        macManualStatus = searchResult.1
                    }
                    if !matchedArticles.isEmpty {
                        let refs = matchedArticles.map(\.reference)
                        macHelpRefs = refs
                        updateAssistantMessage(
                            conversationID: conversationID,
                            messageID: assistantMessageID,
                            content: "",
                            macHelpReferences: refs
                        )
                    } else if preferences.webSearchEnabled,
                              let searchQuery = WebSearchService.extractSearchQuery(from: userText, hasAttachedDocuments: !documents.isEmpty) {
                        runtimeStatusText = "Searching the web..."
                        if let results = try? await WebSearchService.search(query: searchQuery, limit: 5), !results.isEmpty {
                            webResults = results
                            webSearchQuery = searchQuery
                            updateAssistantMessage(
                                conversationID: conversationID,
                                messageID: assistantMessageID,
                                content: "",
                                webSources: results
                            )
                        }
                    }
                }
            } else if let city = WeatherService.extractWeatherQuery(
                from: userText,
                defaultCity: preferences.homeCity,
                recentLocation: recentLoc,
                previousTurnHadWeather: lastAssistantHadWeather
            ) {
                weatherSnapshot = await fetchAndAttachWeather(
                    for: city,
                    conversationID: conversationID,
                    assistantMessageID: assistantMessageID
                )
            } else if let tripQuery = TripService.extractTripQuery(from: userText, defaultOrigin: preferences.homeCity) {
                runtimeStatusText = "Checking route from \(tripQuery.origin) to \(tripQuery.destination)..."
                if let fetchedTrip = try? await TripService.planTrip(origin: tripQuery.origin, destination: tripQuery.destination) {
                    tripSnapshot = fetchedTrip
                    updateAssistantMessage(
                        conversationID: conversationID,
                        messageID: assistantMessageID,
                        content: "",
                        trip: fetchedTrip
                    )
                    if let destCoord = fetchedTrip.destinationCoordinate {
                        let diningTerm = PlaceService.extractCuisineOrVenueTerm(from: userText) ?? "restaurants"
                        runtimeStatusText = "Finding verified dining spots in \(fetchedTrip.destinationName)..."
                        if let destPlaces = await PlaceService.searchPlacesNear(
                            query: diningTerm,
                            locationName: fetchedTrip.destinationName,
                            latitude: destCoord.latitude,
                            longitude: destCoord.longitude,
                            isRegion: fetchedTrip.destinationIsRegion,
                            limit: 6
                        ) {
                            placesSnapshot = destPlaces
                            updateAssistantMessage(
                                conversationID: conversationID,
                                messageID: assistantMessageID,
                                content: "",
                                trip: fetchedTrip,
                                places: destPlaces
                            )
                        }
                    }
                }
            } else if let placeQuery = PlaceService.extractPlaceQuery(
                from: userText,
                defaultLocation: preferences.homeCity,
                recentLocation: recentLocation(from: history),
                hasAttachedDocuments: !documents.isEmpty
            ) {
                runtimeStatusText = "Finding verified places in \(placeQuery.location)..."
                if let fetchedPlaces = try? await PlaceService.searchPlaces(for: placeQuery, limit: 6),
                   !fetchedPlaces.places.isEmpty {
                    placesSnapshot = fetchedPlaces
                    updateAssistantMessage(
                        conversationID: conversationID,
                        messageID: assistantMessageID,
                        content: "",
                        places: fetchedPlaces
                    )
                } else if preferences.webSearchEnabled {
                    runtimeStatusText = "Searching the web for \(placeQuery.searchTerm)..."
                    let fallbackQuery = "\(placeQuery.searchTerm) in \(placeQuery.location)"
                    if let results = try? await WebSearchService.search(query: fallbackQuery, limit: 5), !results.isEmpty {
                        webResults = results
                        webSearchQuery = fallbackQuery
                        updateAssistantMessage(
                            conversationID: conversationID,
                            messageID: assistantMessageID,
                            content: "",
                            webSources: results
                        )
                    }
                }
            } else if let stockQuery = StockService.extractStockQuery(from: userText) {
                runtimeStatusText = "Checking quote for \(stockQuery)..."
                if let fetchedStock = try? await StockService.fetchQuote(for: stockQuery) {
                    stockSnapshot = fetchedStock
                    if preferences.webSearchEnabled && StockService.shouldSupplementWithWebSearch(for: userText) {
                        runtimeStatusText = "Searching recent news for \(fetchedStock.symbol)..."
                        let newsQuery = "\(fetchedStock.companyName) \(fetchedStock.symbol) stock news"
                        if let results = try? await WebSearchService.search(query: newsQuery, limit: 4), !results.isEmpty {
                            webResults = results
                            webSearchQuery = newsQuery
                        }
                    }
                    updateAssistantMessage(
                        conversationID: conversationID,
                        messageID: assistantMessageID,
                        content: "",
                        stock: fetchedStock,
                        webSources: webResults.isEmpty ? nil : webResults
                    )
                } else if preferences.webSearchEnabled {
                    runtimeStatusText = "Searching the web for \(stockQuery)..."
                    if let results = try? await WebSearchService.search(query: userText, limit: 4), !results.isEmpty {
                        webResults = results
                        webSearchQuery = userText
                        updateAssistantMessage(
                            conversationID: conversationID,
                            messageID: assistantMessageID,
                            content: "",
                            webSources: results
                        )
                    }
                }
            } else if preferences.webSearchEnabled,
                      let searchQuery = WebSearchService.extractSearchQuery(from: userText, hasAttachedDocuments: !documents.isEmpty) {
                runtimeStatusText = "Searching the web..."
                if let results = try? await WebSearchService.search(query: searchQuery, limit: 5), !results.isEmpty {
                    webResults = results
                    webSearchQuery = searchQuery
                    updateAssistantMessage(
                        conversationID: conversationID,
                        messageID: assistantMessageID,
                        content: "",
                        webSources: results
                    )
                }
            }

            guard let bundle = ModelCatalog.activeModelBundle() else {
                throw RuntimeError.launchFailed("Ecco Omni is not installed yet.")
            }

            runtimeStatusText = isMacMode ? "Starting Ecco on your Mac..." : "Starting Ecco Omni..."
            let port = try await runtimeManager.ensureRunning(
                modelURL: bundle.modelURL,
                mmprojURL: bundle.mmprojURL
            )
            await refreshVoicesFromServerIfNeeded(port: port)
            runtimeStatusText = "Thinking..."

            let finalWebSources = webResults.isEmpty ? nil : webResults
            var effectiveContextBudget = runtimeManager.currentContextLength
            var finalReply = ""
            for attempt in 0..<3 {
                let payloadMessages = PromptComposer.buildMultimodalMessages(
                    history: history,
                    latestUserText: userText,
                    preferences: preferences,
                    weather: weatherSnapshot,
                    documents: documents,
                    images: images,
                    macHelpArticles: matchedArticles,
                    trip: tripSnapshot,
                    stock: stockSnapshot,
                    webSearchQuery: webSearchQuery,
                    webResults: webResults,
                    places: placesSnapshot,
                    includeMacContext: isMacMode && weatherSnapshot == nil,
                    maxContextTokens: effectiveContextBudget
                )

                do {
                    finalReply = try await chatClient.streamCompletion(
                        port: port,
                        payloadMessages: payloadMessages,
                        temperature: 0.25
                    ) { [weak self] partial in
                        guard let self else { return }
                        self.updateAssistantMessage(
                            conversationID: conversationID,
                            messageID: assistantMessageID,
                            content: partial,
                            weather: weatherSnapshot,
                            macHelpReferences: macHelpRefs,
                            trip: tripSnapshot,
                            stock: stockSnapshot,
                            webSources: finalWebSources,
                            places: placesSnapshot
                        )
                    }
                    break
                } catch ChatClientError.contextLengthExceeded(let promptTokens, let contextTokens) where attempt < 2 {
                    effectiveContextBudget = PromptComposer.retryContextBudget(
                        currentBudget: effectiveContextBudget,
                        reportedPromptTokens: promptTokens,
                        reportedContextTokens: contextTokens
                    )
                    runtimeStatusText = "Trimming long document to fit..."
                }
            }

            var finalTextToSpeak = finalReply
            if finalReply.isEmpty {
                let fallback: String
                if let weather = weatherSnapshot {
                    fallback = "Here is the current forecast for \(weather.locationName)."
                } else if let trip = tripSnapshot {
                    fallback = "Here is the route overview from \(trip.originName) to \(trip.destinationName)."
                } else if let places = placesSnapshot {
                    fallback = "Here are verified places near \(places.locationName) from \(places.source)."
                } else if let stock = stockSnapshot {
                    fallback = "Here is the latest quote for \(stock.companyName) (\(stock.symbol)): \(stock.formattedPrice)."
                } else {
                    fallback = "I'm ready whenever you'd like to ask another question."
                }
                finalTextToSpeak = fallback
                updateAssistantMessage(
                    conversationID: conversationID,
                    messageID: assistantMessageID,
                    content: fallback,
                    weather: weatherSnapshot,
                    macHelpReferences: macHelpRefs,
                    trip: tripSnapshot,
                    stock: stockSnapshot,
                    webSources: finalWebSources,
                    places: placesSnapshot
                )
            }
            persistConversation(id: conversationID)

            if shouldSpeakReply {
                let chunks: [String]
                if preferences.voiceVerboseMode {
                    let spoken = SpeechTextFormatter.spokenText(from: finalTextToSpeak)
                    chunks = SpeechTextFormatter.splitIntoSpokenChunks(spoken, maxChunkLength: 170, firstChunkMaxLength: 95)
                } else if ChatClient.shouldGenerateLLMSummary(for: finalTextToSpeak) {
                    runtimeStatusText = "Summarizing for voice..."
                    let llmSummary = (try? await chatClient.generateSpokenSummary(
                        port: port,
                        userQuestion: userText,
                        assistantReply: finalTextToSpeak
                    )) ?? ""
                    try Task.checkCancellation()
                    runtimeStatusText = ""
                    let chosen = llmSummary.isEmpty
                        ? SpeechTextFormatter.spokenSummary(from: finalTextToSpeak)
                        : llmSummary
                    chunks = SpeechTextFormatter.splitIntoSpokenChunks(chosen, maxChunkLength: 170, firstChunkMaxLength: 95)
                } else {
                    let direct = SpeechTextFormatter.spokenText(from: finalTextToSpeak)
                    chunks = SpeechTextFormatter.splitIntoSpokenChunks(direct, maxChunkLength: 170, firstChunkMaxLength: 95)
                }
                if chunks.isEmpty {
                    if voiceController.phase == .thinking {
                        voiceController.phase = .idle
                    }
                } else {
                    let selectedVoiceID = activeVoiceOption.id
                    voiceController.speakChunks(chunks, messageID: assistantMessageID) { [runtimeManager, chatClient] chunk in
                        let activePort = try await runtimeManager.ensureRunning(
                            modelURL: bundle.modelURL,
                            mmprojURL: bundle.mmprojURL
                        )
                        return try await chatClient.synthesizeSpeech(
                            port: activePort,
                            text: chunk,
                            voice: selectedVoiceID
                        )
                    }
                }
            } else if voiceController.phase == .thinking {
                voiceController.phase = .idle
            }
        } catch is CancellationError {
            if voiceController.phase == .thinking {
                voiceController.phase = .idle
            }
            persistConversation(id: conversationID)
        } catch {
            if voiceController.phase == .thinking {
                voiceController.phase = .idle
            }
            bannerError = error.localizedDescription
            updateAssistantMessage(
                conversationID: conversationID,
                messageID: assistantMessageID,
                content: "I ran into a problem: \(error.localizedDescription)"
            )
            persistConversation(id: conversationID)
        }
    }

    private func ensureSelectedConversationID() -> UUID? {
        if let id = selectedConversationID,
           conversations.contains(where: { $0.id == id && $0.scope == activeTab.scope }) {
            return id
        }
        if let existingEmpty = conversations.first(where: { $0.scope == activeTab.scope && $0.messages.isEmpty }) {
            selectedConversationID = existingEmpty.id
            return existingEmpty.id
        }
        if conversations.count >= maxConversations {
            let toPrune = ConversationStore.oldestConversationsToPrune(from: conversations, maxCount: max(0, maxConversations - 1))
            _ = removeConversations(toPrune, ensureFallbackChat: false)
        }
        let defaultTitle = activeTab == .mac ? "New Mac Chat" : "New Chat"
        let fresh = ChatConversation(title: defaultTitle, scope: activeTab.scope)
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
        if let text = userText,
           (conversations[idx].title == "New Chat" || conversations[idx].title == "New Mac Chat") {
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
        weather: WeatherSnapshot? = nil,
        macHelpReferences: [MacHelpReference]? = nil,
        trip: TripSnapshot? = nil,
        stock: StockSnapshot? = nil,
        webSources: [WebSearchResult]? = nil,
        places: PlacesSnapshot? = nil
    ) {
        guard let cIdx = conversations.firstIndex(where: { $0.id == conversationID }),
              let mIdx = conversations[cIdx].messages.firstIndex(where: { $0.id == messageID }) else { return }
        conversations[cIdx].messages[mIdx].content = content
        if let weather {
            conversations[cIdx].messages[mIdx].weather = weather
        }
        if let macHelpReferences {
            conversations[cIdx].messages[mIdx].macHelpReferences = macHelpReferences
        }
        if let trip {
            conversations[cIdx].messages[mIdx].trip = trip
        }
        if let stock {
            conversations[cIdx].messages[mIdx].stock = stock
        }
        if let webSources {
            conversations[cIdx].messages[mIdx].webSources = webSources
        }
        if let places {
            conversations[cIdx].messages[mIdx].places = places
        }
        conversations[cIdx].updatedAt = Date()
    }

    private func persistConversation(id: UUID) {
        guard let conv = conversation(for: id), !conv.messages.isEmpty else { return }
        let pruned = (try? store.saveConversation(conv, maxCount: maxConversations)) ?? []
        if !pruned.isEmpty {
            let prunedIDs = Set(pruned.map(\.id))
            conversations.removeAll(where: { prunedIDs.contains($0.id) })
            if let selectedID = selectedConversationID, prunedIDs.contains(selectedID) {
                selectedConversationID = conversations.first(where: { $0.scope == activeTab.scope })?.id
            }
        }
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
