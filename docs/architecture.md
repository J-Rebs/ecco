# How Ecco Works

A short, accurate map of the codebase so you can read, modify, or experiment with any piece on its own.

## Request Flow

When you type a prompt into Ecco, one turn moves through a small, clean pipeline:

```text
stdin -> ChatCli -> 3-Tier Context (SessionMemory + ScrollingSummary + BM25 Recall)
           |  ^                        |
           |  |                        v
           |  +-- ToolRegistry <-- ModelClient (Ollama native tools + metrics)
           |      (y/N tools &         |
           |       think relay)        v
           v                    ProgressVisualizer -> ReplyRenderer
  PlainTextSessionStore         (live bar -> multicolor Markdown/HTML block)
  + ContextFileStore (.txt/.md)
```

1. **Startup (`Main` + `CliConfig` + `LocalRuntime`)**: Parses flags and `ECCO_*` environment variables, defaults storage to `./ecco-chats`, creates the `ModelClient` via `ModelClientFactory`, and wires `OllamaLocalRuntime` to auto-start/stop local `ollama serve` when needed.
2. **Model readiness & pull loop (`ChatCli.ensureModelReady`)**: Starts the managed local runtime if unreachable, then checks model availability and streams `POST /api/pull` progress if missing.
3. **File inspection & context files (`FileInspector` + `ContextFileStore`)**: `--file` / `/file` reads local text files (line-numbered, optional `start-end` range, safely capped to fit `num_ctx`) or directory trees and pins them into `SessionMemory`. Ecco also maintains plain-text Markdown context files in `<storageDir>/context/*.md` via `ecco-context.md`, `/remember`, and `/context save [name]`.
4. **Chat & tool loop (`ChatCli.handleUserMessage`)**: Appends your message to `SessionMemory` and disk, folds evicted turns into `ScrollingContextManager`, injects any Tier-3 BM25 recall snippets right before your question (keeping the system prefix KV-cache-stable), and calls `ModelClient.chatWithTools(...)`. If the model requests a file/shell tool, Ecco asks `Allow? [y/N]`; if it requests `escalate_to_thinker`, Ecco sequentially swaps to the deeper local `--think-model` and returns. Displays a live `ProgressVisualizer` bar while generating, then renders the finished answer via `ReplyRenderer` (or raw streaming with `/stream on`). On exit or `/model` switch, unloads the model (`keep_alive: 0`) and shuts down any managed runtime process.

## 3-Tier Local Context (`SessionMemory` + `ScrollingContextManager` + `LocalMemoryIndex`)

LLMs are stateless over HTTP—they only "remember" what is sent in each request's `messages` array. Ecco combines three pure-local tiers inside a tight `num_ctx` budget:

