--- Configuration layer.
---
--- The single place user options are read. Everything downstream
--- (selection capture, providers, the chat UI) asks this module instead
--- of touching the raw setup table, and context defaults live here so
--- they are defined exactly once.
---@class HaaiContextOptions
---@field lsp boolean|nil attach LSP client names + enclosing symbol (default true)
---@field surrounding_lines integer|nil lines of surrounding code included around a selection (default 5)
---@field max_context_chars integer|nil cap on rendered context size (default 12000)
---@field refresh_on_submit boolean|nil re-read the captured range before every query (default true)
---
---@class HaaiOptions
---@field system_prompt string|false|nil prepended system prompt; false/"" disables it
---@field model string|nil model name (http provider)
---@field temperature number|nil sampling temperature (http provider, default 0.2)
---@field max_tokens integer|nil response token cap (http provider)
---@field context HaaiContextOptions|nil editor-context capture options
---@field transport table|nil backend selection, see haai.model

local M = {}

-- Prompt prepended to every request.
--
-- Keep this focused on answer quality and output format. The previous prompt
-- told the model to be "as concise as possible", which stripped out code,
-- skipped explanations, and made answers less useful.
local default_system_prompt = [[You are a coding assistant embedded in a Neovim editor.
The user asks questions about code they select or paste.
Answer accurately and concretely.
Format every response as GitHub-flavored Markdown: use headings, lists,
tables, and fenced code blocks with a language tag where appropriate.
When code is useful, provide complete, copy-pasteable snippets.
Include only the explanation needed to understand or apply the answer, but do
not omit important details or working code.]]

---@type HaaiContextOptions
local context_defaults = {
    lsp = true,
    surrounding_lines = 5,
    max_context_chars = 12000,
    refresh_on_submit = true,
}

---@type HaaiOptions
M.options = {}

---Merge user options over previously set ones and (re)create the backend.
---@param opts HaaiOptions|nil
function M.setup(opts)
    M.options = vim.tbl_deep_extend(
        "force",
        M.options,
        opts or {}
    )

    require("haai.model").setup(M.options)
end

---Returns the prompt to prepend, or nil when it has been disabled.
---@return string|nil
function M.get_system_prompt()
    local prompt = M.options.system_prompt

    if prompt == nil then
        prompt = default_system_prompt
    end

    if prompt == false or prompt == "" then
        return nil
    end

    return prompt
end

---Context options with defaults applied. The only supported way for
---other layers to read context settings.
---@return HaaiContextOptions
function M.get_context_options()
    return vim.tbl_extend("force", {}, context_defaults, M.options.context or {})
end

---Send a prompt through the configured backend.
---@param prompt string
---@param context HaaiContext|table|string|nil editor context envelope (see haai.context)
---@param handlers table|nil { on_chunk = fun(text:string), on_done = fun(err:string|nil) }
---@return any job handle when handlers are given, otherwise text, err
function M.ask(prompt, context, handlers)
    return require("haai.model").ask(
        prompt,
        context,
        M.get_system_prompt(),
        handlers
    )
end

---Reset the backend session (e.g. OpenCode conversation history).
function M.reset()
    require("haai.model").reset()
end

return M
