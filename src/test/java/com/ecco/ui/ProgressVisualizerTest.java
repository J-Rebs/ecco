package com.ecco.ui;

import com.ecco.model.ChatMetrics;
import com.ecco.ui.ProgressVisualizer.PhaseHandle;
import com.ecco.ui.ProgressVisualizer.Stage;
import com.ecco.ui.ProgressVisualizer.TurnSnapshot;
import org.junit.jupiter.api.Test;

import java.io.PrintWriter;
import java.io.StringWriter;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class ProgressVisualizerTest {

    @Test
    void rendersProgressBarsAndStageBreakdownFooter() {
        assertEquals("[█████░░░░░]", ProgressVisualizer.renderBar(0.5, 10));
        assertEquals("[██████████]", ProgressVisualizer.renderBar(1.5, 10));
        assertEquals("[░░░░░░░░░░]", ProgressVisualizer.renderBar(-0.2, 10));

        ProgressVisualizer viz = new ProgressVisualizer(new PrintWriter(new StringWriter()), false);

        // Cold load (1.0s load >= 0.25s) shows load -> proc -> wrote
        ChatMetrics coldMetrics = new ChatMetrics(
                200,
                128,
                8_000_000_000L,  // 25.0 prompt tok/s
                10_000_000_000L, // 12.8 output tok/s
                1_000_000_000L); // 1.0s cold load

        String coldFooter = viz.formatReplyFooter(
                "hf.co/mistralai/Ministral-3-3B-Instruct-2512-GGUF:Q4_K_M",
                coldMetrics,
                600,
                19.0);

        assertTrue(coldFooter.contains("Ministral-3-3B"));
        assertTrue(coldFooter.contains("load 1.0s →"));
        assertTrue(coldFooter.contains("proc 200 tok (25.0 tok/s) →"));
        assertTrue(coldFooter.contains("wrote 128/600 tok"));
        assertTrue(coldFooter.contains("(12.8 tok/s)"));

        // Warm turn (load < 0.25s) omits load label to stay concise
        ChatMetrics warmMetrics = new ChatMetrics(
                310,
                150,
                3_100_000_000L,  // 100.0 prompt tok/s
                7_500_000_000L,  // 20.0 output tok/s
                50_000_000L);    // 0.05s warm

        String warmFooter = viz.formatReplyFooter("ministral-3:3b", warmMetrics, 600, 10.6);
        assertFalse(warmFooter.contains("load "));
        assertTrue(warmFooter.contains("proc 310 tok (100.0 tok/s) → wrote 150/600 tok"));
        assertTrue(warmFooter.contains("(20.0 tok/s)"));
    }

    @Test
    void formatsExplicitModesWithPercentageBarsClearly() {
        String sendLine = ProgressVisualizer.formatSnapshot(
                new TurnSnapshot(Stage.SEND, "Ministral-3-3B", 480, 2, 3800, false,
                        0.1, 0.0, 0.0, 4.5, 4.0, 0, 600, "", 0),
                false);
        assertTrue(sendLine.contains("[MODE: SENDING]"), sendLine);
        assertTrue(sendLine.contains("passing ~480 tok (+2 tools)"), sendLine);

        String loadLine = ProgressVisualizer.formatSnapshot(
                new TurnSnapshot(Stage.LOAD, "Ministral-3-3B", 480, 2, 3800, true,
                        2.25, 0.0, 0.0, 4.5, 4.0, 0, 600, "", 2),
                false);
        assertTrue(loadLine.contains("[MODE: LOADING MODEL]"), loadLine);
        assertTrue(loadLine.contains("~50% into RAM/GPU"), loadLine);

        String processLine = ProgressVisualizer.formatSnapshot(
                new TurnSnapshot(Stage.PROCESS, "Ministral-3-3B", 480, 2, 3800, false,
                        2.0, 0.0, 0.0, 4.5, 4.0, 0, 600, "", 3),
                false);
        assertTrue(processLine.contains("[MODE: PROCESSING]"), processLine);
        assertTrue(processLine.contains("reading ~480 tok"), processLine);
        assertTrue(processLine.contains("~50%"), processLine);

        String writeLine = ProgressVisualizer.formatSnapshot(
                new TurnSnapshot(Stage.WRITE, "Ministral-3-3B", 480, 2, 3800, false,
                        6.4, 1.4, 5.0, 4.5, 4.0, 150, 600, "", 4),
                false);
        assertTrue(writeLine.contains("[MODE: WRITING]"), writeLine);
        assertTrue(writeLine.contains("25% (~150/600 tok @ 30.0 tok/s)"), writeLine);

        String toolLine = ProgressVisualizer.formatSnapshot(
                new TurnSnapshot(Stage.TOOL, "Ministral-3-3B", 480, 3, 4100, false,
                        1.5, 1.4, 0.1, 4.5, 4.0, 0, 600, "weather_climate", 5),
                false);
        assertTrue(toolLine.contains("[MODE: TOOL CALL]"), toolLine);
        assertTrue(toolLine.contains("requesting weather_climate"), toolLine);

        // Verify live observer transitions on PhaseHandle (including onModelLoaded!)
        ProgressVisualizer viz = new ProgressVisualizer(new PrintWriter(new StringWriter()), false);
        try (PhaseHandle handle = viz.startTurn("ecco", "ministral-3:3b", 400, 2, 600)) {
            assertEquals(Stage.SEND, handle.snapshot(0).stage());
            handle.onSendingPayload(2048, 3, 2);
            handle.onProcessingPrompt(false);
            handle.onModelLoaded();
            handle.onReplyChunk("Hello ");
            handle.onReplyChunk("world!");
            TurnSnapshot writing = handle.snapshot(1);
            assertEquals(Stage.WRITE, writing.stage());
            assertTrue(writing.estimatedOutputTokens() >= 2);
        }
    }

    @Test
    void replyRendererFormatsMarkdownHeadingsBulletsAndCodeBlocksCleanly() {
        ReplyRenderer plain = new ReplyRenderer(false);
        String md = """
                ### Summary
                - Uses **mmap** with `num_gpu=0`
                ```java
                int x = 42;
                ```
                """;
        String rendered = plain.renderReply("ecco", md, "10 tok · 12.0 tok/s");
        assertTrue(rendered.contains("── ecco ──"));
        assertTrue(rendered.contains("  Summary"));
        assertTrue(rendered.contains("• Uses **mmap** with `num_gpu=0`"));
        assertTrue(rendered.contains("┌─ java"));
        assertTrue(rendered.contains("│ int x = 42;"));
        assertTrue(rendered.contains("10 tok · 12.0 tok/s"));

        ReplyRenderer ansi = new ReplyRenderer(true);
        String styled = ansi.renderReply("ecco", "Hello **world**, *italic*, ~~old~~, `code`, [Docs](https://example.com)", "");
        assertTrue(styled.contains("\033[1mworld\033[0m"));
        assertTrue(styled.contains("\033[3mitalic\033[0m"));
        assertTrue(styled.contains("\033[9m"));
        assertTrue(styled.contains("\033[93mcode\033[0m"));
        assertTrue(styled.contains("\033]8;;https://example.com\033\\"));
    }

    @Test
    void replyRendererDrawsMarkdownTablesBlockquotesCodeSyntaxAndNativeHtml() {
        ReplyRenderer plain = new ReplyRenderer(false);
        String richMd = """
                # Top Title
                > Remember local RAM limits
                | Model | Size |
                | --- | --- |
                | Ministral 3B | 2.15 GB |
                """;
        String renderedMd = plain.renderReply("ecco", richMd, "");
        assertTrue(renderedMd.contains("Top Title"));
        assertTrue(renderedMd.contains("═══"));
        assertTrue(renderedMd.contains("┃ Remember local RAM limits"));
        assertTrue(renderedMd.contains("┌"));
        assertTrue(renderedMd.contains("Ministral 3B"));

        ReplyRenderer ansi = new ReplyRenderer(true);
        String htmlInput = """
                <h2>Status</h2>
                <p>Memory is <span style="color:green">healthy</span> &amp; <b>fast</b>.</p>
                <table><tr><th>Key</th><th>Val</th></tr><tr><td>GPU</td><td>8 layers</td></tr></table>
                ```html
                <div class="keep-literal">code</div>
                ```
                """;
        String renderedHtml = ansi.renderReply("ecco", htmlInput, "");
        assertTrue(renderedHtml.contains("Status"));
        assertTrue(renderedHtml.contains("\033[92mhealthy\033[0m"));
        assertTrue(renderedHtml.contains("& "));
        assertTrue(renderedHtml.contains("\033[1mfast\033[0m"));
        assertTrue(renderedHtml.contains("8 layers"));
        // HTML inside ```html fences must remain literal source code, not stripped!
        assertTrue(renderedHtml.contains("keep-literal"));

        // Color-coded prompt health thresholds
        assertTrue(ansi.formatPrompt(80).contains("\033[32m"));
        assertTrue(ansi.formatPrompt(35).contains("\033[33m"));
        assertTrue(ansi.formatPrompt(10).contains("\033[31m"));
    }
}
