package com.ecco.ui;

import com.ecco.model.ChatMetrics;
import org.junit.jupiter.api.Test;

import java.io.PrintWriter;
import java.io.StringWriter;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

class ProgressVisualizerTest {

    @Test
    void rendersProgressBarsAndTelemetryFooter() {
        assertEquals("[█████░░░░░]", ProgressVisualizer.renderBar(0.5, 10));
        assertEquals("[██████████]", ProgressVisualizer.renderBar(1.5, 10));
        assertEquals("[░░░░░░░░░░]", ProgressVisualizer.renderBar(-0.2, 10));

        ProgressVisualizer viz = new ProgressVisualizer(new PrintWriter(new StringWriter()), false);
        ChatMetrics metrics = new ChatMetrics(
                200,
                128,
                8_000_000_000L,  // 25.0 prompt tok/s
                10_000_000_000L, // 12.8 output tok/s
                1_000_000_000L);

        String footer = viz.formatReplyFooter(
                "hf.co/mistralai/Ministral-3-3B-Instruct-2512-GGUF:Q4_K_M",
                metrics,
                512,
                19.0);

        assertTrue(footer.contains("Ministral-3-3B"));
        assertTrue(footer.contains("128/512 tok"));
        assertTrue(footer.contains("12.8 tok/s"));
        assertTrue(footer.contains("prompt 25.0 tok/s"));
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
