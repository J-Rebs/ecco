# Ecco Changelog & Tuning Log

A concise log of architectural changes and local-inference experiments as Ecco evolves.

## 2026-12-04 — Hyper-Tuning Ecco for Local Mistral on 8 GB Apple Silicon

### Problem Observed
Running the default 7B `mistral` model (`4.1 GB` Q4 weights) on an **Apple M2 with 8 GB unified RAM** froze macOS immediately after sending the first chat message:
- Pulling only writes weights to disk; Ollama loads weights into memory lazily on the first `/api/chat` call.
- With ~6.7 GB already used by macOS and the IDE, loading 7B `mistral` onto the Metal GPU attempted to wire ~5–6 GB of non-swappable GPU memory, starving WindowServer and locking up the machine.

### What We Changed
1. **Added a pluggable OOP `ModelProfile` layer (`com.ecco.model.profile`)**:
   - `HardwareProfile`: detects host physical RAM, CPU core count, and Apple Silicon architecture via the JDK without external shell commands.
   - `ModelInferenceOptions`: immutable value object for local inference parameters (`num_ctx`, `num_gpu`, `num_thread`, `num_batch`, `low_vram`, `use_mmap`, `keep_alive`) with clean CLI override merging.
   - `ModelProfile` + `ModelProfileRegistry`: strategy/registry pattern matching model names to model-family tuning profiles, with `DefaultModelProfile` as a neutral fallback so future local models (e.g. Gemma, Llama, Qwen) can be added cleanly without changing the CLI loop or storage layer.
