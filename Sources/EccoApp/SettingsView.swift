import EccoCore
import SwiftUI

struct SettingsView: View {
    private enum SettingsCleanupAction: Identifiable {
        case olderThan30Days
        case keepLatest10
        case deleteAll

        var id: Int {
            switch self {
            case .olderThan30Days: return 0
            case .keepLatest10: return 1
            case .deleteAll: return 2
            }
        }

        var title: String {
            switch self {
            case .olderThan30Days: return "Delete Chats Older Than 30 Days?"
            case .keepLatest10: return "Keep Only Latest 10 Chats?"
            case .deleteAll: return "Delete All Chats?"
            }
        }

        var confirmLabel: String {
            switch self {
            case .olderThan30Days: return "Delete Old Chats"
            case .keepLatest10: return "Delete Older Chats"
            case .deleteAll: return "Delete All Chats"
            }
        }

        @MainActor
        func message(using viewModel: AppViewModel) -> String {
            switch self {
            case .olderThan30Days:
                let count = viewModel.olderThan30DaysCount
                let noun = count == 1 ? "chat" : "chats"
                return "This will permanently delete \(count) \(noun) not updated in the last 30 days."
            case .keepLatest10:
                let deleteCount = max(0, viewModel.conversationCount - 10)
                let noun = deleteCount == 1 ? "chat" : "chats"
                return "This will permanently delete your \(deleteCount) oldest \(noun) and keep the 10 most recent."
            case .deleteAll:
                return "This will permanently delete all saved chats on this Mac and start fresh."
            }
        }

        @MainActor
        func perform(using viewModel: AppViewModel) {
            switch self {
            case .olderThan30Days:
                viewModel.deleteConversationsOlderThan(days: 30)
            case .keepLatest10:
                viewModel.deleteOldestConversations(keepingLatest: 10)
            case .deleteAll:
                viewModel.deleteAllConversations()
            }
        }
    }

