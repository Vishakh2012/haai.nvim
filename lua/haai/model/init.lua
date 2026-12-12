--- Model layer: backend factory + dispatch.
---
--- A *provider* implements one interface and hides transport details
--- from the UI:
---
---   provider:ask(prompt, context, system_prompt, handlers) -> job|text, err
---   provider:reset_session()  -- optional
---
--- `handlers` (optional) switches the provider to streaming mode:
--- `on_chunk(text)` fires per chunk, `on_done(err)` exactly once.
--- Without handlers, ask returns the full text (or nil, err).
---
--- Built-in providers:
---   transport.type = "opencode" -> providers/opencode (opencode CLI)
---   transport.type = "http"     -> providers/http (any OpenAI-compatible
---                                  endpoint via transports/http, curl)
--- Default is "http".
local M = {}

local backend

local function create_http_backend(opts)
  local ctx = opts.context or {}
  return require("haai.model.providers.http").new({
    model = opts.model,
    temperature = opts.temperature,
    max_tokens = opts.max_tokens,
    max_context_chars = ctx.max_context_chars or opts.max_context_chars,
    transport = require("haai.model.transports.http").new(opts.transport or {}),
  })
end

local function create_opencode_backend(opts)
  local transport = vim.tbl_extend("force", {}, opts.transport or {})
  local ctx = opts.context or {}
  transport.max_context_chars = ctx.max_context_chars or opts.max_context_chars
    or transport.max_context_chars
  return require("haai.model.providers.opencode").new(transport)
end

local function create_backend(opts)
  local kind = (opts.transport and opts.transport.type) or "http"

  if kind == "opencode" then
    return create_opencode_backend(opts)
  end

  if kind == "http" then
    return create_http_backend(opts)
  end

  error("Unknown transport: " .. tostring(kind))
end

function M.setup(opts)
  backend = create_backend(opts)
end

function M.ask(prompt, context, system_prompt, handlers)
  if not backend then
    local err = "HAAI model has not been configured"

    if handlers and handlers.on_done then
      handlers.on_done(err)
      return nil
    end

    return nil, err
  end

  return backend:ask(prompt, context, system_prompt, handlers)
end

function M.reset()
  if backend and backend.reset_session then
    backend:reset_session()
  end
end

return M
