package com.ecco;

import com.ecco.model.ModelClient;
import com.ecco.model.ModelClientFactory;
import com.ecco.storage.PlainTextSessionStore;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.PrintWriter;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;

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
            modelClient = ModelClientFactory.create(config.provider(), config.host(), config.apiKey());
        } catch (IllegalArgumentException e) {
            System.err.println("Error: " + e.getMessage());
            System.exit(1);
            return;
        }

        BufferedReader in = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
        PrintWriter out = new PrintWriter(System.out, true, StandardCharsets.UTF_8);

        try {
            Path storageDir = resolveStorageDir(config, in, out);
            if (storageDir == null) {
                return;
            }
            config = config.withStorageDir(storageDir);

            PlainTextSessionStore store = new PlainTextSessionStore(storageDir);
            ChatCli cli = new ChatCli(config, modelClient, store, in, out);
            cli.run();
        } catch (IOException e) {
            System.err.println("Fatal I/O error: " + e.getMessage());
            System.exit(1);
        }
    }

    private static Path resolveStorageDir(CliConfig config, BufferedReader in, PrintWriter out) throws IOException {
        if (config.optionalStorageDir().isPresent()) {
            return config.optionalStorageDir().get();
        }

        out.print("Enter folder for plain-text chat storage [" + CliConfig.DEFAULT_STORAGE_DIR + "]: ");
        out.flush();
        String input = in.readLine();
        if (input == null) {
            return null;
        }
        String chosen = input.isBlank() ? CliConfig.DEFAULT_STORAGE_DIR : input.trim();
        return CliConfig.expandPath(chosen);
    }
}
