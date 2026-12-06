# The Piazza (`./piazza/`)

In Italian, a **piazza** is the open town square where workshops (*botteghe*), messengers, and neighbors gather around shared tables.

In Ecco, `./piazza/` is the plain-text collaboration & composition directory—built on standard Linux/Unix conventions (`stdin/stdout` pipes + human-readable UTF-8 `.txt` and `.md` files) so **humans, shell scripts, reusable prompt lenses, plugins, and local models** can work together without a database or proprietary broker.

## Directory Layout

```text
piazza/
  patterns/                  # Reusable Markdown prompt lenses (git-tracked)
    summarize.md
    review_code.md
    extract_facts.md
  plugins/                   # Optional Piazza .json tool stalls (scanned alongside ./plugins/)
  spaces/                    # Shared plain-text project worktables (gitignored locally)
    <space-name>/board.txt
```

## 1. Reusable Patterns (`piazza/patterns/*.md`)
*(Inspired by and attributed to Daniel Miessler's open-source [Fabric](https://github.com/danielmiessler/fabric) project.)*

Each `.md` file in `patterns/` is a focused, plain-Markdown instruction lens. Use them either **from Unix pipes** (composing Ecco with any CLI program) or **interactively inside chat**:

```bash
# Unix pipe composition (stdout stays pure plain text so you can pipe further!)
git diff | ./ecco --pattern review_code
cat meeting-notes.txt | ./ecco --pattern summarize > summary.md
cat incident.log | ./ecco --pattern extract_facts -a "Focus on timestamps and root cause"
```

Inside `./ecco` chat:
```text
/pattern
/pattern summarize Paste or attach text here...
```

## 2. Shared Plain-Text Spaces (`piazza/spaces/<name>/board.txt`)
When a problem spans multiple steps, terminals, scripts, or models, open a shared **space**:

```text
/piazza join sf-move
/piazza post Goal: Drive Albuquerque -> SF in early January safely.
/piazza save          # Appends Ecco's latest reply onto board.txt
```

Because `board.txt` is plain UTF-8 text (`# Key: Value` header + `=== author (ISO-8601) ===` blocks):
- Another script, cron job, or second terminal can append to `./piazza/spaces/sf-move/board.txt` (or run `./ecco --space sf-move -a "..."`), and your live Ecco session automatically picks up the updated board on the very next turn.
