import AppKit
import EccoCore
import SwiftUI
import UniformTypeIdentifiers

struct ChatView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.eccoTheme) private var theme
    @State private var isDropTargeted: Bool = false
    @FocusState private var isComposerFocused: Bool

    private var messages: [ChatMessage] {
        viewModel.activeConversation?.messages ?? []
    }

    private var headerTitle: String {
        if messages.isEmpty {
            return viewModel.activeTab == .mac ? "Mac Guide" : "Ecco Companion"
        }
        let title = viewModel.activeConversation?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty {
            return title
        }
        return viewModel.activeTab == .mac ? "Mac Guide" : "Ecco Companion"
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                headerBar
                AzulejoTileBorder()

                if let err = viewModel.bannerError {
                    BannerErrorBar(
                        error: err,
                        viewModel: viewModel,
                        voiceController: viewModel.voiceController
                    )
                }

                if let notice = viewModel.bannerNotice {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundColor(theme.tertiary)
                        Text(notice)
                            .font(EccoTypography.bodySm)
                            .foregroundColor(theme.onTertiaryContainer)
                            .lineLimit(2)
                        Spacer()
                        Button("Dismiss") {
                            viewModel.bannerNotice = nil
                        }
                        .buttonStyle(.borderless)
                        .font(EccoTypography.bodySm.weight(.semibold))
                        .foregroundColor(theme.onTertiaryContainer)
                    }
                    .padding(.horizontal, EccoSpacing.pageMargin)
                    .padding(.vertical, 9)
                    .background(theme.tertiaryContainer)
                }

                if messages.isEmpty {
                    if viewModel.activeTab == .mac {
                        MacGuideHomeView(viewModel: viewModel)
                    } else {
                        WelcomeHomeView(viewModel: viewModel)
                    }
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 16) {
                                ForEach(messages) { msg in
                                    MessageBubbleView(
                                        message: msg,
                                        isStreamingThis: viewModel.isGenerating && msg.id == messages.last?.id && msg.role == .assistant,
                                        viewModel: viewModel
                                    )
                                    .id(msg.id)
                                }
                            }
                            .padding(.horizontal, EccoSpacing.pageMargin)
                            .padding(.vertical, 18)
                            .frame(maxWidth: 820)
                            .frame(maxWidth: .infinity)
                        }
                        .background(theme.surface)
                        .onChange(of: messages.count) { _ in
                            if let lastID = messages.last?.id {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    proxy.scrollTo(lastID, anchor: .bottom)
                                }
                            }
                        }
                        .onChange(of: messages.last?.content ?? "") { _ in
                            if let lastID = messages.last?.id {
                                proxy.scrollTo(lastID, anchor: .bottom)
                            }
                        }
                    }
                }

                Rectangle()
                    .fill(theme.outlineVariant)
                    .frame(height: 1)

                composerBar
                    .background(theme.surface)
            }
            .background(theme.surface)

            if isDropTargeted {
                RoundedRectangle(cornerRadius: EccoRadius.lg)
                    .strokeBorder(style: StrokeStyle(lineWidth: 2.5, dash: [8]))
                    .foregroundColor(theme.primary)
                    .background(theme.surfaceContainerLowest.opacity(0.94).cornerRadius(EccoRadius.lg))
                    .overlay(
                        VStack(spacing: 12) {
                            Image(systemName: "doc.badge.plus")
                                .font(.system(size: 42))
                                .foregroundColor(theme.primary)
                            Text("Drop a photo, PDF, or document for Ecco")
                                .font(EccoTypography.headlineMd)
                                .foregroundColor(theme.onSurface)
                        }
                    )
                    .padding(14)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Text(headerTitle)
                .font(EccoTypography.titleMd)
                .foregroundColor(theme.onSurface)
                .lineLimit(1)

            Spacer(minLength: 12)

            if viewModel.activeTab == .mac {
                Label("Mac Guide", systemImage: "command.square.fill")
                    .font(EccoTypography.labelMd)
                    .foregroundColor(theme.onSecondaryContainer)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(theme.secondaryContainer)
                    .clipShape(Capsule())
            }

            AzulejoPrivacyPill(text: "Private · On This Mac")

            VoiceHeaderControl(viewModel: viewModel, voiceController: viewModel.voiceController)

            Text(viewModel.activeModelDisplayName)
                .font(EccoTypography.labelMd)
                .foregroundColor(theme.onSurfaceVariant)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(theme.surfaceContainer)
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(theme.outlineVariant, lineWidth: 1)
                )
        }
        .padding(.horizontal, EccoSpacing.pageMargin)
        .padding(.vertical, 12)
        .background(theme.surface)
    }

    private var composerBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !viewModel.runtimeStatusText.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                        .scaleEffect(0.65)
                        .frame(width: 14, height: 14)
                    Text(viewModel.runtimeStatusText)
                        .font(EccoTypography.bodySm)
                        .foregroundColor(theme.onSurfaceVariant)
                }
            }

            if !viewModel.pendingImages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(viewModel.pendingImages) { img in
                            HStack(spacing: 6) {
                                if let data = Data(base64Encoded: img.base64Data),
                                   let nsImage = NSImage(data: data) {
                                    Image(nsImage: nsImage)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                        .frame(width: 28, height: 28)
                                        .cornerRadius(EccoRadius.sm)
                                        .clipped()
                                } else {
                                    Image(systemName: "photo.fill")
                                        .foregroundColor(theme.primary)
                                }
                                Text(img.fileName)
                                    .font(EccoTypography.bodySm.weight(.medium))
                                    .foregroundColor(theme.onSurface)
                                    .lineLimit(1)
                                Button {
                                    viewModel.removePendingImage(id: img.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundColor(theme.outline)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(theme.surfaceContainer)
                            .cornerRadius(EccoRadius.regular)
                            .overlay(
                                RoundedRectangle(cornerRadius: EccoRadius.regular)
                                    .stroke(theme.outlineVariant, lineWidth: 1)
                            )
                        }
                    }
                }
            }

            if !viewModel.pendingDocuments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(viewModel.pendingDocuments) { doc in
                            HStack(spacing: 6) {
                                Image(systemName: "doc.text.fill")
                                    .foregroundColor(theme.primary)
                                Text(doc.fileName)
                                    .font(EccoTypography.bodySm.weight(.medium))
                                    .foregroundColor(theme.onSurface)
                                if let pages = doc.pageCount {
                                    Text("(\(pages)p)")
                                        .font(EccoTypography.labelMd)
                                        .foregroundColor(theme.onSurfaceVariant)
                                }
                                Button {
                                    viewModel.removePendingDocument(id: doc.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundColor(theme.outline)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(theme.surfaceContainer)
                            .cornerRadius(EccoRadius.regular)
                            .overlay(
                                RoundedRectangle(cornerRadius: EccoRadius.regular)
                                    .stroke(theme.outlineVariant, lineWidth: 1)
                            )
                        }
                    }
                }
            }

            EccoVoiceStageView(viewModel: viewModel, voiceController: viewModel.voiceController)

            HStack(alignment: .bottom, spacing: 10) {
                Button {
                    viewModel.pickDocuments()
                } label: {
                    Label("Attach File", systemImage: "paperclip")
                }
                .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                .help("Attach an image, PDF, or document")

                TextField(
                    viewModel.activeTab == .mac
                        ? "Ask anything about your Mac, shortcuts, or System Settings..."
                        : "Ask Ecco, drop a photo or file, or click Talk...",
                    text: $viewModel.draftText,
                    axis: .vertical
                )
                    .textFieldStyle(.plain)
                    .font(EccoTypography.bodyMd)
                    .foregroundColor(theme.onSurface)
                    .lineLimit(1...6)
                    .focused($isComposerFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(theme.surfaceContainerLowest)
                    .cornerRadius(EccoRadius.md)
                    .overlay(
                        RoundedRectangle(cornerRadius: EccoRadius.md)
                            .stroke(isComposerFocused ? theme.primary : theme.outlineVariant, lineWidth: isComposerFocused ? 1.5 : 1)
                    )
                    .animation(EccoMotion.stateChange, value: isComposerFocused)
                    .onSubmit {
                        viewModel.sendCurrentMessage()
                    }

                VoiceTalkButton(viewModel: viewModel, voiceController: viewModel.voiceController)

                if viewModel.isGenerating {
                    Button {
                        viewModel.stopGenerating()
                    } label: {
                        Label("Stop", systemImage: "stop.circle.fill")
                    }
                    .buttonStyle(AzulejoDestructiveButtonStyle(compact: true))
                } else {
                    Button {
                        viewModel.sendCurrentMessage()
                    } label: {
                        Label("Send", systemImage: "arrow.up.circle.fill")
                    }
                    .buttonStyle(AzulejoPrimaryButtonStyle(compact: true))
                    .disabled(
                        viewModel.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            && viewModel.pendingDocuments.isEmpty
                            && viewModel.pendingImages.isEmpty
                    )
                    .help("Send message")
                }
            }
        }
        .padding(.horizontal, EccoSpacing.pageMargin)
        .padding(.vertical, 12)
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    url = item as? URL
                }
                guard let fileURL = url else { return }
                Task { @MainActor in
                    viewModel.attachFiles([fileURL])
                }
            }
        }
        return accepted
    }
}

