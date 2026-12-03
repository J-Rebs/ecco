# Ecco 💬

> *"Ecco!"* — Italian for *"Here it is!"* or *"Behold!"*

# What is this repo?

This repo is meant to serve as a learning environment for building an open source cli chatbot.

It should serve as harness for people with different backgrounds to experiment with how they can use AI.

# What is the development philosophy behind this repo? 

1. AI will do the coding, so the user should figure out how to ensure they are still learning from the code. Rabbit holes are part of the learning process.
2. All coding should produce human readable, truthful, and concise docs to aid understanding..

# Getting Started

## Prerequisites

- Java 21+ and Maven 3.9+
- [Ollama](https://ollama.com/) running locally (or via Docker: `docker run -d -p 11434:11434 --name ollama ollama/ollama`)

## Build & Run

```bash
mvn package
java -jar target/ecco-cli.jar
```

On startup, Ecco will:
1. Ask for a local folder to store plain-text `.txt` chat session files (or pass `--storage /path/to/folder`).
2. Check your configured model server (`ollama` by default) and automatically pull the default `mistral` model if the provider supports pulling and it isn't installed yet (override with `--model <name>`).
3. Start an interactive chat loop with a bounded sliding-window session memory (`--max-tokens`, `--max-messages`).

Run `java -jar target/ecco-cli.jar --help` for CLI options, or type `/help` in a session for interactive commands (`/new`, `/sessions`, `/load`, `/history`, `/memory`, `/clear`, `/model`, `/models`, `/system`, `/exit`).

## Experimenting (Models, Providers, and Prompts)

- **Switch model at startup**: pass `--model <name>` (or set `ECCO_MODEL`). Example:
  ```bash
  java -jar target/ecco-cli.jar --model llama3.2:3b
  ```
- **Switch model mid-session**: run `/model <name>` inside the CLI (use `/models` to list available models). Your current session memory stays intact and the switch is noted in the session `.txt` file.
- **Switch system prompt**: pass `--system "..."`, `--system-file prompt.txt`, or `ECCO_SYSTEM_PROMPT`, or change it live with `/system <prompt>`.
- **Switch backend provider**: pass `--provider openai-compatible --host <url> --model <name>` (plus `--api-key` or `ECCO_API_KEY` if needed). Example for a local `llama-server`:
  ```bash
  java -jar target/ecco-cli.jar --provider openai-compatible --host http://localhost:8080 --model mistral
  ```
- **Add a new provider**: implement `com.ecco.model.ModelClient` and register it in `ModelClientFactory`.

## Documentation

See [docs/architecture.md](docs/architecture.md) for a concise walkthrough of how the chat loop, streaming clients, sliding-window memory, plain-text storage, and tests work.

## Run Tests

```bash
mvn test
```



