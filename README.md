# Ecco

A warm, private, everyday AI assistant built natively in SwiftUI for **Apple Silicon Macs** (`M1`/`M2`/`M3`/`M4`+, including 8 GB Macs, running macOS 13 Ventura or later) — **no terminal commands and no separate Ollama installation required**.

Powered by a bundled Apple Silicon Metal `llama-server` (`llama.cpp` `b13267`) and **Liquid AI's `LFM3-Omni-2B`**, Ecco runs text chat, natural 24 kHz voice, and image understanding locally on your Mac.

## What Ecco Does

### Unified Local Multimodal Engine (`LFM3-Omni-2B`)
- **Single ~1.5 GB setup:** Downloads `LFM3-Omni-2B-Q4_K_M.gguf` and `mmproj-LFM3-Omni-2B-Q8_0.gguf` from [`LiquidAI/LFM3-Omni-2B-GGUF`](https://huggingface.co/LiquidAI/LFM3-Omni-2B-GGUF) straight into `~/Library/Application Support/Ecco/models/`.
- **Memory-aware context:** Automatically sizes the context window to **8,192 tokens** on 8 GB Macs and **16,384 tokens** on 16 GB+ Macs using `q8_0` KV cache and Metal GPU acceleration.

### Natural On-Device Voice Mode
- **Interactive voice companion:** Animated bouncing orb stage with local microphone capture, automatic pause detection, and optional auto-send after speaking.
- **Local 24 kHz neural speech:** Choose between **Ecco · Female** and **Ecco · Male** voices (with preview), configure reply speech mode (**When I Talk**, **Always**, or **Off**), toggle concise spoken summaries vs. full **Verbose voice** (**Read All** is always available per message), and tap to interrupt & talk.

### Vision & Context-Budgeted Documents
- **Image understanding:** Drag and drop or attach `PNG`, `JPEG`, `HEIC`, `WebP`, `BMP`, `TIFF`, or `GIF` images for on-device visual Q&A.
- **Document summaries:** Drag and drop or pick PDFs, `.rtf`/`.rtfd`, `.html`, `.txt`, and `.md` files for plain-English takeaways, with multi-page PDF text extraction, head+tail clipping, token-budget-aware prompt trimming, and automatic context-overflow retry.

### Live Cards & Native Mac App Handoff (Zero API Keys)
- **Weather:** Live current conditions, hourly strip, 7-day forecast, and feels-like/humidity/wind/UV metrics via Open-Meteo (defaults to your saved Home City), plus **Open in Weather**.
- **Trips & Routes:** Interactive MapKit route map (switchable map styles and recenter), driving distance and duration via Apple Maps (`MKDirections`) with OpenStreetMap/OSRM fallback, multi-day driving milestones, flight time comparison, and **Open in Maps**.
- **Verified Local Places:** Grounded restaurant, cafe, and local-spot searches via Apple Maps (`MKLocalSearch`) with an interactive pin map and **Open in Maps**, keeping recommendations anchored to verified businesses.
- **Stocks:** Live price, daily change, and 1-month sparkline via Yahoo Finance (company names, tickers, ETFs, indices, and crypto), plus **Open in Stocks**.
- **Optional Web Search:** On-demand DuckDuckGo search for explicit lookups or fresh/current-events queries, shown with clickable web source pills.

### Built-In Mac Guide Tab
- Dedicated **Mac** tab that locally indexes macOS's offline Apple Help guides for keyboard shortcuts, Window Tiling, Screenshots, AirDrop, Preview, Finder, and System Settings, citing local guide topics directly.

### Everyday Personalization, Markdown & Azulejo Design
- **Everyday Context:** Save your **Home City** and **Household & Meal Notes** in Settings for personalized weekly meal plans, grouped grocery lists, and local weather.
- **Native Markdown:** Renders headings, lists, Markdown tables, and copyable code blocks cleanly.
- **Azulejo Design System:** Includes **Azulejo Light**, **Azulejo Dark**, and **Match Mac** appearance modes.

## Privacy & Local Storage
- **100% on your Mac:** Conversations, voice input & playback, attached images and documents, Home City and meal notes, and Mac User Guide lookups stay local under `~/Library/Application Support/Ecco/`.
- **Online only when triggered:** Live weather (Open-Meteo), trip routes & local places (Apple Maps, Open-Meteo, OpenStreetMap), stock quotes (Yahoo Finance), optional web searches (DuckDuckGo), and the one-time `LFM3-Omni-2B` model download from Hugging Face.
- **Chat retention & cleanup:** Keeps up to **30 chats** at once (auto-pruning the oldest above 30), with Settings actions to **Delete Older Than 30 Days**, **Keep Latest 10 Chats**, **Delete All Chats**, or **Open Data Folder in Finder**.

## Install

### Option 1: Build the Latest `v2` App From Source (Recommended)
The latest `LFM3-Omni-2B` voice, vision, Mac Guide, Azulejo themes, and live-card features live on the `v2` branch. Build and bundle `dist/Ecco.app` (or a drag-and-drop DMG) locally with macOS Command Line Tools:

```bash
./scripts/bundle_app.sh   # Assembles signed dist/Ecco.app with bundled llama-server
./scripts/build_dmg.sh    # Optional: packages dist/Ecco-macOS-arm64.dmg
```

### Option 2: Prebuilt Release (`v2.0.0`)
An earlier prebuilt disk image is available on GitHub Releases (note: `v2.0.0` predates the `LFM3-Omni-2B` voice/vision and live-card updates on `v2`):

- **Direct download:** [Download Ecco-macOS-arm64.dmg (v2.0.0)](https://github.com/J-Rebs/ecco/releases/download/v2.0.0/Ecco-macOS-arm64.dmg) — also listed on the [GitHub Releases page](https://github.com/J-Rebs/ecco/releases/tag/v2.0.0) (requires an Apple Silicon Mac running macOS 13 Ventura or later).
- **DMG SHA-256 (`v2.0.0`):** `714f07110f0784fb8b81fada21ee68d320f0fa69e43f46ba81f88c90f029dd9b`
- **Homebrew Cask (Optional):** A cask template for `v2.0.0` lives in [Casks/ecco.rb](Casks/ecco.rb) (`app "Ecco.app"`).

1. Open **`Ecco-macOS-arm64.dmg`** and drag **Ecco** into **Applications**.
2. **First launch (unsigned app notice):** Because Ecco is ad-hoc signed rather than notarized with a paid Apple Developer ID, macOS may warn about an unidentified developer the first time you open it. **Right-click (or Control-click) `Ecco` in Applications → click Open → click Open** (or go to **System Settings → Privacy & Security → Open Anyway**).
3. **First-launch model setup:** Inside Ecco, click **Download & Start Using Ecco** to fetch **Ecco Omni (`LFM3-Omni-2B`, ~1.5 GB)** automatically.

## Build, Test & Package From Source

Requires an Apple Silicon Mac (`arm64`), macOS 13+, and macOS Command Line Tools (full Xcode is not required — scripts invoke `swiftc` directly rather than `swift build`/`swift test`).

```bash
# Build EccoCore + Ecco and run the 19-test EccoTests suite (no GGUF weights needed)
./scripts/build.sh --test

# Fetch llama.cpp b13267 arm64 llama-server into runtime-cache/ and assemble dist/Ecco.app
./scripts/bundle_app.sh

# Create drag-and-drop dist/Ecco-macOS-arm64.dmg and print its SHA-256
./scripts/build_dmg.sh
```

## Project Layout

- `Sources/EccoCore/` — Core models, `ConversationStore`, `ModelCatalog`, `VoiceCatalog`, `PromptComposer`, `LlamaRuntimeManager`, `ChatClient`, `DocumentExtractor`, `SpeechTextFormatter`, `MarkdownParser`, and live/local services (`WeatherService`, `TripService`, `PlaceService`, `StockService`, `WebSearchService`, `MacManualService`).
- `Sources/EccoApp/` — SwiftUI views (`MainWindowView`, `WelcomeView`, `ChatView`, `SettingsView`, `EccoVoiceCompanionView`, `EccoTheme`, `MarkdownResponseView`, and live cards) plus `AppViewModel`, `VoiceController`, and `MacAppBridge`.
- `Sources/EccoTests/` — Standalone unit test suite invoked by `./scripts/build.sh --test`.
- `scripts/` — `build.sh`, `fetch_runtime.sh`, `bundle_app.sh`, and `build_dmg.sh`.
- `Casks/ecco.rb` — Homebrew Cask definition (`v2.0.0`).
