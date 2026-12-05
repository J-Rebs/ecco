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
        String styled = ansi.renderReply("ecco", "Hello **world** and `code`", "");
        assertTrue(styled.contains("\033[1mworld\033[0m"));
        assertTrue(styled.contains("\033[33mcode\033[0m"));
    }
}
