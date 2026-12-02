-- Run from the plugin root: nvim --clean --headless -l tests/dsh.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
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
vim.api.nvim_input("<Esc>")
vim.cmd.normal({ "\27", bang = true })
local request
package.loaded["dsh_nvim.transport"] = {
	send = function(opts, draft, cb)
		request = { opts = opts, draft = draft }
		cb(nil)
	end,
}
-- The transport suite covers wire I/O. Here use a harmless live PTY to verify
-- that the UI passes the exact owning PID and does not write to the terminal.
dsh.setup({ cmd = { "/bin/cat" } })
dsh.ask()
local term = vim.api.nvim_get_current_buf()
assert(vim.bo[term].buftype == "terminal")
local job = vim.b[term].terminal_job_id
assert(request.opts.pid == vim.fn.jobpid(job) and request.opts.root == vim.uv.fs_realpath(root))
assert(request.draft:find("alpha beta", 1, true) and request.draft:find("example diagnostic", 1, true))
assert(not table.concat(vim.api.nvim_buf_get_lines(term, 0, -1, false)):find("alpha beta", 1, true))
vim.cmd.close()
vim.cmd.DshOpen()
assert(vim.b.terminal_job_id == job, "expected to reuse the project terminal")
vim.fn.jobstop(job)
print("DSH context, draft and terminal checks passed")
