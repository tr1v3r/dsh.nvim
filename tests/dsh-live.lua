-- Opt-in: starts a real TUI, never submits a turn. Run from the plugin root.
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.o.columns = 180
vim.o.lines = 45
local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
vim.cmd.edit(vim.fn.fnameescape(root .. "/probe.txt"))
local marker = "NVIM_DSH_DRAFT_PROBE"
vim.api.nvim_buf_set_lines(0, 0, -1, false, { marker })
local dsh = require("dsh_nvim")
dsh.setup({ timeout_ms = 15000 })
dsh.ask()
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "Draft check only" })
vim.fn.maparg("<C-g>", "n", false, true).callback()
assert(vim.bo.buftype ~= "terminal", "draft delivery unexpectedly opened chat")
dsh.open()
local term = vim.api.nvim_get_current_buf()
assert(vim.bo[term].buftype == "terminal", "TUI did not launch")
local job = vim.b[term].terminal_job_id
local screen, found, status
vim.wait(18000, function()
	vim.cmd.redraw()
	screen = table.concat(vim.api.nvim_buf_get_lines(term, 0, -1, false), "\n")
	found = screen:find(marker, 1, true) ~= nil
	status = vim.fn.jobwait({ job }, 0)[1]
	return found or status ~= -1
end, 50)
local width, height = vim.api.nvim_win_get_width(0), vim.api.nvim_win_get_height(0)
pcall(vim.fn.jobstop, job)
assert(found, ("Draft marker not rendered (PTY window %dx%d, job status %s)"):format(width, height, status))
print("Real TUI rendered the unsent draft marker")
