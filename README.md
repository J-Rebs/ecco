# Ecco v2

A warm, private, everyday AI assistant built natively for **Apple Silicon Macs** (`M1`/`M2`/`M3`/`M4`+, including 8 GB Macs) — **no terminal commands and no separate Ollama installation required**.

## Designed for Everyday Life
- **Meal Planning:** Uses your saved Household & Meal Notes to plan weekly dinners and grocery lists.
- **Live Local Weather:** Natural-language weather questions fetch live Open-Meteo forecasts (zero API keys) and render a clean 5-day weather card.
- **Document & PDF Summaries:** Drag and drop any PDF, recipe, letter, or `.txt`/`.rtf` file right onto the window for plain-English takeaways.
- **Private on Your Mac:** Embedded Apple Silicon Metal `llama-server` runs your chosen 1B–3B local model directly on-device (`~/Library/Application Support/Ecco/`).

## Install (No Terminal Required)
- **Direct download:** [Download Ecco-macOS-arm64.dmg (v2.0.0, 15 MB)](https://github.com/J-Rebs/ecco/releases/download/v2.0.0/Ecco-macOS-arm64.dmg) — also listed on the [GitHub Releases page](https://github.com/J-Rebs/ecco/releases/tag/v2.0.0) (requires an Apple Silicon Mac `M1`/`M2`/`M3`/`M4`+ running macOS 13 Ventura or later).

1. Download **`Ecco-macOS-arm64.dmg`**.
2. Open the disk image and drag **Ecco** into **Applications**.
3. **First launch (unsigned app notice):** Because Ecco is ad-hoc signed rather than notarized with a paid Apple Developer ID, macOS may warn about an unidentified developer the first time you open it. **Right-click (or Control-click) `Ecco` in Applications → click Open → click Open** (or go to **System Settings → Privacy & Security → Open Anyway**).
4. On first launch inside Ecco, pick **Balanced (Recommended, ~1.5 GB — LFM 2 2.6B)**, **Extra Capable (~2.0 GB — Ministral 3 3B)**, or **Fast & Light (~700 MB — LFM 2.5 1.2B)** and click **Download & Start Using Ecco**. No Ollama or separate tools needed.

- **DMG SHA-256 (`v2.0.0`):** `714f07110f0784fb8b81fada21ee68d320f0fa69e43f46ba81f88c90f029dd9b`

### Homebrew Cask (Optional)
A ready-to-publish cask template with the verified `v2.0.0` SHA-256 lives in [Casks/ecco.rb](Casks/ecco.rb) (`app "Ecco.app"`).

## Build & Package From Source (macOS Command Line Tools)
```bash
# Run compiler + pure-Foundation unit tests
./scripts/build.sh --test

# Download standalone Apple Silicon llama-server runtime and assemble dist/Ecco.app
./scripts/bundle_app.sh

# Create drag-and-drop dist/Ecco-macOS-arm64.dmg
./scripts/build_dmg.sh
```
