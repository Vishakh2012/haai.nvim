-- Animated "thinking" indicator shown in the content buffer while a
-- request is running. It occupies a single placeholder line kept at the
-- bottom of the buffer (moved there after every streamed chunk): updated
-- in place every 80ms with a spinner frame and elapsed time, and blanked
-- when the request completes.
local M = {}

local frames = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
local active = {} -- buf -> { lnum0, timer, start_hr, idx, text }

local function set_line(buf, lnum0, text)
    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        return false
    end
    local line_count = vim.api.nvim_buf_line_count(buf)
    if lnum0 < 0 or lnum0 >= line_count then
        return false
    end
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, lnum0, lnum0 + 1, false, { text })
    vim.bo[buf].modifiable = false
    return true
end

local function render_text(entry)
    local elapsed = (vim.uv.hrtime() - entry.start_hr) / 1e9
    return string.format("%s haai is thinking… %.1fs  (Ctrl-C to cancel)", frames[entry.idx], elapsed)
end

local function tick(entry, buf)
    entry.idx = (entry.idx % #frames) + 1
    entry.text = render_text(entry)
    if set_line(buf, entry.lnum0, entry.text) then
        local wins = vim.fn.win_findbuf(buf)
        for _, win in ipairs(wins) do
            if vim.api.nvim_win_is_valid(win) then
                local last = vim.api.nvim_buf_line_count(buf)
                pcall(vim.api.nvim_win_set_cursor, win, { last, 0 })
            end
        end
    end
end

function M.start(buf)
    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        return
    end
    M.stop(buf, { remove_line = true })

    local entry = {
        lnum0 = vim.api.nvim_buf_line_count(buf), -- next line index (0-based) == appended line
        start_hr = vim.uv.hrtime(),
        idx = 1,
    }
    entry.text = render_text(entry)

    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, { entry.text })
    vim.bo[buf].modifiable = false

    active[buf] = entry
    entry.timer = vim.fn.timer_start(80, vim.schedule_wrap(function()
        if active[buf] ~= entry then
            return
        end
        tick(entry, buf)
    end), { ["repeat"] = -1 })
end

-- Stop the loader for `buf`. With remove_line the placeholder line is
-- deleted; otherwise it is blanked, leaving a clean separator before
-- whatever follows (terminal message, or the next exchange).
function M.stop(buf, opts)
    opts = opts or {}
    local entry = buf and active[buf]
    if not entry then
        return
    end
    active[buf] = nil

    if entry.timer then
        pcall(vim.fn.timer_stop, entry.timer)
        entry.timer = nil
    end

    if not vim.api.nvim_buf_is_valid(buf) then
        return
    end
    local line_count = vim.api.nvim_buf_line_count(buf)
    if entry.lnum0 < 0 or entry.lnum0 >= line_count then
        return
    end
    local current = vim.api.nvim_buf_get_lines(buf, entry.lnum0, entry.lnum0 + 1, false)[1]
    if current ~= entry.text then
        return -- line was touched by something else; leave it alone
    end
    if opts.remove_line then
        vim.bo[buf].modifiable = true
        vim.api.nvim_buf_set_lines(buf, entry.lnum0, entry.lnum0 + 1, false, {})
        vim.bo[buf].modifiable = false
    else
        set_line(buf, entry.lnum0, "")
    end
end

-- Move the placeholder to the current end of the buffer. Called after
-- each streamed chunk is appended, so the spinner stays visible below
-- the partial response until the request completes (M.stop on done).
-- Elapsed time keeps counting from the original start.
function M.move_to_end(buf)
    local entry = buf and active[buf]
    if not entry or not vim.api.nvim_buf_is_valid(buf) then
        return
    end
    local line_count = vim.api.nvim_buf_line_count(buf)
    if entry.lnum0 < 0 or entry.lnum0 >= line_count then
        return
    end
    local current = vim.api.nvim_buf_get_lines(buf, entry.lnum0, entry.lnum0 + 1, false)[1]
    if current ~= entry.text then
        return
    end
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, entry.lnum0, entry.lnum0 + 1, false, {})
    entry.lnum0 = vim.api.nvim_buf_line_count(buf)
    entry.text = render_text(entry)
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, { entry.text })
    vim.bo[buf].modifiable = false
end

function M.stop_all()
    for buf in pairs(active) do
        M.stop(buf, {})
    end
end

function M.is_active(buf)
    return buf ~= nil and active[buf] ~= nil
end

return M
