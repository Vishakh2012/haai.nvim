--- Editor-context capture: turns the current visual selection (or the
--- cursor line) into a haai.context envelope, and can re-read a captured
--- envelope later (refresh) so follow-up queries send current code.
local context = require("haai.context")

local M = {}

local function ctx_opts()
    local ok, cfg = pcall(require, "haai.config")
    if ok and cfg and cfg.get_context_options then
        return cfg.get_context_options()
    end
    return {}
end

local function is_before(a, b)
    if a.row ~= b.row then return a.row < b.row end
    return a.col < b.col
end

local function is_capturable(bufnr)
    if vim.bo[bufnr].buftype ~= "" then return false end
    return vim.api.nvim_buf_get_name(bufnr) ~= ""
end

local function clamp_range(bufnr, srow, scol, erow, ecol, mode)
    local count = vim.api.nvim_buf_line_count(bufnr)
    srow = math.max(1, math.min(srow, count))
    erow = math.max(1, math.min(erow, count))
    if erow < srow then erow = srow end
    if mode ~= "V" and scol and ecol then
        local function linelen(r)
            local l = vim.api.nvim_buf_get_lines(bufnr, r - 1, r, false)[1] or ""
            return math.max(#l, 1)
        end
        scol = math.max(1, math.min(scol, linelen(srow)))
        ecol = math.max(1, math.min(ecol, linelen(erow)))
        -- keep characterwise single-line order sane after clamping
        if srow == erow and ecol < scol then ecol = scol end
    end
    return srow, scol, erow, ecol
end

local function extract(bufnr, mode, srow, scol, erow, ecol)
    srow, scol, erow, ecol = clamp_range(bufnr, srow, scol, erow, ecol, mode)
    local text, out_scol, out_ecol
    if mode == "V" then
        text = table.concat(vim.api.nvim_buf_get_lines(bufnr, srow - 1, erow, false), "\n")
        out_scol, out_ecol = nil, nil
    elseif mode == "\22" then
        local sc = math.min(scol or 1, ecol or scol or 1)
        local ec = math.max(scol or 1, ecol or scol or 1)
        local lines = {}
        for row = srow, erow do
            local line = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
            table.insert(lines, line:sub(sc, ec))
        end
        text = table.concat(lines, "\n")
        out_scol, out_ecol = sc, ec
    else
        out_scol, out_ecol = scol or 1, ecol or scol or 1
        text = table.concat(
            vim.api.nvim_buf_get_text(bufnr, srow - 1, out_scol - 1, erow - 1, out_ecol, {}),
            "\n"
        )
    end
    return text, srow, out_scol, erow, out_ecol
end

local function make_envelope(bufnr, fields)
    local opts = ctx_opts()
    fields.text = fields.text or ""
    fields.bufnr = bufnr
    fields.path = context.buffer_path(bufnr)
    fields.abs_path = context.buffer_abs_path(bufnr)
    fields.workspace_root = context.workspace_root(bufnr)
    fields.filetype = context.buffer_filetype(bufnr)
    fields.modified = vim.bo[bufnr].modified
    fields.diagnostics = context.diagnostics(
        bufnr, fields.start_line or 1, fields.end_line or fields.start_line or 1
    )
    if opts.lsp ~= false then
        local info = context.lsp_info(bufnr, fields.start_line or 1)
        fields.lsp_clients = info.clients
        fields.enclosing_symbol = info.enclosing_symbol
    end
    local surrounding = opts.surrounding_lines or 0
    fields.surrounding = context.surrounding(
        bufnr, fields.start_line, fields.end_line, surrounding
    )
    fields.fingerprint = context.fingerprint(fields)
    return fields
end
-- Re-read a previously captured envelope from its (still valid) buffer.
-- Returns a fresh envelope, or the original if the buffer is gone.
function M.refresh(env)
    if type(env) ~= "table" or not env.bufnr or not vim.api.nvim_buf_is_valid(env.bufnr) then
        return env
    end
    if not is_capturable(env.bufnr) then return env end
    local mode = env.mode or "v"
    if mode == "n" then
        local row = math.max(1, math.min(env.start_line or env.cursor_line or 1,
            vim.api.nvim_buf_line_count(env.bufnr)))
        local line = vim.api.nvim_buf_get_lines(env.bufnr, row - 1, row, false)[1] or ""
        return make_envelope(env.bufnr, {
            text = line, start_line = row, end_line = row,
            cursor_line = row, cursor_col = env.cursor_col, mode = "n",
        })
    end
    local text, srow, scol, erow, ecol = extract(
        env.bufnr, mode, env.start_line or 1, env.start_col, env.end_line or env.start_line or 1, env.end_col
    )
    return make_envelope(env.bufnr, {
        text = text, start_line = srow, start_col = scol,
        end_line = erow, end_col = ecol, mode = mode,
    })
end

function M.get()
    local bufnr = vim.api.nvim_get_current_buf()
    if not is_capturable(bufnr) then return M.get_cursor() end
    local mode = vim.fn.mode()
    local anchor = vim.fn.getpos("v")
    local cursor = vim.fn.getpos(".")
    local start_pos = { row = anchor[2], col = anchor[3] }
    local end_pos = { row = cursor[2], col = cursor[3] }
    if not is_before(start_pos, end_pos) then
        start_pos, end_pos = end_pos, start_pos
    end
    local text, srow, scol, erow, ecol = extract(
        bufnr, mode, start_pos.row, start_pos.col, end_pos.row, end_pos.col
    )
    return make_envelope(bufnr, {
        text = text, start_line = srow, start_col = scol,
        end_line = erow, end_col = ecol, mode = mode,
    })
end

-- Capture from '< / '> marks. Used when visual mode has already been
-- exited (e.g. typing :Haai with a range). Linewise is detected via the
-- INT_MAX end column Neovim stores for linewise marks; blockwise cannot
-- be distinguished from characterwise via marks alone.
function M.get_from_marks()
    local bufnr = vim.api.nvim_get_current_buf()
    if not is_capturable(bufnr) then return nil end
    local a = vim.fn.getpos("'<")
    local b = vim.fn.getpos("'>")
    if a[2] < 1 or b[2] < 1 then return M.get_cursor() end
    local start_pos = { row = a[2], col = a[3] }
    local end_pos = { row = b[2], col = b[3] }
    if not is_before(start_pos, end_pos) then
        start_pos, end_pos = end_pos, start_pos
    end
    local mode = "v"
    local ecol = end_pos.col
    if end_pos.col >= 2147483647 then
        mode = "V"
        ecol = nil
    end
    local text, srow, scol, erow, ecol2 = extract(
        bufnr, mode, start_pos.row, start_pos.col, end_pos.row, ecol
    )
    return make_envelope(bufnr, {
        text = text, start_line = srow, start_col = scol,
        end_line = erow, end_col = ecol2, mode = mode,
    })
end

function M.get_cursor()
    local bufnr = vim.api.nvim_get_current_buf()
    if not is_capturable(bufnr) then return nil end
    local position = vim.fn.getpos(".")
    local row = position[2]
    local col = position[3]
    row = math.max(1, math.min(row, vim.api.nvim_buf_line_count(bufnr)))
    local line = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
    return make_envelope(bufnr, {
        text = line, start_line = row, end_line = row,
        cursor_line = row, cursor_col = col, mode = "n",
    })
end

return M