private struct MessageBubbleView: View {
    let message: ChatMessage
    let isStreamingThis: Bool
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.eccoTheme) private var theme
    @State private var copied: Bool = false

    var body: some View {
        HStack {
            if message.role == .user {
                Spacer(minLength: 60)
                VStack(alignment: .trailing, spacing: 6) {
                    if !message.imageNames.isEmpty || !message.documentNames.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(message.imageNames, id: \.self) { name in
                                HStack(spacing: 5) {
                                    Image(systemName: "photo.fill")
                                        .foregroundColor(theme.secondary)
                                    Text(name)
                                        .foregroundColor(theme.onSurface)
                                }
                                .font(EccoTypography.bodySm)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(theme.surfaceVariant)
                                .cornerRadius(EccoRadius.sm)
                            }
                            ForEach(message.documentNames, id: \.self) { name in
                                HStack(spacing: 5) {
                                    Image(systemName: "doc.text.fill")
                                        .foregroundColor(theme.primary)
                                    Text(name)
                                        .foregroundColor(theme.onSurface)
                                }
                                .font(EccoTypography.bodySm)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(theme.surfaceVariant)
                                .cornerRadius(EccoRadius.sm)
                            }
                        }
                    }
                    Text(message.content)
                        .font(EccoTypography.bodyMd)
                        .foregroundColor(theme.userBubbleForeground)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(theme.userBubbleBackground)
                        .cornerRadius(EccoRadius.md)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if let weather = message.weather {
                        WeatherCardView(weather: weather)
                    }

                    if let trip = message.trip {
                        TripCardView(trip: trip)
                    }

                    if let places = message.places, !places.places.isEmpty {
                        PlacesCardView(snapshot: places, showMap: message.trip == nil)
                    }

                    if let stock = message.stock {
                        StockCardView(stock: stock)
                    }

                    if let webSources = message.webSources, !webSources.isEmpty {
                        WebSourcesView(sources: webSources)
                    }

                    if let helpRefs = message.macHelpReferences, !helpRefs.isEmpty {
                        MacHelpReferencesView(references: helpRefs)
                    }

                    if message.content.isEmpty && isStreamingThis {
                        HStack(spacing: 8) {
                            ProgressView()
                                .scaleEffect(0.75)
                            Text("Ecco is writing...")
                                .font(EccoTypography.bodySm)
                                .foregroundColor(theme.onSurfaceVariant)
                        }
                        .padding(14)
                        .azulejoCard(cornerRadius: EccoRadius.md)
                    } else if !message.content.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            MarkdownResponseView(
                                markdown: message.content,
                                isStreaming: isStreamingThis
                            )
                            .textSelection(.enabled)

                            if !isStreamingThis {
                                HStack(spacing: 14) {
                                    Spacer()
                                    VoiceSpeakButton(
                                        message: message,
                                        viewModel: viewModel,
                                        voiceController: viewModel.voiceController
                                    )
                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(message.content, forType: .string)
                                        copied = true
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                            copied = false
                                        }
                                    } label: {
                                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                                            .font(EccoTypography.labelMd)
                                            .foregroundColor(copied ? theme.secondary : theme.onSurfaceVariant)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(14)
                        .azulejoCard(cornerRadius: EccoRadius.md)
                        .shadow(
                            color: theme.shadow.opacity(theme.isDark ? 0.25 : 0.04),
                            radius: 6,
                            x: 0,
                            y: 2
                        )
                    }
                }
                Spacer(minLength: 40)
            }
        }
    }
}

