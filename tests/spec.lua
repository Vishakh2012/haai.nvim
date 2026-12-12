-- Headless test suite. Run via tests/run.sh (sets HAAI_ROOT and
-- HAAI_FAKE_LOG, uses `nvim --headless -u NONE`).
--
-- Covers: selection capture (charwise/linewise/blockwise + marks),
-- context refresh, rendering/ordering, chat boxes, heading highlights,
-- loader persistence mid-stream, and re-sending context on every query
-- (against the fake opencode fixtures).
local root = assert(vim.env.HAAI_ROOT, "HAAI_ROOT not set (use tests/run.sh)")
local fake_log = assert(vim.env.HAAI_FAKE_LOG, "HAAI_FAKE_LOG not set")

vim.opt.rtp:append(root)
vim.cmd("source " .. root .. "/plugin/haai.lua")

local failures = 0
local function check(name, cond, extra)
    if cond then
        print("PASS " .. name)
    else
        failures = failures + 1
        print("FAIL " .. name .. " :: " .. vim.inspect(extra))
    end
end

local sample = vim.fn.tempname() .. ".lua"
vim.fn.writefile({
    "local a = 1",
    "local function foo()",
    "  return a + 1",
    "end",
    "local b = foo()",
    "local c = 3",
}, sample)
vim.cmd("edit " .. sample)
local buf = vim.api.nvim_get_current_buf()
vim.bo[buf].filetype = "lua"

local function feed(keys)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "x", false)
end

local function setup_fake(script)
    require("haai").setup({
        context = { surrounding_lines = 1, max_context_chars = 12000 },
        transport = {
            type = "opencode",
            command = root .. "/tests/fixtures/" .. script,
            persist_session = false,
        },
    })
end

setup_fake("fake_opencode.sh")

-- Selection capture ----------------------------------------------------
local sel = require("haai.ui.selection")

vim.api.nvim_win_set_cursor(0, { 3, 2 })
feed("vlllllllllll")
local ctx = sel.get()
check("charwise text", ctx.text == "return a + 1", ctx.text)
check("absolute path captured", ctx.abs_path == sample, ctx.abs_path)
check("buffer recorded for refresh", ctx.bufnr == buf, ctx.bufnr)
check("surrounding lines captured",
    ctx.surrounding and ctx.surrounding.before[1].text:find("foo") ~= nil, ctx.surrounding)
feed("<Esc>")
check("marks capture matches live capture", sel.get_from_marks().text == "return a + 1")

vim.api.nvim_win_set_cursor(0, { 2, 0 })
feed("Vj")
local lctx = sel.get()
check("linewise text", lctx.text == "local function foo()\n  return a + 1", lctx.text)
feed("<Esc>")
check("linewise marks text", sel.get_from_marks().text == lctx.text)

vim.api.nvim_win_set_cursor(0, { 1, 0 })
feed("<C-v>jjllll")
check("blockwise text", sel.get().text == "local\nlocal\n  ret")
feed("<Esc>")

