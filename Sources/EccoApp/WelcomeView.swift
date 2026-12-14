import EccoCore
import SwiftUI

struct SetupView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var chosenPresetId: String = "balanced"

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 18)

                VStack(spacing: 12) {
                    Image(systemName: "sparkles.rectangle.stack.fill")
                        .font(.system(size: 54))
                        .foregroundStyle(.tint)

                    Text("Meet Ecco")
                        .font(.system(size: 30, weight: .bold, design: .rounded))

                    Text("Your private everyday assistant that runs right on your Mac — no accounts, no subscriptions, no separate setup.")
                        .font(.title3)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 520)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("Step 1: Choose an Assistant Size (One-Time Download)")
                        .font(.headline)

                    ForEach(ModelCatalog.presets) { preset in
                        Button {
                            chosenPresetId = preset.id
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: chosenPresetId == preset.id ? "checkmark.circle.fill" : "circle")
                                    .font(.title2)
                                    .foregroundColor(chosenPresetId == preset.id ? .accentColor : .secondary)

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(preset.displayName)
                                            .font(.headline)
                                            .foregroundColor(.primary)
                                        Spacer()
                                        Text(preset.sizeLabel)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundColor(.secondary)
                                    }
                                    Text(preset.subtitle)
                                        .font(.callout)
                                        .foregroundColor(.secondary)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            .padding(14)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(chosenPresetId == preset.id ? Color.accentColor.opacity(0.08) : Color(nsColor: .controlBackgroundColor))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(chosenPresetId == preset.id ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: 1.5)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 540)

                if viewModel.isDownloadingModel {
                    VStack(spacing: 10) {
                        ProgressView(value: viewModel.downloadFraction)
                            .progressViewStyle(.linear)
                            .frame(maxWidth: 440)
                        Text(viewModel.downloadStatusText)
                            .font(.callout)
                            .foregroundColor(.secondary)
                        Button("Cancel Download") {
                            viewModel.cancelDownload()
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.vertical, 6)
                } else {
                    VStack(spacing: 10) {
                        Button {
                            viewModel.downloadModel(ModelCatalog.preset(for: chosenPresetId))
                        } label: {
                            Label("Download & Start Using Ecco", systemImage: "arrow.down.circle.fill")
                                .font(.headline)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)

                        Button("Or choose a .gguf file already on this Mac...") {
                            viewModel.chooseCustomGGUF()
                        }
                        .buttonStyle(.link)
                        .font(.callout)
                    }
                }

                if let err = viewModel.bannerError {
                    Text(err)
                        .font(.callout)
                        .foregroundColor(.red)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 500)
                }

                Spacer(minLength: 20)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
        }
    }
}

struct WelcomeHomeView: View {
    @ObservedObject var viewModel: AppViewModel

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour < 12 { return "Good morning" }
        if hour < 17 { return "Good afternoon" }
        return "Good evening"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 24)

                VStack(spacing: 8) {
                    Text("\(greeting)! What can I help with?")
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                    Text("Everything stays private on your Mac (\(viewModel.activeModelDisplayName)).")
                        .font(.body)
                        .foregroundColor(.secondary)
                }

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)],
                    spacing: 16
                ) {
                    StarterCard(
                        icon: "fork.knife",
                        title: "Plan Meals",
                        description: "Get 5 easy dinner ideas for this week plus a grouped grocery list.",
                        tint: Color.green
                    ) {
                        viewModel.sendQuickPrompt("Help me plan 5 easy, delicious weeknight dinners for this week with a short grocery list organized by aisle.")
                    }

                    StarterCard(
                        icon: "cloud.sun.fill",
                        title: "Check the Weather",
                        description: viewModel.preferences.homeCity.isEmpty
                            ? "See today's temperature and 5-day forecast."
                            : "Live weather & 5-day forecast for \(viewModel.preferences.homeCity).",
                        tint: Color.blue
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
                        tint: Color.orange
                    ) {
                        viewModel.pickDocuments()
                    }

                    StarterCard(
                        icon: "text.bubble.fill",
                        title: "Write or Explain",
                        description: "Draft a warm email, birthday note, or explain something confusing simply.",
                        tint: Color.purple
                    ) {
                        viewModel.useStarterPrompt("Help me write a warm, friendly note to ")
                    }
                }
                .frame(maxWidth: 660)

                if viewModel.preferences.homeCity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        viewModel.openSettingsWindow()
                    } label: {
                        Label("Tip: Set your Home City & food preferences in Settings", systemImage: "slider.horizontal.3")
                            .font(.callout)
                    }
                    .buttonStyle(.link)
                }

                Spacer(minLength: 20)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct StarterCard: View {
    let icon: String
    let title: String
    let description: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundColor(tint)
                    .frame(width: 40, height: 40)
                    .background(tint.opacity(0.14))
                    .cornerRadius(10)

                Text(title)
                    .font(.headline)
                    .foregroundColor(.primary)

                Text(description)
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 146, alignment: .topLeading)
            .background(Color(nsColor: .controlBackgroundColor))
            .cornerRadius(14)
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}