private struct MacHelpReferencesView: View {
    let references: [MacHelpReference]
    @Environment(\.eccoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "book.closed.fill")
                    .font(.caption)
                    .foregroundColor(theme.secondary)
                Text("From Your Mac's Built-in Guide")
                    .font(EccoTypography.bodySm.weight(.semibold))
                    .foregroundColor(theme.onSurfaceVariant)
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(references) { ref in
                    HStack(alignment: .center, spacing: 8) {
                        Text(ref.title)
                            .font(EccoTypography.bodySm.weight(.medium))
                            .foregroundColor(theme.onSurface)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(ref.bookName)
                            .font(EccoTypography.labelMd)
                            .foregroundColor(theme.onSecondaryContainer)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(theme.secondaryContainer)
                            .cornerRadius(EccoRadius.sm)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .azulejoCard(cornerRadius: EccoRadius.md)
    }
}

private struct BannerErrorBar: View {
    let error: String
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var voiceController: VoiceController
    @Environment(\.eccoTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(theme.error)
            Text(error)
                .font(EccoTypography.bodySm)
                .foregroundColor(theme.onErrorContainer)
                .lineLimit(2)
            Spacer()
            if voiceController.permissionErrorNeedsSettings {
                Button("Open Settings") {
                    voiceController.openPrivacySettings()
                }
                .buttonStyle(.borderless)
                .font(EccoTypography.bodySm.weight(.semibold))
                .foregroundColor(theme.onErrorContainer)
            }
            Button("Dismiss") {
                viewModel.bannerError = nil
            }
            .buttonStyle(.borderless)
            .font(EccoTypography.bodySm.weight(.semibold))
            .foregroundColor(theme.onErrorContainer)
        }
        .padding(.horizontal, EccoSpacing.pageMargin)
        .padding(.vertical, 9)
        .background(theme.errorContainer)
    }
}

