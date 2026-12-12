--- haai.nvim — ask an AI coding assistant about selected code.
---
--- Public API. See README.md / `:help haai` for setup and options.
---
--- Layers:
---   haai.config            user options (single source of truth)
---   haai.context           editor-context envelope + rendering
---   haai.model.*           providers (opencode CLI, HTTP) + transports
---   haai.ui.selection      visual/cursor capture + refresh
---   haai.ui.float.*        chat window, input, loader, rendering
local M = {}

---Configure haai. See `:help haai-setup` for options.
---@param opts HaaiOptions|nil
function M.setup(opts)
    require("haai.config").setup(opts)
end

---Ask the configured backend directly (no UI).
---@param prompt string
---@param context HaaiContext|table|string|nil
---@param handlers table|nil { on_chunk, on_done }
---@return any job handle when handlers are given, otherwise text, err
function M.ask(prompt, context, handlers)
    return require("haai.config").ask(prompt, context, handlers)
end

---Reset the backend session (e.g. OpenCode conversation history).
function M.reset()
    require("haai.config").reset()
end

---Open (or focus) the chat float, capturing context from the current
---buffer: the visual selection in visual mode, the `'<,'>` range when
---invoked as `:Haai`, otherwise the cursor line.
---@param opts table|nil command opts ({ range = integer }) from :Haai
function M.open(opts)
    local bufnr = vim.api.nvim_get_current_buf()

    -- Inside the chat itself: keep the existing context, just refocus.
    if vim.b[bufnr].haai_role then
        require("haai.ui.float").open(nil)
        return
    end

    local selection = require("haai.ui.selection")
    local context
    local mode = vim.fn.mode()

    if opts and opts.range and opts.range > 0 then
        -- Visual mode has already exited (':' with a range inserts
        -- '<,'> and leaves visual), so capture from the marks.
        context = selection.get_from_marks()
    elseif mode == "v" or mode == "V" or mode == "\22" then
        context = selection.get()
    else
        context = selection.get_cursor()
    end

    require("haai.ui.float").open(context)
end

return M
