package com.ecco;

import com.ecco.context.ContextFileStore;
import com.ecco.context.FileInspector;
import com.ecco.model.ModelClient;
import com.ecco.model.ModelClientFactory;
import com.ecco.runtime.LocalRuntime;
import com.ecco.runtime.OllamaLocalRuntime;
import com.ecco.storage.PlainTextSessionStore;
import com.ecco.tools.ToolRegistry;
import com.ecco.tools.plugin.PluginLoader;
import com.ecco.tools.plugin.PluginLoader.LoadReport;
import com.ecco.tools.plugin.ToolPlugin.ToolPluginContext;
import com.ecco.ui.ProgressVisualizer;
import com.ecco.ui.ReplyRenderer;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.PrintWriter;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.List;

/**
 * Entry point for the Ecco command-line chatbot.
 */
public final class Main {

    private Main() {
    }

    public static void main(String[] args) {
        CliConfig config;
        try {
            config = CliConfig.parseArgs(args);
        } catch (IllegalArgumentException e) {
            System.err.println("Error: " + e.getMessage());
            System.err.println();
            System.err.println(CliConfig.usageText());
            System.exit(1);
            return;
        }

        if (config.showHelp()) {
            System.out.println(CliConfig.usageText());
            return;
        }

        ModelClient modelClient;
        try {
            modelClient = ModelClientFactory.create(
                    config.provider(),
                    config.host(),
                    config.apiKey(),
                    config.inferenceOverrides());
        } catch (IllegalArgumentException e) {
            System.err.println("Error: " + e.getMessage());
            System.exit(1);
            return;
        }

        BufferedReader in = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
        PrintWriter out = new PrintWriter(System.out, true, StandardCharsets.UTF_8);

        Path storageDir = config.resolvedStorageDir();
        config = config.withStorageDir(storageDir);

        LocalRuntime localRuntime = config.autoStartRuntime()
                && ModelClientFactory.PROVIDER_OLLAMA.equalsIgnoreCase(modelClient.providerName())
                ? new OllamaLocalRuntime(storageDir.resolve("ollama.log"))
                : null;

        try {
            PlainTextSessionStore store = new PlainTextSessionStore(storageDir);
            ContextFileStore contextStore = new ContextFileStore(storageDir);
            FileInspector fileInspector = new FileInspector();
            ToolRegistry toolRegistry = ChatCli.defaultToolRegistry(fileInspector, contextStore);
            LoadReport pluginReport = new PluginLoader().loadAll(
                    List.of(config.pluginsDir(), config.piazzaDir().resolve("plugins")),
                    new ToolPluginContext(
                            Path.of("").toAbsolutePath().normalize(),
                            storageDir,
                            fileInspector,
                            contextStore),
                    toolRegistry);
            PrintWriter statusOut = config.isOneShot()
                    ? new PrintWriter(System.err, true, StandardCharsets.UTF_8)
                    : out;
            for (String warning : pluginReport.warnings()) {
                statusOut.println("[plugin warn] " + warning);
            }
            ChatCli cli = new ChatCli(
                    config,
                    modelClient,
                    store,
                    contextStore,
                    fileInspector,
                    toolRegistry,
                    ProgressVisualizer.auto(statusOut),
                    ReplyRenderer.auto(),
                    localRuntime,
                    in,
                    out);
            Runtime.getRuntime().addShutdownHook(new Thread(() -> {
                try {
                    modelClient.unloadModel(cli.activeModel());
                } catch (IOException ignored) {
                    // Best-effort memory release on Ctrl+C / SIGTERM.
                }
                if (localRuntime != null) {
                    localRuntime.close();
                }
            }, "ecco-shutdown"));
            installSigIntHandler(() -> {
                if (!cli.interruptActiveRequest()) {
                    // Idle at prompt: exit cleanly via shutdown hook.
                    System.exit(130);
                }
            });
            if (config.isOneShot()) {
                boolean stdinPiped = System.console() == null;
                String pipedStdin = stdinPiped ? readAllRemaining(in) : "";
                int code = cli.runOneShot(pipedStdin, stdinPiped, statusOut);
                if (code != 0) {
                    System.exit(code);
                }
            } else {
                cli.run();
            }
        } catch (IOException e) {
            System.err.println("Fatal I/O error: " + e.getMessage());
            if (localRuntime != null) {
                localRuntime.close();
            }
            System.exit(1);
        }
    }

    /**
     * Hooks POSIX {@code SIGINT} (Ctrl+C) reflectively via {@code sun.misc.Signal}
     * so pressing Ctrl+C during a streaming response interrupts only that reply
     * without killing Ecco. Falls back silently on JVMs without {@code sun.misc.Signal}.
     */
    private static void installSigIntHandler(Runnable onSigInt) {
        try {
            Class<?> signalClass = Class.forName("sun.misc.Signal");
            Class<?> handlerClass = Class.forName("sun.misc.SignalHandler");
            Object sigInt = signalClass.getConstructor(String.class).newInstance("INT");
            Object proxyHandler = Proxy.newProxyInstance(
                    handlerClass.getClassLoader(),
                    new Class<?>[]{handlerClass},
                    (proxy, method, args) -> {
                        if ("handle".equals(method.getName())) {
                            onSigInt.run();
                        }
                        return null;
                    });
            Method handleMethod = signalClass.getMethod("handle", signalClass, handlerClass);
            handleMethod.invoke(null, sigInt, proxyHandler);
        } catch (ReflectiveOperationException | SecurityException ignored) {
            // Standard JVM Ctrl+C exit behavior remains intact.
        }
    }

    private static String readAllRemaining(BufferedReader reader) throws IOException {
        StringBuilder sb = new StringBuilder();
        char[] buf = new char[4096];
        int n;
        while ((n = reader.read(buf)) != -1) {
            sb.append(buf, 0, n);
        }
        return sb.toString();
    }
}