    @ObservedObject var viewModel: AppViewModel
    @Environment(\.eccoTheme) private var theme
    @State private var pendingCleanup: SettingsCleanupAction?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Settings")
                    .font(EccoTypography.headlineMd)
                    .foregroundColor(theme.onSurface)
                Spacer()
                AzulejoWordmarkView(compact: true)
            }
            .padding(.horizontal, EccoSpacing.pageMargin)
            .padding(.vertical, 14)
            .background(theme.surface)

            AzulejoTileBorder()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    appearanceSection
                    everydayContextSection
                    voiceSection
                    assistantModelSection
                    macGuideSection
                    privacyStorageSection
                }
                .padding(EccoSpacing.pageMargin)
            }
            .background(theme.surface)
        }
        .frame(width: 580, height: 640)
        .background(theme.surface)
        .onAppear {
            viewModel.loadMacManualStatusIfNeeded()
            viewModel.refreshAvailableVoices()
        }
        .alert(
            pendingCleanup?.title ?? "Delete Chats",
            isPresented: Binding(
                get: { pendingCleanup != nil },
                set: { if !$0 { pendingCleanup = nil } }
            ),
            presenting: pendingCleanup
        ) { action in
            Button(action.confirmLabel, role: .destructive) {
                action.perform(using: viewModel)
            }
            Button("Cancel", role: .cancel) {}
        } message: { action in
            Text(action.message(using: viewModel))
        }
    }

    private var appearanceSection: some View {
        SettingsCard(title: "Appearance", subtitle: "Choose the calm palette that feels best on your eyes.") {
            HStack(spacing: 12) {
                ForEach(AppAppearance.allCases) { option in
                    let isSelected = viewModel.preferences.appearance == option
                    Button {
                        viewModel.preferences.appearance = option
                        viewModel.savePreferences()
                    } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            AppearanceSwatchPreview(appearance: option)

                            HStack(spacing: 6) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.callout)
                                    .foregroundColor(isSelected ? theme.primary : theme.outline)
                                Text(option.displayName)
                                    .font(EccoTypography.bodySm.weight(isSelected ? .semibold : .medium))
                                    .foregroundColor(theme.onSurface)
                                    .lineLimit(1)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .azulejoCard(interactive: true, isSelected: isSelected, cornerRadius: EccoRadius.regular)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var everydayContextSection: some View {
        SettingsCard(title: "Everyday Context") {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Home City")
                        .font(EccoTypography.bodySm.weight(.semibold))
                        .foregroundColor(theme.onSurface)
                    TextField("Home City (e.g. Chicago)", text: $viewModel.preferences.homeCity)
                        .textFieldStyle(.plain)
                        .font(EccoTypography.bodyMd)
                        .foregroundColor(theme.onSurface)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(theme.surfaceContainerLow)
                        .cornerRadius(EccoRadius.regular)
                        .overlay(
                            RoundedRectangle(cornerRadius: EccoRadius.regular)
                                .stroke(theme.outlineVariant, lineWidth: 1)
                        )
                        .onChange(of: viewModel.preferences.homeCity) { _ in
                            viewModel.savePreferences()
                        }
                    Text("Used automatically when you ask \"What's the weather today?\"")
                        .font(EccoTypography.bodySm)
                        .foregroundColor(theme.onSurfaceVariant)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Household & Meal Notes")
                        .font(EccoTypography.bodySm.weight(.semibold))
                        .foregroundColor(theme.onSurface)
                    TextField(
                        "Household & Meal Notes (e.g. Family of 4, quick 30-min dinners)",
                        text: $viewModel.preferences.dietaryNotes,
                        axis: .vertical
                    )
                    .textFieldStyle(.plain)
                    .font(EccoTypography.bodyMd)
                    .foregroundColor(theme.onSurface)
                    .lineLimit(2...4)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(theme.surfaceContainerLow)
                    .cornerRadius(EccoRadius.regular)
                    .overlay(
                        RoundedRectangle(cornerRadius: EccoRadius.regular)
                            .stroke(theme.outlineVariant, lineWidth: 1)
                    )
                    .onChange(of: viewModel.preferences.dietaryNotes) { _ in
                        viewModel.savePreferences()
                    }
                }

                Divider()
                    .background(theme.outlineVariant)

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Web Search for Live Info", isOn: $viewModel.preferences.webSearchEnabled)
                        .font(EccoTypography.bodySm.weight(.semibold))
                        .foregroundColor(theme.onSurface)
                        .onChange(of: viewModel.preferences.webSearchEnabled) { _ in
                            viewModel.savePreferences()
                        }
                    Text("Lets Ecco look up current events, stock news, or questions you ask it to search online.")
                        .font(EccoTypography.bodySm)
                        .foregroundColor(theme.onSurfaceVariant)
                }
            }
        }
    }

    private var voiceSection: some View {
        SettingsCard(
            title: "Voice",
            subtitle: "Talk directly to Ecco with Liquid LFM3-Omni and hear replies aloud while they appear in chat."
        ) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Voice Replies")
                        .font(EccoTypography.bodySm.weight(.semibold))
                        .foregroundColor(theme.onSurface)

                    Picker("Voice Replies", selection: $viewModel.preferences.voiceReplyMode) {
                        ForEach(VoiceReplyMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: viewModel.preferences.voiceReplyMode) { _ in
                        viewModel.savePreferences()
                    }

                    Text("When I Talk speaks replies automatically after you use the microphone. Always speaks every reply.")
                        .font(EccoTypography.bodySm)
                        .foregroundColor(theme.onSurfaceVariant)
                }

                if viewModel.hasMultipleVoices {
                    Divider()
                        .background(theme.outlineVariant)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Liquid Voice")
                            .font(EccoTypography.bodySm.weight(.semibold))
                            .foregroundColor(theme.onSurface)

                        HStack(spacing: 10) {
                            Picker(
                                "Liquid Voice",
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

                        Text("Natural 24 kHz neural speech generated locally on your Mac by Liquid LFM3-Omni.")
                            .font(EccoTypography.bodySm)
                            .foregroundColor(theme.onSurfaceVariant)
                    }
                }

                Divider()
                    .background(theme.outlineVariant)

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Auto-send after speaking", isOn: $viewModel.preferences.voiceAutoSend)
                        .font(EccoTypography.bodySm.weight(.semibold))
                        .foregroundColor(theme.onSurface)
                        .onChange(of: viewModel.preferences.voiceAutoSend) { _ in
                            viewModel.savePreferences()
                        }
                    Text("Automatically sends your spoken question after a brief pause. Turn off to review before sending.")
                        .font(EccoTypography.bodySm)
                        .foregroundColor(theme.onSurfaceVariant)
                }

                Divider()
                    .background(theme.outlineVariant)

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Verbose voice (read full replies)", isOn: $viewModel.preferences.voiceVerboseMode)
                        .font(EccoTypography.bodySm.weight(.semibold))
                        .foregroundColor(theme.onSurface)
                        .onChange(of: viewModel.preferences.voiceVerboseMode) { _ in
                            viewModel.savePreferences()
                        }
                    Text("When off, Ecco speaks a short summary of long replies so the voice stays clear. Click Read All on any message to hear the full text.")
                        .font(EccoTypography.bodySm)
                        .foregroundColor(theme.onSurfaceVariant)
                }
            }
        }
    }

    private var assistantModelSection: some View {
        SettingsCard(
            title: "Ecco Omni Engine (Runs on This Mac)",
            subtitle: "One unified Liquid model powers chat, natural voice, and image understanding."
        ) {
            let omni = ModelCatalog.omniPreset
            let installed = ModelCatalog.isInstalled(omni)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(omni.displayName)
                            .font(EccoTypography.bodyMd.weight(.semibold))
                            .foregroundColor(theme.onSurface)
                        if installed {
                            Text("Active")
                                .font(EccoTypography.labelMd)
                                .foregroundColor(theme.onSecondaryContainer)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(theme.secondaryContainer)
                                .cornerRadius(EccoRadius.sm)
                        }
                    }
                    Text("\(omni.subtitle) (\(omni.sizeLabel))")
                        .font(EccoTypography.bodySm)
                        .foregroundColor(theme.onSurfaceVariant)
                }

                Spacer()

                if viewModel.isDownloadingModel {
                    ProgressView()
                        .scaleEffect(0.7)
                } else if installed {
                    Button("Installed") {}
                        .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                        .disabled(true)
                } else {
                    Button("Download") {
                        viewModel.downloadOmniModel()
                    }
                    .buttonStyle(AzulejoPrimaryButtonStyle(compact: true))
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var macGuideSection: some View {
        SettingsCard(title: "Mac User Guide") {
            if viewModel.macManualStatus.isAvailable {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(theme.secondary)
                    Text("\(viewModel.macManualStatus.articleCount) official guide articles indexed locally (\(viewModel.macManualStatus.bookCount) built-in Apple guides · \(viewModel.macManualStatus.macOSVersion))")
                        .font(EccoTypography.bodySm)
                        .foregroundColor(theme.onSurface)
                }
            } else {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "book.closed")
                        .foregroundColor(theme.onSurfaceVariant)
                    Text("Local Apple Help index not yet cached on this Mac. Open Help from the menu bar in Finder or any Apple app to populate macOS's offline help index.")
                        .font(EccoTypography.bodySm)
                        .foregroundColor(theme.onSurfaceVariant)
                }
            }
        }
    }

    private var privacyStorageSection: some View {
        SettingsCard(title: "Privacy & Storage") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Saved Chats")
                        .font(EccoTypography.bodyMd.weight(.medium))
                        .foregroundColor(theme.onSurface)
                    Spacer()
                    Text("\(viewModel.conversationCount) / \(viewModel.maxConversations)")
                        .font(EccoTypography.labelMd)
                        .foregroundColor(viewModel.isAtConversationLimit ? theme.tertiary : theme.onSurfaceVariant)
                }

                Text("Ecco keeps up to \(viewModel.maxConversations) chats at once. If you start a new chat above \(viewModel.maxConversations), the oldest chat is automatically deleted.")
                    .font(EccoTypography.bodySm)
                    .foregroundColor(theme.onSurfaceVariant)

                HStack(spacing: 8) {
                    Button("Delete Older Than 30 Days") {
                        pendingCleanup = .olderThan30Days
                    }
                    .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                    .disabled(viewModel.olderThan30DaysCount == 0)

                    Button("Keep Latest 10 Chats") {
                        pendingCleanup = .keepLatest10
                    }
                    .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                    .disabled(viewModel.conversationCount <= 10)

                    Button("Delete All Chats...") {
                        pendingCleanup = .deleteAll
                    }
                    .buttonStyle(AzulejoDestructiveButtonStyle(compact: true))
                    .disabled(!viewModel.hasAnyDeletableHistory)
                }

                Text("Your chats, voice input & playback, dietary notes, documents, and Mac User Guide lookups stay 100% on your Mac. Only live weather (Open-Meteo), trip-route & local-place lookups (Apple Maps, Open-Meteo & OpenStreetMap), stock quotes, and optional web searches reach out online.")
                    .font(EccoTypography.bodySm)
                    .foregroundColor(theme.onSurfaceVariant)

                Button("Open Data Folder in Finder") {
                    viewModel.openDataFolder()
                }
                .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
            }
        }
    }
}