-- Context refresh + rendering ------------------------------------------
vim.diagnostic.set(vim.api.nvim_create_namespace("haai-test"), buf, {
    { lnum = 2, col = 2, end_lnum = 2, end_col = 5, severity = 1, message = "boom", source = "test" },
})
local rctx = sel.refresh(ctx)
check("refresh picks up diagnostics", #rctx.diagnostics == 1, rctx.diagnostics)

local rendered = require("haai.context").render(rctx)
check("render has absolute path", rendered:find(sample, 1, true) ~= nil)
check("render has diagnostic", rendered:find("boom", 1, true) ~= nil)
check("render line-numbers code", rendered:find("3 |", 1, true) ~= nil)
check("render has surrounding section", rendered:find("Surrounding code", 1, true) ~= nil)

vim.api.nvim_buf_set_lines(buf, 2, 3, false, { "  return a + 777" })
local ectx = sel.refresh(ctx)
check("refresh re-reads edited text", ectx.text == "return a + 7", ectx.text)
check("fingerprint changes on edit", ectx.fingerprint ~= ctx.fingerprint)

-- Provider prompt assembly ---------------------------------------------
local prov = require("haai.model.providers.opencode").new({ command = "opencode" })
local payload = prov:_args("what is this?", ectx, "SYS")[#prov:_args("what is this?", ectx, "SYS")]
check("context precedes question",
    payload:find("Selected code", 1, true) < payload:find("## Question", 1, true), payload)
check("payload carries edited code", payload:find("return a %+ 7") ~= nil, payload)
local long = string.rep("x", 30000)
check("truncate caps size with note",
    #require("haai.context").truncate(long, 12000) < #long
        and require("haai.context").truncate(long, 12000):find("truncated") ~= nil)

-- Heading highlights ----------------------------------------------------
require("haai.ui.float.render").ensure_highlights()
local h1 = vim.api.nvim_get_hl(0, { name = "RenderMarkdownH1Bg", link = false })
local h2 = vim.api.nvim_get_hl(0, { name = "RenderMarkdownH2Bg", link = false })
check("H1 heading muted blue, not reversed", h1.fg == 0x8fb3d9 and not h1.reverse, h1)
check("H2 heading muted sage, not reversed", h2.fg == 0x87bfa5 and not h2.reverse, h2)

-- Chat integration: :Haai range, boxes, resend + refresh-on-submit -----
os.remove(fake_log)
vim.api.nvim_win_set_cursor(0, { 3, 2 })
feed("vlllllllllll")
feed(":Haai<CR>") -- visual ':' inserts '<,'> and exits visual mode
local state = require("haai.ui.float.state").state
check("float context captured via :Haai range",
    state.context ~= nil and state.context.text == "return a + 7",
    state.context and state.context.text)

local input = require("haai.ui.float.input")
local ns = vim.api.nvim_create_namespace("haai_boxes")
local function submit(q)
    vim.api.nvim_buf_set_lines(state.input_buf, 0, -1, false, { q })
    input.submit()
    vim.wait(3000, function() return not state.running end)
end
submit("first question")
submit("second question")
vim.api.nvim_buf_set_lines(buf, 2, 3, false, { "  return a + 31337" })
submit("third question")
vim.wait(300)

local buf_lines = vim.api.nvim_buf_get_lines(state.content_buf, 0, -1, false)
local transcript = table.concat(buf_lines, "\n")
check("no You:/HAAI: labels", transcript:find("You:") == nil and transcript:find("HAAI:") == nil, transcript)

local q_marks, r_marks = 0, 0
for _, m in ipairs(vim.api.nvim_buf_get_extmarks(state.content_buf, ns, 0, -1, { details = true })) do
    if m[4].hl_group == "HaaiQuestion" then q_marks = q_marks + 1 end
    if m[4].hl_group == "HaaiResponse" then r_marks = r_marks + 1 end
end
check("one question box per question", q_marks == 3, q_marks)
check("one response box per answer", r_marks == 3, r_marks)

local log = table.concat(vim.fn.readfile(fake_log), "\n")
local calls = vim.split(log, "---CALL---")
check("backend called once per submit", #calls == 4, #calls)
check("selection resent on 2nd query", calls[3]:find("return a %+ 7") ~= nil, calls[3])
check("edited text sent on 3rd query", calls[4]:find("return a %+ 3") ~= nil, calls[4])
check("changed-context note on 3rd query", calls[4]:find("context changed") ~= nil, calls[4])

-- Loader persists below partial responses until completion -------------
require("haai.ui.float.window").close()
setup_fake("fake_multi.sh")
vim.cmd("edit! " .. sample) -- sample buffer has unsaved test edits
require("haai").open()
state = require("haai.ui.float.state").state
local loader = require("haai.ui.float.loader")
vim.api.nvim_buf_set_lines(state.input_buf, 0, -1, false, { "stream please" })
input.submit()
local function buftext() return table.concat(vim.api.nvim_buf_get_lines(state.content_buf, 0, -1, false), "\n") end
local function lastline()
    local ls = vim.api.nvim_buf_get_lines(state.content_buf, 0, -1, false)
    return ls[#ls]
end
local saw = vim.wait(4000, function()
    return buftext():find("chunk%-one") ~= nil and state.running
end)
check("first chunk streamed while running", saw == true)
vim.wait(200)
check("loader still active mid-stream", loader.is_active(state.content_buf))
check("loader is the last line mid-stream", lastline():find("haai is thinking") ~= nil, lastline())
vim.wait(4000, function() return not state.running end)
vim.wait(200)
local final = buftext()
check("loader gone after completion", not loader.is_active(state.content_buf)
    and final:find("haai is thinking") == nil, final)
check("all chunks present in order",
    final:find("chunk%-one") < final:find("chunk%-two")
        and final:find("chunk%-two") < final:find("chunk%-three"), final)

print(failures == 0 and "ALL PASS" or ("FAILURES=" .. failures))
if failures > 0 then
    vim.cmd("cquit 1")
else
    vim.cmd("qa!")
end
