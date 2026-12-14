import EccoCore
import SwiftUI

struct SetupView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.eccoTheme) private var theme
    @State private var chosenPresetId: String = "balanced"

    var body: some View {
        ScrollView {
            VStack(spacing: EccoSpacing.gutterLG) {
                Spacer(minLength: 18)

                VStack(spacing: 14) {
                    AzulejoWordmarkView()

                    Text("Meet Ecco")
                        .font(EccoTypography.displayMd)
                        .tracking(-0.5)
                        .foregroundColor(theme.onSurface)

                    Text("Your calm, private everyday companion that runs right on your Mac — no accounts, no subscriptions, no separate setup.")
                        .font(EccoTypography.bodyLg)
                        .foregroundColor(theme.onSurfaceVariant)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 520)

                    AzulejoPrivacyPill(text: "100% On This Mac")
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("Step 1: Choose an Assistant Size (One-Time Download)")
                        .font(EccoTypography.titleMd)
                        .foregroundColor(theme.onSurface)

                    ForEach(ModelCatalog.presets) { preset in
                        let isSelected = chosenPresetId == preset.id
                        Button {
                            chosenPresetId = preset.id
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.title2)
                                    .foregroundColor(isSelected ? theme.primary : theme.outline)

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(preset.displayName)
                                            .font(EccoTypography.titleMd)
                                            .foregroundColor(theme.onSurface)
                                        Spacer()
                                        Text(preset.sizeLabel)
                                            .font(EccoTypography.labelMd)
                                            .foregroundColor(theme.onSurfaceVariant)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(theme.surfaceContainer)
                                            .cornerRadius(EccoRadius.sm)
                                    }
                                    Text(preset.subtitle)
                                        .font(EccoTypography.bodySm)
                                        .foregroundColor(theme.onSurfaceVariant)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            .padding(14)
                            .azulejoCard(interactive: true, isSelected: isSelected, cornerRadius: EccoRadius.md)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 560)

                if viewModel.isDownloadingModel {
                    VStack(spacing: 10) {
                        ProgressView(value: viewModel.downloadFraction)
                            .progressViewStyle(.linear)
                            .tint(theme.primary)
                            .frame(maxWidth: 440)
                        Text(viewModel.downloadStatusText)
                            .font(EccoTypography.bodySm)
                            .foregroundColor(theme.onSurfaceVariant)
                        Button("Cancel Download") {
                            viewModel.cancelDownload()
                        }
                        .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                    }
                    .padding(.vertical, 6)
                } else {
                    VStack(spacing: 12) {
                        Button {
                            viewModel.downloadModel(ModelCatalog.preset(for: chosenPresetId))
                        } label: {
                            Label("Download & Start Using Ecco", systemImage: "arrow.down.circle.fill")
                                .padding(.horizontal, 10)
                                .padding(.vertical, 2)
                        }
                        .buttonStyle(AzulejoPrimaryButtonStyle())

                        Button("Or choose a .gguf file already on this Mac...") {
                            viewModel.chooseCustomGGUF()
                        }
                        .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                    }
                }

                if let err = viewModel.bannerError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(theme.error)
                        Text(err)
                            .font(EccoTypography.bodySm)
                            .foregroundColor(theme.onErrorContainer)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(maxWidth: 520, alignment: .leading)
                    .background(theme.errorContainer)
                    .cornerRadius(EccoRadius.regular)
                }

                Spacer(minLength: 20)
            }
            .padding(EccoSpacing.gutterXL)
            .frame(maxWidth: .infinity)
        }
        .background(theme.surface)
    }
}

