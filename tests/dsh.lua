-- Run from the plugin root: nvim --clean --headless -l tests/dsh.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
local request, delivery
package.loaded["dsh_nvim.review"] = { request = function(ctx, input, kind)
	request = { ctx, input, kind }
end }
package.loaded["dsh_nvim.session"] = {
	setup = function() end,
	deliver = function(_, text, cb) delivery = text; cb(nil, "draft") end,
}
local dsh = require("dsh_nvim")
local root = vim.fn.tempname()
vim.fn.mkdir(root .. "/.git", "p")
vim.cmd.edit(vim.fn.fnameescape(root .. "/example.lua"))
local src = vim.api.nvim_get_current_buf()
vim.api.nvim_buf_set_lines(src, 0, -1, false, { "alpha beta", "gamma" })
vim.diagnostic.set(vim.api.nvim_create_namespace("dsh-test"), src, {
	{ lnum = 0, col = 0, message = "example diagnostic" },
	{ lnum = 1, col = 0, message = "unrelated diagnostic" },
})
local text = assert(dsh.context(root))
assert(text:find("example.lua:1-1 (unsaved buffer)", 1, true))
assert(text:find("alpha beta", 1, true) and text:find("example diagnostic", 1, true))
assert(not text:find("unrelated diagnostic", 1, true))
vim.cmd.normal({ "wv3l", bang = true })
text = assert(dsh.context(root))
assert(text:find("\nbeta\n", 1, true) and not text:find("alpha", 1, true))
local function press(key)
	local mapping = vim.fn.maparg(key, "n", false, true)
	assert(type(mapping.callback) == "function", key)
	mapping.callback()
end
local orig = vim.api.nvim_get_current_win()
dsh.setup()
dsh.ask()
local draft = vim.api.nvim_get_current_buf()
assert(draft ~= src and vim.api.nvim_win_get_config(0).relative ~= "")
vim.api.nvim_buf_set_lines(draft, 0, -1, false, { "first", "second" })
press("<C-s>")
assert(vim.api.nvim_get_current_win() == orig and not vim.api.nvim_buf_is_valid(draft))
assert(request[1].text:find("\nbeta\n", 1, true) and request[2] == "first\nsecond" and request[3] == "explain")
assert(not delivery)
request = nil
dsh.ask()
press("<Esc>")
assert(not request and not delivery)
dsh.ask()
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "continue in TUI" })
press("<C-g>")
assert(delivery:find("continue in TUI", 1, true) and not request)
dsh.edit()
vim.api.nvim_buf_set_lines(src, 0, 1, false, { "changed" })
press("<C-s>")
assert(not request and vim.api.nvim_get_current_buf() == src)
print("Editor draft, capture, confirmation, and chat handoff checks passed")
