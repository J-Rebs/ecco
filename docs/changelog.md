# Ecco Changelog & Tuning Log

A concise log of architectural changes and local-inference experiments as Ecco evolves.

## 2026-12-06 — Finite Java Tool Forge (`/forge`), 4-Gate Grader, Multi-Tool Composition, & Grug Trim

### Explicit Mode & Percentage Visualizer + Fast Metal `/forge` Fix
- **Explicit `[MODE: ...]` cockpit display with `%` completion bars (`ProgressVisualizer` + `OllamaModelClient`)**:
  - Replaced compact stage crumbs with unmistakable plain-English modes and percentage bars on every stage: `[MODE: SENDING]`, `[MODE: LOADING MODEL] [████░░░░] ~50% into RAM/GPU`, `[MODE: PROCESSING] reading ~480 tok [████░░░░] ~50%`, `[MODE: WRITING] [██░░░░░░] 25% (~150/600 tok @ 21.0 tok/s)`, and `[MODE: RUNNING TOOL]`.
  - Added a real-time cold-load `/api/ps` watcher (`startColdLoadWatcher` → `InferenceObserver.onModelLoaded()`) so `LOADING MODEL` transitions to `PROCESSING` at the exact moment Ollama finishes loading weights into RAM/GPU.
- **Fixed `/forge` speed (`6m` → `~25s`) & observer wiring**:
  - Wired `PhaseHandle` observers into `ToolForge` (per attempt `forge 1/2`, `forge 2/2`, plus `grading`) and `/compact`, added explicit Gate 1–2 status messages, and defaulted `/forge` to Metal-accelerated `Ministral-3-3B` (`~21 tok/s`, keeping `--deep` optional for 7B CPU).
- **Fixed `/forge` `javac` failure root causes (`ToolForge`, `ModelClient`, `OllamaModelClient`, `ChatCli`)**:
  - Fixed `ToolForge.extractJavaSource` grabbing a plain fenced ```` ```TEST_ARGS``` ```` block instead of the ```` ```java ```` block (now prefers explicit ```` ```java ```` fences, scans all fences for `class ` / `implements Tool`, and recovers partial code from unclosed fences).
  - Raised `/forge` reply budget from `600` → `1400` tokens via `ModelClient.withReplyBudget(1400)` + added `looksTruncated(...)` detection and a copyable 12-line `Tool` skeleton in `FORGE_SYSTEM_PROMPT`.
  - Recorded `/forge` outcomes into `SessionMemory` (`ChatCli.recordForgeOutcome`) so follow-up questions in chat accurately reflect whether forging succeeded or failed.

### Single-File Java Tool Forge (`/forge`), 4-Gate Grader, & `ToolComposer`
- **Defined Ecco's 4 Core Goals (`README.md`)**: Everyday hardware + readable Java 21, small finite auditable tools ("one-screen rule"), multi-tool composition over monoliths, and guarded self-extension (`Forge & Grade`).
- **Built runtime single-file `.java` plugin compilation & `/forge <goal>` (`com.ecco.tools.forge`)**:
  - `JavaSourceToolCompiler` compiles standalone `.java` `Tool` files at startup or `/plugins reload` in ~150 ms via JDK 21's `javax.tools.JavaCompiler` (zero Maven rebuild) and wraps every loaded tool in `SafeToolGuard` (hard-enforcing `requiresApproval() == true` and `2,400`-char output caps).
  - `ToolGrader` grades candidate tools across **4 objective gates** (`0–10` scorecard, `>= 7/10` to pass): Gate 1 (`<= 180` non-blank lines + read-only/no-shell static audit), Gate 2 (`javac` compilation + `Tool` contract check, with 1 self-healing diagnostic retry in `ToolForge`), Gate 3 (`[y/N]`-approved `10s` sandboxed smoke test), and Gate 4 (captured-output relevance rubric).
  - Shipped `plugins/CsvSummaryTool.java` (`csv_summary`) as both a deterministic local CSV/TSV record stats tool (`sum`, `mean`, `min`, `max`) and the reference 1-screen Java plugin.
- **Built `ToolComposer` (`com.ecco.tools.ToolComposer`)**:
  - Adds a duplicate `(tool, args)` circuit breaker, a concise step-ledger breadcrumb (`[chain step K/4 done: ...]`), and dynamic URL-to-`WEB` follow-up routing so 3B models compose small finite tools cleanly.