struct WelcomeHomeView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.eccoTheme) private var theme

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour < 12 { return "Good morning" }
        if hour < 17 { return "Good afternoon" }
        return "Good evening"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: EccoSpacing.gutterLG) {
                Spacer(minLength: 22)

                VStack(spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(greeting)
                            .overlay(alignment: .bottom) {
                                Rectangle()
                                    .fill(theme.primary)
                                    .frame(height: 2.5)
                                    .offset(y: 2)
                            }
                        Text(", what can I help with?")
                    }
                    .font(EccoTypography.displayMd)
                    .tracking(-0.5)
                    .foregroundColor(theme.onSurface)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                    HStack(spacing: 8) {
                        Text("Everything stays private on your Mac")
                            .font(EccoTypography.bodyMd)
                            .foregroundColor(theme.onSurfaceVariant)

                        Text(viewModel.activeModelDisplayName)
                            .font(EccoTypography.labelMd)
                            .foregroundColor(theme.onSurfaceVariant)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(theme.surfaceContainer)
                            .cornerRadius(EccoRadius.full)
                            .overlay(
                                Capsule()
                                    .stroke(theme.outlineVariant, lineWidth: 1)
                            )
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 680)

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)],
                    spacing: 16
                ) {
                    StarterCard(
                        icon: "fork.knife",
                        title: "Plan Meals",
                        description: "Get 5 easy dinner ideas for this week plus a grouped grocery list.",
                        iconForeground: theme.secondary,
                        iconBackground: theme.secondaryContainer
                    ) {
                        viewModel.sendQuickPrompt("Help me plan 5 easy, delicious weeknight dinners for this week with a short grocery list organized by aisle.")
                    }

                    StarterCard(
                        icon: "cloud.sun.fill",
                        title: "Check the Weather",
                        description: viewModel.preferences.homeCity.isEmpty
                            ? "See today's temperature and 5-day forecast."
                            : "Live weather & 5-day forecast for \(viewModel.preferences.homeCity).",
                        iconForeground: theme.primary,
                        iconBackground: theme.surfaceVariant
                    ) {
                        let city = viewModel.preferences.homeCity.trimmingCharacters(in: .whitespacesAndNewlines)
                        let q = city.isEmpty
                            ? "What's the weather like today in Chicago?"
                            : "What's the weather like today in \(city) and what should I wear?"
                        viewModel.sendQuickPrompt(q)
                    }

                    StarterCard(
                        icon: "doc.text.magnifyingglass",
                        title: "Summarize a Document",
                        description: "Pick or drop any PDF, recipe, or letter for plain-English takeaways.",
                        iconForeground: theme.tertiary,
                        iconBackground: theme.tertiaryContainer
                    ) {
                        viewModel.pickDocuments()
                    }

                    StarterCard(
                        icon: "text.bubble.fill",
                        title: "Write or Explain",
                        description: "Draft a warm email, birthday note, or explain something confusing simply.",
                        iconForeground: theme.primary,
                        iconBackground: theme.surfaceVariant
                    ) {
                        viewModel.useStarterPrompt("Help me write a warm, friendly note to ")
                    }
                }
                .frame(maxWidth: 660)

                Button {
                    viewModel.sendQuickPrompt("What are the best keyboard shortcuts and time-saving features on my Mac to work more efficiently?")
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "command.square.fill")
                            .font(.title2)
                            .foregroundColor(theme.secondary)
                            .frame(width: 40, height: 40)
                            .background(theme.secondaryContainer)
                            .cornerRadius(EccoRadius.regular)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Master Your Mac")
                                .font(EccoTypography.titleMd)
                                .foregroundColor(theme.onSurface)
                            Text(
                                viewModel.macManualStatus.isAvailable
                                    ? "Learn shortcuts, window tiling, and everyday tips using \(viewModel.macManualStatus.articleCount) built-in \(viewModel.macManualStatus.macOSVersion) guide topics."
                                    : "Ask how to take screenshots, tile windows, or use shortcuts faster on your Mac."
                            )
                            .font(EccoTypography.bodySm)
                            .foregroundColor(theme.onSurfaceVariant)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 8)

                        Image(systemName: "chevron.right")
                            .font(.callout.weight(.semibold))
                            .foregroundColor(theme.primary)
                    }
                    .padding(16)
                    .frame(maxWidth: 660, alignment: .leading)
                    .azulejoCard(interactive: true, cornerRadius: EccoRadius.md)
                }
                .buttonStyle(.plain)

                if viewModel.preferences.homeCity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        viewModel.openSettingsWindow()
                    } label: {
                        Label("Tip: Set your Home City & food preferences in Settings", systemImage: "slider.horizontal.3")
                            .font(EccoTypography.bodySm.weight(.medium))
                            .foregroundColor(theme.primary)
                    }
                    .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                }

                Spacer(minLength: 20)
            }
            .padding(EccoSpacing.gutterLG)
            .frame(maxWidth: .infinity)
        }
        .background(theme.surface)
    }
}

private struct StarterCard: View {
    let icon: String
    let title: String
    let description: String
    let iconForeground: Color
    let iconBackground: Color
    let action: () -> Void

    @Environment(\.eccoTheme) private var theme

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundColor(iconForeground)
                    .frame(width: 40, height: 40)
                    .background(iconBackground)
                    .cornerRadius(EccoRadius.regular)

                Text(title)
                    .font(EccoTypography.titleMd)
                    .foregroundColor(theme.onSurface)

                Text(description)
                    .font(EccoTypography.bodySm)
                    .foregroundColor(theme.onSurfaceVariant)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 146, alignment: .topLeading)
            .azulejoCard(interactive: true, cornerRadius: EccoRadius.md)
        }
        .buttonStyle(.plain)
    }
}
