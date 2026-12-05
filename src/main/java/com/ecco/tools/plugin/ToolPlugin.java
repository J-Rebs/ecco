package com.ecco.tools.plugin;

import com.ecco.context.ContextFileStore;
import com.ecco.context.FileInspector;
import com.ecco.tools.Tool;

import java.nio.file.Path;
import java.util.List;

/**
 * Java {@link java.util.ServiceLoader} SPI for adding compiled {@link Tool}
 * plugins to Ecco without modifying core CLI code.
 *
 * <p>For lightweight zero-compile tools (including tools authored with the help
 * of a larger external coding model and executed locally inside Ecco), see
 * {@link PluginLoader} and {@code ./plugins/*.json}.
 */
public interface ToolPlugin {

    record ToolPluginContext(
            Path workspaceDir,
            Path storageDir,
            FileInspector fileInspector,
            ContextFileStore contextStore) {
    }

    String pluginId();

    List<Tool> createTools(ToolPluginContext context);
}
