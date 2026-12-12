# haai.nvim

Ask an AI coding assistant questions about the code you select — without
leaving Neovim. Select some code, press `<leader>h`, type a question, and
get a streamed Markdown answer in a floating chat window. Your selection,
file, diagnostics, and LSP context travel with every question.

![license](https://img.shields.io/badge/license-MIT-blue)

## Features

- **Selection-aware context** — characterwise, linewise, and blockwise
  visual selections (plus the cursor line in Normal mode) are captured
  with file path (absolute + relative), workspace root, filetype, exact
  range, and unsaved-changes status.
- **Always current** — the captured range is re-read from its buffer
  before every query, so edits (and their diagnostics) are reflected in
  follow-up questions. Changed context is flagged to the model.
- **LSP enrichment** — attached LSP client names, the enclosing
  function/symbol, and diagnostics overlapping the selection are
  included; surrounding lines above/below the selection are added as
  clearly-labelled context.
- **Two backends** — shell out to the [OpenCode](https://opencode.ai)
  CLI agent, or talk to any OpenAI-compatible HTTP endpoint (llama.cpp,
  OpenAI, LM Studio, …).
- **Readable chat UI** — questions in a light box, answers in a dark
  box, streamed rendering (Markdown via
  [render-markdown.nvim](https://github.com/MeanderingProgrammer/render-markdown.nvim)
  when present), and an animated loader that stays visible until the
  full response arrives.

## Requirements

- Neovim **0.11+**
- One backend:
  - `opencode` binary on `PATH`, or
  - an OpenAI-compatible chat-completions endpoint (reached via `curl`)
- Optional: render-markdown.nvim for rich Markdown rendering in the chat.

## Installation

### vim.pack (Neovim 0.11+ built-in)

```lua
vim.pack.add({ "https://github.com/Vishakh2012/haai.nvim" })

require("haai").setup({
  transport = { type = "opencode" }, -- or { type = "http", endpoint = "..." }
})
```

### lazy.nvim

```lua
{
  "Vishakh2012/haai.nvim",
  opts = {
    transport = { type = "opencode" },
  },
}
```

### Manual

Add this repository to `runtimepath` and call `require("haai").setup(...)`.

> Developing from a local checkout? Prepend it to `runtimepath` **before**
> any vim.pack-managed copy; `plugin/haai.lua` guards against duplicate
> registration.

## Usage

| Keys / command | Action |
| --- | --- |
| `<leader>h` (Normal or Visual) | Open the chat, capturing the selection or cursor line |
| `:Haai` | Same, from Normal mode or with a `'<,'>` range |
| `:HaaiReset` | Reset the backend session ( conversation history ) |
| `<Enter>` in the input | Submit the question |
| `<Esc>` or `q` in the chat | Close (cancels any running request) |
| `<Ctrl-C>` in the chat | Cancel the running request |

Make a new selection and press `<leader>h` again while the chat is open
to replace the context mid-conversation.

### Programmatic API

```lua
require("haai").setup(opts)            -- configure
require("haai").open()                 -- open chat with captured context
require("haai").ask(prompt, context, handlers)  -- headless ask
require("haai").reset()                -- reset backend session
```

`context` may be nil, a plain string, or a `HaaiContext` envelope
(see `lua/haai/context.lua`).

## Configuration

```lua
require("haai").setup({
  -- Shown to the model first. Set to false or "" to disable.
  system_prompt = [[...]],

  -- Editor-context capture:
  context = {
    lsp = true,               -- attach LSP client names + enclosing symbol
    surrounding_lines = 5,    -- context lines around the selection (0 = off)
    max_context_chars = 12000,-- cap on rendered context (truncated, not dropped)
    refresh_on_submit = true, -- re-read the selection before every query
  },

  -- Backend: OpenCode CLI
  transport = {
    type = "opencode",
    command = "opencode",     -- binary (default: from PATH)
    agent = "plan",           -- opencode agent (default "plan")
    model = nil,              -- e.g. "provider/model" (default: opencode's)
    auto_approve = false,     -- pass --auto
    persist_session = true,   -- reuse --session across queries
    timeout_ms = 300000,
    -- extra_args = {},
  },

  -- Backend: OpenAI-compatible HTTP (default when transport.type omitted)
  -- model = "qwen2.5-coder-3b-instruct",
  -- temperature = 0.2,
  -- max_tokens = nil,
  -- transport = {
  --   type = "http",
  --   endpoint = "http://127.0.0.1:8080/v1/chat/completions",
  --   api_key = nil,          -- sent as Authorization: Bearer ...
  -- },
})
```

Full option reference: `:help haai`.

## How context works

1. **Capture** (`haai.ui.selection`) — visual selection or cursor line
   becomes a `HaaiContext` envelope (`haai.context` documents the fields).
2. **Refresh** — before each submit the envelope is re-read from its
   buffer: fresh text, diagnostics, LSP info, and a content fingerprint.
   If it changed since the last query, the payload says so explicitly
   (important with persisted CLI sessions).
3. **Render** — the envelope becomes Markdown: file, range, workspace,
   LSP clients, enclosing symbol, diagnostics, selected code
   (line-numbered), and surrounding code. It is placed **before** your
   question, and truncated (middle-out, with a note) beyond
   `max_context_chars`.
4. **Send** — both providers share prompt assembly (`haai.model.prompt`);
   they differ only in transport.

## Architecture

```
plugin/haai.lua            commands + default keymap (thin entry point)
lua/haai/init.lua          public API: setup / ask / open / reset
lua/haai/config/           user options — single source of truth for reads
lua/haai/context.lua       context envelope: enrich + render + fingerprint
lua/haai/model/
  prompt.lua               shared prompt assembly (context + question)
  providers/http.lua       OpenAI-compatible HTTP provider
  providers/opencode.lua   opencode CLI provider (streaming JSON events)
  transports/http.lua      curl transport used by the HTTP provider
lua/haai/ui/
  selection.lua            capture + refresh of editor context
  float.lua                chat window entry (create-or-focus)
  float/window.lua         content window: layout, resize, teardown
  float/input_field_ui.lua input window (aligned under content)
  float/input.lua          submit flow, streaming, cancellation
  float/loader.lua         spinner that lives until completion
  float/render.lua         transcript boxes, scrolling, highlights
  float/state.lua          shared chat state + accessors
```

A provider implements one interface —
`ask(prompt, context, system_prompt, handlers) -> job | text, err` —
so new backends slot in without touching the UI. See `lua/haai/model/init.lua`.

## Development

```sh
./tests/run.sh   # headless suite (fake opencode fixtures, no network)
```

Conventions: keep layers one-directional (UI → config/model/context;
providers never import UI), read settings only through
`haai.config.get_context_options()` / `get_system_prompt()`, and keep
user-visible behaviour covered by `tests/spec.lua`. See CONTRIBUTING.md.

## License

MIT — see [LICENSE](LICENSE).
