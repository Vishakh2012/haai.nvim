-- Entry point: commands and the default keymap. All logic lives in
-- lua/haai/ (see haai.init for the public API). Guarded so a second
-- copy on 'runtimepath' (e.g. a vim.pack install next to a local
-- checkout) does not register duplicate commands.
if vim.g.loaded_haai then
    return
end

vim.g.loaded_haai = true

local haai = require("haai")

vim.api.nvim_create_user_command("Haai", function(opts)
    haai.open(opts)
end, {
    desc = "Open Haai",
    range = true,
})

vim.api.nvim_create_user_command("HaaiReset", function()
    haai.reset()
end, {
    desc = "Reset Haai conversation session",
})

vim.keymap.set({ "n", "v" }, "<leader>h", function()
    haai.open()
end, {
    desc = "Open Haai",
})
