--- Transcript rendering for the content buffer: plain appends, shaded
--- question/response boxes, scrolling, throttled render-markdown
--- refresh, and the box/heading highlight groups.
local M = {}

-- Box highlights for chat segments: question = lighter than Normal,
-- response = darker than Normal. Background-only groups so markdown /
-- treesitter foreground colours still show through where they apply.
local box_ns = vim.api.nvim_create_namespace("haai_boxes")

local function channels(c)
    return math.floor(c / 65536) % 256, math.floor(c / 256) % 256, c % 256
end

local function blend(c1, c2, t)
    local r1, g1, b1 = channels(c1)
    local r2, g2, b2 = channels(c2)
    local r = math.floor(r1 * (1 - t) + r2 * t)
    local g = math.floor(g1 * (1 - t) + g2 * t)
    local b = math.floor(b1 * (1 - t) + b2 * t)
    return r * 65536 + g * 256 + b
end

local function luminance(c)
    local r, g, b = channels(c)
    return 0.2126 * (r / 255) + 0.7152 * (g / 255) + 0.0722 * (b / 255)
end

function M.ensure_highlights()
    local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
    local bg = normal.bg or 0x232328
    local light_theme = luminance(bg) > 0.5
    local question_bg = blend(bg, 0xffffff, light_theme and 0.15 or 0.32)
    local response_bg = blend(bg, 0x000000, light_theme and 0.20 or 0.38)
    vim.api.nvim_set_hl(0, "HaaiQuestion", { bg = question_bg, default = false })
    vim.api.nvim_set_hl(0, "HaaiResponse", { bg = response_bg, default = false })

    -- Soften render-markdown's default heading colours (pink # / green ##)
    -- and the matching treesitter captures, for both dark and light themes.
    local h1 = light_theme and 0x5b7fa6 or 0x8fb3d9 -- muted blue
    local h2 = light_theme and 0x5d8a73 or 0x87bfa5 -- muted sage
    for group, color in pairs({
        RenderMarkdownH1 = h1, RenderMarkdownH2 = h2,
        RenderMarkdownH1Bg = h1, RenderMarkdownH2Bg = h2,
    }) do
        vim.api.nvim_set_hl(0, group, { fg = color, reverse = false, default = false })
    end
    vim.api.nvim_set_hl(0, "@markup.heading.1", { fg = h1, bold = true, default = false })
    vim.api.nvim_set_hl(0, "@markup.heading.2", { fg = h2, bold = true, default = false })
end

local function append_lines(buf, lines)
    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        return nil
    end
    local first = vim.api.nvim_buf_line_count(buf) -- 0-based index of first appended line
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, lines)
    vim.bo[buf].modifiable = false
    return first
end

-- Append lines as a shaded box (question = light, response = dark).
-- hl_eol extends the background to the window's right edge, so short
-- lines still fill the whole box width.
function M.append_boxed(buf, lines, kind)
    if type(lines) ~= "table" or #lines == 0 then
        return
    end
    local first = append_lines(buf, lines)
    if not first then
        return
    end
    local group = kind == "question" and "HaaiQuestion" or "HaaiResponse"
    for i = 0, #lines - 1 do
        local lnum = first + i
        -- Full-line range to the *next* line: hl_eol only extends a
        -- highlight that covers the EOL, and a zero-width same-line range
        -- paints nothing. Priority 4096 matches extmark/treesitter
        -- defaults so render-markdown (140) cannot paint over the box.
        pcall(vim.api.nvim_buf_set_extmark, buf, box_ns, lnum, 0, {
            end_line = lnum + 1,
            end_col = 0,
            hl_group = group,
            hl_eol = true,
            priority = 4096,
            invalidate = true,
        })
    end
end

function M.append_question(buf, lines)
    M.append_boxed(buf, lines, "question")
    M.scroll_to_bottom(buf)
    M.schedule_refresh(buf)
end

function M.append_response(buf, lines)
    M.append_boxed(buf, lines, "response")
    M.scroll_to_bottom(buf)
    M.schedule_refresh(buf)
end

local function split_lines(text)
    local lines = {}

    for line in (text .. "\n"):gmatch("(.-)\r?\n") do
        table.insert(lines, line)
    end

    return lines
end

M.split_lines = split_lines

function M.append(buf, lines)
    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        return
    end

    vim.bo[buf].modifiable = true

    vim.api.nvim_buf_set_lines(
        buf,
        -1,
        -1,
        false,
        lines
    )

    vim.bo[buf].modifiable = false
end

function M.scroll_to_bottom(buf)
    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        return
    end

    local line_count = vim.api.nvim_buf_line_count(buf)

    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        if vim.api.nvim_win_is_valid(win) then
            pcall(
                vim.api.nvim_win_set_cursor,
                win,
                { line_count, 0 }
            )
        end
    end
end

local refresh_timer = nil
local refresh_buf = nil

-- Force render-markdown to re-render the buffer. render-markdown does not
-- react to nvim_buf_set_lines() (TextChanged does not fire for API writes), so
-- streaming updates need an explicit call. No-op when the plugin is absent.
function M.refresh(buf)
    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        return
    end

    local ok, rm = pcall(require, "render-markdown")

    if not ok or type(rm) ~= "table" or not rm.render then
        return
    end

    pcall(rm.render, { buf = buf, force = true })
end

-- Throttled refresh for streaming. Renders at most once per `delay` ms while
-- parts are arriving, and a final M.refresh() is called when the request ends.
function M.schedule_refresh(buf, delay)
    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        return
    end

    refresh_buf = buf

    if refresh_timer then
        return
    end

    refresh_timer = vim.fn.timer_start(
        delay or 100,
        vim.schedule_wrap(function()
            refresh_timer = nil

            local target = refresh_buf
            refresh_buf = nil

            M.refresh(target)
        end)
    )
end

function M.cancel_refresh()
    if refresh_timer then
        pcall(vim.fn.timer_stop, refresh_timer)
        refresh_timer = nil
    end

    refresh_buf = nil
end

return M
