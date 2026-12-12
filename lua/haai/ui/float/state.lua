--- Chat-window state.
---
--- One shared table for the float UI modules (window, input, loader,
--- input_field_ui). Ownership convention:
---   window.lua         owns win / content_buf
---   input_field_ui.lua owns input_win / input_buf
---   input.lua          owns running / job and the context fingerprint
---   float.lua          installs a fresh editor context on open
--- Prefer the accessor functions below over poking fields from outside
--- the owning module; fields stay public within the UI layer.
---@class HaaiFloatState
---@field win integer|nil content window handle
---@field content_buf integer|nil content (transcript) buffer
---@field input_win integer|nil input window handle
---@field input_buf integer|nil input buffer
---@field context HaaiContext|nil captured editor context for the next query
---@field last_sent_fp string|nil fingerprint of the context last sent to the model
---@field running boolean a request is in flight
---@field job table|nil cancellable job handle ({ cancel = fun() })

local M = {}

---@type HaaiFloatState
M.state = {
    win = nil,
    content_buf = nil,
    input_buf = nil,
    input_win = nil,
    context = nil,
    last_sent_fp = nil,
    running = false,
    job = nil,
}

---True when the chat window exists and is still valid.
---@return boolean
function M.is_open()
    return M.state.win ~= nil
        and vim.api.nvim_win_is_valid(M.state.win)
end

---Install a freshly captured context (e.g. a new visual selection).
---Keeps last_sent_fp so submit can flag a changed context to the model.
---@param context HaaiContext|nil
function M.set_context(context)
    if context ~= nil then
        M.state.context = context
    end
end

---@return HaaiContext|nil
function M.get_context()
    return M.state.context
end

---Record state transitions for a request lifecycle.
---@param running boolean a request just started (true) or finished (false)
---@param job table|nil cancellable handle, cleared when finished
function M.set_running(running, job)
    M.state.running = running
    M.state.job = running and job or nil
end

---@return boolean
function M.is_running()
    return M.state.running
end

---Clear all chat state (window closed). Buffers/windows are destroyed
---by the caller; this only drops the references.
function M.reset()
    M.state.win = nil
    M.state.content_buf = nil
    M.state.input_buf = nil
    M.state.input_win = nil
    M.state.context = nil
    M.state.last_sent_fp = nil
    M.state.running = false
    M.state.job = nil
end

return M
