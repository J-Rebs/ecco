import EccoCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        Form {
            Section("Everyday Context") {
                TextField("Home City (e.g. Chicago)", text: $viewModel.preferences.homeCity)
                    .onChange(of: viewModel.preferences.homeCity) { _ in
                        viewModel.savePreferences()
                    }
                Text("Used automatically when you ask \"What's the weather today?\"")
                    .font(.caption)
                    .foregroundColor(.secondary)

                TextField("Household & Meal Notes (e.g. Family of 4, quick 30-min dinners)", text: $viewModel.preferences.dietaryNotes, axis: .vertical)
                    .lineLimit(2...4)
                    .onChange(of: viewModel.preferences.dietaryNotes) { _ in
                        viewModel.savePreferences()
                    }
            }

            Section("Assistant Model (Runs on This Mac)") {
                ForEach(ModelCatalog.presets) { preset in
                    let installed = ModelCatalog.isInstalled(preset)
                    let selected = viewModel.preferences.selectedModelId == preset.id
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(preset.displayName)
                                    .font(.body.weight(selected ? .semibold : .regular))
                                if selected {
                                    Text("Active")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.15))
                                        .cornerRadius(4)
                                }
                            }
                            Text("\(preset.subtitle) (\(preset.sizeLabel))")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        if viewModel.isDownloadingModel {
                            ProgressView()
                                .scaleEffect(0.7)
                        } else if installed {
                            Button(selected ? "Using" : "Use") {
                                viewModel.selectModel(preset)
                            }
                            .disabled(selected)
                        } else {
                            Button("Download") {
                                viewModel.downloadModel(preset)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Custom Local Model (.gguf)")
                        if let path = viewModel.preferences.customModelPath, !path.isEmpty {
                            Text(path)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Button("Choose File...") {
                        viewModel.chooseCustomGGUF()
                    }
                }
            }

            Section("Privacy & Storage") {
                Text("Your chats, dietary notes, and documents stay on your Mac. Only weather questions reach out to Open-Meteo.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Button("Open Data Folder in Finder") {
                    viewModel.openDataFolder()
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 480)
    }
}
