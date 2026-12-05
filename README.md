# Ecco 💬

> *"Ecco!"* — Italian for *"Here it is!"* or *"Behold!"*

# What is this repo?

This repo is meant to serve as a learning environment for building an open source cli chatbot.

It should serve as harness for people with different backgrounds to experiment with how they can use AI.

# What is the development philosophy behind this repo? 

1. AI will do the coding, so the user should figure out how to ensure they are still learning from the code. Rabbit holes are part of the learning process.
2. All coding should produce human readable, truthful, and concise docs to aid understanding.

# Getting Started

## Prerequisites

- **Prerequisites**: Java 21+, Maven 3.9+, and [Ollama](https://ollama.com/) installed (`brew install ollama`). Ecco starts and stops `ollama serve` automatically unless `--no-autostart` is passed.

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
  - `/context save <name>` (or `/summarize <name>`) — asks the model to distill your chat and examined files into `./ecco-chats/context/<name>.md` and pins it into memory.
  - `/remember <note>` — saves a quick durable bullet note directly to `ecco-context.md`.
  - `/context`, `/context load <name>`, `/context unload [name|all]` — list, load, or unpin context files across sessions.

Run `./ecco --help` for all CLI flags, type `/help` inside a session for interactive commands, or press **`Ctrl+C`** while Ecco is replying to interrupt mid-response without exiting (press `Ctrl+C` at the `you >` prompt to exit cleanly).

## Experimenting (Models, Providers, and Prompts)

- **Switch model at startup**: pass `--model <name>` (or set `ECCO_MODEL`). Example:
  ```bash
  java -jar target/ecco-cli.jar --model llama3.2:3b
  ```
- **Switch model mid-session**: run `/model <name>` inside the CLI (use `/models` to list available models). Your current session memory stays intact and the switch is noted in the session `.txt` file.
- **Switch system prompt**: pass `--system "..."`, `--system-file prompt.txt`, or `ECCO_SYSTEM_PROMPT`, or change it live with `/system <prompt>`.
- **Tune local Mistral inference**: On 8 GB Macs, `MistralLocalProfile` automatically defaults to `ministral-3:3b` with anti-freeze settings (`num_gpu=0` CPU `mmap`, 4 performance-core threads, `num_ctx=2048`, `num_batch=128`, `low_vram=true`, and unload on exit). Experiment with partial GPU offload or context size using `--num-gpu <n>`, `--num-ctx <n>`, and `--num-thread <n>` (or `ECCO_NUM_GPU`, `ECCO_NUM_CTX`, `ECCO_NUM_THREAD`).
- **Switch backend provider**: pass `--provider openai-compatible --host <url> --model <name>` (plus `--api-key` or `ECCO_API_KEY` if needed). Example for a local `llama-server`:
  ```bash
  java -jar target/ecco-cli.jar --provider openai-compatible --host http://localhost:8080 --model mistral
  ```
- **Add a new provider or local model profile**: implement `com.ecco.model.ModelClient` (register in `ModelClientFactory`) for a new backend, or implement `com.ecco.model.profile.ModelProfile` (register in `ModelProfileRegistry`) to add dedicated tuning for another local model family later (e.g., Gemma or Llama).

## Documentation

- [docs/architecture.md](docs/architecture.md) — concise walkthrough of the chat loop, streaming clients, model profiles, sliding-window memory, plain-text storage, and tests.
- [docs/changelog.md](docs/changelog.md) — running log of changes, memory-tuning findings, and local inference experiments.

## Run Tests

```bash
mvn test
```
