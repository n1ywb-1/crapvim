# Crapvim Local AI User Guide

## Start

Start the local ik_llama.cpp server independently, then open Neovim:

```sh
nvim
```

The default endpoint is `http://127.0.0.1:8080`.

## Verify

```sh
curl -fsS http://127.0.0.1:8080/health
curl -fsS http://127.0.0.1:8080/v1/models
```

## Chat

- `<leader>ac`: toggle chat
- `<leader>ai`: inline edit
- `<leader>aa`: open action palette
- `<leader>am`: open async local next-action menu
- `<leader>amc`: cancel async menu

## Ghost text

- `<Tab>`: accept all
- `<C-l>`: accept one line
- `<M-w>`: accept one word
- `<M-]>`: next suggestion
- `<M-[>`: previous suggestion
- `<C-]>`: dismiss

## Diagnostics

- `<leader>e`: open line diagnostics
- `[d`: previous diagnostic
- `]d`: next diagnostic

## Troubleshooting

If the endpoint is unavailable, verify the server health and model list.
For another explicitly approved local endpoint, set
`CRAPVIM_IKLLAMA_URL` and `CRAPVIM_IKLLAMA_MODEL` before starting Neovim.
