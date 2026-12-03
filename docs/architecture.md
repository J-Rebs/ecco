# How Ecco Works

A short, accurate map of the codebase so you can read, modify, or experiment with any piece on its own.

## Request Flow

When you type a prompt into Ecco, one turn moves through four small components:

```text
stdin -> ChatCli -> SessionMemory (active context window)
            |              |
            |              v
            |        ModelClient (Ollama or OpenAI-compatible HTTP stream)
            |              |
            v              v
   PlainTextSessionStore   stdout (streamed tokens)
   (appends .txt file)
```

1. **Startup (`Main` + `CliConfig`)**: Parses flags and `ECCO_*` environment variables, creates the selected `ModelClient` via `ModelClientFactory`, and prompts for a storage folder if `--storage` was omitted.
2. **Model readiness & pull loop (`ChatCli.ensureModelReady`)**: Loops until the backend server responds. If the requested model is missing and the backend supports pulling (`OllamaModelClient`), Ecco streams `POST /api/pull` progress until the model is ready.
3. **Chat loop (`ChatCli.handleUserMessage`)**: Appends your message to `SessionMemory` and disk, sends `memory.getContextMessages()` to `ModelClient.chat(...)`, prints tokens as they stream back, and saves the assistant reply.

## Session Memory (`SessionMemory`)

LLMs are stateless over HTTP—they only "remember" what is sent in each request's `messages` array.

- The optional **system prompt** is pinned at index `0` and is never evicted.
- Conversation turns are stored in a FIFO `ArrayDeque` bounded by two limits:
  - **Message count** (`--max-messages`, default `40`)
  - **Approximate token budget** (`--max-tokens`, default `4096`, estimated at `ceil(chars / 4) + 4` tokens per message—a deliberate heuristic, not an exact model tokenizer)
- When a new message pushes memory over either limit, the oldest non-system messages are dropped from active context (keeping at least the latest message). Dropped messages remain in the `.txt` file on disk.
- `/system <prompt>` or `--system-file` lets you change the pinned system prompt to test different personas or workflows.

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

- **`OllamaModelClient` (`--provider ollama`, default)**: Uses JDK's built-in `HttpClient` against `/api/tags`, streaming NDJSON `/api/pull`, and streaming NDJSON `/api/chat`. Normalizes untagged names (`mistral` matches `mistral:latest`).
- **`OpenAiCompatibleModelClient` (`--provider openai-compatible`)**: Uses `/v1/models` and streaming SSE `/v1/chat/completions` with optional `Authorization: Bearer` header. Works with `llama-server`, LM Studio, vLLM, and hosted OpenAI-compatible APIs.
- **Adding a new backend**: Implement `ModelClient` and register it in `ModelClientFactory`. No changes are needed in `ChatCli`, `SessionMemory`, or `PlainTextSessionStore`.

## Testing Strategy

All tests in `src/test/java` run offline with `mvn test`:

- `OllamaModelClientTest` and `OpenAiCompatibleModelClientTest` spin up an in-process JDK `HttpServer` on localhost to test real HTTP + streaming parsing without needing a live model server.
- `ChatCliTest` drives the CLI loop with in-memory readers/writers and a fake `ModelClient`.
- `SessionMemoryTest`, `PlainTextSessionStoreTest`, and `CliConfigTest` test eviction, file round-tripping, and flag/env parsing directly.
