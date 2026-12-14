# Ecco v2 Specification — Native Local Assistant for Apple Silicon Macs

## 1. Product Vision & Target User
**Ecco** is a calm, private, double-click-installable Mac chat assistant designed for non-technical everyday users (e.g., parents or family members) running on **any Apple Silicon Mac (`M1`/`M2`/`M3`/`M4`+), including base 8 GB Unified Memory machines**.

- **Zero Terminal, Zero Ollama Required:** Users download a single `.dmg` from GitHub Releases (or install via Homebrew Cask) and drag **Ecco.app** into Applications.
- **Built for Everyday Life:** Friendly home cards and built-in local capabilities for **meal planning**, **live local weather**, **PDF & document summarization**, and **everyday writing/explaining**.
- **Privacy First:** Conversations, dietary notes, and attached PDFs stay strictly on-device (`~/Library/Application Support/Ecco/`). Only explicit weather lookups query the free, no-API-key Open-Meteo API.

---

## 2. Constraints & Design Principles (8 GB M-Series)
- **Single-model Metal footprint (~0.7 GB – 3.0 GB GGUF):** Never swap multiple large models or load >4B parameters into 8 GB RAM alongside macOS apps. Default context is `4096` tokens (`-ngl 99` full Metal GPU offload).
- **No external daemon prerequisites:** Bundle the official Apple Silicon `llama.cpp` `llama-server` binary + Metal libraries inside `Ecco.app/Contents/Resources/runtime/`. On first launch, Ecco downloads the user's chosen GGUF model once directly into `~/Library/Application Support/Ecco/models/`.
- **Graceful daily-life defaults over geek knobs:** Replace `--num-ctx`, `--think-model`, and CLI flags with **Home City**, **Household & Dietary Notes**, and plain-English model speed/quality cards.

---

## 3. Curated Local Models (8 GB Apple Silicon Safe)

| Tier | Display Name | Model ID / File | Size | Best For |
| :--- | :--- | :--- | :--- | :--- |
| `fast` | **Fast & Light** | `LFM2.5-1.2B-Instruct-Q4_K_M.gguf` (`LiquidAI/LFM2.5-1.2B-Instruct-GGUF`) | ~730 MB | Quick answers, smallest download, snappy replies |
| `balanced` *(default)* | **Balanced (Recommended)** | `qwen2.5-3b-instruct-q4_k_m.gguf` (`Qwen/Qwen2.5-3B-Instruct-GGUF`) | ~2.1 GB | Weekly meal planning, clear summaries, reliable tone |
| `capable` | **Extra Capable** | `Ministral-3-3B-Instruct-2512-Q4_K_M.gguf` (`mistralai/Ministral-3-3B-Instruct-2512-GGUF`) | ~2.9 GB | Deeper document analysis & longer writing tasks |

Users can also select an existing local `.gguf` file on disk in Settings or Setup.

---

## 4. Architecture

### Native Mac App Stack (Zero External Swift Package Dependencies)
- **UI (`Sources/EccoApp/`):** Native SwiftUI + AppKit targeting macOS 13+, built with standard Apple Command Line Tools (`swift build`).
- **Core Library (`Sources/EccoCore/`):**
  - `Models.swift` & `ModelCatalog.swift`: Conversations, messages, inline weather snapshots, document attachments, preferences, and GGUF preset catalog.
  - `LlamaRuntimeManager.swift`: Launches the bundled `Contents/Resources/runtime/llama-server` subprocess bound to `127.0.0.1:<free_port>`, polls `/health`, restarts cleanly when switching models, and terminates on quit.
  - `ModelDownloader.swift`: Background-safe `URLSessionDownloadDelegate` with live MB/percentage progress, cancellation, and atomic file placement.
  - `ChatClient.swift`: Async OpenAI-compatible SSE client (`POST /v1/chat/completions`, `stream: true`) with iterative `<think>...</think>` stripping.
  - `WeatherService.swift`: Natural-language weather intent detection + Open-Meteo geocoding & 5-day Fahrenheit forecast (zero API keys), rendering a rich inline **WeatherCard**.
  - `DocumentExtractor.swift`: On-device text extraction for `.pdf` (`PDFKit`), `.rtf`/`.html` (`NSAttributedString`), and `.txt`/`.md`/`.csv`, capped safely to head+tail within 8 GB context limits.
  - `PromptComposer.swift`: Composes warm, plain-English prompts blending saved `homeCity`, `dietaryNotes`, live `WeatherSnapshot`, and attached documents.
  - `ConversationStore.swift`: Plain JSON persistence in `~/Library/Application Support/Ecco/conversations/` and `preferences.json`.

---

## 5. UI Layout & Mom-Friendly User Flow
1. **First-Launch Guided Setup (`SetupView`):**
   - Shown only until a local GGUF model is installed.
   - Displays friendly cards (*Balanced · 2.1 GB Recommended* or *Fast & Light · 730 MB*) with a single **"Download & Start"** button and live progress bar (plus optional local `.gguf` file picker).
2. **Main Window (`MainWindowView`):**
   - Clean sidebar with a prominent **"New Chat"** button, searchable history, readable dates, a bottom **`Private · On This Mac`** badge, and **Settings (`Cmd+,`)**.
   - Empty chat opens the **Welcome Home Screen (`WelcomeHomeView`)** with time-of-day greeting and a 2×2 grid of colorful daily-life starter cards:
     - **Plan Meals** — uses saved Household & Dietary Notes to draft a dinner plan + grocery list.
     - **Check the Weather** — fetches live Home City (or requested city) forecast as a visual Weather Card.
     - **Summarize a Document** — opens a native file picker (or accepts drag-and-drop onto the window).
     - **Write or Explain** — drafts emails/notes or explains tricky jargon simply.
3. **Chat & Composer (`ChatView`):**
   - Full-window **drag-and-drop** highlight overlay for PDFs and text files.
   - Rounded message bubbles with Markdown support, Copy button, document chips, and rich inline **WeatherCard** (current temp, condition SF Symbol, high/low, 5-day strip).
   - Simple bottom bar: Paperclip attach button, multi-line text field, and Send / Stop toggle.
4. **Zero-Jargon Settings (`SettingsView`):**
   - **Home City**, **Household & Dietary Notes**, **Assistant Model** switcher, and **Open Data Folder** / privacy note.

---

## 6. Packaging & Distribution
- **App Bundle (`scripts/bundle_app.sh`):** Downloads pinned `llama.cpp` macOS arm64 binary release into `runtime-cache/`, builds `Ecco` in `-c release`, generates `AppIcon.icns`, assembles `dist/Ecco.app`, bundles `llama-server` + `*.dylib` + Metal shaders under `Contents/Resources/runtime/`, and ad-hoc signs the bundle.
- **Direct GitHub Download (`scripts/build_dmg.sh`):** Creates `dist/Ecco-macOS-arm64.dmg` with an `/Applications` drag-and-drop shortcut and prints its SHA256.
- **Homebrew Cask (`Casks/ecco.rb`):** Cask formula installing `Ecco.app` from GitHub Releases `Ecco-macOS-arm64.dmg`.
