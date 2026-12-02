-- Run from plugin root: nvim --clean --headless -l tests/session.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
local session = require("dsh_nvim.session")
local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
local request, result, count = nil, nil, 0
local function callback(err, status)
	result = { err = err, status = status }
	count = count + 1
end
package.loaded["dsh_nvim.transport"] = {
	send = function(opts, frame, cb)
		request = { opts = opts, text = frame, cb = cb }
	end,
}
session.setup({ cmd = { "/dsh-nvim-test-no-such-executable" } })
session.deliver(root, "not delivered", callback)
assert(result.err and count == 1 and not result.status and not request)
-- Optional deterministic process shim for environments that prohibit PTYs.
-- Still exercises Neovim's real hidden terminal buffer and window transitions.
if vim.env.DSH_TEST_MOCK_PTY == "1" then
	local exited
	vim.fn.jobstart = function(_, opts)
		assert(opts.term and opts.cwd == vim.uv.fs_realpath(root))
		assert(opts.env.DSH_TUI_WORKSPACE_TARGET == opts.cwd)
		vim.api.nvim_open_term(0, {})
		exited = opts.on_exit
		return 54321
	end
	vim.fn.jobpid = function(job) assert(job == 54321); return 12345 end
	vim.fn.jobwait = function() return { -1 } end
	vim.fn.jobresize = function() return 1 end
	vim.fn.jobstop = function() exited(); return 1 end
end
session.setup({ cmd = { "/bin/cat" } })
session.deliver(root, "  ", callback)
assert(result.err and count == 2 and not request)
session.deliver(root, "one\ntwo", callback)
assert(request, result.err or "missing transport request")
assert(request.opts.root == vim.uv.fs_realpath(root) and request.opts.is_live())
assert(request.text == "\none\ntwo\n" and count == 2)
assert(vim.api.nvim_get_current_win() == win and vim.api.nvim_get_current_buf() == buf and #vim.api.nvim_list_wins() == 1)
session.deliver(root, "overlap", callback)
assert(result.err:find("in progress") and count == 3 and request.text == "\none\ntwo\n")
request.cb(nil)
assert(not result.err and result.status == "draft" and count == 4)
local s = assert(session.open(root .. "/."))
assert(s.buf == vim.api.nvim_get_current_buf() and vim.bo[s.buf].buftype == "terminal")
assert(s.pid == request.opts.pid and s.pid == vim.fn.jobpid(s.job))
local float = vim.api.nvim_get_current_win()
local layout = vim.api.nvim_win_get_config(float)
assert(layout.relative == "editor" and layout.title_pos == "center" and layout.col > 0)
assert(session.open(root) == s and vim.api.nvim_get_current_win() == float)
vim.o.columns = vim.o.columns + 20
vim.api.nvim_exec_autocmds("VimResized", {})
assert(vim.api.nvim_win_get_width(float) > layout.width)
vim.fn.maparg("<F6>", "t", false, true).callback()
assert(not vim.api.nvim_win_is_valid(float) and vim.api.nvim_get_current_win() == win)
assert(session.open(root) == s and vim.api.nvim_get_current_buf() == s.buf)
vim.cmd.hide()
session.deliver(root, "three", callback)
assert(request.opts.pid == s.pid and vim.api.nvim_get_current_win() == win and vim.api.nvim_get_current_buf() == buf)
request.cb("simulated disconnect")
assert(result.err == "simulated disconnect" and not result.status and count == 5)
assert(vim.fn.jobstop(s.job) == 1)
assert(vim.wait(1500, function() return not request.opts.is_live() end), "old session still live")
print("DSH background session, focus, retry and explicit draft checks passed")
