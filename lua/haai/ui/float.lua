--- Chat float entry point: create-or-focus the window pair.
---
--- Closing is handled by window.lua: closing either window (`<Esc>`,
--- `q`, or `:q`) tears down both, cancels any running request, and
--- resets state.
local float_state = require("haai.ui.float.state")
local window = require("haai.ui.float.window")
local input = require("haai.ui.float.input")
local input_field_ui = require("haai.ui.float.input_field_ui")

local M = {}

---@param context HaaiContext|nil freshly captured editor context, if any
function M.open(context)
    float_state.set_context(context)

    if float_state.is_open() then
        input_field_ui.focus()
        return
    end

    window.create()
    input.setup()
    input_field_ui.focus()
end

return M