private struct VoiceHeaderControl: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var voiceController: VoiceController
    @Environment(\.eccoTheme) private var theme
    @State private var showPopover: Bool = false

    private var pillLabel: String {
        if viewModel.preferences.voiceReplyMode == .off {
            return "Voice Off"
        }
        return viewModel.activeVoiceOption.name
    }

    var body: some View {
        HStack(spacing: 8) {
            if voiceController.isSpeaking {
                Button {
                    viewModel.stopSpeaking()
                } label: {
                    Label("Stop Speaking", systemImage: "speaker.wave.2.fill")
                        .font(EccoTypography.labelMd)
                        .foregroundColor(theme.onPrimaryContainer)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(theme.primaryContainer)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Stop voice playback")
            }

            Button {
                viewModel.refreshAvailableVoices()
                showPopover.toggle()
            } label: {
                Label(
                    pillLabel,
                    systemImage: viewModel.preferences.voiceReplyMode == .off ? "speaker.slash" : "speaker.wave.2"
                )
                .font(EccoTypography.labelMd)
                .foregroundColor(viewModel.preferences.voiceReplyMode == .off ? theme.onSurfaceVariant : theme.onSecondaryContainer)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(viewModel.preferences.voiceReplyMode == .off ? theme.surfaceContainer : theme.secondaryContainer)
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(theme.outlineVariant, lineWidth: viewModel.preferences.voiceReplyMode == .off ? 1 : 0)
                )
            }
            .buttonStyle(.plain)
            .help("Voice input and reply options")
            .popover(isPresented: $showPopover, arrowEdge: .bottom) {
                voicePopoverContent
            }
        }
    }

    private var voicePopoverContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Voice Options")
                .font(EccoTypography.titleMd)
                .foregroundColor(theme.onSurface)

            VStack(alignment: .leading, spacing: 6) {
                Text("Reply with Voice")
                    .font(EccoTypography.bodySm.weight(.semibold))
                    .foregroundColor(theme.onSurface)

                Picker("Reply with Voice", selection: $viewModel.preferences.voiceReplyMode) {
                    ForEach(VoiceReplyMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: viewModel.preferences.voiceReplyMode) { _ in
                    viewModel.savePreferences()
                }
            }

            if viewModel.hasMultipleVoices {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Voice")
                        .font(EccoTypography.bodySm.weight(.semibold))
                        .foregroundColor(theme.onSurface)

                    HStack(spacing: 8) {
                        Picker(
                            "Voice",
                            selection: Binding(
                                get: { viewModel.activeVoiceOption.id },
                                set: { newID in
                                    if let match = viewModel.availableVoices.first(where: { $0.id == newID }) {
                                        viewModel.selectVoice(match)
                                    }
                                }
                            )
                        ) {
                            ForEach(viewModel.availableVoices) { voice in
                                Text(voice.displayName).tag(voice.id)
                            }
                        }
                        .labelsHidden()

                        Button {
                            viewModel.previewSelectedVoice()
                        } label: {
                            Label("Preview", systemImage: "play.fill")
                        }
                        .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                    }
                }
            }

            Toggle("Auto-send when I pause", isOn: $viewModel.preferences.voiceAutoSend)
                .font(EccoTypography.bodySm.weight(.medium))
                .foregroundColor(theme.onSurface)
                .onChange(of: viewModel.preferences.voiceAutoSend) { _ in
                    viewModel.savePreferences()
                }

            Toggle("Verbose voice (read full replies)", isOn: $viewModel.preferences.voiceVerboseMode)
                .font(EccoTypography.bodySm.weight(.medium))
                .foregroundColor(theme.onSurface)
                .onChange(of: viewModel.preferences.voiceVerboseMode) { _ in
                    viewModel.savePreferences()
                }

            Text("Off speaks a brief summary; click Read All on any reply to hear everything.")
                .font(EccoTypography.labelMd)
                .foregroundColor(theme.onSurfaceVariant)

            Text("Powered by Liquid LFM3-Omni · 100% On This Mac")
                .font(EccoTypography.labelMd)
                .foregroundColor(theme.onSurfaceVariant)
        }
        .padding(16)
        .frame(width: 320)
        .background(theme.surface)
    }
}