- **`[Blog Topic]` Code > Prompts: Why Small Local Models Belong in Compiled Java, Not Markdown**:
  - *Observation:* Modern AI frameworks push logic, constraints, and workflows into sprawling `.md` prompt files. On a 200B cloud model, `.md` wishes work most of the time; on a **3B local model**, prose rules silently degrade under context pressure and burn prompt tokens on every single turn.
  - *Why Java Wins Locally:* Expressing routing (`ToolRouter`), chaining (`ToolComposer`), safety (`SafeToolGuard`), and even newly forged tools in **compiled Java 21** gives `0 ms` token-free execution, IDE `Cmd+Click` legibility, JUnit verification, and **`javac` itself as Gate 1** before LLM-written code can ever run.

### Grug Simplification: Trimming Premature Abstraction, Keeping Sharp Tools & Unix Pipes

- **Removed `Piazza` (`./piazza/`, `/piazza`, `/pattern`, `--space`) and kept pure `ecco` primitives**:
  - Kept **`-a` / `--ask` + piped `stdin`** (`ChatCli.runOneShot` with clean `stdout` for Unix pipelines), **`search_files`** (`SearchFilesTool` pure-Java workspace grep), and **per-plugin `"keywords"` routing + `./plugins/<bundle>/*.json` subfolder bundles** (`PluginLoader` + `ToolRouter`).
- **`[Blog Topic]` Overcomplicating for the Sake of It (Why AI Coding Makes Premature Abstraction dangerously cheap)**:
  - *What happened:* Because AI can generate 400 lines of clean Java in 30 seconds, it was effortless to invent a whole meta-framework (`Piazza` town squares, shared spaces, pattern files, `gusti` flavors, `andare` workflow DSLs) before we actually needed any of it.
  - *Lesson ("Zero-Cost Code != Zero-Cost Complexity"):* AI drops the cost of *writing* abstractions near zero, which multiplies the temptation to build castles in the air. Every new noun (`space`, `pattern`, `flavor`, `tappa`) still taxes the *human's* mental model. Stepping back and deleting 250 lines—realizing all we actually needed was **better tools, subfolder bundles on disk, `<1 ms` keyword routing, and `-a` Unix pipes**—kept Ecco legible and Grug-simple.

## 2026-12-05 — 100%-Local 3-Tier Context, Permissioned Tools, Automatic Think Relay, & Progress Visualizer

### OSRM + Open-Meteo Route/Corridor Planner (`route_weather`) & Smarter Fetch/News Tools
- **Eliminated 3B spatial/direction hallucinations with `RouteWeatherTool` (`route_weather`, `ToolCategory.NAVIGATION`)**:
  - Small local models store city/highway co-occurrences (`I-40` ↔ `Amarillo`, `I-80` ↔ `Reno/Sacramento`) rather than a 2D map, causing backwards directions (`I-40 E` to go west!) and dangerous winter passes (Donner Pass in January).
  - Built zero-key `route_weather` combining **OpenStreetMap OSRM** (exact driving miles, hours, spherical compass bearings like `San Francisco is WEST of Albuquerque`, and ordered highway shields `I-40 W → CA-58 W → I-5 NW → I-580 W`, plus optional `via` detour comparisons) with **5-checkpoint Open-Meteo** sampling along the route polyline for road elevation (ft), live weather, and historical monthly snowfall/freezing nights (`[HIGH ELEVATION / SNOW-ICE WATCH]`).
- **Upgraded `FetchUrlTool` ("Smarter Curler" v2) & `WebSearchTool` (`source="news"`)**:
  - Added `focus` keyword windowing ("grep for web pages" so long articles return matching middle paragraphs instead of just top boilerplate), native **RSS 2.0 / Atom XML feed parsing**, pretty JSON compaction, and `include_links="true"` link discovery to `fetch_url` (while steering `RunCommandTool` away from raw shell `curl` URL-guessing).
  - Added zero-key **Google News RSS (`source="news"`)** and optional `$ECCO_BRAVE_API_KEY` support to `web_search`.

