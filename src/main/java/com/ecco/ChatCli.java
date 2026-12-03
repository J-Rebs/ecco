package com.ecco;

import com.ecco.memory.SessionMemory;
import com.ecco.model.ChatMessage;
import com.ecco.model.ChatMessage.Role;
import com.ecco.model.ModelClient;
import com.ecco.model.ModelClient.PullProgress;
import com.ecco.storage.PlainTextSessionStore;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.PrintWriter;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Objects;

/**
 * Interactive command-line loop for chatting with a local or pluggable model.
 *
 * <p>Provider-agnostic: depends only on {@link ModelClient}, so switching
 * models or backends does not affect the chat loop, session memory, or
 * plain-text storage.
 */
public class ChatCli {

    private final CliConfig config;
    private final ModelClient modelClient;
    private final PlainTextSessionStore store;
    private final BufferedReader in;
    private final PrintWriter out;

    private String currentModel;
    private SessionMemory memory;
    private Path currentSessionFile;

    public ChatCli(
            CliConfig config,
            ModelClient modelClient,
            PlainTextSessionStore store,
            BufferedReader in,
            PrintWriter out) {
        this.config = Objects.requireNonNull(config, "config must not be null");
        this.modelClient = Objects.requireNonNull(modelClient, "modelClient must not be null");
        this.store = Objects.requireNonNull(store, "store must not be null");
        this.in = Objects.requireNonNull(in, "in must not be null");
        this.out = Objects.requireNonNull(out, "out must not be null");
        this.currentModel = config.model();
        this.memory = new SessionMemory(
                config.systemPrompt(),
                config.maxMemoryTokens(),
                config.maxMemoryMessages());
    }

    /**
     * Runs the startup model-readiness/pull loop and then the interactive chat loop.
     */
    public void run() throws IOException {
        printBanner();

        if (!ensureModelReady(currentModel)) {
            out.println("Exiting Ecco.");
            out.flush();
            return;
        }

        startNewSession();
        out.println("Type a message to chat, or /help for commands.");
        out.flush();

        boolean running = true;
        while (running) {
            out.print("\nyou > ");
            out.flush();

            String line = in.readLine();
            if (line == null) {
                out.println("\nGoodbye!");
                out.flush();
                break;
            }

            String trimmed = line.trim();
            if (trimmed.isEmpty()) {
                continue;
            }

            if (trimmed.startsWith("/")) {
                running = handleCommand(trimmed);
            } else {
                handleUserMessage(trimmed);
            }
        }
    }

    /**
     * Loops until the configured model server is reachable and the requested model
     * is available (pulling it automatically if the provider supports pulling),
     * or until the user chooses to quit.
     */
    boolean ensureModelReady(String modelName) throws IOException {
        String targetModel = modelName;

        while (true) {
            if (!modelClient.isServerReachable()) {
                out.println("Could not reach " + modelClient.providerName() + " at " + modelClient.endpoint());
                out.println(modelClient.connectionHint());
                out.println("Press Enter to retry, or type 'quit' to exit.");
                out.print("retry? [Enter/quit] > ");
                out.flush();
                String answer = in.readLine();
                if (isQuit(answer)) {
                    return false;
                }
                continue;
            }

            try {
                if (modelClient.isModelAvailable(targetModel)) {
                    currentModel = targetModel;
                    out.println("Model ready: " + currentModel + " (" + modelClient.providerName() + ")");
                    out.flush();
                    return true;
                }

                if (!modelClient.supportsPull()) {
                    out.println("Model '" + targetModel + "' is not listed by " + modelClient.providerName() + ".");
                    List<String> available = modelClient.listModels();
                    if (!available.isEmpty()) {
                        out.println("Available models: " + String.join(", ", available));
                    }
                    out.print("Enter a model name to use, press Enter to retry, or type 'quit' > ");
                    out.flush();
                    String answer = in.readLine();
                    if (isQuit(answer)) {
                        return false;
                    }
                    if (!answer.isBlank()) {
                        targetModel = answer.trim();
                    }
                    continue;
                }

                out.println("Model '" + targetModel + "' not found locally. Pulling via "
                        + modelClient.providerName() + "...");
                out.flush();

                final String[] lastPrinted = {""};
                modelClient.pullModel(targetModel, progress -> printPullProgress(progress, lastPrinted));
                out.println("Successfully pulled model: " + targetModel);
                out.flush();
                currentModel = targetModel;
                return true;
            } catch (IOException e) {
                out.println("Failed to prepare model '" + targetModel + "': " + e.getMessage());
                out.print("Press Enter to retry, enter a different model name, or type 'quit' > ");
                out.flush();
                String answer = in.readLine();
                if (isQuit(answer)) {
                    return false;
                }
                if (!answer.isBlank()) {
                    targetModel = answer.trim();
                }
            }
        }
    }

