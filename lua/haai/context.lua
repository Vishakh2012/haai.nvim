--- Context domain: the envelope describing the code the user is asking
--- about, plus everything needed to enrich it (buffer info, diagnostics,
--- LSP, surrounding lines) and render it as Markdown for the model.
---
--- For backwards compatibility a plain string is normalized to
--- `{ text = ... }` by M.normalize.
---@class HaaiContext
---@field text string selected (or cursor-line) text
---@field path string|nil path relative to cwd
---@field abs_path string|nil absolute path
---@field workspace_root string|nil git/workspace root
---@field filetype string|nil
---@field bufnr integer|nil source buffer (enables refresh_on_submit)
---@field start_line integer|nil 1-based
---@field start_col integer|nil 1-based byte column
---@field end_line integer|nil
---@field end_col integer|nil
---@field mode string|nil "v" | "V" | "\22" | "n"
---@field cursor_line integer|nil normal mode only
---@field cursor_col integer|nil normal mode only
---@field modified boolean|nil buffer has unsaved changes
---@field diagnostics table[] diagnostics overlapping the range
---@field lsp_clients string[] attached LSP client names
---@field enclosing_symbol {name:string, kind:string|integer|nil}|nil
---@field surrounding {before:{lnum:integer,text:string}[], after:{lnum:integer,text:string}[]}|nil
---@field fingerprint string|nil content hash for change detection
---@field context_changed boolean|nil set at send time when changed vs previous query
local M = {}

local severity_names = {
    [1] = "ERROR",
    [2] = "WARN",
    [3] = "INFO",
    [4] = "HINT",
}

local mode_names = {
    v = "characterwise",
    V = "linewise",
    ["\22"] = "blockwise",
    n = "cursor",
}

