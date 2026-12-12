--- OpenCode provider: shells out to `opencode run` and streams its
--- JSON events. Implements the provider interface documented in
--- haai.model. The full prompt (system prefix + context + question) is
--- passed as a single argv and re-sent on every query; with a persisted
--- session the agent may otherwise answer from the first excerpt it saw
--- (haai.context.render flags changed context for it).
local prompt_module = require("haai.model.prompt")

local M = {}

M.__index = M

local function build_content(prompt, context, system_prompt, max_chars)
  -- OpenCode has no system-prompt flag, so a clearly marked prefix is
  -- the best available option. HTTP uses a real system role instead.
  local content = prompt_module.user_content(prompt, context, max_chars)
  return prompt_module.with_system_prefix(content, system_prompt)
end

local function handle_event(acc, line)
  if line == "" then
    return
  end

  local ok, event = pcall(vim.json.decode, line)

  if not ok or type(event) ~= "table" then
    return
  end

  if event.sessionID then
    acc.session_id = event.sessionID
  end

  if event.type == "text" and event.part and type(event.part.text) == "string" then
    if event.part.text ~= "" then
      table.insert(acc.texts, event.part.text)

      if acc.on_chunk then
        acc.on_chunk(event.part.text)
      end
    end

    return
  end

  if event.type == "error" then
    if type(event.error) == "table" and event.error.message then
      acc.error = event.error.message
    elseif event.error then
      acc.error = tostring(event.error)
    else
      acc.error = "opencode error"
    end
  end
end

local function process_stdout(acc, data)
  if not data or data == "" then
    return
  end

  acc.pending = acc.pending .. data

  local start = 1

  while true do
    local newline = acc.pending:find("\n", start, true)

    if not newline then
      break
    end

    handle_event(acc, acc.pending:sub(start, newline - 1))

    start = newline + 1
  end

  acc.pending = acc.pending:sub(start)
end

function M.new(opts)
  opts = opts or {}

  local self = setmetatable({}, M)

  local command = vim.fn.exepath("opencode")

  if command == "" then
    command = "opencode"
  end

  self.command = opts.command or command
  self.agent = opts.agent or "plan"
  self.model = opts.model
  self.auto_approve = opts.auto_approve == true
  self.cwd = opts.cwd
  self.timeout = opts.timeout_ms or 300000
  self.persist_session = opts.persist_session ~= false
  self.session_id = opts.session_id
  self.extra_args = opts.extra_args or {}
  self.max_context_chars = opts.max_context_chars

  return self
end

function M:reset_session()
  self.session_id = nil
end

function M:_args(prompt, context, system_prompt)
  local args = {
    self.command,
    "run",
    "--format",
    "json",
  }

  if self.agent and self.agent ~= "" then
    vim.list_extend(args, { "--agent", self.agent })
  end

  if self.model and self.model ~= "" then
    vim.list_extend(args, { "--model", self.model })
  end

  if self.auto_approve then
    table.insert(args, "--auto")
  end

  if self.persist_session and self.session_id then
    vim.list_extend(args, { "--session", self.session_id })
  end

  vim.list_extend(args, self.extra_args)

  table.insert(args, "--")
  table.insert(args, build_content(prompt, context, system_prompt, self.max_context_chars))

  return args
end

function M:_finalize(acc, result)
  if acc.pending ~= "" then
    handle_event(acc, acc.pending)
    acc.pending = ""
  end

  local text = table.concat(acc.texts, "\n\n")
  local err = acc.error

  if acc.cancelled then
    err = "cancelled"
  elseif result and result.code == 124 then
    err = "opencode timed out"
  elseif not err and result and result.code ~= 0 and text == "" then
    err = (result.stderr and result.stderr ~= "" and result.stderr)
      or ("opencode exited with code " .. tostring(result.code))
  end

  if not err and text == "" then
    err = "opencode returned no text"
  end

  if self.persist_session and acc.session_id and not err then
    self.session_id = acc.session_id
  end

  if err then
    return nil, err
  end

  return text, nil
end

function M:_ask_sync(prompt, context, system_prompt)
  local acc = {
    texts = {},
    pending = "",
  }

  local ok, result = pcall(vim.system, self:_args(prompt, context, system_prompt), {
    text = true,
    cwd = self.cwd or vim.fn.getcwd(),
    timeout = self.timeout,
  })

  if not ok then
    return nil, "could not start opencode: " .. tostring(result)
  end

  result = result:wait()

  process_stdout(acc, result.stdout)

  return self:_finalize(acc, result)
end

function M:_ask_async(prompt, context, system_prompt, handlers)
  local acc = {
    texts = {},
    pending = "",
    on_chunk = handlers.on_chunk,
  }

  local handle = {
    cancelled = false,
    job = nil,
  }

  local function finish(result)
    acc.cancelled = handle.cancelled

    local _, err = self:_finalize(acc, result)

    handle.job = nil

    if handlers.on_done then
      handlers.on_done(err)
    end
  end

  local ok, job = pcall(vim.system, self:_args(prompt, context, system_prompt), {
    text = true,
    cwd = self.cwd or vim.fn.getcwd(),
    timeout = self.timeout,
    stdout = function(_, data)
      process_stdout(acc, data)
    end,
  }, finish)

  if not ok then
    vim.schedule(function()
      if handlers.on_done then
        handlers.on_done("could not start opencode: " .. tostring(job))
      end
    end)

    return {
      cancel = function() end,
    }
  end

  handle.job = job

  function handle.cancel()
    if handle.cancelled then
      return
    end

    handle.cancelled = true

    if handle.job then
      pcall(function()
        handle.job:kill(15)
      end)
    end
  end

  return handle
end

function M:ask(prompt, context, system_prompt, handlers)
  if handlers then
    return self:_ask_async(prompt, context, system_prompt, handlers)
  end

  return self:_ask_sync(prompt, context, system_prompt)
end

return M