    private static boolean isQuit(String answer) {
        return answer == null
                || answer.trim().equalsIgnoreCase("quit")
                || answer.trim().equalsIgnoreCase("exit");
    }

    private void printPullProgress(PullProgress progress, String[] lastPrinted) {
        int pct = progress.percent();
        String line = (pct >= 0)
                ? "  " + progress.status() + " (" + pct + "%)"
                : "  " + progress.status();
        if (!line.equals(lastPrinted[0])) {
            out.println(line);
            out.flush();
            lastPrinted[0] = line;
        }
    }

    private void handleUserMessage(String userInput) {
        ChatMessage userMessage = ChatMessage.of(Role.USER, userInput);
        memory.add(userMessage);
        try {
            store.appendMessage(currentSessionFile, userMessage);
        } catch (IOException e) {
            out.println("[warn] Could not save user message to disk: " + e.getMessage());
        }

        out.print("\necco > ");
        out.flush();

        try {
            String reply = modelClient.chat(currentModel, memory.getContextMessages(), token -> {
                out.print(token);
                out.flush();
            });
            out.println();
            out.flush();

            ChatMessage assistantMessage = ChatMessage.of(Role.ASSISTANT, reply);
            memory.add(assistantMessage);
            try {
                store.appendMessage(currentSessionFile, assistantMessage);
            } catch (IOException e) {
                out.println("[warn] Could not save assistant reply to disk: " + e.getMessage());
            }
        } catch (IOException e) {
            out.println("\n[error] Failed to get response from model '" + currentModel + "': " + e.getMessage());
            out.flush();
        }
    }

    private boolean handleCommand(String commandLine) throws IOException {
        String[] parts = commandLine.split("\\s+", 2);
        String command = parts[0].toLowerCase();
        String argument = parts.length > 1 ? parts[1].trim() : "";

        switch (command) {
            case "/exit", "/quit" -> {
                out.println("Session saved to: " + currentSessionFile);
                out.println("Goodbye!");
                out.flush();
                return false;
            }
            case "/help" -> printHelp();
            case "/new" -> startNewSession();
            case "/sessions" -> listSessions();
            case "/load" -> loadSession(argument);
            case "/history" -> printHistory();
            case "/memory" -> printMemoryStatus();
            case "/clear" -> {
                memory.clear();
                out.println("Cleared in-session memory (text file on disk is unchanged).");
            }
            case "/model", "/models" -> handleModelCommand(argument);
            case "/system" -> handleSystemCommand(argument);
            default -> out.println("Unknown command: " + command + " (type /help for available commands)");
        }
        out.flush();
        return true;
    }

    private void startNewSession() throws IOException {
        memory.clear();
        currentSessionFile = store.createSession(currentModel);
        out.println("Started new session: " + currentSessionFile.getFileName());
        out.flush();
    }

    private void listSessions() throws IOException {
        List<Path> sessions = store.listSessions();
        if (sessions.isEmpty()) {
            out.println("No saved sessions in " + store.storageDir());
            return;
        }
        out.println("Saved sessions in " + store.storageDir() + ":");
        for (Path session : sessions) {
            String marker = session.equals(currentSessionFile) ? " (active)" : "";
            out.println("  - " + PlainTextSessionStore.stripExtension(session.getFileName().toString()) + marker);
        }
    }

    private void loadSession(String sessionName) throws IOException {
        if (sessionName.isEmpty()) {
            out.println("Usage: /load <session-name> (use /sessions to list saved sessions)");
            return;
        }
        try {
            Path target = store.resolveSession(sessionName);
            if (!Files.exists(target)) {
                out.println("Session not found: " + target.getFileName());
                return;
            }
            List<ChatMessage> loaded = store.loadMessages(target);
            memory.loadAll(loaded);
            currentSessionFile = target;
            out.println("Loaded session '" + target.getFileName() + "' ("
                    + loaded.size() + " total messages, "
                    + memory.messageCount() + " active in memory).");
        } catch (IllegalArgumentException e) {
            out.println(e.getMessage());
        }
    }

