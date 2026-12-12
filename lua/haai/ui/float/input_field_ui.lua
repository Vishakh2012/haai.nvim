--- Input field window: a bordered float directly below the content
--- window, spanning the same columns.
local state = require("haai.ui.float.state").state

local M = {}

local INPUT_HEIGHT = 3

-- Alignment is relative to the parent window's text area: col=0 would
-- place the input frame one cell right of the content frame (terminal
-- capture shows content border [10..91] vs input [11..92]). col=-1 puts
-- both frames -- and therefore both text areas -- on identical columns.
local function win_config(parent_win)
    local parent = vim.api.nvim_win_get_config(parent_win)
    return {
        relative = "win",
        win = parent_win,
        width = parent.width,
        height = INPUT_HEIGHT,
        row = parent.height + 2,
        col = -1,
        style = "minimal",
        border = "rounded",
    }
end

function M.create(parent_win)
    local buf = vim.api.nvim_create_buf(false, true)

    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].swapfile = false
    vim.bo[buf].filetype = "haai-input"
    vim.b[buf].haai_role = "input"

    local win = vim.api.nvim_open_win(buf, false, win_config(parent_win))

    vim.wo[win].wrap = true
    vim.wo[win].linebreak = true
    vim.wo[win].breakindent = true
    -- Match the content window so global sign/fold column settings cannot
    -- shift this window's text area relative to the boxes above.
    vim.wo[win].signcolumn = "no"
    vim.wo[win].foldcolumn = "0"

    vim.api.nvim_buf_set_lines(
        buf,
        0,
        -1,
        false,
        { "" }
    )

    state.input_buf = buf
    state.input_win = win

    return win
end

function M.resize(parent_win)
    if not state.input_win
        or not vim.api.nvim_win_is_valid(state.input_win)
    then
        return
    end

    vim.api.nvim_win_set_config(state.input_win, win_config(parent_win))
end

function M.clear()
    if not state.input_buf
        or not vim.api.nvim_buf_is_valid(state.input_buf)
    then
        return
    end

    vim.bo[state.input_buf].modifiable = true

    vim.api.nvim_buf_set_lines(
        state.input_buf,
        0,
        -1,
        false,
        { "" }
    )

    vim.bo[state.input_buf].modifiable = true
end

function M.get_text()
    if not state.input_buf
        or not vim.api.nvim_buf_is_valid(state.input_buf)
    then
        return ""
    end

    local lines = vim.api.nvim_buf_get_lines(
        state.input_buf,
        0,
        -1,
        false
    )

    return vim.trim(table.concat(lines, "\n"))
end

function M.focus()
    if state.input_win
        and vim.api.nvim_win_is_valid(state.input_win)
    then
        vim.api.nvim_set_current_win(state.input_win)
        vim.cmd("startinsert")
    end
end

return M
