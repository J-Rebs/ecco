package com.ecco;

import com.ecco.context.ContextFileStore;
import com.ecco.context.FileInspector;
import com.ecco.context.FileInspector.FileSnapshot;
import com.ecco.context.LocalMemoryIndex;
import com.ecco.context.LocalMemoryIndex.SearchHit;
import com.ecco.context.ProjectIndexer;
import com.ecco.context.ProjectIndexer.ProjectIndexResult;
import com.ecco.context.ScrollingContextManager;
import com.ecco.memory.SessionMemory;
import com.ecco.model.CancellationToken;
import com.ecco.model.ChatMessage;
import com.ecco.model.ChatMessage.Role;
import com.ecco.model.ChatTurnResult;
import com.ecco.model.ModelClient;
import com.ecco.model.ModelClient.PullProgress;
import com.ecco.model.ToolCall;
import com.ecco.model.ToolDefinition;
import com.ecco.runtime.LocalRuntime;
import com.ecco.storage.PlainTextSessionStore;
import com.ecco.tools.FetchUrlTool;
import com.ecco.tools.IndexProjectTool;
import com.ecco.tools.ListFilesTool;
import com.ecco.tools.ReadFileTool;
import com.ecco.tools.RouteWeatherTool;
import com.ecco.tools.RunCommandTool;
import com.ecco.tools.SearchFilesTool;
import com.ecco.tools.Tool;
import com.ecco.tools.ToolComposer;
import com.ecco.tools.ToolRegistry;
import com.ecco.tools.ToolRegistry.RegisteredTool;
import com.ecco.tools.ToolRouter;
import com.ecco.tools.ToolRouter.RouteDecision;
import com.ecco.tools.WeatherClimateTool;
import com.ecco.tools.WebSearchTool;
import com.ecco.tools.forge.ToolForge;
import com.ecco.tools.forge.ToolForge.DraftResult;
import com.ecco.tools.forge.ToolGrader;
import com.ecco.tools.forge.ToolGrader.GradeReport;
import com.ecco.tools.plugin.PluginLoader;
import com.ecco.tools.plugin.PluginLoader.LoadReport;
import com.ecco.tools.plugin.ToolPlugin.ToolPluginContext;
import com.ecco.ui.ProgressVisualizer;
import com.ecco.ui.ProgressVisualizer.PhaseHandle;
import com.ecco.ui.ReplyRenderer;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.PrintWriter;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Interactive command-line loop for chatting with a local or pluggable model.
 *
 * <p>
 * Provider-agnostic: depends only on {@link ModelClient}, so switching
 * models or backends does not affect the chat loop, session memory, or
 * plain-text storage.
 */
public class ChatCli {

    private static final Pattern LINE_RANGE_PATTERN = Pattern.compile("^(\\d+)-(\\d+)$");
    private static final Pattern RAW_TOOL_TOKEN_ARTIFACT = Pattern.compile("(?s)\\[TOOL_CALLS\\].*$");
    private static final int MAX_TOOL_STEPS = 4;

    private final CliConfig config;
    private final ModelClient modelClient;
    private final PlainTextSessionStore store;
    private final ContextFileStore contextStore;
    private final FileInspector fileInspector;
    private final LocalMemoryIndex memoryIndex;
    private final ToolRegistry toolRegistry;
    private final ToolRouter toolRouter = new ToolRouter();
    private final ProgressVisualizer visualizer;
    private final ReplyRenderer replyRenderer;
    private final LocalRuntime localRuntime;
    private final BufferedReader in;
    private final PrintWriter out;

    private String currentModel;
    private String thinkModel;
    private ToolRouter.Mode toolMode = ToolRouter.Mode.SMART;
    private boolean streamMode = false;
    private SessionMemory memory;
    private Path currentSessionFile;
    private final ScrollingContextManager scrollingContext = new ScrollingContextManager();
    private final Map<String, FileSnapshot> attachedFiles = new LinkedHashMap<>();
    private final Map<String, String> loadedContexts = new LinkedHashMap<>();
    private final AtomicReference<CancellationToken> activeRequest = new AtomicReference<>();

    public ChatCli(
            CliConfig config,
            ModelClient modelClient,
            PlainTextSessionStore store,
            BufferedReader in,
            PrintWriter out) throws IOException {
        this(config, modelClient, store, new ContextFileStore(store.storageDir()), new FileInspector(), null, in, out);
    }

    public ChatCli(
            CliConfig config,
            ModelClient modelClient,
            PlainTextSessionStore store,
            ContextFileStore contextStore,
            FileInspector fileInspector,
            LocalRuntime localRuntime,
            BufferedReader in,
            PrintWriter out) {
        this(
                config,
                modelClient,
                store,
                contextStore,
                fileInspector,
                defaultToolRegistry(fileInspector, contextStore),
                new ProgressVisualizer(out, false),
                new ReplyRenderer(false),
                localRuntime,
                in,
                out);
    }

    public ChatCli(
            CliConfig config,
            ModelClient modelClient,
            PlainTextSessionStore store,
            ContextFileStore contextStore,
            FileInspector fileInspector,
            ToolRegistry toolRegistry,
            ProgressVisualizer visualizer,
            ReplyRenderer replyRenderer,
            LocalRuntime localRuntime,
            BufferedReader in,
            PrintWriter out) {
        this.config = Objects.requireNonNull(config, "config must not be null");
        this.modelClient = Objects.requireNonNull(modelClient, "modelClient must not be null");
        this.store = Objects.requireNonNull(store, "store must not be null");
        this.contextStore = Objects.requireNonNull(contextStore, "contextStore must not be null");
        this.fileInspector = Objects.requireNonNull(fileInspector, "fileInspector must not be null");
        this.memoryIndex = new LocalMemoryIndex(store, contextStore);
        this.toolRegistry = Objects.requireNonNull(toolRegistry, "toolRegistry must not be null");
        this.visualizer = Objects.requireNonNull(visualizer, "visualizer must not be null");
        this.replyRenderer = Objects.requireNonNull(replyRenderer, "replyRenderer must not be null");
        this.localRuntime = localRuntime;
        this.in = Objects.requireNonNull(in, "in must not be null");
        this.out = Objects.requireNonNull(out, "out must not be null");
        this.currentModel = config.model();
        this.thinkModel = config.thinkModel();
        int initialMemoryTokens = config.resolveMaxMemoryTokens(
                modelClient.recommendedMaxMemoryTokens(currentModel));
        this.memory = new SessionMemory(
                config.systemPrompt(),
                initialMemoryTokens,
                config.maxMemoryMessages());
    }

    public static ToolRegistry defaultToolRegistry(FileInspector inspector) {
        return defaultToolRegistry(inspector, null);
    }

    public static ToolRegistry defaultToolRegistry(FileInspector inspector, ContextFileStore contextStore) {
        ToolRegistry registry = new ToolRegistry();
        if (contextStore != null) {
            registry.register(new IndexProjectTool(new ProjectIndexer(), contextStore));
        }
        registry.register(new ReadFileTool(inspector));
        registry.register(new ListFilesTool(inspector));
        registry.register(new SearchFilesTool());
        registry.register(new WebSearchTool());
        registry.register(new FetchUrlTool());
        registry.register(new RouteWeatherTool());
        registry.register(new WeatherClimateTool());
        registry.register(new RunCommandTool());
        return registry;
    }

    public String activeModel() {
        return currentModel;
    }

    /**
     * Cancels an in-flight model response if one is currently streaming.
     *
     * @return {@code true} if an active reply was interrupted, {@code false} if the CLI is idle.
     */
    public boolean interruptActiveRequest() {
        CancellationToken token = activeRequest.get();
        if (token != null) {
            token.cancel();
            return true;
        }
        return false;
    }

