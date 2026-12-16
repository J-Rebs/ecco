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

    public static var runtimePIDURL: URL {
        appSupportDir.appendingPathComponent("runtime.pid", isDirectory: false)
    }

    public static func ensureDirectories() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: conversationsDir, withIntermediateDirectories: true)
    }
}

public struct ActiveModelBundle: Equatable {
    public let modelURL: URL
    public let mmprojURL: URL?

    public init(modelURL: URL, mmprojURL: URL?) {
        self.modelURL = modelURL
        self.mmprojURL = mmprojURL
    }
}

public enum ModelCatalog {
    public static let presets: [ModelPreset] = [
        ModelPreset(
            id: "omni",
            displayName: "Ecco Omni (LFM3-Omni-2B)",
            subtitle: "All-in-one private model for text chat, natural 24 kHz voice, and image understanding",
            sizeLabel: "~1.5 GB",
            fileName: "LFM3-Omni-2B-Q4_K_M.gguf",
            downloadURL: URL(string: "https://huggingface.co/LiquidAI/LFM3-Omni-2B-GGUF/resolve/main/LFM3-Omni-2B-Q4_K_M.gguf")!,
            mmprojFileName: "mmproj-LFM3-Omni-2B-Q8_0.gguf",
            mmprojDownloadURL: URL(string: "https://huggingface.co/LiquidAI/LFM3-Omni-2B-GGUF/resolve/main/mmproj-LFM3-Omni-2B-Q8_0.gguf")!,
            recommendedFor8GB: true
        )
    ]

    public static var omniPreset: ModelPreset {
        presets[0]
    }

    public static func preset(for id: String) -> ModelPreset {
        presets.first(where: { $0.id == id }) ?? omniPreset
    }

    public static func modelURL(for preset: ModelPreset) -> URL {
        EccoPaths.modelsDir.appendingPathComponent(preset.fileName, isDirectory: false)
    }

    public static func mmprojURL(for preset: ModelPreset) -> URL? {
        guard let mmprojFileName = preset.mmprojFileName, !mmprojFileName.isEmpty else {
            return nil
        }
        return EccoPaths.modelsDir.appendingPathComponent(mmprojFileName, isDirectory: false)
    }

    public static func isMainModelInstalled(_ preset: ModelPreset) -> Bool {
        fileMeetsMinimumSize(modelURL(for: preset), minBytes: 50_000_000)
    }

    public static func isMMProjInstalled(_ preset: ModelPreset) -> Bool {
        guard let mmURL = mmprojURL(for: preset) else { return true }
        return fileMeetsMinimumSize(mmURL, minBytes: 50_000_000)
    }

    public static func isInstalled(_ preset: ModelPreset) -> Bool {
        isMainModelInstalled(preset) && isMMProjInstalled(preset)
    }

    public static func activeModelBundle() -> ActiveModelBundle? {
        let omni = omniPreset
        guard isInstalled(omni) else { return nil }
        return ActiveModelBundle(modelURL: modelURL(for: omni), mmprojURL: mmprojURL(for: omni))
    }

    public static func activeModelURL(for preferences: UserPreferences) -> URL? {
        activeModelBundle()?.modelURL
    }

    private static func fileMeetsMinimumSize(_ url: URL, minBytes: Int64) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else {
            return false
        }
        return size.int64Value > minBytes
    }
}
