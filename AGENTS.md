# Ecco — Agent Guide

Native SwiftUI macOS chat app backed by a bundled `llama-server` runtime.

## Build, Test, & Bundle
- **Build + test (always use this)**: `./scripts/build.sh --test`
- **Never run `swift build` or `swift test`**: this machine has Command Line Tools without full Xcode (`xcrun` fails on `PlatformPath`).
- **Build release `.app` bundle**: `./scripts/bundle_app.sh` -> writes signed `dist/Ecco.app` (run before asking the user to reopen the app).
- **Target constraints**: `arm64-apple-macos13.0` via `swiftc` — use macOS 12/13 SwiftUI APIs only (no macOS 14+ `ContentUnavailableView`, two-arg `onChange`, etc.).

## Module Map
- `Sources/EccoCore/` — models, `ConversationStore` (30-chat retention + pruning), prompt composition, `LlamaRuntimeManager`, chat client, services (`TripService`, `WeatherService`, `MacManualService`, `MarkdownParser`).
- `Sources/EccoApp/` — SwiftUI views (`MainWindowView`, `ChatView`, `SettingsView`, `WelcomeView`) and `AppViewModel`.
- `Sources/EccoTests/main.swift` — custom test runner invoked by `./scripts/build.sh --test`.
- Runtime chat/model storage lives in user app support; repo tests run standalone without requiring local GGUF weights.

## Reading Strategy
- Use built-in `read_file` for small files (`<200L` such as `ConversationStore.swift`, `SettingsView.swift`, `MainWindowView.swift`, `scripts/build.sh`).
- Use `andare_read_symbol` / `andare_search` for partial inspections of larger files (`AppViewModel.swift`, `ChatView.swift`, `EccoTests/main.swift`, `TripService.swift`, `MacManualService.swift`).
