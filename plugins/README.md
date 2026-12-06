# Ecco Local Plugins (`./plugins/**/*.java` & `./plugins/**/*.json`)

Ecco supports two lightweight plugin formats—organized either directly in `./plugins/` or inside bundle subfolders (`./plugins/<bundle>/`) and hot-reloaded live via `/plugins reload`:

1. **Single-File Java 21 Tools (`*.java` — compiled in ~150 ms via JDK `javac`, or generated & graded live via `/forge <goal>`):**
   - Small, finite (`<= 180` non-blank lines), type-checked by `javac`, and wrapped in `SafeToolGuard` (which enforces `[y/N]` user approval and output caps in compiled host Java).
   - Reference example: [CsvSummaryTool.java](CsvSummaryTool.java) (`csv_summary` — computes deterministic row counts and numeric column `sum/mean/min/max` on local `.csv`/`.tsv` files).
   - Add `@ecco.enabled false` in a comment if you want a `.java` plugin to start disabled until `/plugins enable <name>`.
2. **Declarative Shell Manifests (`*.json`):**
   - Zero-Java wrappers around standard CLI tools (`git`, `sqlite3`, `jq`, etc.) with POSIX single-quote parameter escaping.

## Why Plugins Matter for Small Local Models ("Build-Time Frontier × Run-Time Local")

A 3B model on an 8 GB laptop has limited raw world knowledge, **but** it excels at invoking clear, deterministic tools and summarizing structured output. You can use a larger frontier coding model (Gemini, Claude, Antigravity, etc.) *at build time* to author sharp scripts/plugins, and then run them **100% locally inside Ecco at runtime** with zero cloud calls, zero API keys, and full `[y/N]` human approval.

### Watch Out for the "3B Schema Tax"
Every enabled tool adds ~80–120 tokens of JSON schema to every turn, and small 3B models route tools best with **`<= 7` active tools** at once.
- Set `"enabled": false` on niche plugins and turn them on only when needed via `/plugins enable <name>` (or off via `/plugins disable <name>`).
- Edit or drop new `.json` files here anytime and run `/plugins reload` inside Ecco—no restart needed.

## JSON Plugin Format

```json
{
  "name": "git_recent_commits",
  "description": "Show the most recent git commits (hash and subject) in the current repository.",
  "scopeAndLimits": "Read-only git log summary (up to N one-line commits; does not read full diffs).",
  "enabled": false,
  "timeoutSeconds": 10,
  "maxOutputChars": 1500,
  "commandTemplate": "git log -n {{count}} --oneline",
  "parameters": {
    "count": "Number of recent commits to display (default 5)."
  },
  "required": [],
  "defaults": {
    "count": "5"
  }
}
```

### Built-In Safety Guarantees
- **Always asks `Allow? [y/N]`** before running (`requiresApproval` cannot be disabled by JSON plugins).
- **Shell-injection safe:** every `{{param}}` value is POSIX single-quote escaped before substitution.
- **Bounded:** `stdin` is closed, execution is capped to `1–60s`, and output is truncated to `<= 2500` chars so noisy tools cannot overflow `num_ctx`.

## Copy-Paste Prompt for Generating New Plugins with an AI Coding Assistant

```text
Write an Ecco CLI JSON tool plugin (`./plugins/<name>.json`) for macOS/POSIX sh.
Constraints:
- Valid `name` matching `^[a-z][a-z0-9_]{1,48}$`
- Concise `description` and honest `scopeAndLimits` stating what it CAN and CANNOT see/do
- Non-interactive `commandTemplate` using `{{param}}` placeholders (Ecco auto-single-quotes each placeholder)
- Keep output compact (< 1500 chars) so it fits a local 3B model's 4096-token context window
Task I want the plugin to perform: <describe your task here>
```

*(Java developers can also package compiled `com.ecco.tools.plugin.ToolPlugin` implementations discovered via `java.util.ServiceLoader`.)*
