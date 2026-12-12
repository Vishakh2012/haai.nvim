--- Content-window lifecycle: layout, creation, resize, teardown.
---
--- The chat float is a window pair: this content window on top and the
--- input window (haai.ui.float.input_field_ui) directly below it,
--- sharing the same columns. Closing either window closes both;
--- M.close() also cancels a running request and stops timers.
local state = require("haai.ui.float.state").state
local input_field_ui = require("haai.ui.float.input_field_ui")

local M = {}

local CONTENT_BORDER = 2
local INPUT_HEIGHT = 3
local INPUT_BORDER = 2
local INPUT_OUTER_HEIGHT = INPUT_HEIGHT + INPUT_BORDER
local WIN_CLOSED_GROUP = "HaaiFloatWinClosed"

local function close_window(win)
    if win and vim.api.nvim_win_is_valid(win) then
        pcall(vim.api.nvim_win_close, win, true)
    end
end

local function close_all_haai_windows()
    close_window(state.input_win)
    close_window(state.win)

    -- Also close any orphaned haai floats left behind by an external close.
    -- Use the buffer marker instead of the filetype: the content buffer is a
    -- markdown buffer, and we must not close unrelated markdown floats.
    for _, win in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_is_valid(win) then
            local buf = vim.api.nvim_win_get_buf(win)
            local role = vim.b[buf].haai_role
            local config = vim.api.nvim_win_get_config(win)

            if (role == "content" or role == "input")
                and config.relative ~= ""
            then
                pcall(vim.api.nvim_win_close, win, true)
            end
        end
    end
end

function M.get_width()
    return math.floor(vim.o.columns * 0.8)
end

function M.get_max_height()
    return math.floor(vim.o.lines * 0.7)
end

function M.get_layout()
    local width = M.get_width()

    -- Leave room for the input field, both borders, and a couple of screen
    -- rows when the editor is small. Give the response most of the editor so
    -- rendered markdown is easy to read.
    local content_height = math.max(
        1,
        math.min(M.get_max_height(), vim.o.lines - 8)
    )
    local total_height = content_height + CONTENT_BORDER + INPUT_OUTER_HEIGHT

    return {
        width = width,
        content_height = content_height,
        total_height = total_height,
        row = math.max(0, math.floor((vim.o.lines - total_height) / 2)),
        col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    }
end

function M.create()
    local layout = M.get_layout()

    state.content_buf = vim.api.nvim_create_buf(false, true)

    vim.bo[state.content_buf].buftype = "nofile"
    vim.bo[state.content_buf].bufhidden = "wipe"
    vim.bo[state.content_buf].swapfile = false
    -- Render responses as markdown. render-markdown.nvim attaches to markdown
    -- buffers, including nofile floats.
    vim.bo[state.content_buf].filetype = "markdown"

    -- Identify haai buffers even though the content buffer is markdown. This
    -- keeps cleanup from closing unrelated markdown floats.
    vim.b[state.content_buf].haai_role = "content"

    -- Light question box / dark response box backgrounds, derived from the
    -- active colorscheme's Normal background.
    require("haai.ui.float.render").ensure_highlights()
    vim.api.nvim_create_autocmd("ColorScheme", {
        group = vim.api.nvim_create_augroup("HaaiFloatColors", { clear = true }),
        callback = function()
            require("haai.ui.float.render").ensure_highlights()
        end,
    })

    state.win = vim.api.nvim_open_win(
        state.content_buf,
        true,
        {
            relative = "editor",
            width = layout.width,
            height = layout.content_height,
            row = layout.row,
            col = layout.col,
            style = "minimal",
            border = "rounded",
        }
    )

    vim.wo[state.win].wrap = true
    vim.wo[state.win].linebreak = true
    vim.wo[state.win].breakindent = true

    -- The global config enables treesitter folding. Disable it in the chat
    -- window so rendered markdown is always fully expanded.
    vim.wo[state.win].foldenable = false
    vim.wo[state.win].foldmethod = "manual"
    vim.wo[state.win].foldcolumn = "0"
    -- No sign column: keeps the text area (and the shaded question/response
    -- boxes filling it) starting at a predictable column.
    vim.wo[state.win].signcolumn = "no"

    -- Create the input field below this window so response text never renders
    -- underneath it.
    input_field_ui.create(state.win)

    local group = vim.api.nvim_create_augroup("HaaiFloatResize", { clear = true })

    vim.api.nvim_create_autocmd("VimResized", {
        group = group,
        callback = function()
            M.resize()
        end,
    })

    local content_win = state.win
    local input_win = state.input_win
    local close_group = vim.api.nvim_create_augroup(WIN_CLOSED_GROUP, {
        clear = true,
    })

    -- Keep the two floating windows paired. Closing one should always close
    -- the other, even if it happens outside M.close() (for example :q).
    vim.api.nvim_create_autocmd("WinClosed", {
        group = close_group,
        pattern = tostring(content_win),
        callback = function()
            close_window(input_win)
        end,
    })

    vim.api.nvim_create_autocmd("WinClosed", {
        group = close_group,
        pattern = tostring(input_win),
        callback = function()
            close_window(content_win)
        end,
    })

    return state.win
end

function M.resize()
    if not state.win
        or not vim.api.nvim_win_is_valid(state.win)
    then
        return
    end

    local layout = M.get_layout()

    vim.api.nvim_win_set_config(
        state.win,
        {
            relative = "editor",
            width = layout.width,
            height = layout.content_height,
            row = layout.row,
            col = layout.col,
            style = "minimal",
            border = "rounded",
        }
    )

    input_field_ui.resize(state.win)

    -- Re-render markdown for the new window size.
    pcall(function()
        require("haai.ui.float.render").refresh(state.content_buf)
    end)
end

function M.close()
    if state.job and state.job.cancel then
        state.job.cancel()
    end

    pcall(function()
        require("haai.ui.float.loader").stop_all()
    end)

    pcall(function()
        require("haai.ui.float.render").cancel_refresh()
    end)

    pcall(vim.api.nvim_clear_autocmds, { group = "HaaiFloatColors" })
    pcall(vim.api.nvim_clear_autocmds, { group = "HaaiFloatResize" })
    pcall(vim.api.nvim_clear_autocmds, { group = WIN_CLOSED_GROUP })

    close_all_haai_windows()

    require("haai.ui.float.state").reset()
end

return M
