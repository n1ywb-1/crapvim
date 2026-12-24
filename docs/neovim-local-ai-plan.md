# Crapvim Local AI Plan

## Scope

Crapvim provides one local ik_llama.cpp endpoint for:

- Blink.cmp completion menus;
- Minuet FIM virtual text;
- CodeCompanion chat, inline edits, commands, and actions.
- Optional `CrapvimMenu` async next-action selection.

The default endpoint is loopback-only:

```text
http://127.0.0.1:8080
```

The default model is configurable and starts as
`qwen4-swift-iq4-xs`. Aion remains a separate text/summarization endpoint.

## Plugins

- `lazy.nvim`
- `saghen/blink.cmp`
- `milanglacier/minuet-ai.nvim`
- `olimorris/codecompanion.nvim` pinned to `v19.27.0`
- `nvim-treesitter`
- `plenary.nvim`

## Completion

Blink.cmp owns ordinary LSP, path, snippet, and buffer completion.
Minuet supplies local FIM ghost text at `/v1/completions`.

## Chat and inline edits

CodeCompanion uses `/v1/chat/completions` and merges system messages first
before sending payloads to Qwen Jinja chat templates.

## Verification

1. Start or verify the local server.
2. Run `nvim --headless "+Lazy! sync" +qa`.
3. Run `:Lazy load minuet-ai.nvim`, `:Lazy load blink.cmp`, and
   `:Lazy load codecompanion.nvim`.
4. Run `:checkhealth codecompanion`.
