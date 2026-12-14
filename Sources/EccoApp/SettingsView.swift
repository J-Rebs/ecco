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
            }
        }
    }

    private var assistantModelSection: some View {
        SettingsCard(title: "Assistant Model (Runs on This Mac)") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(ModelCatalog.presets) { preset in
                    let installed = ModelCatalog.isInstalled(preset)
                    let selected = viewModel.preferences.selectedModelId == preset.id
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(preset.displayName)
                                    .font(EccoTypography.bodyMd.weight(selected ? .semibold : .medium))
                                    .foregroundColor(theme.onSurface)
                                if selected {
                                    Text("Active")
                                        .font(EccoTypography.labelMd)
                                        .foregroundColor(theme.onSecondaryContainer)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(theme.secondaryContainer)
                                        .cornerRadius(EccoRadius.sm)
                                }
                            }
                            Text("\(preset.subtitle) (\(preset.sizeLabel))")
                                .font(EccoTypography.bodySm)
                                .foregroundColor(theme.onSurfaceVariant)
                        }
                        Spacer()
                        if viewModel.isDownloadingModel {
                            ProgressView()
                                .scaleEffect(0.7)
                        } else if installed {
                            if selected {
                                Button("Using") {
                                    viewModel.selectModel(preset)
                                }
                                .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                                .disabled(true)
                            } else {
                                Button("Use") {
                                    viewModel.selectModel(preset)
                                }
                                .buttonStyle(AzulejoPrimaryButtonStyle(compact: true))
                            }
                        } else {
                            Button("Download") {
                                viewModel.downloadModel(preset)
                            }
                            .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                        }
                    }
                    .padding(.vertical, 4)

                    if preset.id != ModelCatalog.presets.last?.id {
                        Rectangle()
                            .fill(theme.outlineVariant.opacity(0.6))
                            .frame(height: 1)
                    }
                }

                Rectangle()
                    .fill(theme.outlineVariant)
                    .frame(height: 1)
                    .padding(.vertical, 2)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Custom Local Model (.gguf)")
                            .font(EccoTypography.bodyMd.weight(.medium))
                            .foregroundColor(theme.onSurface)
                        if let path = viewModel.preferences.customModelPath, !path.isEmpty {
                            Text(path)
                                .font(EccoTypography.labelMd)
                                .foregroundColor(theme.onSurfaceVariant)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Button("Choose File...") {
                        viewModel.chooseCustomGGUF()
                    }
                    .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                }
            }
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

                Text("Your chats, dietary notes, documents, and Mac User Guide lookups stay 100% on your Mac. Only live weather (Open-Meteo) and trip-route (Open-Meteo & OpenStreetMap) lookups reach out online.")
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
