import EccoCore
import SwiftUI

struct SetupView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.eccoTheme) private var theme

    var body: some View {
        let omni = ModelCatalog.omniPreset
        ScrollView {
            VStack(spacing: EccoSpacing.gutterLG) {
                Spacer(minLength: 18)

                VStack(spacing: 14) {
                    AzulejoWordmarkView()

                    Text("Meet Ecco")
                        .font(EccoTypography.displayMd)
                        .tracking(-0.5)
                        .foregroundColor(theme.onSurface)

                    Text("Your calm, private everyday companion that runs right on your Mac — talk, type, or share photos with one unified local AI.")
                        .font(EccoTypography.bodyLg)
                        .foregroundColor(theme.onSurfaceVariant)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 520)

                    AzulejoPrivacyPill(text: "100% On This Mac")
                }

                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        Image(systemName: "waveform.circle.fill")
                            .font(.system(size: 30))
                            .foregroundColor(theme.primary)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(omni.displayName)
                                    .font(EccoTypography.titleMd)
                                    .foregroundColor(theme.onSurface)
                                Spacer()
                                Text(omni.sizeLabel)
                                    .font(EccoTypography.labelMd)
                                    .foregroundColor(theme.onSecondaryContainer)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(theme.secondaryContainer)
                                    .cornerRadius(EccoRadius.sm)
                            }
                            Text(omni.subtitle)
                                .font(EccoTypography.bodySm)
                                .foregroundColor(theme.onSurfaceVariant)
                                .multilineTextAlignment(.leading)

                            HStack(spacing: 8) {
                                Label("Text Chat", systemImage: "text.bubble")
                                Label("Natural Voice", systemImage: "mic")
                                Label("Vision", systemImage: "photo")
                            }
                            .font(EccoTypography.labelMd)
                            .foregroundColor(theme.primary)
                            .padding(.top, 4)
                        }
                    }
                    .padding(16)
                    .azulejoCard(interactive: false, isSelected: true, cornerRadius: EccoRadius.md)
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
                    Button {
                        viewModel.downloadOmniModel()
                    } label: {
                        Label("Download & Start Using Ecco", systemImage: "arrow.down.circle.fill")
                            .padding(.horizontal, 10)
                            .padding(.vertical, 2)
                    }
                    .buttonStyle(AzulejoPrimaryButtonStyle())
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
                        icon: "map.fill",
                        title: "Plan a Trip",
                        description: "View interactive driving routes, multi-day stops, and flight comparisons.",
                        iconForeground: theme.secondary,
                        iconBackground: theme.secondaryContainer
                    ) {
                        let city = viewModel.preferences.homeCity.trimmingCharacters(in: .whitespacesAndNewlines)
                        let q = city.isEmpty
                            ? "Plan a scenic road trip from Chicago to Denver"
                            : "Plan a scenic road trip from \(city) to Denver"
                        viewModel.sendQuickPrompt(q)
                    }

                    StarterCard(
                        icon: "chart.line.uptrend.xyaxis",
                        title: "Check a Stock",
                        description: "See live prices, 1-month sparklines, and open directly in Stocks.",
                        iconForeground: theme.primary,
                        iconBackground: theme.surfaceVariant
                    ) {
                        viewModel.sendQuickPrompt("How is Apple stock ($AAPL) doing today?")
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
                    viewModel.openMacTab()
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
                            Text("Open the Mac tab for shortcuts, window tiling, and built-in macOS tips.")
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

struct MacGuideHomeView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.eccoTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(spacing: EccoSpacing.gutterLG) {
                Spacer(minLength: 22)

                VStack(spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("Master Your Mac")
                            .overlay(alignment: .bottom) {
                                Rectangle()
                                    .fill(theme.secondary)
                                    .frame(height: 2.5)
                                    .offset(y: 2)
                            }
                    }
                    .font(EccoTypography.displayMd)
                    .tracking(-0.5)
                    .foregroundColor(theme.onSurface)

                    Text(
                        viewModel.macManualStatus.isAvailable
                            ? "\(viewModel.macManualStatus.articleCount) built-in \(viewModel.macManualStatus.macOSVersion) guide topics indexed locally"
                            : "Ask about macOS shortcuts, System Settings, Finder, Preview, or troubleshooting."
                    )
                    .font(EccoTypography.bodyMd)
                    .foregroundColor(theme.onSurfaceVariant)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 680)

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)],
                    spacing: 16
                ) {
                    StarterCard(
                        icon: "command.square.fill",
                        title: "Essential Shortcuts",
                        description: "Learn the fastest built-in Mac keyboard shortcuts and Spotlight tricks.",
                        iconForeground: theme.secondary,
                        iconBackground: theme.secondaryContainer
                    ) {
                        viewModel.sendQuickPrompt("What are the best keyboard shortcuts and time-saving features on my Mac to work more efficiently?")
                    }

                    StarterCard(
                        icon: "macwindow.on.rectangle",
                        title: "Window Tiling & Split View",
                        description: "Arrange open apps side by side, in quarters, or across Spaces.",
                        iconForeground: theme.primary,
                        iconBackground: theme.surfaceVariant
                    ) {
                        viewModel.sendQuickPrompt("How do I tile windows or put two windows side by side on my Mac?")
                    }

                    StarterCard(
                        icon: "camera.viewfinder",
                        title: "Screenshots & Recording",
                        description: "Capture a window, selection, or screen recording using built-in tools.",
                        iconForeground: theme.tertiary,
                        iconBackground: theme.tertiaryContainer
                    ) {
                        viewModel.sendQuickPrompt("How do I take a screenshot or screen recording on my Mac?")
                    }

                    StarterCard(
                        icon: "folder.badge.gearshape",
                        title: "AirDrop, Preview & Finder",
                        description: "Send files wirelessly, sign PDFs in Preview, and organize folders faster.",
                        iconForeground: theme.primary,
                        iconBackground: theme.surfaceVariant
                    ) {
                        viewModel.sendQuickPrompt("How do I sign a PDF in Preview and share files with AirDrop on my Mac?")
                    }
                }
                .frame(maxWidth: 660)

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
