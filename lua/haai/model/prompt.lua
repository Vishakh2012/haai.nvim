--- Prompt assembly shared by all providers.
---
--- Providers differ in transport (CLI argv vs HTTP messages) but build
--- the user-visible content identically: rendered editor context first
--- (the model needs the code before the question about it), then the
--- user's question under a `## Question` heading.
local context_module = require("haai.context")

local M = {}

---Build the user content: rendered (and truncated) context + question.
---@param prompt string
---@param context HaaiContext|table|string|nil
---@param max_context_chars integer|nil
---@return string
function M.user_content(prompt, context, max_context_chars)
    local rendered = context_module.render(context)
    rendered = context_module.truncate(rendered, max_context_chars)

    if rendered == "" then
        return prompt
    end

    return rendered .. "\n\n## Question\n\n" .. prompt
end

---Prepend system instructions as a labelled section. Used by providers
---with no system role (OpenCode CLI); HTTP sends a real system message.
---@param content string
---@param system_prompt string|nil
---@return string
function M.with_system_prefix(content, system_prompt)
    if not system_prompt or system_prompt == "" then
        return content
    end
    return "System instructions:\n" .. system_prompt .. "\n\n" .. content
end

return M
