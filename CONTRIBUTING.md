# Contributing

## Dev setup

- Neovim 0.11+; clone the repo and prepend it to `runtimepath`
  (before any vim.pack-managed copy), then `require("haai").setup(...)`.
- The OpenCode backend needs the `opencode` binary; the HTTP backend
  needs any OpenAI-compatible endpoint reachable with `curl`.
  render-markdown.nvim is optional (plain rendering without it).

## Tests

```sh
./tests/run.sh
```

Headless suite (`tests/spec.lua`) driven by fake `opencode` fixtures
(`tests/fixtures/`) — no network, no real API keys. It covers selection
capture, context refresh/rendering, prompt assembly, chat boxes,
highlights, loader behaviour, and multi-submit context handling.
Please add coverage there for behaviour you change.

## Architecture conventions

Layers are one-directional — later layers never import earlier ones:

```
plugin/haai.lua      entry: commands + keymap only
haai.init            public API (setup/ask/open/reset)
haai.config          user options; the only place defaults live
haai.context         context envelope: enrich + render
haai.model.*         providers + transports (never imports UI)
haai.ui.*            capture + chat UI (never imports providers)
```

- Read settings only via `config.get_context_options()` /
  `config.get_system_prompt()` — never `config.options` directly.
- New backends implement the provider interface documented in
  `lua/haai/model/init.lua` and reuse `haai.model.prompt` for content
  assembly.
- Shared chat state lives in `haai.ui.float.state`; respect the module
  ownership documented there.
- Annotate public tables with EmmyLua (`---@class`) so lua-language-server
  users get completions, and document user-visible behaviour in
  README.md / doc/haai.txt when it changes.

## Style

- Plain Lua, no external dependencies beyond Neovim's API.
- Small modules, explicit names; prefer the small local helper over a
  new abstraction, and a new abstraction over a copied block.
- `luac -p` clean; `./tests/run.sh` green before opening a PR.
