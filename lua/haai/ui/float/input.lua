local state = require("haai.ui.float.state").state
local input_field_ui = require("haai.ui.float.input_field_ui")
local window = require("haai.ui.float.window")
local render = require("haai.ui.float.render")
local loader = require("haai.ui.float.loader")

local M = {}

local float_state = require("haai.ui.float.state")

local function append(buf, lines)
    render.append(buf, lines)
    render.scroll_to_bottom(buf)
    render.schedule_refresh(buf)
end

-- Re-read the captured range from its buffer so every query carries
-- current text/diagnostics/LSP info (not the snapshot from open()), and
-- flag whether the context changed since the previous query. Returns
-- the context to send.
local function refresh_context()
    local context = float_state.get_context()
    if type(context) ~= "table" then
        return context
    end

    if require("haai.config").get_context_options().refresh_on_submit ~= false then
        local ok_ref, refreshed = pcall(require("haai.ui.selection").refresh, context)
        if ok_ref and type(refreshed) == "table" then
            context = refreshed
            float_state.set_context(refreshed)
        end
    end

    if context.fingerprint then
        if state.last_sent_fp and state.last_sent_fp ~= context.fingerprint then
            context = vim.tbl_extend("force", {}, context, { context_changed = true })
        end
        state.last_sent_fp = context.fingerprint
    end

    return context
end

function M.submit()
    local prompt = input_field_ui.get_text()

    if prompt == "" then
        return
    end

    if float_state.is_running() then
        vim.notify("haai is still running", vim.log.levels.WARN)
        return
    end

    vim.cmd("stopinsert")

    local context = refresh_context()
    local buf = state.content_buf

    float_state.set_running(true)

    -- Show the query immediately in a light box (no "You:" label), leave a
    -- blank separator, then stream the response into a dark box.
    render.append_question(buf, render.split_lines(prompt))
    append(buf, { "" })

    loader.start(buf)

    input_field_ui.clear()

    local config = require("haai.config")

    local ok, job = pcall(config.ask, prompt, context, {
        on_chunk = function(text)
            vim.schedule(function()
                if not buf
                    or state.content_buf ~= buf
                    or not vim.api.nvim_buf_is_valid(buf)
                then
                    return
                end

                render.append_response(buf, render.split_lines(text))
                -- Keep the spinner at the bottom (below the partial
                -- response) until on_done stops it.
                loader.move_to_end(buf)
            end)
        end,

        on_done = function(err)
            vim.schedule(function()
                if state.content_buf ~= buf then
                    return
                end

                float_state.set_running(false)

                loader.stop(buf)

                if buf and vim.api.nvim_buf_is_valid(buf) then
                    if err == "cancelled" then
                        render.append_response(buf, { "[cancelled]" })
                    elseif err then
                        vim.notify(
                            "haai error: " .. tostring(err),
                            vim.log.levels.ERROR
                        )

                        render.append(buf, { "" })
                        render.append_response(buf, {
                            "[haai error: " .. tostring(err) .. "]",
                        })
                    else
                        render.append(buf, { "" })
                    end

                    render.scroll_to_bottom(buf)
                end

                -- Final render so the completed response is fully formatted.
                render.refresh(buf)

                if state.input_buf
                    and vim.api.nvim_buf_is_valid(state.input_buf)
                then
                    input_field_ui.focus()
                end
            end)
        end,
    })

    if not ok then
        float_state.set_running(false)
        loader.stop(buf)
        vim.notify("haai error: " .. tostring(job), vim.log.levels.ERROR)
        input_field_ui.focus()
        return
    end

    if job then
        float_state.set_running(true, job)
    end
end

local function cancel()
    if state.job and state.job.cancel then
        state.job.cancel()
    end
end

function M.setup()
    vim.keymap.set("i", "<CR>", M.submit, {
        buffer = state.input_buf,
        silent = true,
    })

    vim.keymap.set("n", "<CR>", function()
        input_field_ui.focus()
    end, {
        buffer = state.input_buf,
        silent = true,
    })

    vim.keymap.set({ "n", "i" }, "<Esc>", window.close, {
        buffer = state.input_buf,
        silent = true,
    })

    vim.keymap.set({ "n", "v" }, "<Esc>", window.close, {
        buffer = state.content_buf,
        silent = true,
    })

    vim.keymap.set("n", "q", window.close, {
        buffer = state.content_buf,
        silent = true,
    })

    vim.keymap.set({ "n", "i" }, "<C-c>", cancel, {
        buffer = state.input_buf,
        silent = true,
    })

    vim.keymap.set("n", "<C-c>", cancel, {
        buffer = state.content_buf,
        silent = true,
    })
end

return M
