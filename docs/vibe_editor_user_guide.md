# Vibe Editor User Guide

The **Vibe Editor** (`lua/plugins/vibe-editor.lua`) is a two-pane Neovim tool for drafting prose on the left and watching it asynchronously stream into target code or text on the right using your local `ik_llama.cpp` / `Qwen4` server.

Instead of forcing a 1:1 line-by-line mapping or rewriting the whole document on every edit, it splits your prose into **blank-line-delimited hunks**. Only edited hunks re-run inference; unchanged hunks stay frozen, and reordering paragraphs reorders the output instantly without calling the model.

---

## Quick Start

### Open inside Neovim
* **New scratch session (defaults to Markdown):**
  ```vim
  :CrapvimVibe
  ```
  or press `<leader>av`.
* **Seed target language from a file path:**
  ```vim
  :CrapvimVibe path/to/script.py
  ```
  If the file already exists, its contents are loaded into the left pane under a `# vibe: <target>` header.

### Launch from your shell (optional helper)
Add a small wrapper to `~/.zshrc`:
```zsh
vibeedit() {
  nvim +"CrapvimVibe $1"
}
```
Then run:
```zsh
vibeedit notes.md
vibeedit migrate.sql
vibeedit cli.py
```

---

## Writing Prose (Left Pane)

### 1. Target Directive (optional)
The first non-empty line can specify the exact target format and constraints using a comment prefix:

```text
# vibe: Python CLI tool using argparse
// vibe: TypeScript module exporting pure helpers
<!-- vibe: Markdown troubleshooting guide -->
-- vibe: PostgreSQL migration
; vibe: INI configuration
```

If you omit the directive, the target falls back to the file extension (e.g., `.py` → Python source code, `.md` → Markdown document, `.sql` → SQL script), or `Markdown document` when no path is given.

### 2. Blank-Line Hunks
Separate logical blocks—functions, sections, SQL statements, or config stanzas—with a **blank line**:

```text
# vibe: Python source code

Write a dataclass Config holding host, port, and timeout with sensible defaults.

Write a function parse_args that reads --host, --port, and --timeout from sys.argv and returns a Config.

Write a main guard that parses args and prints the Config.
```

How updates behave:
* **Edit one paragraph:** Only that hunk re-runs; all other hunks remain untouched.
* **Reorder paragraphs:** The right pane immediately reorders the already-rendered blocks with **zero** model calls.
* **Add context:** Each dirty hunk receives a compact 1-line ledger (the first line of every sibling hunk) so naming stays coherent across blocks without paying for full-document prompt evaluation.

---

## Reading the Output (Right Pane)

The right pane is **read-only** so background streams never clobber manual edits. Each hunk displays an end-of-line status badge via virtual text:

| Badge | Meaning |
| :--- | :--- |
| `waiting` | Queued / debouncing before sending a request |
| `translating` | Streaming from local server (`/* thinking (N chars)... */` while `reasoning_content` runs) |
| `settled` | Stream completed normally |
| `partial` | Hit `finish_reason: length` (output was truncated—consider raising `CRAPSH_VIBE_MAX_TOKENS` or shortening the hunk) |
| `failed` | Request or `jobstart` failed (check `:messages` for the stderr snippet) |
| `cancelled` | Stopped manually with `<leader>vc` |
| `PINNED` | Locked against background updates |

Thinking/reasoning tokens (`reasoning_content`) are kept out of the artifact buffer—only the final artifact text is written to the right pane.

---

## Controls & Keymaps

All session keymaps are buffer-local to the left pane:

| Key | Action |
| :--- | :--- |
| `<C-s>` | Prompt for a destination path and save the right pane to disk (never auto-executes) |
| `<leader>vl` | Toggle **pin/lock** on the hunk under the cursor |
| `<leader>vc` | Cancel all currently streaming hunk jobs |
| `:qa` / wipe left buffer | Close the session, stop timers, and terminate any running `curl` jobs |