### Stage-Aware Inference Pipeline Visualizer (`SEND → LOAD → PROCESS → WRITE`)
- **Refined the local LLM mental model & live progress visualization (`InferenceObserver` + `ProgressVisualizer`)**:
  - Locally over loopback (`127.0.0.1:11434`), passing JSON bytes takes `<1 ms`, whereas pre-reply latency actually splits into **cold weight loading** (SSD → RAM/Metal GPU) vs. **prompt processing / prefill** (building the KV attention cache).
  - Added `InferenceObserver` + Ollama `/api/ps` residency check (`ModelClient.isModelLoaded`) so the live bar shows explicit, non-contradictory pipeline stages:
    1. **`1/3 SEND`** — Passing `~N` prompt tokens + routed tool count (`+K tools`).
    2. **`LOAD MODEL`** *(shown only when cold in `/api/ps`)* — Warming RAM/GPU weights (eliminating the old bug where the bar climbed to `95%` and then flipped *backwards* to `"loading"`).
    3. **`2/3 PROCESS`** — Reading/prefilling input tokens into KV cache (`sent Nt ✓ → 2/3 PROCESS → write`).
    4. **`3/3 WRITE` / `3/3 TOOL`** — Locks in measured prefill time (`proc 1.4s ✓`) on the first token and tracks live output tokens vs. dynamic `replyTokenBudget` (`~142/600 tok`) with live generation `tok/s` (plus a live spinner while approved tools execute).
  - Updated the post-reply receipt footer to use the exact same stage breakdown: `[Ministral-3-3B · (load Xs →) proc N tok (P tok/s) → wrote M/600 tok [bar] (W tok/s) · Ts]`, making previously hidden cold-load seconds explicit.