- **Tier 1 — Hot Working Memory (`SessionMemory`)**: Keeps the pinned system prompt + active context/files at index `0` and recent turns in a FIFO `ArrayDeque` bounded by `--max-messages` (`40`) and `num_ctx - 912` (reserving ~400 tokens for native tool JSON schemas and ~512 tokens for the model's reply; `3184` tokens on 3B `Ministral` at `num_ctx=4096`).
- **Tier 2 — Scrolling Summary (`ScrollingContextManager`)**: When old turns are evicted from `SessionMemory`, they are folded instantly (`0 ms`) into a compact rolling bullet summary pinned under the system prompt instead of vanishing. `/compact` asks the model to rewrite working memory into a fresh concise summary.
- **Tier 3 — Temporal-Aware Local BM25 Recall (`LocalMemoryIndex`)**: Pure-Java BM25 search over `context/*.md` and past `session-*.txt` logs (`0 MB` extra model RAM) using per-message timestamps. Detects time clues (`today`, `yesterday`, `last night`, `last week`, `YYYY-MM-DD`) to boost memories from that timeframe, stamps recalled snippets with relative times (e.g., `yesterday 07:40`), and enforces a strict automatic relevance threshold (`autoRecall`) so generic follow-ups aren't distracted by weak matches. Also runnable directly via `/recall <keywords>`.

## Permissioned Tools, Explicit Scope Limits, & Terminal UI

 Ecco keeps tools **Grug-simple, read-first, and explicitly bounded** so neither the user nor a small local model over-assumes what Ecco can see:

- **Intent-Routed Built-in Tools & Explicit Boundaries (`com.ecco.tools` + `ToolRouter`)**:
  - `ToolRouter` (`/tools smart`, default) classifies each turn in `<1 ms` across `WORKSPACE`, `WEB`, `WEATHER`, `SYSTEM`, and `REASONING` so casual chat sends `0` tool schemas (faster prompt eval) and non-code questions (e.g., travel/weather) never receive `WORKSPACE` schemas.
  - `index_project` (`/index [dir]`, `ProjectIndexer`): Read-only shallow structural map (max depth `7`, max `120` files; saves to `context/project-index.md` with an explicit disclaimer that method bodies/call graphs are not read).
  - `list_files` (`ListFilesTool`), `search_files` (`SearchFilesTool`), & `read_file` (`ReadFileTool`): Read-only directory listing, pure-Java workspace substring grep, and UTF-8 file slices (with workspace fuzzy unique filename lookup).
  - `web_search` (`WebSearchTool`) & `fetch_url` (`FetchUrlTool`): Zero-API-key search (Wikipedia Search + REST Summary, Google News RSS `source=news`, Hacker News `source=tech`, plus `$ECCO_SEARXNG_URL` / `$ECCO_BRAVE_API_KEY` upgrades) and a "smarter curler" supporting RSS/Atom XML feeds, JSON formatting, `focus` keyword paragraph extraction, and `include_links=true`.
  - `route_weather` (`RouteWeatherTool`, `NAVIGATION`): Combines OpenStreetMap OSRM driving geometry (miles, hours, true compass bearings, ordered highway shields, optional `via` detour) with 5-checkpoint Open-Meteo road elevation, live weather, and historical monthly freeze/snowfall alerts.
  - `weather_climate` (`WeatherClimateTool`): Zero-API-key live 5-day weather forecast **plus** historical monthly climate (`month=1..12` via Open-Meteo ERA5 archive: avg highs/lows, freezing nights, precipitation, snowfall).
  - `run_command` (`RunCommandTool`): Single shell command after `[y/N]` approval (`stdin` closed, `15s` timeout, `1500`-char cap, `[!] CAUTION` banner on risky commands).
  - *Multi-Step Tool Composition (`ToolComposer`):* Coordinates chaining 2–4 small finite tools per turn—breaking duplicate `(tool, args)` loops automatically, appending a concise step-ledger breadcrumb after each tool output, and dynamically unlocking `WEB` (`fetch_url`) if an intermediate tool surfaces `http/https` URLs.
  - *Single-File Java Forge, 4-Gate Grader, & Plugin Bundles (`com.ecco.tools.forge` + `com.ecco.tools.plugin` + `./plugins/**/*`):* `PluginLoader` discovers both `.json` command manifests and single-file `.java` `Tool` classes (compiled in memory via JDK 21's `javax.tools.JavaCompiler` and wrapped in `SafeToolGuard` so `requiresApproval() == true` cannot be overridden). `/forge <goal>` (`ToolForge` + `ToolGrader`) drafts a new finite `.java` tool (`<= 180` lines, read-only/compute APIs), self-heals `javac` diagnostics once if needed, runs a `[y/N]`-approved smoke test + `0–10` rubric scorecard, and saves passing tools (`>= 7/10`) to `./plugins/forged/`.
- **Unix Pipe / One-Shot Mode (`ChatCli.runOneShot`, `-a` / `--ask`)**: Reads piped `stdin`, routes runtime logs to `stderr`, and writes pure plain text to `stdout` so Ecco composes cleanly with standard CLI programs.
- **Grounded Local Deep-Think Relay (`escalate_to_thinker` / `/think`)**: Lets the fast 3B local model hand off complex math/reasoning tasks to a deeper local model (`--think-model`, default `mistral`). Carries recent conversation turns and any verified tool outputs gathered in the current turn so the deeper thinker never runs blind, unloads the fast model (`keep_alive: 0`) before loading the deep model, and unloads the deep model afterward so two models never share 8 GB RAM at once.
- **`ProgressVisualizer` & `ReplyRenderer` (`com.ecco.ui` + `InferenceObserver`)**: Driven by real-time `InferenceObserver` callbacks and Ollama `/api/ps` residency checks, renders a smear-free single-line stage pipeline (`[1/3 SEND → (LOAD MODEL) → 2/3 PROCESS → 3/3 WRITE / TOOL]`) plus a live spinner during tool execution, then formats the complete answer in rich multicolor Markdown & native HTML with a matching `load → proc → wrote` speed receipt. `/stream [on|off]` toggles raw token streaming, and `Ctrl+C` interrupts mid-reply via `CancellationToken`.

## Plain-Text Storage (`PlainTextSessionStore`)

Each session is a UTF-8 `.txt` file (`session-YYYY-MM-DD_HH-mm-ss.txt`) inside the folder you choose at startup:

```text
# Ecco Chat Session
# Session: session-2026-12-03_07-45-00
# Model: mistral
# Created: 2026-12-03T13:45:00Z

=== USER (2026-12-03T13:45:10Z) ===
Hello!

=== ASSISTANT (2026-12-03T13:45:12Z) ===
Hi! How can I help?
```

- Messages are appended immediately after each turn.
- Any message line starting with `=== ` (or `\=== `) is backslash-escaped on write and unescaped on read, so arbitrary text round-trips cleanly on `/load`.
- Mid-session `/model` and `/system` changes are logged as `=== NOTE (...) ===` blocks so the transcript stays truthful, and skipped when reloading conversation messages into memory.

## Model Providers (`ModelClient` + `ModelClientFactory`)

All model I/O sits behind `com.ecco.model.ModelClient`:

- **`OllamaModelClient` (`--provider ollama`, default)**: Uses JDK's built-in `HttpClient` against `/api/tags`, `/api/ps` (model RAM residency check), streaming NDJSON `/api/pull`, and streaming NDJSON `/api/chat`. Normalizes untagged names (`mistral` matches `mistral:latest`), emits real-time `InferenceObserver` events, applies hardware-aware inference tuning via `ModelProfileRegistry`, and unloads models (`keep_alive: 0`) on exit or model switch.
- **`OpenAiCompatibleModelClient` (`--provider openai-compatible`)**: Uses `/v1/models` and streaming SSE `/v1/chat/completions` with optional `Authorization: Bearer` header. Works with `llama-server`, LM Studio, vLLM, and hosted OpenAI-compatible APIs.
- **Adding a new backend**: Implement `ModelClient` and register it in `ModelClientFactory`. No changes are needed in `ChatCli`, `SessionMemory`, or `PlainTextSessionStore`.

## Model Tuning Profiles (`com.ecco.model.profile`)

Local inference tuning is isolated behind the `ModelProfile` strategy interface so Ecco can hyper-tune for Mistral today while remaining easy to extend for other local models later:

- **`HardwareProfile`**: Detects physical RAM, CPU cores, and Apple Silicon architecture so profiles adapt automatically to the host machine.
- **`MistralLocalProfile`**: Matches `mistral*` / `ministral*` models (including Hugging Face GGUF paths) and defaults to Mistral AI's official text-only Hugging Face GGUF (`hf.co/mistralai/Ministral-3-3B-Instruct-2512-GGUF:Q4_K_M`, ~2.15 GB). On `<= 10 GB` RAM machines (like an 8 GB M2 Mac), it tunes per model size: **3B Ministral** uses `num_ctx=4096` + **20 Metal GPU layers** (`num_gpu=20`, `batch=256`, `keep_alive=10m`, `max_out=600`) for snappy replies while **7B+ Mistral** stays strictly on `num_ctx=2048` + pageable CPU `mmap` (`num_gpu=0`). Both target performance cores (`num_thread=4`), `low_vram=true`, `temperature=0.3`, and align `SessionMemory` (`num_ctx - 912`). On `16 GB+` machines it scales up to full GPU acceleration and wider context windows.
- **`DefaultModelProfile`**: Neutral fallback for non-Mistral models (e.g., `gemma3:1b`) that caps `num_ctx` without forcing CPU-only execution.
- **Adding another local model profile**: Implement `ModelProfile` and register it in `ModelProfileRegistry`. CLI flags (`--num-ctx`, `--num-gpu`, `--num-thread`, `--temperature`) always override profile defaults cleanly via `ModelInferenceOptions.withOverrides(...)`.

## Testing Strategy

All tests in `src/test/java` run offline with `mvn test`:

- `OllamaModelClientTest` and `OpenAiCompatibleModelClientTest` spin up an in-process JDK `HttpServer` on localhost to test real HTTP + streaming parsing without needing a live model server.
- `ChatCliTest` drives the CLI loop with in-memory readers/writers and a fake `ModelClient`.
- `SessionMemoryTest`, `PlainTextSessionStoreTest`, `CliConfigTest`, `ModelProfileTest`, `FileInspectorTest`, `ContextFileStoreTest`, `ScrollingAndRecallTest`, `LocalToolsTest`, `ProgressVisualizerTest`, and `OllamaLocalRuntimeTest` test eviction, scrolling summaries, BM25 recall, permissioned tools, progress bars, file round-tripping, flag/env parsing, hardware-aware model profile resolution, and local runtime lifecycle directly.
