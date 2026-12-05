package com.ecco.runtime;

import com.ecco.model.ModelClient;

import java.io.PrintWriter;

/**
 * Optional lifecycle manager for a local model runtime process.
 *
 * <p>Allows Ecco to be a true one-command CLI: if the local model server is not
 * already running, Ecco starts it quietly and shuts it down on exit.
 *
 * <p>To add another managed local runtime later (e.g., {@code llama-server} for
 * raw Hugging Face GGUF files), implement this interface.
 */
public interface LocalRuntime extends AutoCloseable {

    /**
     * Ensures the local runtime is running if this manager supports the given
     * client. Returns true if the server is reachable after this call.
     */
    boolean ensureRunning(ModelClient client, PrintWriter out);

    /**
     * Stops the runtime process if (and only if) this instance started it.
     */
    @Override
    void close();
}