private struct VoiceTalkButton: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var voiceController: VoiceController

    var body: some View {
        if voiceController.isListening {
            Button {
                viewModel.toggleVoiceInput()
            } label: {
                Label("Done", systemImage: "mic.fill")
            }
            .buttonStyle(AzulejoDestructiveButtonStyle(compact: true))
            .help("Finish speaking and send")
        } else {
            Button {
                viewModel.toggleVoiceInput()
            } label: {
                Label("Talk", systemImage: "mic.fill")
            }
            .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
            .help("Talk to Ecco (⇧⌘V)")
        }
    }
}

private struct VoiceSpeakButton: View {
    let message: ChatMessage
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var voiceController: VoiceController
    @Environment(\.eccoTheme) private var theme

    private var isSpeakingThis: Bool {
        voiceController.isSpeaking && voiceController.speakingMessageID == message.id
    }

    var body: some View {
        Button {
            viewModel.toggleSpeakMessage(message)
        } label: {
            Label(
                isSpeakingThis ? "Stop" : "Read All",
                systemImage: isSpeakingThis ? "stop.circle.fill" : "speaker.wave.2"
            )
            .font(EccoTypography.labelMd)
            .foregroundColor(isSpeakingThis ? theme.primary : theme.onSurfaceVariant)
        }
        .buttonStyle(.plain)
        .help(isSpeakingThis ? "Stop reading" : "Read the full reply aloud")
    }
}