*(Global binding: `<leader>av` opens `:CrapvimVibe` if not already mapped.)*

---

## Configuration (Environment Variables)

| Variable | Default | Purpose |
| :--- | :--- | :--- |
| `CRAPVIM_INVALIDATOR_URL` | `CRAPVIM_IKLLAMA_URL` → `http://127.0.0.1:8080` | Base URL for the affected-hunk invalidation LLM call |
| `CRAPVIM_IKLLAMA_URL` | `http://127.0.0.1:8080` | Base URL for the local OpenAI-compatible server (fallback for invalidator) |
| `CRAPSH_VIBE_INVALIDATOR_MODEL` | `CRAPSH_VIBE_MODEL` → `CRAPVIM_IKLLAMA_MODEL` → `qwen4-swift-iq4-xs` | Model used for affected-hunk invalidation |
| `CRAPSH_VIBE_MODEL` | `CRAPVIM_IKLLAMA_MODEL` → `qwen4-swift-iq4-xs` | Model name sent to `/v1/chat/completions` |
| `CRAPSH_VIBE_THINK_TOKENS` | `1024` | Thinking budget hint sent via `chat_template_kwargs` |
| `CRAPSH_VIBE_MAX_TOKENS` | `2048` | Total token ceiling per hunk (reasoning + visible output) |

### Sizing `MAX_TOKENS` vs. `THINK_TOKENS`
`max_tokens` covers **both** thinking and visible output. Keep `CRAPSH_VIBE_MAX_TOKENS` comfortably above `CRAPSH_VIBE_THINK_TOKENS` (e.g., `1024` think / `2048` max, or higher for large functions) so reasoning doesn't starve the code and leave a hunk in `partial`.

---

## Affected-Hunk Invalidation

When you edit one hunk, the Vibe Editor can automatically detect which **other** hunks may need re-rendering because they reference terms (identifiers, symbols, or planning IDs) that changed. This is controlled per mode:

- **Freeform mode** (`DEFAULT_MODE`, `needs_llm_check = true`): Uses a non-streaming JSON LLM call to the invalidator endpoint. The model returns `{"rerender": [idx, ...]}` listing candidate hunk indices whose output must be regenerated. Only hunks that are not pinned, not currently translating, and not themselves changed are considered. A separate revision counter gates in-flight invalidation jobs so stale responses are ignored.
- **Plan mode** (`PLAN_MODE`, `needs_llm_check = false`): Skips the LLM invalidation call entirely. Changed requirement/spec/plan IDs are matched directly against the term index to find affected untouched hunks, which are re-streamed immediately.

Term indexing tracks every rendered hunk via `extract_terms` (freeform) or `extract_ids` (plan, matching `R\d+`, `S\d+`, `P\d+`, `Q\d+` tokens). When a hunk settles, its terms are registered; when it's pruned, they're removed. This makes invalidation incremental rather than re-scanning the whole document.

### Env vars for invalidation
Set `CRAPVIM_INVALIDATOR_URL` (and optionally `CRAPVIM_IKLLAMA_URL`) to point the invalidation LLM call at a different endpoint than the main translation endpoint. Set `CRAPSH_VIBE_INVALIDATOR_MODEL` to use a cheaper/smaller model for invalidation decisions while keeping the main model for full translation.

---

## Tips for Smooth CPU-Only Iteration

* **Keep hunks small and self-contained.** One function or section per blank-line block gives fast TTFT and keeps unchanged blocks cached.
* **Pin what you like (`<leader>vl`).** Once a hunk looks right, pin it so nearby edits won't accidentally re-trigger it.
* **Watch for `partial`.** Never assume a truncated block is complete—split the hunk into two smaller paragraphs or bump `CRAPSH_VIBE_MAX_TOKENS`.
* **No auto-execution.** Saving only writes the right pane to the path you choose.