    private void printHistory() {
        List<ChatMessage> active = memory.getConversationMessages();
        if (active.isEmpty()) {
            out.println("No messages in current session memory yet.");
            return;
        }
        out.println("Active session memory (" + active.size() + " messages):");
        for (ChatMessage msg : active) {
            out.println("[" + msg.role().name() + "] " + msg.content());
        }
    }

    private void printMemoryStatus() {
        out.println("Session file : " + currentSessionFile);
        out.println("Provider     : " + modelClient.providerName() + " (" + modelClient.endpoint() + ")");
        out.println("Active model : " + currentModel);
        out.println("Messages     : " + memory.messageCount() + " / " + memory.maxMessages());
        out.println("Est. tokens  : ~" + memory.estimatedTokens() + " / " + memory.maxTokens());
        out.println("Evicted msgs : " + memory.evictedCount());
    }

    private void handleModelCommand(String newModel) throws IOException {
        if (newModel.isEmpty()) {
            out.println("Provider     : " + modelClient.providerName());
            out.println("Current model: " + currentModel);
            try {
                List<String> installed = modelClient.listModels();
                if (!installed.isEmpty()) {
                    out.println("Available models: " + String.join(", ", installed));
                }
            } catch (IOException e) {
                out.println("(Could not list models: " + e.getMessage() + ")");
            }
            out.println("Use `/model <name>` to switch models (keeps current session memory).");
            return;
        }
        String previous = currentModel;
        if (!ensureModelReady(newModel)) {
            currentModel = previous;
            out.println("Kept current model: " + currentModel);
            return;
        }
        if (!currentModel.equals(previous) && currentSessionFile != null) {
            try {
                store.appendNote(currentSessionFile, "Switched model: " + previous + " -> " + currentModel);
            } catch (IOException e) {
                out.println("[warn] Could not record model switch in session file: " + e.getMessage());
            }
        }
    }

    private void handleSystemCommand(String newPrompt) {
        if (newPrompt.isEmpty()) {
            String current = memory.systemPrompt();
            out.println("System prompt: " + (current.isEmpty() ? "(none)" : current));
            out.println("Use `/system <prompt>` to change it live, or `/system clear` to unset it.");
            return;
        }
        String updated = newPrompt.equalsIgnoreCase("clear") ? "" : newPrompt;
        memory.setSystemPrompt(updated);
        out.println(updated.isEmpty()
                ? "Cleared system prompt."
                : "Updated system prompt: " + memory.systemPrompt());
        if (currentSessionFile != null) {
            try {
                store.appendNote(currentSessionFile,
                        updated.isEmpty() ? "Cleared system prompt" : "Updated system prompt: " + updated);
            } catch (IOException e) {
                out.println("[warn] Could not record system prompt update in session file: " + e.getMessage());
            }
        }
    }

    private void printBanner() {
        out.println("========================================");
        out.println("  Ecco - Local CLI Chatbot");
        out.println("========================================");
        out.println("Provider: " + modelClient.providerName());
        out.println("Model   : " + currentModel);
        out.println("Host    : " + modelClient.endpoint());
        out.println("Storage : " + store.storageDir());
        out.println("Memory  : ~" + config.maxMemoryTokens() + " tokens / "
                + config.maxMemoryMessages() + " messages");
        out.println();
        out.flush();
    }

    private void printHelp() {
        out.println("""
                Commands:
                  /help             Show this help message
                  /new              Start a new plain-text chat session
                  /sessions         List saved plain-text sessions in your storage folder
                  /load <name>      Load a saved session file back into memory
                  /history          Show messages currently in session memory
                  /memory           Show session memory usage and file location
                  /clear            Clear in-session memory (keeps file on disk)
                  /model [name]     Show/list models or switch to another model (alias: /models)
                  /system [prompt]  Show or update the active system prompt (or `/system clear`)
                  /exit, /quit      Exit Ecco""");
    }
}
