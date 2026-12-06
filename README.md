# Ecco 💬

> *"Ecco!"* — Italian for *"Here it is!"* or *"Behold!"*

# What is this repo?

This repo is meant to serve as a learning environment for building an open source cli chatbot.

It should serve as harness for people with different backgrounds to experiment with how they can use AI.

# What is the development philosophy behind this repo? 

1. AI will do the coding, so the user should figure out how to ensure they are still learning from the code. Rabbit holes are part of the learning process.
2. All coding should produce human readable, truthful, and concise docs to aid understanding.

## Core Goals & Design Principles

1. **Everyday Hardware, Readable Java 21:** Run 100% locally and fast on an `8 GB` laptop in one command (`./ecco`). Behavior, routing, and safety invariants live in compiled, unit-tested **Java**—not fragile Markdown prompt walls.
2. **Small, Finite, Human-Auditable Tools:** Every tool does **one bounded job** (~1 screen of code, explicit `scopeAndLimits()`, mandatory `[y/N]` approval) so a person can read and understand every capability added to the system.
3. **Composition Over Mega-Tools:** Solve multi-part tasks by chaining 2–4 small tools step-by-step (`ToolComposer` prevents duplicate loops and carries intermediate findings forward) rather than building bloated monoliths.
4. **Forge & Grade (`/forge <goal>`):** When Ecco lacks a tool, it can draft a small single-file `.java` `Tool`, check it against `javac` + static safety rules, smoke-test and grade its real output (`0–10`), and only save passing tools (`>= 7/10`) into `./plugins/forged/` after your approval.

# Getting Started

## Prerequisites