    /**
     * Runs the startup model-readiness/pull loop and then the interactive chat
     * loop.
     */
    public void run() throws IOException {
        printBanner();

        try {
            if (!ensureModelReady(currentModel)) {
                out.println("Exiting Ecco.");
                out.flush();
                return;
            }

            initializeWorkspaceContext();
            startNewSession();
            attachInitialFiles();
            out.println("Type a message to chat, `/file <path>` to examine files, Ctrl+C to stop a reply, or `/help` for commands.");
            out.flush();

            boolean running = true;
            while (running) {
                out.print(replyRenderer.formatPrompt(memory.remainingPercent()));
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
        } finally {
            unloadModelQuietly(currentModel);
            if (localRuntime != null) {
                localRuntime.close();
            }
        }
    }

    /**
     * Executes a single Unix-pipe / one-shot request ({@code -a} / {@code --ask})
     * and writes clean plain-text output to {@code out} so Ecco composes cleanly in shell pipelines.
     *
     * @return process exit code ({@code 0} on success, {@code 1} on error)
     */
    public int runOneShot(String pipedStdin, boolean stdinWasPiped, PrintWriter statusErr) throws IOException {
        try {
            if (!ensureModelReadyQuiet(currentModel, statusErr)) {
                return 1;
            }
            attachInitialFilesQuiet(statusErr);

            String askText = config.oneShotAsk() == null ? "" : config.oneShotAsk().trim();
            String piped = pipedStdin == null ? "" : pipedStdin.strip();
            if (askText.isEmpty() && piped.isEmpty() && attachedFiles.isEmpty()) {
                statusErr.println("[error] Nothing to process: pass `--ask \"...\"` or pipe stdin.");
                statusErr.flush();
                return 1;
            }

            StringBuilder userPayload = new StringBuilder();
            if (!askText.isEmpty()) {
                userPayload.append(askText);
            }
            if (!piped.isEmpty()) {
                if (!userPayload.isEmpty()) {
                    userPayload.append("\n\n");
                }
                userPayload.append("--- INPUT ---\n").append(piped);
            }
            String promptText = userPayload.toString().strip();

            // If stdin was already consumed by a Unix pipe, disable [y/N]-prompting tools automatically.
            ToolRouter.Mode effectiveMode = stdinWasPiped ? ToolRouter.Mode.OFF : toolMode;
            memory.add(ChatMessage.of(Role.USER, promptText));
            List<ChatMessage> turnMessages = memory.getContextMessages();

            CancellationToken cancellation = new CancellationToken();
            activeRequest.set(cancellation);
            try {
                RouteDecision route = toolRouter.route(
                        effectiveMode,
                        promptText,
                        !attachedFiles.isEmpty(),
                        false,
                        toolRegistry.registeredEntries());
                List<ToolDefinition> defs = toolRegistry.definitionsForRoute(route, null);

                String answer = "";
                for (int step = 0; step <= MAX_TOOL_STEPS; step++) {
                    List<ToolDefinition> activeDefs = (step < MAX_TOOL_STEPS) ? defs : List.of();
                    ChatTurnResult result = modelClient.chatWithTools(
                            currentModel, turnMessages, activeDefs, null, cancellation);
                    if (result.hasToolCalls() && step < MAX_TOOL_STEPS) {
                        turnMessages = new ArrayList<>(turnMessages);
                        turnMessages.add(ChatMessage.assistantToolCalls(result.content(), result.toolCalls()));
                        for (ToolCall tc : result.toolCalls()) {
                            turnMessages.add(ChatMessage.toolResult(runPermissionedTool(tc)));
                        }
                        continue;
                    }
                    answer = stripRawToolCallArtifact(result.content());
                    break;
                }
                if (!answer.isBlank()) {
                    out.println(answer);
                    out.flush();
                }
                return 0;
            } finally {
                activeRequest.compareAndSet(cancellation, null);
            }
        } finally {
            unloadModelQuietly(currentModel);
            if (localRuntime != null) {
                localRuntime.close();
            }
        }
    }

    private boolean ensureModelReadyQuiet(String modelName, PrintWriter statusErr) throws IOException {
        if (!modelClient.isServerReachable() && localRuntime != null) {
            localRuntime.ensureRunning(modelClient, statusErr);
        }
        if (!modelClient.isServerReachable()) {
            statusErr.println("[error] Cannot reach " + modelClient.providerName() + " at " + modelClient.endpoint());
            statusErr.flush();
            return false;
        }
        if (!modelClient.isModelAvailable(modelName)) {
            if (!modelClient.supportsPull()) {
                statusErr.println("[error] Model not available: " + modelName);
                statusErr.flush();
                return false;
            }
            statusErr.println("Pulling model '" + modelName + "'...");
            statusErr.flush();
            modelClient.pullModel(modelName, p -> {});
        }
        currentModel = modelName;
        return true;
    }

    private void attachInitialFilesQuiet(PrintWriter statusErr) {
        for (Path rawPath : config.initialFiles()) {
            try {
                FileSnapshot snap = fileInspector.inspect(rawPath, null, null, maxFileChars());
                attachedFiles.put(snap.path().toString(), snap);
            } catch (IOException | IllegalArgumentException e) {
                statusErr.println("[warn] Could not attach '" + rawPath + "': " + e.getMessage());
            }
        }
        if (!attachedFiles.isEmpty()) {
            refreshPinnedContext();
        }
    }

    private void initializeWorkspaceContext() {
        try {
            Path defaultFile = contextStore.ensureDefaultContextFile();
            String existing = contextStore.load(ContextFileStore.DEFAULT_CONTEXT_NAME, maxContextChars());
            if (existing.contains("\n- ") || existing.lines().count() > 4) {
                loadedContexts.put(ContextFileStore.DEFAULT_CONTEXT_NAME, existing);
                refreshPinnedContext();
                out.println("Loaded context file: " + defaultFile.getFileName());
                out.flush();
            }
        } catch (IOException e) {
            out.println("[warn] Could not initialize context file: " + e.getMessage());
            out.flush();
        }
    }

    private void attachInitialFiles() {
        for (Path path : config.initialFiles()) {
            attachPath(path, null, null);
        }
        out.flush();
    }

    /**
     * Loops until the configured model server is reachable and the requested model
     * is available (pulling it automatically if the provider supports pulling),
     * or until the user chooses to quit.
     */
    boolean ensureModelReady(String modelName) throws IOException {
        String targetModel = modelName;

        boolean attemptedAutoStart = false;
        while (true) {
            if (!modelClient.isServerReachable()) {
                if (!attemptedAutoStart && localRuntime != null) {
                    attemptedAutoStart = true;
                    if (localRuntime.ensureRunning(modelClient, out)) {
                        continue;
                    }
                }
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

                final String[] lastPrinted = { "" };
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
        foldEvictedIntoScrollingSummary();
        try {
            store.appendMessage(currentSessionFile, userMessage);
        } catch (IOException e) {
            out.println("[warn] Could not save user message to disk: " + e.getMessage());
        }

        // KV-cache-friendly Tier-3 recall: inject matching past snippets right before the
        // latest user turn so index 0 (system + pinned context) stays cache-stable.
        List<ChatMessage> turnMessages = buildTurnMessagesWithRecall(userInput);

        CancellationToken cancellation = new CancellationToken();
        activeRequest.set(cancellation);
        try {
            boolean canRelay = canUseThinkRelay();
            RouteDecision routeDecision = toolRouter.route(
                    toolMode,
                    userInput,
                    !attachedFiles.isEmpty(),
                    canRelay,
                    toolRegistry.registeredEntries());
            List<ToolDefinition> toolDefs = toolRegistry.definitionsForRoute(
                    routeDecision,
                    thinkModel);
            ToolComposer composer = new ToolComposer(MAX_TOOL_STEPS);

            String finalReply = "";
            for (int step = 0; step <= MAX_TOOL_STEPS; step++) {
                if (cancellation.isCancelled()) {
                    break;
                }
                List<ToolDefinition> activeDefs = (step < MAX_TOOL_STEPS) ? toolDefs : List.of();
                if (step == MAX_TOOL_STEPS && step > 0) {
                    // Explicitly instruct the model to synthesize its final answer without emitting
                    // raw [TOOL_CALLS] tokens once activeDefs is emptied.
                    turnMessages.add(ChatMessage.of(Role.USER,
                            "Tool call limit reached for this turn. Answer the original question directly "
                                    + "using the gathered facts above (do NOT output any tool calls)."));
                }
                int estPromptTokens = estimateMessagesTokens(turnMessages);
                int replyBudget = modelClient.replyTokenBudget(currentModel);
                String phaseLabel = step == 0 ? "ecco" : "step " + (step + 1);

                AtomicBoolean printedHeader = new AtomicBoolean(false);
                ChatTurnResult result;
                double elapsedSec;
                try (PhaseHandle phase = visualizer.startTurn(
                        phaseLabel, currentModel, estPromptTokens, activeDefs.size(), replyBudget)) {
                    result = modelClient.chatWithTools(
                            currentModel,
                            turnMessages,
                            activeDefs,
                            piece -> {
                                if (streamMode) {
                                    if (printedHeader.compareAndSet(false, true)) {
                                        phase.clearForOutput();
                                        out.print("\necco > ");
                                    }
                                    out.print(piece);
                                    out.flush();
                                }
                            },
                            phase,
                            cancellation);
                    elapsedSec = phase.elapsedSeconds();
                }

                if (cancellation.isCancelled()) {
                    finalReply = result.content();
                    if (!streamMode && !finalReply.isBlank()) {
                        out.print(replyRenderer.renderReply("ecco (interrupted)", finalReply, "interrupted"));
                    } else {
                        out.println("\n[interrupted]");
                    }
                    out.flush();
                    break;
                }

                if (result.hasToolCalls() && step < MAX_TOOL_STEPS) {
                    if (printedHeader.get()) {
                        out.println();
                    }

                    // Check for automatic local deep-think relay handoff first.
                    Optional<ToolCall> relayCall = result.toolCalls().stream()
                            .filter(tc -> ToolRegistry.ESCALATE_TO_THINKER_TOOL.equals(tc.name()))
                            .findFirst();
                    if (relayCall.isPresent() && canRelay) {
                        String brief = relayCall.get().arg("problem_brief");
                        String reason = relayCall.get().arg("reason");
                        if (brief.isBlank()) {
                            brief = userInput;
                        }
                        finalReply = executeDeepThinkRelay(brief, reason, userInput, turnMessages, cancellation);
                        break;
                    }

                    // Handle permissioned local tools (chaining step-by-step via ToolComposer).
                    turnMessages.add(ChatMessage.assistantToolCalls(result.content(), result.toolCalls()));
                    for (ToolCall call : result.toolCalls()) {
                        if (composer.isDuplicateAndRecord(call)) {
                            out.println("[composer] Skipped duplicate call to " + call.name());
                            out.flush();
                            turnMessages.add(ChatMessage.toolResult(composer.duplicateNotice(call)));
                            continue;
                        }
                        String toolOutput = runPermissionedTool(call);
                        routeDecision = composer.expandRouteFromOutput(routeDecision, toolOutput, toolMode);
                        toolDefs = toolRegistry.definitionsForRoute(routeDecision, thinkModel);
                        turnMessages.add(ChatMessage.toolResult(
                                composer.formatToolResultWithChainHint(call, toolOutput)));
                    }
                    continue;
                }

                finalReply = stripRawToolCallArtifact(result.content());
                if (finalReply.isBlank() && result.content().contains("[TOOL_CALLS]")) {
                    finalReply = "(Stopped extra tool call after reaching per-turn tool limit—ask a follow-up to continue.)";
                }
                String footer = result.metrics().hasData()
                        ? visualizer.formatReplyFooter(currentModel, result.metrics(), replyBudget, elapsedSec)
                        : "";
                if (streamMode) {
                    if (!printedHeader.get() && !finalReply.isBlank()) {
                        out.print("\necco > " + finalReply);
                    }
                    out.println();
                    if (!footer.isEmpty()) {
                        out.println(footer);
                    }
                } else if (!finalReply.isBlank()) {
                    out.print(replyRenderer.renderReply("ecco", finalReply, stripBrackets(footer)));
                }
                out.flush();
                break;
            }

            if (!finalReply.isBlank()) {
                ChatMessage assistantMessage = ChatMessage.of(Role.ASSISTANT, finalReply);
                memory.add(assistantMessage);
                foldEvictedIntoScrollingSummary();
                try {
                    store.appendMessage(currentSessionFile, assistantMessage);
                } catch (IOException e) {
                    out.println("[warn] Could not save assistant reply to disk: " + e.getMessage());
                }
            }
        } catch (IOException e) {
            if (cancellation.isCancelled()) {
                out.println("\n[interrupted]");
            } else {
                out.println("\n[error] Failed to get response from model '" + currentModel + "': " + e.getMessage());
            }
            out.flush();
        } finally {
            activeRequest.compareAndSet(cancellation, null);
        }
    }

    private List<ChatMessage> buildTurnMessagesWithRecall(String userInput) {
        List<ChatMessage> base = new ArrayList<>(memory.getContextMessages());
        if (base.isEmpty()) {
            return base;
        }
        try {
            List<SearchHit> hits = memoryIndex.autoRecall(userInput, currentSessionFile, 2, 700);
            if (!hits.isEmpty()) {
                StringBuilder recalled = new StringBuilder(
                        "[Optional past memory snippets — use ONLY if directly relevant to the user's current question]\n");
                List<String> labels = new ArrayList<>();
                for (SearchHit hit : hits) {
                    recalled.append("- [").append(hit.timeLabel()).append(" · ").append(hit.source()).append("] ")
                            .append(hit.snippet()).append("\n");
                    labels.add(hit.source() + " (" + hit.timeLabel() + ")");
                }
                out.println("[recall] Pulled " + hits.size() + " snippet(s) from " + String.join(", ", labels));
                out.flush();

                int lastIdx = base.size() - 1;
                ChatMessage last = base.get(lastIdx);
                if (last.role() == Role.USER) {
                    base.set(lastIdx, ChatMessage.of(
                            Role.USER,
                            recalled + "\nCurrent user question: " + last.content()));
                }
            }
        } catch (IOException ignored) {
            // Non-fatal: continue without Tier-3 recall.
        }
        return base;
    }

    private String runPermissionedTool(ToolCall call) {
        Optional<Tool> maybeTool = toolRegistry.find(call.name());
        if (maybeTool.isEmpty()) {
            return "[error] Unknown tool: " + call.name();
        }
        Tool tool = maybeTool.get();

        if (tool.requiresApproval()) {
            out.println("\n[tool request] Ecco wants to:");
            out.println("  " + tool.describeAction(call.arguments()).replace("\n", "\n  "));
            out.println("  Scope/limits: " + tool.scopeAndLimits());
            String warning = tool.safetyWarning(call.arguments());
            if (!warning.isEmpty()) {
                out.println("  [!] " + warning);
            }
            out.print("Allow? [y/N] > ");
            out.flush();
            try {
                String answer = in.readLine();
                boolean approved = answer != null
                        && (answer.trim().equalsIgnoreCase("y") || answer.trim().equalsIgnoreCase("yes"));
                if (!approved) {
                    out.println("[tool] Denied by user.");
                    out.flush();
                    return "User declined permission to run tool '" + tool.name()
                            + "'. Do not invent unseen file contents; answer using only known facts.";
                }
            } catch (IOException e) {
                return "[error] Could not read user confirmation: " + e.getMessage();
            }
        }

        try {
            String output;
            try (AutoCloseable ignored = visualizer.startToolExecution(tool.name())) {
                output = tool.execute(call.arguments());
            } catch (Exception e) {
                if (e instanceof IOException io) {
                    throw io;
                }
                throw new IOException(e.getMessage(), e);
            }
            if (IndexProjectTool.NAME.equals(tool.name())) {
                // Keep the shallow project index pinned in session memory so subsequent turns
                // retain real file facts without re-scanning.
                try {
                    loadedContexts.put(
                            IndexProjectTool.CONTEXT_FILE_NAME,
                            contextStore.load(IndexProjectTool.CONTEXT_FILE_NAME, maxContextChars()));
                    refreshPinnedContext();
                } catch (IOException ignored) {
                    // Tool output is still returned directly in turnMessages.
                }
            }
            out.println("[tool] " + tool.name() + " completed (" + output.length() + " chars).");
            out.flush();
            return output;
        } catch (IOException e) {
            String err = "[error] Tool '" + tool.name() + "' failed: " + e.getMessage();
            out.println(err);
            out.flush();
            return err;
        }
    }

    private String executeDeepThinkRelay(
            String problemBrief,
            String reason,
            String originalQuestion,
            List<ChatMessage> turnContext,
            CancellationToken cancellation) throws IOException {
        if (thinkModel == null || thinkModel.isBlank()) {
            return "";
        }
        if (!modelClient.isModelAvailable(thinkModel)) {
            out.println("\n[relay] Deep thinker '" + thinkModel + "' is not installed locally "
                    + "(pull it with `ollama pull " + thinkModel + "` or set `--think-model`). "
                    + "Answering with " + currentModel + " instead.");
            out.flush();
            return fallbackDirectAnswer(originalQuestion, cancellation);
        }

        out.println("\n[relay 1/3] Handing off to local deep thinker: " + thinkModel
                + (reason.isBlank() ? "" : " (" + reason + ")"));
        out.println("            Unloading " + ProgressVisualizer.shortModelName(currentModel) + " to free RAM...");
        out.flush();

        String fastModel = currentModel;
        unloadModelQuietly(fastModel);

        List<ChatMessage> deepMessages = buildGroundedDeepMessages(problemBrief, originalQuestion, turnContext);

        out.println("[relay 2/3] Thinking with " + thinkModel + " (" + modelClient.tuningDescription(thinkModel) + ")");
        out.flush();

        AtomicBoolean printedHeader = new AtomicBoolean(false);
        ChatTurnResult deepResult;
        double elapsedSec;
        int thinkBudget = modelClient.replyTokenBudget(thinkModel);
        try (PhaseHandle phase = visualizer.startTurn(
                "deep think", thinkModel, estimateMessagesTokens(deepMessages), 0, thinkBudget)) {
            deepResult = modelClient.chatWithTools(
                    thinkModel,
                    deepMessages,
                    List.of(),
                    piece -> {
                        if (streamMode) {
                            if (printedHeader.compareAndSet(false, true)) {
                                phase.clearForOutput();
                                out.print("\necco (deep think · " + thinkModel + ") > ");
                            }
                            out.print(piece);
                            out.flush();
                        }
                    },
                    phase,
                    cancellation);
            elapsedSec = phase.elapsedSeconds();
        } finally {
            unloadModelQuietly(thinkModel);
        }

        if (cancellation.isCancelled()) {
            if (!streamMode && !deepResult.content().isBlank()) {
                out.print(replyRenderer.renderReply(
                        "ecco · deep think (" + thinkModel + ", interrupted)",
                        deepResult.content(),
                        "interrupted"));
            } else {
                out.println("\n[interrupted]");
            }
        } else {
            String footer = deepResult.metrics().hasData()
                    ? visualizer.formatReplyFooter(thinkModel, deepResult.metrics(), thinkBudget, elapsedSec)
                    : "";
            if (streamMode) {
                if (!printedHeader.get() && !deepResult.content().isBlank()) {
                    out.print("\necco (deep think · " + thinkModel + ") > " + deepResult.content());
                }
                out.println();
                if (!footer.isEmpty()) {
                    out.println(footer);
                }
            } else if (!deepResult.content().isBlank()) {
                out.print(replyRenderer.renderReply(
                        "ecco · deep think (" + thinkModel + ")",
                        deepResult.content(),
                        stripBrackets(footer)));
            }
        }
        out.println("[relay 3/3] Unloaded " + thinkModel + " — back to "
                + ProgressVisualizer.shortModelName(fastModel) + ".");
        out.flush();

        if (currentSessionFile != null) {
            try {
                store.appendNote(currentSessionFile, "Deep think relay via " + thinkModel);
            } catch (IOException ignored) {
                // Non-fatal log note.
            }
        }
        return deepResult.content();
    }

    private List<ChatMessage> buildGroundedDeepMessages(
            String problemBrief,
            String originalQuestion,
            List<ChatMessage> turnContext) {
        List<ChatMessage> deepMessages = new ArrayList<>();
        StringBuilder deepSystem = new StringBuilder(
                "You are Ecco's deeper local reasoning model. Think carefully and give an accurate, "
                        + "concise answer in English. NEVER invent or guess file names, programming "
                        + "languages, or code not present in the provided context—if workspace files "
                        + "haven't been read yet, state clearly what needs to be inspected.");
        if (!memory.pinnedContext().isEmpty()) {
            deepSystem.append("\n\n").append(memory.pinnedContext());
        }
        deepMessages.add(ChatMessage.of(Role.SYSTEM, deepSystem.toString()));

        // Carry recent conversation turns & any tool outputs already gathered in this turn
        // (capped to fit 7B's 2048 num_ctx window) so the thinker never runs blind.
        StringBuilder gatheredFacts = new StringBuilder();
        if (turnContext != null) {
            int startIdx = Math.max(1, turnContext.size() - 5);
            for (int i = startIdx; i < turnContext.size(); i++) {
                ChatMessage m = turnContext.get(i);
                if (m.role() == Role.TOOL && !m.content().isBlank()) {
                    gatheredFacts.append("\n[Verified tool output]\n").append(clipForThinker(m.content(), 1200)).append("\n");
                } else if ((m.role() == Role.USER || m.role() == Role.ASSISTANT)
                        && !m.content().isBlank()
                        && i < turnContext.size() - 1) {
                    gatheredFacts.append("- ").append(m.role().name()).append(": ")
                            .append(clipForThinker(m.content(), 280)).append("\n");
                }
            }
        }

        StringBuilder userPayload = new StringBuilder();
        if (!gatheredFacts.isEmpty()) {
            userPayload.append("Recent conversation & verified workspace facts:\n")
                    .append(gatheredFacts).append("\n");
        }
        userPayload.append("Distilled problem brief: ").append(problemBrief)
                .append("\n\nUser question: ").append(originalQuestion);
        deepMessages.add(ChatMessage.of(Role.USER, userPayload.toString()));
        return deepMessages;
    }

    private static String clipForThinker(String s, int maxChars) {
        String trimmed = s.strip();
        return trimmed.length() <= maxChars
                ? trimmed
                : trimmed.substring(0, maxChars).stripTrailing() + "\n... (truncated for 7B context budget)";
    }

    private String fallbackDirectAnswer(String question, CancellationToken cancellation) throws IOException {
        List<ChatMessage> fallbackMsgs = memory.getContextMessages();
        AtomicBoolean printedHeader = new AtomicBoolean(false);
        ChatTurnResult result;
        double elapsedSec;
        int replyBudget = modelClient.replyTokenBudget(currentModel);
        try (PhaseHandle phase = visualizer.startTurn(
                "thinking", currentModel, estimateMessagesTokens(fallbackMsgs), 0, replyBudget)) {
            result = modelClient.chatWithTools(
                    currentModel,
                    fallbackMsgs,
                    List.of(),
                    piece -> {
                        if (printedHeader.compareAndSet(false, true)) {
                            phase.clearForOutput();
                            out.print("\necco > ");
                        }
                        out.print(piece);
                        out.flush();
                    },
                    phase,
                    cancellation);
            elapsedSec = phase.elapsedSeconds();
        }
        out.println();
        if (result.metrics().hasData()) {
            out.println(visualizer.formatReplyFooter(
                    currentModel, result.metrics(), replyBudget, elapsedSec));
        }
        out.flush();
        return result.content();
    }

    private boolean canUseThinkRelay() {
        return thinkModel != null
                && !thinkModel.isBlank()
                && !thinkModel.equalsIgnoreCase(currentModel);
    }

    private void foldEvictedIntoScrollingSummary() {
        List<ChatMessage> evicted = memory.drainEvictedMessages();
        if (scrollingContext.foldEvicted(evicted)) {
            refreshPinnedContext();
        }
    }

    private static int estimateMessagesTokens(List<ChatMessage> messages) {
        int total = 0;
        for (ChatMessage msg : messages) {
            total += SessionMemory.estimateTokens(msg);
        }
        return total;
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
                scrollingContext.clear();
                refreshPinnedContext();
                out.println("Cleared in-session memory and scrolling summary (files on disk are unchanged).");
            }
            case "/compact" -> handleCompactCommand();
            case "/recall" -> handleRecallCommand(argument);
            case "/think" -> handleThinkCommand(argument);
            case "/index" -> handleIndexCommand(argument);
            case "/tools" -> handleToolsCommand(argument);
            case "/plugins" -> handlePluginsCommand(argument);
            case "/forge" -> handleForgeCommand(argument);
            case "/stream" -> handleStreamCommand(argument);
            case "/file", "/read" -> handleFileCommand(argument);
            case "/files" -> listAttachedFiles();
            case "/drop" -> handleDropCommand(argument);
            case "/context" -> handleContextCommand(argument);
            case "/summarize" -> saveContextSummary(argument);
            case "/remember" -> addContextNote(argument);
            case "/model", "/models" -> handleModelCommand(argument);
            case "/system" -> handleSystemCommand(argument);
            default -> out.println("Unknown command: " + command + " (type /help for available commands)");
        }
        out.flush();
        return true;
    }

    private void startNewSession() throws IOException {
        memory.clear();
        scrollingContext.clear();
        refreshPinnedContext();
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
        String tuning = modelClient.tuningDescription(currentModel);
        if (!tuning.isBlank()) {
            out.println("Tuning       : " + tuning);
        }
        out.println("Messages     : " + memory.messageCount() + " / " + memory.maxMessages());
        out.println("Est. tokens  : ~" + memory.estimatedTokens() + " / " + memory.maxTokens()
                + " (" + memory.remainingPercent() + "% left, ~" + memory.remainingTokens() + " tokens)");
        out.println("Evicted msgs : " + memory.evictedCount()
                + (scrollingContext.isEmpty() ? "" : " (folded into scrolling summary)"));
        out.println("Attached     : " + (attachedFiles.isEmpty() ? "(none)" : String.join(", ", attachedFiles.keySet())));
        out.println("Context files: " + (loadedContexts.isEmpty() ? "(none)" : String.join(", ", loadedContexts.keySet())));
        out.println("Think relay  : " + (canUseThinkRelay() ? thinkModel + " (auto + /think)" : "(same as active model)"));
        out.println("Local tools  : " + toolMode.name().toLowerCase() + " routing (y/N approval required)");
    }

    private void handleThinkCommand(String question) {
        if (question.isEmpty()) {
            out.println("Usage: /think <question>  (deep local thinker: " + thinkModel + ")");
            return;
        }
        ChatMessage userMessage = ChatMessage.of(Role.USER, question);
        memory.add(userMessage);
        foldEvictedIntoScrollingSummary();
        try {
            store.appendMessage(currentSessionFile, userMessage);
        } catch (IOException e) {
            out.println("[warn] Could not save user message to disk: " + e.getMessage());
        }

        CancellationToken cancellation = new CancellationToken();
        activeRequest.set(cancellation);
        try {
            String reply = executeDeepThinkRelay(
                    question, "requested via /think", question, memory.getContextMessages(), cancellation);
            if (!reply.isBlank()) {
                ChatMessage assistantMessage = ChatMessage.of(Role.ASSISTANT, reply);
                memory.add(assistantMessage);
                foldEvictedIntoScrollingSummary();
                try {
                    store.appendMessage(currentSessionFile, assistantMessage);
                } catch (IOException e) {
                    out.println("[warn] Could not save assistant reply to disk: " + e.getMessage());
                }
            }
        } catch (IOException e) {
            if (cancellation.isCancelled()) {
                out.println("\n[interrupted]");
            } else {
                out.println("\n[error] Deep think failed: " + e.getMessage());
            }
            out.flush();
        } finally {
            activeRequest.compareAndSet(cancellation, null);
        }
    }

    private void handleCompactCommand() {
        if (memory.messageCount() == 0 && scrollingContext.isEmpty()) {
            out.println("Nothing to compact yet.");
            return;
        }
        out.println("Compacting working memory into scrolling summary...");
        out.flush();

        List<ChatMessage> prompt = new ArrayList<>(memory.getContextMessages());
        prompt.add(ChatMessage.of(Role.USER,
                "Summarize the key facts, decisions, and current task from our conversation in "
                        + "4-6 short bullet points (under 150 words). Plain Markdown bullets only."));

        CancellationToken cancellation = new CancellationToken();
        activeRequest.set(cancellation);
        try (PhaseHandle phase = visualizer.startThinking(
                "compacting", currentModel, estimateMessagesTokens(prompt))) {
            ChatTurnResult result = modelClient.chatWithTools(
                    currentModel, prompt, List.of(), null, phase, cancellation);
            phase.clearForOutput();
            if (cancellation.isCancelled() || result.content().isBlank()) {
                out.println("[interrupted — memory unchanged]");
                return;
            }
            scrollingContext.replaceWithCompactedSummary(result.content());
            memory.clear();
            refreshPinnedContext();
            out.println("Compacted conversation into scrolling summary (" + memory.remainingPercent() + "% context left).");
        } catch (IOException e) {
            out.println("[error] Could not compact memory: " + e.getMessage());
        } finally {
            activeRequest.compareAndSet(cancellation, null);
        }
    }

    private void handleRecallCommand(String query) {
        if (query.isEmpty()) {
            out.println("Usage: /recall <keywords>  (searches past sessions & context files via local BM25)");
            return;
        }
        try {
            List<SearchHit> hits = memoryIndex.search(query, currentSessionFile, 5, 1600);
            if (hits.isEmpty()) {
                out.println("No past memory matches found for: " + query);
                return;
            }
            out.println("Top local memory matches for '" + query + "':");
            for (SearchHit hit : hits) {
                out.println(String.format(Locale.US, "  - [%s · %s | score %.2f] %s",
                        hit.timeLabel(), hit.source(), hit.score(), hit.snippet()));
            }
        } catch (IOException e) {
            out.println("[error] Local memory search failed: " + e.getMessage());
        }
    }

    private void handleIndexCommand(String rawPath) {
        Path target = CliConfig.expandPath(rawPath.isEmpty() ? "." : rawPath);
        try {
            ProjectIndexer indexer = new ProjectIndexer();
            ProjectIndexResult result = indexer.index(target);
            Path saved = contextStore.save(IndexProjectTool.CONTEXT_FILE_NAME, result.markdown());
            loadedContexts.put(
                    IndexProjectTool.CONTEXT_FILE_NAME,
                    contextStore.load(IndexProjectTool.CONTEXT_FILE_NAME, maxContextChars()));
            refreshPinnedContext();
            out.println("Indexed `" + result.rootDir() + "` (" + result.includedFiles() + " files"
                    + (result.capped() ? ", capped" : "") + ") -> saved & pinned " + saved.getFileName());
            out.println("Scope/limits: Shallow file & top-symbol map only (method bodies not read; use `/file <path>` for details).");
        } catch (IOException | IllegalArgumentException e) {
            out.println("[error] Could not index '" + target + "': " + e.getMessage());
        }
    }

    private void handleToolsCommand(String argument) {
        String arg = argument.trim().toLowerCase();
        if (arg.equals("smart") || arg.equals("on")) {
            toolMode = ToolRouter.Mode.SMART;
            out.println("Tool routing: SMART (sends only categories matching your prompt—fastest & safest for 3B).");
            return;
        }
        if (arg.equals("all")) {
            toolMode = ToolRouter.Mode.ALL;
            out.println("Tool routing: ALL (sends every enabled tool schema on every turn).");
            printActiveToolBudgetNotice();
            return;
        }
        if (arg.equals("off")) {
            toolMode = ToolRouter.Mode.OFF;
            out.println("Disabled local tools & automatic think relay.");
            return;
        }
        out.println("Tool routing mode: " + toolMode + " (change via `/tools smart`, `/tools all`, or `/tools off`)");
        printActiveToolBudgetNotice();
        out.println("All tools require explicit [y/N] confirmation and state their scope & limits:");
        for (RegisteredTool entry : toolRegistry.registeredEntries()) {
            String state = entry.enabled() ? "enabled" : "disabled";
            out.println("  - " + entry.tool().name() + " [" + entry.tool().category() + " · "
                    + state + " · " + entry.source() + "]: " + entry.tool().description());
            out.println("      Limits: " + entry.tool().scopeAndLimits());
        }
        if (canUseThinkRelay()) {
            out.println("  - " + ToolRegistry.ESCALATE_TO_THINKER_TOOL
                    + " [REASONING · automatic · built-in]: hands complex reasoning to local `" + thinkModel + "` and returns.");
            out.println("      Limits: Reasoning only (cannot browse unseen files on its own; relies on gathered context).");
        }
    }

    static String stripRawToolCallArtifact(String text) {
        if (text == null || !text.contains("[TOOL_CALLS]")) {
            return text == null ? "" : text;
        }
        return RAW_TOOL_TOKEN_ARTIFACT.matcher(text).replaceFirst("").strip();
    }

    private void handlePluginsCommand(String argument) {
        String[] parts = argument.isEmpty() ? new String[]{"list"} : argument.split("\\s+", 2);
        String sub = parts[0].toLowerCase();
        String target = parts.length > 1 ? parts[1].trim() : "";

        switch (sub) {
            case "list" -> {
                out.println("Plugins directory: " + config.pluginsDir());
                printActiveToolBudgetNotice();
                List<RegisteredTool> plugins = toolRegistry.registeredEntries().stream()
                        .filter(RegisteredTool::isPlugin)
                        .toList();
                if (plugins.isEmpty()) {
                    out.println("  (no external plugins loaded — drop a `.json` manifest into `"
                            + config.pluginsDir() + "` and run `/plugins reload`)");
                } else {
                    for (RegisteredTool p : plugins) {
                        out.println("  - " + p.tool().name() + " ["
                                + (p.enabled() ? "enabled" : "disabled") + " · " + p.source() + "]: "
                                + p.tool().description());
                        out.println("      Limits: " + p.tool().scopeAndLimits());
                    }
                }
            }
            case "reload" -> {
                toolRegistry.removePluginEntries();
                LoadReport report = new PluginLoader().loadAll(
                        config.pluginsDir(),
                        new ToolPluginContext(
                                Path.of("").toAbsolutePath().normalize(),
                                store.storageDir(),
                                fileInspector,
                                contextStore),
                        toolRegistry);
                out.println("Reloaded " + report.loadedCount() + " plugin tool(s) from " + config.pluginsDir());
                for (String w : report.warnings()) {
                    out.println("  [warn] " + w);
                }
                printActiveToolBudgetNotice();
            }
            case "enable", "on" -> toggleTool(target, true);
            case "disable", "off" -> toggleTool(target, false);
            default -> out.println("""
                    Usage:
                      /plugins                 List loaded plugins and active schema budget
                      /plugins reload          Hot-reload ./plugins/*.json manifests without restarting
                      /plugins enable <name>   Enable a tool/plugin for the current session
                      /plugins disable <name>  Disable a tool/plugin to save context tokens""");
        }
    }

    private void toggleTool(String name, boolean enable) {
        if (name.isEmpty()) {
            out.println("Usage: /plugins " + (enable ? "enable" : "disable") + " <tool-name>");
            return;
        }
        if (toolRegistry.setEnabled(name, enable)) {
            out.println((enable ? "Enabled" : "Disabled") + " tool: " + name);
            printActiveToolBudgetNotice();
        } else {
            out.println("Unknown tool/plugin: " + name + " (run `/tools` to list all registered tools)");
        }
    }

    private void handleForgeCommand(String rawInput) throws IOException {
        boolean useDeep = false;
        String goal = rawInput == null ? "" : rawInput.trim();
        if (goal.startsWith("--deep ")) {
            useDeep = true;
            goal = goal.substring("--deep ".length()).trim();
        } else if (goal.equals("--deep")) {
            goal = "";
        }

        if (goal.isEmpty()) {
            out.println("""
                    Usage: /forge [--deep] <what the new small tool should do>
                    Examples:
                      /forge Count lines, words, and characters in a local UTF-8 text file
                      /forge --deep Parse .properties files and list duplicate keys
                    How it works:
                      1. Drafts a small, finite single-file Java 21 `Tool` (<= 180 lines, read-only/compute) using your fast Metal model (or 7B `--think-model` with `--deep`).
                      2. Runs Gate 1 (static safety & line-count audit) + Gate 2 (`javac` compile & contract check).
                      3. Shows you the source code & asks `[y/N]` before running Gate 3 (smoke test) + Gate 4 (scorecard).
                      4. Only saves & enables passing tools (`>= 7/10`) in `./plugins/forged/` if you approve.""");
            return;
        }

        String authorModel = currentModel;
        boolean swapThinker = useDeep && canUseThinkRelay() && modelClient.isModelAvailable(thinkModel);
        if (swapThinker) {
            out.println("[forge 1/4] Using deeper CPU model `" + thinkModel + "` (--deep requested; unloading "
                    + ProgressVisualizer.shortModelName(currentModel) + " temporarily)...");
            out.flush();
            unloadModelQuietly(currentModel);
            authorModel = thinkModel;
        } else {
            out.println("[forge 1/4] Drafting finite Java tool with fast `"
                    + ProgressVisualizer.shortModelName(authorModel) + "`...");
            out.flush();
        }

        ToolGrader grader = new ToolGrader();
        ToolForge forge = new ToolForge(modelClient, grader);
        CancellationToken cancellation = new CancellationToken();
        activeRequest.set(cancellation);

        DraftResult draft;
        try {
            draft = forge.draftAndVerifyStatic(authorModel, goal, visualizer, out, cancellation);
            if (cancellation.isCancelled()) {
                out.println("\n[interrupted]");
                return;
            }
            if (!draft.compiledCleanly() || draft.staticCheck() == null || !draft.staticCheck().passed()) {
                out.println("\n[forge] Draft failed static safety / `javac` checks after "
                        + draft.attemptsUsed() + " attempt(s):");
                if (draft.truncated()) {
                    out.println("  - Model output was truncated before finishing the Java class (hit reply token limit).");
                }
                if (draft.staticCheck() != null) {
                    for (String issue : draft.staticCheck().issues()) {
                        out.println("  - " + issue);
                    }
                }
                if (!draft.javaSource().isBlank()) {
                    out.print(replyRenderer.renderReply("drafted source (not loaded)",
                            "```java\n" + draft.javaSource() + "\n```", "failed static gates"));
                }
                String firstIssue = (draft.staticCheck() != null && !draft.staticCheck().issues().isEmpty())
                        ? draft.staticCheck().issues().get(0)
                        : "static check failed";
                recordForgeOutcome(goal, "FAILED static/javac checks after " + draft.attemptsUsed()
                        + " attempt(s): " + firstIssue + (draft.truncated() ? " (output truncated)" : ""));
                return;
            }

            String className = draft.staticCheck().compileResult().simpleClassName();
            String toolName = draft.staticCheck().compileResult().tool().name();
            out.print(replyRenderer.renderReply(
                    "forge draft · " + className + ".java (" + draft.staticCheck().nonBlankLines() + " lines)",
                    "```java\n" + draft.javaSource() + "\n```",
                    "Gates 1-2 passed (`javac` clean, attempt " + draft.attemptsUsed() + ")"));

            out.println("\n[forge 2/4] Proposed smoke-test arguments for `" + toolName + "`: " + draft.testArgs());
            out.print("Run sandboxed smoke test & grade output? [y/N] > ");
            out.flush();
            String approveTest = in.readLine();
            if (approveTest == null || !(approveTest.trim().equalsIgnoreCase("y") || approveTest.trim().equalsIgnoreCase("yes"))) {
                out.println("[forge] Skipped execution grading — tool discarded.");
                return;
            }

            out.println("[forge 3/4] Running smoke test & 4-gate rubric...");
            out.flush();
            final String judgeModel = authorModel;
            GradeReport report = grader.gradeExecution(
                    goal,
                    draft.staticCheck(),
                    draft.testArgs(),
                    (g, args, smokeOut) -> forge.llmOutputRubric(judgeModel, g, args, smokeOut, visualizer, cancellation));

            if (!report.smokeOutput().isBlank()) {
                out.println("\n--- Captured Smoke-Test Output ---\n" + report.smokeOutput() + "\n----------------------------------");
            }
            out.println("\n" + report.formatScorecard());

            if (!report.passed()) {
                out.println("[forge] Tool did not meet passing threshold (" + ToolGrader.PASSING_SCORE + "/10) — discarded.");
                recordForgeOutcome(goal, "FAILED execution grading (" + report.scoreOutOfTen()
                        + "/10) for `" + toolName + "` — discarded.");
                return;
            }

            out.print("\n[forge 4/4] Save `" + className + ".java` to `" + config.pluginsDir().resolve("forged")
                    + "` and enable `" + toolName + "` now? [y/N] > ");
            out.flush();
            String approveSave = in.readLine();
            if (approveSave != null && (approveSave.trim().equalsIgnoreCase("y") || approveSave.trim().equalsIgnoreCase("yes"))) {
                Path saved = forge.saveForgedTool(config.pluginsDir(), className, draft.javaSource());
                toolRegistry.register(draft.staticCheck().compileResult().tool(), true,
                        "java-plugin:forged/" + saved.getFileName());
                out.println("Saved & enabled Java tool `" + toolName + "` (" + saved + ").");
                recordForgeOutcome(goal, "SUCCEEDED: forged, graded (" + report.scoreOutOfTen()
                        + "/10), saved to " + saved.getFileName() + ", and enabled `" + toolName + "`.");
            } else {
                out.println("[forge] Discarded — nothing written to disk.");
                recordForgeOutcome(goal, "Discarded `" + toolName + "` (user declined save).");
            }
        } finally {
            activeRequest.compareAndSet(cancellation, null);
            if (swapThinker) {
                unloadModelQuietly(thinkModel);
            }
        }
    }

    private void recordForgeOutcome(String goal, String outcome) {
        ChatMessage userNote = ChatMessage.of(Role.USER, "/forge " + goal);
        ChatMessage assistantNote = ChatMessage.of(Role.ASSISTANT, "[/forge result] " + outcome);
        memory.add(userNote);
        memory.add(assistantNote);
        foldEvictedIntoScrollingSummary();
        try {
            store.appendMessage(currentSessionFile, userNote);
            store.appendMessage(currentSessionFile, assistantNote);
        } catch (IOException ignored) {
            // Best-effort session log for slash command outcomes.
        }
    }

    private void printActiveToolBudgetNotice() {
        int active = toolRegistry.activeToolCount() + (canUseThinkRelay() ? 1 : 0);
        out.println("Enabled tools in registry: " + active
                + " (routing mode `" + toolMode.name().toLowerCase()
                + "` sends only matching category schemas per turn; <= "
                + ToolRegistry.RECOMMENDED_MAX_ACTIVE_TOOLS + " recommended when `/tools all`)");
        if (toolMode == ToolRouter.Mode.ALL && active > ToolRegistry.RECOMMENDED_MAX_ACTIVE_TOOLS) {
            out.println("  [tip] Switch to `/tools smart` or disable unused tools with `/plugins disable <name>`.");
        }
    }

    private void handleStreamCommand(String argument) {
        if (argument.equalsIgnoreCase("on")) {
            streamMode = true;
        } else if (argument.equalsIgnoreCase("off")) {
            streamMode = false;
        } else {
            streamMode = !streamMode;
        }
        out.println(streamMode
                ? "Reply display: raw token streaming (use `/stream off` for formatted block replies)."
                : "Reply display: formatted block replies (use `/stream on` for raw token streaming).");
    }

    private static String stripBrackets(String footer) {
        if (footer == null || footer.isBlank()) {
            return "";
        }
        String trimmed = footer.trim();
        if (trimmed.startsWith("[") && trimmed.endsWith("]") && trimmed.length() > 2) {
            return trimmed.substring(1, trimmed.length() - 1);
        }
        return trimmed;
    }

    private void handleFileCommand(String argument) {
        if (argument.isEmpty()) {
            out.println("Usage: /file <path> [start-end] [question]");
            out.println("Examples:");
            out.println("  /file README.md");
            out.println("  /file src/main/java/com/ecco/Main.java 1-80 what does this class do?");
            return;
        }
        String[] tokens = argument.split("\\s+", 3);
        Path target = CliConfig.expandPath(tokens[0]);
        Integer startLine = null;
        Integer endLine = null;
        String followUpQuestion = "";

        if (tokens.length >= 2) {
            Matcher matcher = LINE_RANGE_PATTERN.matcher(tokens[1]);
            if (matcher.matches()) {
                startLine = Integer.parseInt(matcher.group(1));
                endLine = Integer.parseInt(matcher.group(2));
                if (tokens.length == 3) {
                    followUpQuestion = tokens[2].trim();
                }
            } else {
                followUpQuestion = argument.substring(tokens[0].length()).trim();
            }
        }

        FileSnapshot snapshot = attachPath(target, startLine, endLine);
        if (snapshot != null && !followUpQuestion.isEmpty()) {
            handleUserMessage("Regarding `" + snapshot.displayPath() + "`: " + followUpQuestion);
        }
    }

    private FileSnapshot attachPath(Path target, Integer startLine, Integer endLine) {
        try {
            FileSnapshot snapshot = fileInspector.inspect(target, startLine, endLine, maxFileChars());
            attachedFiles.put(snapshot.displayPath(), snapshot);
            refreshPinnedContext();

            if (snapshot.directory()) {
                out.println("Attached directory: " + snapshot.displayPath()
                        + " (" + snapshot.endLine() + " entries"
                        + (snapshot.truncated() ? ", truncated" : "") + ")");
            } else {
                out.println("Attached file: " + snapshot.displayPath()
                        + " (lines " + snapshot.startLine() + "-" + snapshot.endLine()
                        + " of " + snapshot.totalLines()
                        + (snapshot.truncated() ? ", truncated — use `/file "
                        + snapshot.displayPath() + " " + (snapshot.endLine() + 1) + "-"
                        + Math.min(snapshot.totalLines(), snapshot.endLine() + 80) + "` for more" : "") + ")");
            }

            try {
                String summaryLine = snapshot.directory()
                        ? "Examined directory `" + snapshot.displayPath() + "` (" + snapshot.totalLines() + " entries)"
                        : "Examined file `" + snapshot.displayPath() + "` (lines "
                        + snapshot.startLine() + "-" + snapshot.endLine() + " of " + snapshot.totalLines() + ")";
                contextStore.appendNote(ContextFileStore.DEFAULT_CONTEXT_NAME, summaryLine);
            } catch (IOException ignored) {
                // Non-fatal: file is still attached in session memory.
            }
            return snapshot;
        } catch (IOException | IllegalArgumentException e) {
            out.println("[error] Could not inspect '" + target + "': " + e.getMessage());
            return null;
        }
    }

    private void listAttachedFiles() {
        if (attachedFiles.isEmpty()) {
            out.println("No files attached. Use `/file <path>` to inspect a file or directory.");
            return;
        }
        out.println("Attached files in active context:");
        for (FileSnapshot snap : attachedFiles.values()) {
            int approxTokens = Math.max(1, snap.content().length() / 4);
            String span = snap.directory()
                    ? snap.endLine() + " entries"
                    : "lines " + snap.startLine() + "-" + snap.endLine() + "/" + snap.totalLines();
            out.println("  - " + snap.displayPath() + " (" + span + ", ~" + approxTokens + " tokens)");
        }
        out.println("Use `/drop <path>` or `/drop all` to remove files and free context tokens.");
    }

    private void handleDropCommand(String argument) {
        if (attachedFiles.isEmpty()) {
            out.println("No files are currently attached.");
            return;
        }
        if (argument.isEmpty() || argument.equalsIgnoreCase("all")) {
            int count = attachedFiles.size();
            attachedFiles.clear();
            refreshPinnedContext();
            out.println("Detached " + count + " file(s) from active context.");
            return;
        }
        if (attachedFiles.remove(argument) != null) {
            refreshPinnedContext();
            out.println("Detached: " + argument);
        } else {
            out.println("Not attached: " + argument + " (use `/files` to list attached files)");
        }
    }

    private void handleContextCommand(String argument) throws IOException {
        if (argument.isEmpty()) {
            listContextFiles();
            return;
        }
        String[] parts = argument.split("\\s+", 2);
        String sub = parts[0].toLowerCase();
        String rest = parts.length > 1 ? parts[1].trim() : "";

        switch (sub) {
            case "list" -> listContextFiles();
            case "save" -> saveContextSummary(rest);
            case "note" -> addContextNote(rest);
            case "load" -> loadContextFile(rest);
            case "unload" -> unloadContextFile(rest);
            default -> out.println("""
                    Usage:
                      /context                List context files in storage
                      /context save [name]    Ask the model to distill chat & files into a .md context file
                      /context note <text>    Append a durable note directly to ecco-context.md
                      /context load <name>    Pin a saved .md context file into active memory
                      /context unload [name]  Unpin a context file (or `all`) from active memory""");
        }
    }

    private void listContextFiles() throws IOException {
        List<Path> files = contextStore.list();
        out.println("Context folder: " + contextStore.contextDir());
        if (files.isEmpty()) {
            out.println("  (no context files yet — use `/context save <name>` or `/remember <note>`)");
            return;
        }
        for (Path file : files) {
            String name = ContextFileStore.stripExtension(file.getFileName().toString());
            String active = loadedContexts.containsKey(name) ? " (loaded)" : "";
            out.println("  - " + name + ".md" + active);
        }
    }

    private void saveContextSummary(String rawName) {
        String name = rawName == null || rawName.isBlank()
                ? ContextFileStore.DEFAULT_CONTEXT_NAME
                : rawName.trim();
        if (memory.messageCount() == 0 && attachedFiles.isEmpty()) {
            out.println("Nothing to summarize yet — chat or attach a `/file` first.");
            return;
        }

        out.println("Creating context file '" + name + ".md' using " + currentModel + "...");
        out.flush();

        List<ChatMessage> prompt = new ArrayList<>(memory.getContextMessages());
        prompt.add(ChatMessage.of(Role.USER,
                "Distill the key facts, file findings, and decisions from our conversation and attached files "
                        + "into a concise plain-text Markdown context note (bullet points, under 250 words) "
                        + "that you can reload in a future chat session."));

        CancellationToken cancellation = new CancellationToken();
        activeRequest.set(cancellation);
        try {
            String summary = modelClient.chat(currentModel, prompt, token -> {
                out.print(token);
                out.flush();
            }, cancellation);
            if (cancellation.isCancelled()) {
                out.println("\n[interrupted — context file not saved]");
                out.flush();
                return;
            }
            out.println();

            String markdown = "# Ecco Context: " + name + "\n\n" + summary.strip() + "\n";
            Path saved = contextStore.save(name, markdown);
            loadedContexts.put(name, contextStore.load(name, maxContextChars()));
            refreshPinnedContext();
            out.println("Saved and loaded context file: " + saved);
            if (currentSessionFile != null) {
                store.appendNote(currentSessionFile, "Saved context file: " + saved.getFileName());
            }
        } catch (IOException | IllegalArgumentException e) {
            if (cancellation.isCancelled()) {
                out.println("\n[interrupted — context file not saved]");
            } else {
                out.println("\n[error] Could not save context file '" + name + "': " + e.getMessage());
            }
        } finally {
            activeRequest.compareAndSet(cancellation, null);
        }
        out.flush();
    }

    private void addContextNote(String note) {
        if (note == null || note.isBlank()) {
            out.println("Usage: /remember <note>  (or /context note <note>)");
            return;
        }
        try {
            Path file = contextStore.appendNote(ContextFileStore.DEFAULT_CONTEXT_NAME, note);
            loadedContexts.put(
                    ContextFileStore.DEFAULT_CONTEXT_NAME,
                    contextStore.load(ContextFileStore.DEFAULT_CONTEXT_NAME, maxContextChars()));
            refreshPinnedContext();
            out.println("Saved note to " + file.getFileName() + " (and pinned in context).");
        } catch (IOException | IllegalArgumentException e) {
            out.println("[error] Could not write context note: " + e.getMessage());
        }
    }

    private void loadContextFile(String rawName) {
        if (rawName.isEmpty()) {
            out.println("Usage: /context load <name> (use `/context` to list files)");
            return;
        }
        String key = ContextFileStore.stripExtension(rawName.trim());
        try {
            String content = contextStore.load(key, maxContextChars());
            loadedContexts.put(key, content);
            refreshPinnedContext();
            out.println("Loaded context file '" + key + ".md' into active memory.");
        } catch (IOException | IllegalArgumentException e) {
            out.println("[error] " + e.getMessage());
        }
    }

    private void unloadContextFile(String rawName) {
        if (loadedContexts.isEmpty()) {
            out.println("No context files are currently loaded.");
            return;
        }
        if (rawName.isEmpty() || rawName.equalsIgnoreCase("all")) {
            int count = loadedContexts.size();
            loadedContexts.clear();
            refreshPinnedContext();
            out.println("Unloaded " + count + " context file(s) from active memory (files on disk are unchanged).");
            return;
        }
        String key = ContextFileStore.stripExtension(rawName.trim());
        if (loadedContexts.remove(key) != null) {
            refreshPinnedContext();
            out.println("Unloaded context file: " + key + ".md");
        } else {
            out.println("Context file not loaded: " + key);
        }
    }

    private void refreshPinnedContext() {
        StringBuilder sb = new StringBuilder();
        if (!scrollingContext.isEmpty()) {
            sb.append(scrollingContext.renderSection()).append("\n\n");
        }
        if (!loadedContexts.isEmpty()) {
            sb.append("## Loaded Context Files\n");
            for (Map.Entry<String, String> entry : loadedContexts.entrySet()) {
                sb.append("### ").append(entry.getKey()).append(".md\n")
                        .append(entry.getValue()).append("\n\n");
            }
        }
        if (!attachedFiles.isEmpty()) {
            sb.append("## Attached Local Files\n");
            for (FileSnapshot snap : attachedFiles.values()) {
                sb.append(snap.toPromptBlock()).append("\n\n");
            }
        }
        memory.setPinnedContext(sb.toString());
    }

    private int maxFileChars() {
        // Reserve room for system prompt + conversation turns inside tight num_ctx windows.
        return Math.min(FileInspector.DEFAULT_MAX_CHARS, Math.max(1200, memory.maxTokens() * 2));
    }

    private int maxContextChars() {
        return Math.min(ContextFileStore.DEFAULT_MAX_LOAD_CHARS, Math.max(1000, memory.maxTokens() * 2));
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
        if (!currentModel.equals(previous)) {
            unloadModelQuietly(previous);
            int updatedBudget = config.resolveMaxMemoryTokens(
                    modelClient.recommendedMaxMemoryTokens(currentModel));
            memory.setMaxTokens(updatedBudget);
            String tuning = modelClient.tuningDescription(currentModel);
            if (!tuning.isBlank()) {
                out.println("Active tuning: " + tuning);
            }
            if (currentSessionFile != null) {
                try {
                    store.appendNote(currentSessionFile, "Switched model: " + previous + " -> " + currentModel);
                } catch (IOException e) {
                    out.println("[warn] Could not record model switch in session file: " + e.getMessage());
                }
            }
        }
    }

    private void unloadModelQuietly(String modelName) {
        try {
            modelClient.unloadModel(modelName);
        } catch (IOException ignored) {
            // Best-effort cleanup on exit or model switch.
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
        if (canUseThinkRelay()) {
            out.println("Thinker : " + thinkModel + " (automatic relay + /think)");
        }
        out.println("Host    : " + modelClient.endpoint());
        out.println("Storage : " + store.storageDir());
        out.println("Context : " + contextStore.contextDir());
        out.println("Memory  : ~" + memory.maxTokens() + " tokens / "
                + memory.maxMessages() + " messages");
        String tuning = modelClient.tuningDescription(currentModel);
        if (!tuning.isBlank()) {
            out.println("Tuning  : " + tuning);
        }
        out.println();
        out.flush();
    }

    private void printHelp() {
        out.println("""
                Commands:
                  /help                      Show this help message
                  /index [dir]               Build & pin a shallow factual project map (saves project-index.md)
                  /think <question>          Hand off directly to the deeper local thinking model
                  /compact                   Compress conversation into scrolling summary to reclaim context
                  /recall <keywords>         Search past sessions & context files via local BM25
                  /tools [smart|all|off]     Show tools, scope limits, & set intent routing mode
                  /plugins [reload|...]      List, hot-reload, or enable/disable ./plugins/* (.json & .java)
                  /forge <goal>              Draft, `javac`-compile, smoke-test, & grade a new finite Java tool
                  /stream [on|off]           Toggle formatted block replies (default) vs raw token streaming
                  /file <path> [a-b] [q]     Inspect a file/dir (optional line range & question; alias: /read)
                  /files                     List files currently attached to context
                  /drop [path|all]           Detach file(s) to free context tokens
                  /context                   List/manage Ecco's own plain-text .md context files
                  /context save [name]       Distill chat & files into a reusable .md context file (alias: /summarize)
                  /remember <note>           Save a quick durable note into ecco-context.md
                  /new                       Start a new plain-text chat session
                  /sessions                  List saved plain-text sessions in your storage folder
                  /load <name>               Load a saved session file back into memory
                  /history                   Show messages currently in session memory
                  /memory                    Show session memory, tuning, and attached file status
                  /clear                     Clear in-session memory (keeps file on disk)
                  /model [name]              Show/list models or switch to another model (alias: /models)
                  /system [prompt]           Show or update the active system prompt (or `/system clear`)
                  /exit, /quit               Unload model, stop managed runtime, and exit Ecco
                Tip: Press Ctrl+C while Ecco is replying to interrupt mid-response without exiting.""");
    }
}
