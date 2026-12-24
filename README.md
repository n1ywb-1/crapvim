# Crapvim

Crapvim is a public Neovim configuration for a local
[ik_llama.cpp](https://github.com/ikawrakow/ik_llama.cpp) OpenAI-compatible
server. It does not require a cloud API.

## Features

- Blink.cmp for LSP, path, snippet, and buffer completion
- Minuet FIM ghost text for local code completion
- CodeCompanion chat, inline edit, command, and action interactions
- Async `CrapvimMenu` next-action selection using `vim.ui.select`
- Qwen4 Jinja system-message merging
- Loopback-first defaults and environment overrides
- Native diagnostics and spellcheck keymaps

## Install

Clone this repository and place it at `~/.config/nvim`, or replace
`~/.config/nvim` with a symlink to the clone:

```sh
git clone https://github.com/n1ywb-1/crapvim.git ~/.config/crapvim
ln -sfn ~/.config/crapvim ~/.config/nvim
nvim --headless "+Lazy! sync" +qa
```

## Configuration

The default endpoint is `http://127.0.0.1:8080`. Override it for another
loopback or explicitly approved local endpoint:

```sh
export CRAPVIM_IKLLAMA_URL=http://127.0.0.1:8080
export CRAPVIM_IKLLAMA_MODEL=qwen4-swift-iq4-xs
```

The async `CrapvimMenu` command calls the existing local Crapsh planner.
Set `CRAPSH_PY` to the installed public `crapsh.py` path before starting
Neovim:

```sh
export CRAPSH_PY=/path/to/crapsh/crapsh.py
```

## Shortcuts

- `<leader>ac`: toggle AI chat
- `<leader>ai`: run an inline edit
- `<leader>aa`: open AI actions
- `<leader>am`: open the async Crapsh next-action menu
- `<leader>amc`: cancel the async menu
- `<Tab>`: accept ghost text
- `<C-l>`: accept one line
- `<M-w>`: accept one word
- `<M-]>` / `<M-[>`: cycle ghost text
- `<C-]>`: dismiss ghost text
- `<leader>e`: show line diagnostics
- `[d` / `]d`: previous/next diagnostic

## Verify

```sh
nvim --headless \
  "+Lazy load minuet-ai.nvim" \
  "+Lazy load blink.cmp" \
  "+Lazy load codecompanion.nvim" \
  +qa
curl -fsS http://127.0.0.1:8080/health
curl -fsS http://127.0.0.1:8080/v1/models
```

## License

GNU Affero General Public License v3.0.