- Java 21+, Maven 3.9+, and [Ollama](https://ollama.com/) installed (`brew install ollama`). Ecco starts and stops `ollama serve` automatically unless `--no-autostart` is passed.

## Quick Start (One Command)

```bash
./ecco
```

That's it—`./ecco` builds `target/ecco-cli.jar` if needed, quietly starts local Ollama if it isn't already running, pulls Mistral AI's official text-only **`Ministral-3-3B-Instruct-2512-GGUF:Q4_K_M`** (~2.15 GB from Hugging Face) on first launch, tunes it safely for your Mac's RAM/CPU, and drops you straight into chat. When you `/exit` (or hit `Ctrl+C`), Ecco unloads the model from RAM and stops the Ollama process it started.

*(Prefer running Maven/Java manually? `mvn package && java -jar target/ecco-cli.jar` works identically.)*

### Examining Files & Context Files

- **Point Ecco at files on startup**:
  ```bash
  ./ecco --file README.md --file src/main/java/com/ecco/Main.java
  ```
- **Inspect files or folders mid-chat**:
  - `/file README.md what does this project do?` — attaches the file (line-numbered and truncated safely to fit your `num_ctx` window) and asks immediately.
  - `/file src/main/java/com/ecco/ChatCli.java 1-90` — inspect a specific line slice of a larger file.
  - `/file src/main/java/com/ecco` — inspect a directory tree (automatically skips `.git`, `target`, `node_modules`, and binaries).
  - `/files` and `/drop [path|all]` — view attached files and free context tokens when done.
- **Let Ecco create & reuse its own context files** (`./ecco-chats/context/*.md`):
  - Ecco auto-creates `./ecco-chats/context/ecco-context.md` (plain Markdown you can edit by hand) and logs examined files.
  - **3-tier local memory**: recent turns stay in `SessionMemory`; evicted turns fold automatically into a **scrolling summary** (or `/compact` to rewrite it cleanly); past sessions and context files are searchable via pure-Java **BM25 `/recall <keywords>`** (zero extra RAM, automatically recalls relevant snippets on each turn).
  - `/context save <name>` (or `/summarize <name>`) — asks the model to distill your chat and examined files into `./ecco-chats/context/<name>.md` and pins it into memory.
  - `/remember <note>` — saves a quick durable bullet note directly to `ecco-context.md`.
  - `/context`, `/context load <name>`, `/context unload [name|all]` — list, load, or unpin context files across sessions.
- **Permissioned local tools & extensible plugins (`y/N` approval)**:
  - A `<1 ms` **`ToolRouter`** (`/tools smart`) classifies each turn's intent (`WORKSPACE`, `WEB`, `WEATHER`, `SYSTEM`, `REASONING`) so casual turns pay **0 tool-schema overhead** and non-code questions never accidentally trigger workspace file indexing (switch anytime with `/tools smart|all|off`).
  - **Every filesystem, web, weather, and shell tool asks `Allow? [y/N]`** before running, states its exact scope/limits, and enforces strict timeouts and output caps:

| Tool | Category | What It Does (Zero API Keys) | Explicit Scope & Safety Limits |
| :--- | :--- | :--- | :--- |
| `index_project` (`/index`) | `WORKSPACE` | Scans manifests (`pom.xml`, `package.json`, etc.), file tree, & top class/function names into `context/project-index.md` | Read-only shallow map (depth `7`, max `120` files); does **not** read method bodies or call graphs |
| `read_file` (`/file`) | `WORKSPACE` | Reads UTF-8 text file slices (`start_line`–`end_line`) with fuzzy unique filename lookup | Read-only (`2,000`-char cap per call; skips binaries; cannot edit files) |
| `list_files` | `WORKSPACE` | Lists directory contents (skipping `.git`, `target`, `node_modules`, `ecco-chats`) | Read-only filenames up to depth `7` / `120` entries |
| `search_files` | `WORKSPACE` | Pure-Java case-insensitive substring search across workspace text files (`file:line: excerpt`) | Read-only (`150` files <= 512 KB, top `25` line hits; skips binaries & symlinks) |
| `route_weather` | `NAVIGATION` | Real driving miles, hours, **true compass bearings**, ordered highway shields (`I-40 W`, `CA-58 W`), & 5-checkpoint elevation + live/monthly snow risk (OSRM + Open-Meteo, optional `via` & `month`) | Read-only OSRM + Open-Meteo (`14s` timeout); no live DOT chain gates, road closures, or hotel/gas directories |
| `weather_climate` | `WEATHER` | Live 5-day weather forecast **plus** historical monthly climate (`month=1..12`: highs/lows, freezing nights, snowfall) via Open-Meteo | Read-only Open-Meteo & ERA5 archive (`10s` timeout; no live DOT highway chain alerts) |
| `web_search` | `WEB` | Searches Wikipedia + lead summary (`general`), **Google News RSS** (`news`), Hacker News (`tech`), or `$ECCO_SEARXNG_URL` / `$ECCO_BRAVE_API_KEY` | Official open JSON/RSS APIs (`10s` timeout; zero-key default covers reference facts & live news, not Yelp listings) |
| `fetch_url` | `WEB` | "Smarter curler" — parses HTML, **RSS/Atom XML**, & JSON; supports `focus` keyword grep on long pages & `include_links=true` | Read-only `http/https` GET (`12s` timeout, `2,200`-char cap; does not run JS or guess opaque URLs) |
| `run_command` | `SYSTEM` | Runs a single `/bin/sh -c` terminal command (`git status`, `mvn test`, etc.) | Mandatory `[y/N]`, `stdin` closed, `15s` timeout, `1,500`-char cap, `[!] CAUTION` banner on risky commands |
| `escalate_to_thinker` (`/think`) | `REASONING` | Hands complex math/algorithm/design briefs to local 7B `--think-model`, unloading 3B first & returning after | Sequential RAM-safe swap; reasoning only (uses gathered context, cannot browse unseen files) |
| `./plugins/**/*.java` (`/forge`) | `PLUGIN` | Finite single-file Java 21 `Tool` plugins compiled at runtime via `javac` (includes `csv_summary` in [CsvSummaryTool.java](plugins/CsvSummaryTool.java) for local CSV/TSV record stats) | `<= 180` non-blank lines, read-only/compute APIs, `SafeToolGuard`-enforced `[y/N]` approval + `2,400`-char cap |
| `./plugins/**/*.json` (`/plugins`) | `PLUGIN` | Zero-compile drop-in command plugins & subfolder bundles routed **individually** by `"keywords"` | Mandatory `[y/N]`, POSIX single-quote shell escaping on `{{param}}`, hot-reload via `/plugins reload` (see [plugins/README.md](plugins/README.md)) |
- **Forge & Grade New Tools (`/forge <goal>`)**:
  - Ask Ecco to build a missing small tool live (e.g., `/forge Parse key=value .properties files and list duplicate keys`). Ecco drafts a single-file `.java` `Tool`, runs a **4-gate grader** (Gate 1: `<= 180`-line & read-only API audit; Gate 2: `javac` compile & contract check with 1 self-healing retry; Gate 3: `[y/N]`-approved sandboxed smoke test; Gate 4: output rubric), prints the `X/10` scorecard, and saves passing tools to `./plugins/forged/` only if you approve.
- **Unix Pipe / One-Shot CLI Mode (`-a` / `--ask`)**:
  - Pipe any command or file directly into or out of Ecco (`git diff | ./ecco -a "spot bugs in this diff"`, `cat records.csv | ./ecco -a "summarize anomalies" > report.md`). Status logs go to `stderr` so `stdout` stays clean plain text.
- **Automatic local deep-think relay & stage-aware pipeline visualizer**:
  - For hard coding/reasoning tasks, the fast 3B local model can automatically hand off to a deeper local model (`--think-model`, default `mistral` 7B)—unloading 3B first, thinking with 7B safely via CPU `mmap`, then unloading 7B and returning (or trigger manually anytime with `/think <question>`).
  - Displays a live single-line inference pipeline (`[1/3 SEND → (LOAD MODEL) → 2/3 PROCESS → 3/3 WRITE / TOOL]`) driven by real runtime callbacks + Ollama `/api/ps` warmth checks, followed by a matching `load → proc → wrote` speed receipt and rich multicolor Markdown & native HTML rendering (toggle raw streaming anytime with `/stream on|off`).

Run `./ecco --help` for all CLI flags, type `/help` inside a session for interactive commands, or press **`Ctrl+C`** while Ecco is replying to interrupt mid-response without exiting (press `Ctrl+C` at the `you >` prompt to exit cleanly).

## Experimenting (Models, Providers, and Prompts)

- **Switch model at startup**: pass `--model <name>` (or set `ECCO_MODEL`). Example:
  ```bash
  java -jar target/ecco-cli.jar --model llama3.2:3b
  ```
- **Switch model mid-session**: run `/model <name>` inside the CLI (use `/models` to list available models). Your current session memory stays intact and the switch is noted in the session `.txt` file.
- **Switch system prompt**: pass `--system "..."`, `--system-file prompt.txt`, or `ECCO_SYSTEM_PROMPT`, or change it live with `/system <prompt>`.
- **Tune local Mistral inference**: On 8 GB Apple Silicon Macs, `MistralLocalProfile` defaults to Mistral AI's text-only 3B GGUF with `num_ctx=4096` + **20 Metal GPU layers** (`num_gpu=20`, `batch=256`, `keep_alive=10m`, `max_out=600`), while keeping 7B `mistral` (used for `--think-model` relays) strictly on `num_ctx=2048` + CPU `mmap` (`num_gpu=0`)—plus 4 performance-core threads, `low_vram=true`, `temperature=0.3`, and automatic unload on exit. Override anytime with `--num-gpu <n>`, `--num-ctx <n>`, `--num-thread <n>`, `--temperature <f>`, `--max-reply-tokens <n>`, or `--think-model <name>` (or matching `ECCO_*` env vars).
- **Switch backend provider**: pass `--provider openai-compatible --host <url> --model <name>` (plus `--api-key` or `ECCO_API_KEY` if needed). Example for a local `llama-server`:
  ```bash
  java -jar target/ecco-cli.jar --provider openai-compatible --host http://localhost:8080 --model mistral
  ```
- **Add a new provider or local model profile**: implement `com.ecco.model.ModelClient` (register in `ModelClientFactory`) for a new backend, or implement `com.ecco.model.profile.ModelProfile` (register in `ModelProfileRegistry`) to add dedicated tuning for another local model family later (e.g., Gemma or Llama).

## Documentation

- [docs/architecture.md](docs/architecture.md) — concise walkthrough of the chat/tool loop, 3-tier context, model profiles, terminal renderer, plain-text storage, and tests.
- [docs/changelog.md](docs/changelog.md) — running log of changes, memory-tuning findings, and local inference experiments.

## Run Tests

```bash
mvn test
```
