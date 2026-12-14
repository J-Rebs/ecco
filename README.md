# Ecco v2

A warm, private, everyday AI assistant built natively for **Apple Silicon Macs** (`M1`/`M2`/`M3`/`M4`+, including 8 GB Macs) — **no terminal commands and no separate Ollama installation required**.

## Designed for Everyday Life
- **Meal Planning:** Uses your saved Household & Meal Notes to plan weekly dinners and grocery lists.
- **Live Local Weather:** Natural-language weather questions fetch live Open-Meteo forecasts (zero API keys) and render a clean 5-day weather card.
- **Document & PDF Summaries:** Drag and drop any PDF, recipe, letter, or `.txt`/`.rtf` file right onto the window for plain-English takeaways.
- **Private on Your Mac:** Embedded Apple Silicon Metal `llama-server` runs your chosen 1B–3B local model directly on-device (`~/Library/Application Support/Ecco/`).

## Install (No Terminal Required)
1. Download **`Ecco-macOS-arm64.dmg`** from GitHub Releases.
2. Open the disk image and drag **Ecco** into **Applications**.
3. On first launch, pick **Balanced (Recommended, ~1.5 GB)**, **Extra Capable (~2.0 GB)**, or **Fast & Light (~700 MB)** (LiquidAI LFM & Mistral Ministral) and click **Download & Start**.

### Homebrew Cask (Optional)
A ready-to-publish cask template lives in [Casks/ecco.rb](Casks/ecco.rb) (`app "Ecco.app"`).

## Build & Package From Source (macOS Command Line Tools)
```bash
# Run compiler + pure-Foundation unit tests
./scripts/build.sh --test

# Download standalone Apple Silicon llama-server runtime and assemble dist/Ecco.app
./scripts/bundle_app.sh

# Create drag-and-drop dist/Ecco-macOS-arm64.dmg
./scripts/build_dmg.sh
```