### Smart Intent Tool Routing, Open Web/Weather Tools, & 3B Speed Boost
- **Fixed road-trip stress-test bugs**:
  - Added `<1 ms` **`ToolRouter`** (`WORKSPACE`, `WEB`, `WEATHER`, `SYSTEM`, `REASONING`; `/tools smart` default) so non-code prompts never see `WORKSPACE` tools (`index_project` can't fire during a road-trip question!) and casual chat sends `0` tool schemas.
  - Prevented raw `[TOOL_CALLS]...` token leaks when `MAX_TOOL_STEPS` is reached by adding an explicit final-synthesis prompt and stripping stray `[TOOL_CALLS]` artifacts.
  - Filtered generic tool/chat words (`curl`, `web`, `search`, `tooling`) out of `LocalMemoryIndex` stopwords so meta-instructions don't trigger unrelated `autoRecall` hits.
- **Built zero-API-key Web Search, Smarter Curler, & Weather/Climate tools (`com.ecco.tools`)**:
  - `web_search` (`WebSearchTool`): queries official public JSON APIs—Wikipedia MediaWiki Search + REST lead summary, Hacker News Algolia (`source=tech`), or optional local `$ECCO_SEARXNG_URL` (avoiding anti-bot/CAPTCHA-gated HTML scraping).
  - `fetch_url` (`FetchUrlTool`): fetches `http/https` pages, strips `<script>`/`<style>`/HTML tags, and returns clean readable text (`2,000`-char cap).
  - `weather_climate` (`WeatherClimateTool`): powered by open-source **Open-Meteo** (zero API key)—returns live 5-day weather forecasts (°F, wind, rain, snowfall) *plus* historical monthly climate averages (`month=1..12` via Open-Meteo ERA5 archive: avg highs/lows, freezing nights, precipitation, snowfall).
- **Speed tuning (and why not AirLLM)**:
  - *Why not AirLLM:* AirLLM streams individual transformer layers off SSD on every single token to fit 70B models on small GPUs, which runs at ~0.05–0.1 tok/s (~10–20s per word) because SSD bandwidth (~2 GB/s) is ~50× slower than M2 unified memory (~100 GB/s).
  - *What actually sped up local 3B:* Increased 3B Metal GPU offload from `8` → **`20` of 26 layers** (`num_gpu=20`, ~1.6 GB wired—still safe on 8 GB RAM), bumped `num_batch` to `256`, raised `keep_alive` to `10m` (eliminating 20s cold reloads while reading; still unloads immediately via `keep_alive: 0` on `/exit`), capped runaway essays (`num_predict=600`, `--max-reply-tokens`), and pruned unused tool schemas via `ToolRouter`.
- **`[Blog Topic]` The Open-Web Access Wall & Local Data Gravity (Why Local Models Shine On-Device)**:
  - *Observation:* Most "run LLMs locally!" discussions obsess over model weights and RAM, assuming tools are trivial. In practice, giving a zero-key local model general web search immediately hits an **anti-bot / infrastructure wall**—major search crawlers block anonymous CLI requests with CAPTCHAs, modern sites require headless browsers, and cloud AI apps quietly bundle expensive proprietary search & scraping fleets behind one API.
  - *Implication ("Data Gravity"):* Local small models aren't miniature Perplexities—and trying to force them to be fights their natural advantage. Where local models have an **unfair superpower** over cloud AI is **high-trust, zero-latency access to what already lives on your computer or behind structured endpoints**: local codebases, git history, logs, configs, SQLite/CSV data, personal notes, and deterministic open JSON/RSS APIs (like Open-Meteo). Local AI wins on *private context + specialized structured tools*, not raw open-web crawling.

### Extensible Plugin System & Path Resolution Fix
- **One-shot path resolution (`ProjectIndexer` + `ReadFileTool`)**:
  - `ProjectIndexer` now formats indexed paths relative to the working directory when indexing subdirectories (e.g., `src/main/java/...` instead of `main/java/...`), and `ReadFileTool` falls back to case-insensitive unique filename/suffix lookup across the workspace (reporting candidates cleanly when ambiguous) so prompts like `"read fileinspector.java"` succeed in a single turn.
- **Drop-in Plugin Architecture (`com.ecco.tools.plugin` + `./plugins/*.json`)**:
  - Added zero-compile declarative JSON command plugins (`JsonCommandTool` + `PluginLoader`) alongside a Java `ServiceLoader` SPI (`ToolPlugin`), managed live via `/plugins` (`list`, `reload`, `enable`, `disable`) and `--plugins <dir>`.
  - Enforced strict Grug safety on plugins: mandatory `[y/N]` user approval, POSIX single-quote escaping on every `{{param}}` placeholder (preventing shell injection), closed `stdin`, bounded timeouts (`1–60s`), and output caps (`<= 2500` chars).
  - Added active-schema budget tracking (`<= 7` recommended active tools on 3B models) so plugins can ship disabled by default (`plugins/git-recent-commits.json`) and be toggled on only when needed.
- **`[Blog Topic]` "Build-Time Frontier × Run-Time Local" Hybridization (Compiling Intelligence into Local Tools)**:
  - *Thesis:* A 3B model on an 8 GB laptop has limited raw world knowledge, **but** it is surprisingly strong at calling clean, deterministic tools and summarizing structured output. Instead of sending private data or API keys to the cloud at runtime, use a frontier coding model (Gemini, Claude, Antigravity) **at build time** to write sharp, bounded `./plugins/*.json` tools—then execute them **100% locally inside Ecco at runtime** with zero cloud dependency.
  - *Key engineering nuance ("The 3B Schema Tax"):* You can't blindly load 30 plugins at once into a 3B model—each tool's JSON schema eats ~80–120 tokens per turn and routing accuracy degrades past ~6–8 simultaneous tools. Selective plugin activation (`/plugins enable|disable`) solves this cleanly.

### Grounding, Explicit Tool Scope Limits, & Smear-Proof Progress Fix
- **Diagnosed & fixed blind Go codebase hallucination on `"index this project"`**:
  - Raised `FileInspector` directory depth from `3` → `7` so deep Java packages (`src/main/java/com/ecco/.../*.java`) aren't cut off before reaching source files.
  - Added Grug-simple, read-only **`ProjectIndexer` + `IndexProjectTool` (`index_project` tool & `/index [dir]` command)**: scans manifests (`pom.xml`, `package.json`, etc.), file paths, and top-level class/function declarations in `<20 ms`, saves to `context/project-index.md`, and **embeds an explicit Scope & Limits disclaimer** (shallow map only; method bodies, ASTs, and call graphs are *not* read) so neither you nor the LLM over-assumes what was indexed.
  - Added `Tool.scopeAndLimits()` and `Tool.safetyWarning(...)` across all tools (visible in `/tools` and on every `[y/N]` approval prompt, with an extra `[!] CAUTION` banner if `run_command` contains risky tokens like `rm`, `sudo`, or `git reset --hard`).
  - Grounded `executeDeepThinkRelay`: passes recent conversation turns + verified tool outputs into the 7B thinker so it never runs blind in an empty room, and tightened system/tool prompts to forbid guessing unseen files.
- **Fixed multi-line progress bar smearing & child TTY hijacking**:
  - Detached child `stdin` (`Redirect.PIPE` + close) in `OllamaLocalRuntime` and `RunCommandTool` so `ollama serve` / `llama-server` cannot attach to the terminal TTY or alter carriage-return flags.
  - Hardened `ProgressVisualizer` with explicit `\033[1G\033[2K` + temporary line-wrap guard (`\033[?7l`..`\033[?7h`) and concise model labels.

### What We Built (Zero Cloud, Zero API Keys)
1. **3-Tier Local Context System (`SessionMemory` + `ScrollingContextManager` + `LocalMemoryIndex`)**:
   - **Tier 1 (Working Memory):** Hot recent turns in `SessionMemory`, aligned to `num_ctx - 512`.
   - **Tier 2 (Scrolling Summary):** Evicted turns are drained from `SessionMemory` and folded instantaneously (`0 ms`, zero extra RAM) into a bounded rolling summary pinned under the system prompt; `/compact` compresses the full conversation into an LLM-written summary to reclaim context.
   - **Tier 3 (Local BM25 Recall):** Pure-Java BM25 + recency search across `ecco-chats/*.txt` and `context/*.md` (`0 MB` extra model RAM). Injects only the top 2 matching snippets right before the latest user message (keeping the system prefix static for Ollama KV-cache reuse). Also exposed manually via `/recall <keywords>`.
2. **Permissioned Local Tools (`com.ecco.tools`)**:
   - Wired Ollama native tool calling (`tools` + `tool_calls` + `Role.TOOL`) for `read_file`, `list_files`, and `run_command` (e.g., `curl` for web info, `git status`, `mvn test`).
   - Every filesystem and terminal tool requires explicit `Allow? [y/N]` user approval (default `N`), runs with a 15-second timeout, and truncates output to fit `num_ctx`. Toggleable via `/tools on|off`.
3. **Automatic Local Deep-Think Relay (`escalate_to_thinker` + `/think`)**:
   - The fast local 3B model can automatically decide to hand off hard reasoning/coding tasks to the larger local 7B thinker (`--think-model`, default `mistral`).
   - Sequentially unloads the 3B model (`keep_alive: 0`) → runs the 7B model on the distilled brief via safe CPU `mmap` → unloads 7B → returns cleanly to the fast 3B model, so two models never compete for 8 GB RAM simultaneously.
4. **Rich Multicolor Markdown & Native HTML Terminal Display (`com.ecco.ui.ReplyRenderer` + `ProgressVisualizer`)**:
   - Replaced the distracting raw token-by-token markdown ticker with a calm single-line progress bar (`reading ~N tok` → `writing reply ~N tok`) followed by one richly styled block via `ReplyRenderer`:
     - Multicolor Markdown: `#`/`##`/`###` heading hierarchy, **bold**, *italic*, ~~strikethrough~~, highlighted `inline code`, clickable OSC-8 links, purple `┃` blockquotes, Unicode box-drawn tables, and syntax-highlighted fenced code blocks.
     - Native HTML rendering: handles HTML fragments (`<h1>`–`<h3>`, `<p>`, `<b>`/`<i>`, `<ul>`/`<ol>`/`<li>`, `<table>`, `<blockquote>`, `<a href>`, `<span style="color:...">`, and HTML entities) while leaving fenced ` ```html ` code blocks untouched as literal highlighted source code.
     - Color-coded `you [ctx X% left] >` prompt (green ≥ 50%, yellow 20–49%, red < 20%) and `/stream [on|off]` toggle.
5. **Local Speed & Quality Tuning + Temporal-Aware Recall Fixes**:
   - Tuned `MistralLocalProfile` per model size on 8 GB Apple Silicon Macs: `Ministral-3-3B` (~2.15 GB, GQA 4×) uses `num_ctx=4096` (~210 MB KV cache) + light hybrid Metal GPU offload (`num_gpu=8`, ~650 MB wired) for ~12–14 tok/s replies with plenty of room for tool outputs and diagrams, while 7B `mistral` stays at `num_ctx=2048` + CPU `mmap` (`num_gpu=0`).
   - Reserved ~400 tokens for native tool JSON schemas plus 512 tokens for replies inside `ModelProfile.recommendedMaxMemoryTokens` so `you [ctx X% left] >` accurately reflects remaining room before Ollama truncates.
   - Upgraded `LocalMemoryIndex` to **temporal-aware BM25**: parses natural time cues (`today`, `yesterday`, `last night`, `last week`, `YYYY-MM-DD`) to boost matching-time memories, stamps recalled snippets with relative local timestamps (`yesterday 07:40`), and enforces a strict `autoRecall` relevance threshold so generic follow-ups never pull distracting unrelated chats.
   - Added `--temperature` (default `0.3` for Mistral) and a tighter English-first default system prompt to cut rambling and small-model code typos.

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