2. **Optimized `MistralLocalProfile` for local Mistral on constrained RAM**:
   - Switched the default model from 7B `mistral` (`4.1 GB`) to **`ministral-3:3b`** (`3.0 GB`, Apache 2.0, native function calling and JSON output)—the smallest official Mistral AI model on Ollama, roughly 2× faster per token than 7B.
   - On `<= 10 GB` RAM machines, automatically configures Ollama for anti-freeze execution:
     - `num_gpu=0` + `use_mmap=true`: keeps weights memory-mapped on CPU instead of wired GPU RAM so macOS can page file cache freely and never freezes.
     - `num_thread=4` (half of M2's 8 cores): targets the 4 Performance cores and leaves the 4 Efficiency cores free for macOS/IDE responsiveness.
     - `num_ctx=2048`, `num_batch=128`, `low_vram=true`: keeps KV-cache and prompt-eval scratch buffers compact.
     - `keep_alive="2m"` + aligned session memory budget (`1536` tokens, reserving `512` tokens for replies).
   - On `16 GB+` machines, automatically scales back up to full GPU acceleration and wider context windows (`4096` / `8192`).
3. **Automatic memory release on exit and model switch**:
   - Added `ModelClient.unloadModel(...)` (implemented in `OllamaModelClient` via `keep_alive: 0`).
   - `ChatCli` unloads the previous model whenever you switch via `/model <name>` (preventing two models from competing for 8 GB RAM) and unloads the active model on exit (`finally` block + JVM `Ctrl+C` shutdown hook).
4. **CLI tuning overrides for experimentation**:
   - Added `--num-ctx`, `--num-gpu`, and `--num-thread` (and `ECCO_NUM_CTX`, `ECCO_NUM_GPU`, `ECCO_NUM_THREAD`) so you can safely experiment with partial GPU offloading (e.g. `--num-gpu 6`) or 7B `mistral` without editing code.
5. **One-start CLI (`./ecco`) with managed local runtime**:
   - Added `LocalRuntime` + `OllamaLocalRuntime` so Ecco auto-starts `ollama serve` quietly if it isn't running, reuses an existing server if one is already up, and shuts down its managed child process cleanly on exit (no second terminal required; disable with `--no-autostart`).
   - Added `./ecco` launcher script and defaulted storage directly to `./ecco-chats` (overridable via `--storage` / `ECCO_STORAGE_DIR`) so launching Ecco drops straight into chat with zero prompts.
   - Kept `LocalRuntime` pluggable so a future `LlamaServerLocalRuntime` (or in-process `java-llama.cpp` client) can replace Ollama cleanly.
6. **Local file inspection & Ecco-owned Markdown context files**:
   - Added `FileInspector` (`--file <path>`, `/file <path> [start-end] [question]`, `/files`, `/drop`): reads local text files (with line numbers and safe character truncation) or directory trees (skipping `.git`/`target`/`node_modules` and binary files) without blowing a `2048`-token context window.
   - Added `ContextFileStore` (`<storageDir>/context/*.md`): auto-creates an editable `ecco-context.md`, records examined files, and adds `/context`, `/context save [name]` (`/summarize`), `/remember <note>`, `/context load <name>`, and `/context unload` so Ecco creates and reloads its own distilled context files across sessions.

### Bug Fix — `ministral-3:3b` Fused `mmproj` Crash on Ollama 0.40.21
- Ollama's library tag `ministral-3:3b` fuses 222 vision (`mmproj`) tensors and 236 text tensors (`458` total) into a single GGUF, which Ollama `0.40.21`'s embedded `llama-server` runner rejects (`expected 458, got 236`).
- Switched `MistralLocalProfile.RECOMMENDED_MODEL` to Mistral AI's official text-only Hugging Face GGUF: **`hf.co/mistralai/Ministral-3-3B-Instruct-2512-GGUF:Q4_K_M`** (~2.15 GB). This bypasses the `mmproj` loader crash and drops ~800 MB of unused vision-encoder RAM.

### Mid-Reply Interruption (`Ctrl+C`)
- Added `CancellationToken` and cancellable streaming (`sendAsync` + stream `close()`) in `OllamaModelClient` and `OpenAiCompatibleModelClient` so aborting disconnects immediately and stops local inference.
- Hooked `SIGINT` (`Ctrl+C`) in `Main` + `ChatCli.interruptActiveRequest()`: pressing `Ctrl+C` while Ecco is thinking or streaming interrupts only that reply (preserving any partial tokens streamed so far and returning to `you > `); pressing `Ctrl+C` while idle exits cleanly (unloading the model and stopping managed Ollama).
- Added live `ctx X% left` indicator in the prompt (`SessionMemory.remainingTokens()` / `remainingPercent()`) and `/memory` output so you can watch context usage change in real time as you chat, attach `/file`s, or `/drop`/`/clear`.

### Why We Kept Auto-Managed Ollama (For Now)
- Investigated Hugging Face `Mistral-Small-4` (actually a 119B MoE model, ~67.6 GB at 4-bit—way beyond 8 GB RAM / 17 GB disk), `java-llama.cpp` `4.2.0` (single-JAR CPU-only, but predates `ministral-3:3b`), and `llama-server` (great future upgrade for KV-cache quantization).
- Auto-managed Ollama (`0.40.21`) gives zero extra installs, one-command `./ecco` startup, newest `ministral-3:3b` support, and Hugging Face GGUF support (`hf.co/...`), while `ModelClient` + `LocalRuntime` keep the door wide open to swap runtimes later.

### Next Experiments to Try
- Compare pure CPU (`--num-gpu 0`, default on 8 GB) vs. small partial GPU offload (`--num-gpu 6`) while watching Activity Monitor.
- Compare `ministral-3:3b` against 7B `mistral` (already cached locally) or `gemma3:1b-it-qat` via `/model <name>`.
- Optionally register a dedicated `GemmaLocalProfile` or test a Hugging Face `IQ3_XS` quant via `llama-server` (`--provider openai-compatible`).

## 2026-12-03 — Initial Ecco CLI Chatbot
- Built Java 21 CLI chatbot with pluggable `ModelClient` backends (`OllamaModelClient` and `OpenAiCompatibleModelClient`), bounded sliding-window `SessionMemory`, plain-text `.txt` session storage (`PlainTextSessionStore`), and offline JUnit 5 test suite.