-- Collapse all whitespace so a diagnostic stays on a single markdown line.
local function one_line(value)
    return (value:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Return a fence longer than any run of backticks in `text`, so selected code
-- that itself contains fenced blocks cannot terminate the outer fence.
local function fence_for(text)
    local longest = 0

    for run in text:gmatch("`+") do
        if #run > longest then
            longest = #run
        end
    end

    return string.rep("`", math.max(3, longest + 1))
end

function M.buffer_path(bufnr)
    local name = vim.api.nvim_buf_get_name(bufnr)

    if name == "" then
        return nil
    end

    return vim.fn.fnamemodify(name, ":.")
end

function M.buffer_abs_path(bufnr)
    local name = vim.api.nvim_buf_get_name(bufnr)
    if name == "" then
        return nil
    end
    return vim.fn.fnamemodify(name, ":p")
end

function M.workspace_root(bufnr)
    local name = vim.api.nvim_buf_get_name(bufnr)
    local start = (name ~= "" and vim.fn.fnamemodify(name, ":h")) or vim.fn.getcwd()
    local root = vim.fs and vim.fs.root and vim.fs.root(start, { ".git" }) or nil
    if root and root ~= "" then
        return root
    end
    local git = vim.fn.systemlist({ "git", "-C", start, "rev-parse", "--show-toplevel" })
    if vim.v.shell_error == 0 and git[1] and git[1] ~= "" then
        return git[1]
    end
    return nil
end

local kind_names = {
    [5] = "class", [6] = "method", [11] = "function", [12] = "variable",
    [23] = "struct", [24] = "interface", [9] = "constructor",
}

local function symbol_containing(symbols, lnum0, best)
    for _, sym in ipairs(symbols or {}) do
        local range = sym.range or sym.location and sym.location.range
        if range and range.start and range["end"] then
            local s, e = range.start.line, range["end"].line
            if lnum0 >= s and lnum0 <= e then
                local span = e - s
                if not best or span <= best.span then
                    best = {
                        span = span,
                        name = sym.name,
                        kind = kind_names[sym.kind] or sym.kind,
                    }
                end
            end
        end
        if sym.children then
            best = symbol_containing(sym.children, lnum0, best)
        end
    end
    return best
end

-- Best-effort LSP enrichment. Never raises: returns {} when no client
-- supports documentSymbol or the request times out.
function M.lsp_info(bufnr, start_line)
    local info = { clients = {} }
    local ok_clients, clients = pcall(function()
        if vim.lsp.get_clients then
            return vim.lsp.get_clients({ bufnr = bufnr })
        end
        return vim.lsp.get_active_clients({ bufnr = bufnr })
    end)
    if ok_clients and clients then
        for _, c in ipairs(clients) do
            table.insert(info.clients, c.name)
        end
    end
    if #info.clients == 0 then
        return info
    end
    local params = { textDocument = { uri = vim.uri_from_bufnr(bufnr) } }
    local ok, resp = pcall(vim.lsp.buf_request_sync, bufnr, "textDocument/documentSymbol", params, 300)
    if ok and resp then
        for _, r in pairs(resp) do
            if r.result then
                local found = symbol_containing(r.result, (start_line or 1) - 1, nil)
                if found then
                    info.enclosing_symbol = found
                end
                break
            end
        end
    end
    return info
end

function M.surrounding(bufnr, start_line, end_line, count)
    count = tonumber(count) or 0
    if count <= 0 or not start_line then
        return nil
    end
    local first = math.max(1, start_line - count)
    local last_line = vim.api.nvim_buf_line_count(bufnr)
    local last = math.min(last_line, (end_line or start_line) + count)
    local before, after = {}, {}
    if first < start_line then
        local lines = vim.api.nvim_buf_get_lines(bufnr, first - 1, start_line - 1, false)
        for i, l in ipairs(lines) do
            table.insert(before, { lnum = first + i - 1, text = l })
        end
    end
    if last > (end_line or start_line) then
        local lines = vim.api.nvim_buf_get_lines(bufnr, end_line, last, false)
        for i, l in ipairs(lines) do
            table.insert(after, { lnum = end_line + i, text = l })
        end
    end
    if #before == 0 and #after == 0 then
        return nil
    end
    return { before = before, after = after }
end

function M.fingerprint(env)
    local parts = {
        env.path or env.abs_path or "", tostring(env.start_line or ""),
        tostring(env.end_line or ""), env.text or "",
    }
    return vim.fn.sha256(table.concat(parts, "\0"))
end

function M.truncate(text, max_chars)
    max_chars = tonumber(max_chars) or 12000
    if not text or #text <= max_chars or max_chars <= 0 then
        return text
    end
    local head = math.floor(max_chars * 0.7)
    local tail = max_chars - head
    return text:sub(1, head)
        .. "\n\n[... context truncated by haai ("
        .. tostring(#text - head - tail)
        .. " chars omitted) ...]\n\n"
        .. text:sub(#text - tail + 1)
end

function M.buffer_filetype(bufnr)
    local filetype = vim.bo[bufnr].filetype

    if filetype == "" then
        return nil
    end

    return filetype
end

-- Collect diagnostics whose first line falls inside [start_line, end_line].
-- Lines are 1-based, matching the envelope; diagnostic lnum is 0-based.
function M.diagnostics(bufnr, start_line, end_line)
    local result = {}
    local first = start_line or 1
    local last = end_line or first

    for _, diagnostic in ipairs(vim.diagnostic.get(bufnr)) do
        local line = (diagnostic.lnum or 0) + 1
        local diag_end = ((diagnostic.end_lnum or diagnostic.lnum or 0) + 1)

        if diag_end >= first and line <= last then
            table.insert(result, {
                lnum = diagnostic.lnum,
                col = diagnostic.col,
                end_lnum = diagnostic.end_lnum,
                end_col = diagnostic.end_col,
                severity = diagnostic.severity,
                message = diagnostic.message,
                source = diagnostic.source,
                code = diagnostic.code,
            })
        end
    end

    return result
end

-- Accept nil, a plain string (legacy selection), or an envelope table.
function M.normalize(context)
    if context == nil then
        return nil
    end

    if type(context) == "string" then
        if context == "" then
            return nil
        end

        return { text = context }
    end

    if type(context) ~= "table" then
        return nil
    end

    local normalized = vim.deepcopy(context)

    if type(normalized.text) ~= "string" then
        normalized.text = ""
    end

    if type(normalized.diagnostics) ~= "table" then
        normalized.diagnostics = {}
    end

    return normalized
end

local function render_range(context)
    local start_line = context.start_line
    local end_line = context.end_line or start_line

    if not start_line then
        return nil
    end

    if context.mode == "n" then
        if context.cursor_col then
            return string.format(
                "Line %d (cursor at column %d)",
                start_line,
                context.cursor_col
            )
        end

        return string.format("Line %d (cursor)", start_line)
    end

    local range

    if start_line == end_line then
        if context.start_col and context.end_col then
            range = string.format(
                "Line %d, columns %d-%d",
                start_line,
                context.start_col,
                context.end_col
            )
        else
            range = string.format("Line %d", start_line)
        end
    else
        range = string.format("Lines %d-%d", start_line, end_line)
    end

    local mode = mode_names[context.mode]

    if mode then
        range = range .. " (" .. mode .. " selection)"
    end

    return range
end

local function render_diagnostics(diagnostics)
    if #diagnostics == 0 then
        return {}
    end

    local lines = { "### Diagnostics", "" }

    for _, diagnostic in ipairs(diagnostics) do
        local severity =
            severity_names[diagnostic.severity] or "UNKNOWN"
        local location =
            string.format("L%d", (diagnostic.lnum or 0) + 1)

        if diagnostic.col then
            location = location
                .. string.format(":%d", diagnostic.col + 1)
        end

        local message = one_line(diagnostic.message or "")
        local line = string.format(
            "- %s [%s] %s",
            location,
            severity,
            message
        )

        if diagnostic.source and diagnostic.source ~= "" then
            line = line .. " (" .. diagnostic.source .. ")"
        end

        table.insert(lines, line)
    end

    table.insert(lines, "")

    return lines
end

-- Render the envelope as GitHub-flavored Markdown for the model.
function M.render(context)
    context = M.normalize(context)

    if not context then
        return ""
    end

    local lines = {}
    local meta = {}

    if context.context_changed then
        table.insert(meta, "- Note: editor context changed since the previous message; use this updated code, not earlier excerpts.")
    end

    local display_path = context.abs_path or context.path
    if display_path and display_path ~= "" then
        local shown = display_path
        if context.path and context.path ~= "" then
            shown = display_path .. " (relative: `" .. context.path .. "`)"
        end
        table.insert(meta, "- File: `" .. shown .. "`")
    end

    if context.workspace_root and context.workspace_root ~= "" then
        table.insert(meta, "- Workspace: `" .. context.workspace_root .. "`")
    end

    if type(context.lsp_clients) == "table" and #context.lsp_clients > 0 then
        table.insert(meta, "- LSP clients: " .. table.concat(context.lsp_clients, ", "))
    end

    if type(context.enclosing_symbol) == "table" and context.enclosing_symbol.name then
        local label = tostring(context.enclosing_symbol.name)
        if context.enclosing_symbol.kind then
            label = tostring(context.enclosing_symbol.kind) .. " `" .. label .. "`"
        else
            label = "`" .. label .. "`"
        end
        table.insert(meta, "- Enclosing symbol: " .. label)
    end

    if context.filetype and context.filetype ~= "" then
        table.insert(meta, "- Filetype: `" .. context.filetype .. "`")
    end

    local range = render_range(context)

    if range then
        table.insert(meta, "- Range: " .. range)
    end

    if context.modified then
        table.insert(
            meta,
            "- Note: the buffer has unsaved changes; the code below may differ from disk."
        )
    end

    if #meta > 0 then
        table.insert(lines, "## Editor context")
        table.insert(lines, "")
        vim.list_extend(lines, meta)
        table.insert(lines, "")
    end

    vim.list_extend(
        lines,
        render_diagnostics(context.diagnostics or {})
    )

    local numbered = function(entries, fence_lang)
        local width = 1
        for _, e in ipairs(entries) do
            width = math.max(width, #tostring(e.lnum))
        end
        local joined = table.concat(vim.tbl_map(function(e) return e.text end, entries), "\n")
        local fence = fence_for(joined)
        local out = { fence .. fence_lang }
        for _, e in ipairs(entries) do
            table.insert(out, string.format("%" .. width .. "d | %s", e.lnum, e.text))
        end
        table.insert(out, fence)
        return out
    end

    if type(context.surrounding) == "table" then
        local language = ((context.filetype or ""):gsub("%s+", ""))
        if language == "" then language = "text" end
        if context.surrounding.before and #context.surrounding.before > 0 then
            table.insert(lines, "### Surrounding code (not selected, before)")
            table.insert(lines, "")
            vim.list_extend(lines, numbered(context.surrounding.before, language))
            table.insert(lines, "")
        end
    end

    if context.text ~= "" then
        local language = (context.filetype or ""):gsub("%s+", "")

        if language == "" then
            language = "text"
        end

        local fence = fence_for(context.text)
        local start = context.start_line or 1
        local code_lines = vim.split(context.text, "\n", { plain = true })
        local width = #tostring((context.end_line or start + #code_lines - 1))

        table.insert(lines, "### Selected code")
        table.insert(lines, "")
        table.insert(lines, fence .. language)
        for i, l in ipairs(code_lines) do
            table.insert(lines, string.format("%" .. width .. "d | %s", start + i - 1, l))
        end
        table.insert(lines, fence)
    end

    if type(context.surrounding) == "table"
        and context.surrounding.after and #context.surrounding.after > 0 then
        local language = ((context.filetype or ""):gsub("%s+", ""))
        if language == "" then language = "text" end
        table.insert(lines, "")
        table.insert(lines, "### Surrounding code (not selected, after)")
        table.insert(lines, "")
        vim.list_extend(lines, numbered(context.surrounding.after, language))
    end

    return table.concat(lines, "\n")
end

return M