private struct SettingsCard<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let content: () -> Content
    @Environment(\.eccoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(EccoTypography.titleMd)
                    .foregroundColor(theme.onSurface)
                if let subtitle {
                    Text(subtitle)
                        .font(EccoTypography.bodySm)
                        .foregroundColor(theme.onSurfaceVariant)
                }
            }

            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .azulejoCard(cornerRadius: EccoRadius.md)
    }
}

private struct AppearanceSwatchPreview: View {
    let appearance: AppAppearance

    var body: some View {
        Group {
            switch appearance {
            case .light:
                swatchPane(theme: .light)
            case .dark:
                swatchPane(theme: .dark)
            case .system:
                HStack(spacing: 0) {
                    swatchPane(theme: .light)
                    swatchPane(theme: .dark)
                }
            }
        }
        .frame(height: 52)
        .cornerRadius(EccoRadius.sm)
        .overlay(
            RoundedRectangle(cornerRadius: EccoRadius.sm)
                .stroke(Color.gray.opacity(0.28), lineWidth: 1)
        )
    }

    private func swatchPane(theme: EccoTheme) -> some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(theme.surfaceContainerLow)
                .frame(width: 18)
                .overlay(alignment: .top) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(theme.primary)
                        .frame(height: 5)
                        .padding(3)
                }

            Rectangle()
                .fill(theme.outlineVariant)
                .frame(width: 1)

            ZStack(alignment: .topLeading) {
                theme.surface
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(theme.primary)
                            .frame(width: 6, height: 6)
                        Circle()
                            .fill(theme.secondary)
                            .frame(width: 6, height: 6)
                        Spacer()
                    }
                    RoundedRectangle(cornerRadius: 3)
                        .fill(theme.surfaceContainerLowest)
                        .frame(height: 16)
                        .overlay(
                            RoundedRectangle(cornerRadius: 3)
                                .stroke(theme.outlineVariant, lineWidth: 0.75)
                        )
                }
                .padding(6)
            }
        }
    }
}
