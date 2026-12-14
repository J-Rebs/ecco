import Foundation

public enum EccoPaths {
    public static var appSupportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("Ecco", isDirectory: true)
    }

    public static var modelsDir: URL {
        appSupportDir.appendingPathComponent("models", isDirectory: true)
    }

    public static var conversationsDir: URL {
        appSupportDir.appendingPathComponent("conversations", isDirectory: true)
    }

    public static var preferencesURL: URL {
        appSupportDir.appendingPathComponent("preferences.json", isDirectory: false)
    }

    public static func ensureDirectories() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: conversationsDir, withIntermediateDirectories: true)
    }
}

public enum ModelCatalog {
    public static let presets: [ModelPreset] = [
        ModelPreset(
            id: "fast",
            displayName: "Quick & Simple",
            subtitle: "Smallest download and instant replies for everyday questions (LFM 2.5 1.2B)",
            sizeLabel: "~700 MB",
            fileName: "LFM2.5-1.2B-Instruct-Q4_K_M.gguf",
            downloadURL: URL(string: "https://huggingface.co/LiquidAI/LFM2.5-1.2B-Instruct-GGUF/resolve/main/LFM2.5-1.2B-Instruct-Q4_K_M.gguf")!,
            recommendedFor8GB: true
        ),
        ModelPreset(
            id: "balanced",
            displayName: "Balanced (Recommended)",
            subtitle: "Fast, helpful everyday assistant for meal planning, weather, and summaries (LFM 2 2.6B)",
            sizeLabel: "~1.5 GB",
            fileName: "LFM2-2.6B-Q4_K_M.gguf",
            downloadURL: URL(string: "https://huggingface.co/LiquidAI/LFM2-2.6B-GGUF/resolve/main/LFM2-2.6B-Q4_K_M.gguf")!,
            recommendedFor8GB: true
        ),
        ModelPreset(
            id: "capable",
            displayName: "Extra Capable",
            subtitle: "Strongest writing and document comprehension on 8 GB+ Macs (Ministral 3 3B)",
            sizeLabel: "~2.0 GB",
            fileName: "Ministral-3-3B-Instruct-2512-Q4_K_M.gguf",
            downloadURL: URL(string: "https://huggingface.co/mistralai/Ministral-3-3B-Instruct-2512-GGUF/resolve/main/Ministral-3-3B-Instruct-2512-Q4_K_M.gguf")!,
            recommendedFor8GB: true
        )
    ]

    public static func preset(for id: String) -> ModelPreset {
        presets.first(where: { $0.id == id }) ?? presets[1]
    }

    public static func modelURL(for preset: ModelPreset) -> URL {
        EccoPaths.modelsDir.appendingPathComponent(preset.fileName, isDirectory: false)
    }

    public static func isInstalled(_ preset: ModelPreset) -> Bool {
        let path = modelURL(for: preset).path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? NSNumber else {
            return false
        }
        return size.int64Value > 50_000_000
    }

    public static func activeModelURL(for preferences: UserPreferences) -> URL? {
        if preferences.selectedModelId == "custom",
           let custom = preferences.customModelPath,
           !custom.isEmpty,
           FileManager.default.fileExists(atPath: custom) {
            return URL(fileURLWithPath: custom)
        }
        let chosen = preset(for: preferences.selectedModelId)
        if isInstalled(chosen) {
            return modelURL(for: chosen)
        }
        for fallback in presets where isInstalled(fallback) {
            return modelURL(for: fallback)
        }
        return nil
    }
}
