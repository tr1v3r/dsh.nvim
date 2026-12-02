-- Own the terminal's process, never a random TUI with the same cwd. Only open()
-- changes editor focus. deliver() is draft append, not message submission.
local M = {}
local sessions = {}
local defaults = { cmd = { "dsh", "--profile", "tui" }, timeout_ms = 10000 }
local config = defaults

function M.setup(opts)
	config = vim.tbl_extend("force", defaults, opts or {})
end

local function ensure(root)
	if type(root) ~= "string" or root == "" then
		return nil, "Expected a project directory"
	end
	root = vim.uv.fs_realpath(root)
	if not root then
		return nil, "Project directory does not exist"
	end
	local s = sessions[root]
	if s and vim.api.nvim_buf_is_valid(s.buf) and vim.fn.jobwait({ s.job }, 0)[1] == -1 then
		return s
	end
	local cmd = config.cmd
	if type(cmd) ~= "table" or type(cmd[1]) ~= "string" or vim.fn.executable(cmd[1]) ~= 1 then
		return nil, "DSH launch command is not executable"
	end
	-- nvim_buf_call provides a temporary buffer context without showing a new
	-- split or changing the user's current window/cursor on return.
	s = { root = root, buf = vim.api.nvim_create_buf(false, false) }
	local ok, job = pcall(vim.api.nvim_buf_call, s.buf, function()
		vim.bo.bufhidden = "hide"
		vim.b.dsh_root = root
		return vim.fn.jobstart(cmd, {
			term = true,
			cwd = root,
			-- TUI's public automation escape hatch: start at the chat composer
			-- rather than the launchpad. Child-only; leaves preferences untouched.
			env = { DSH_TUI_NO_LAUNCHPAD = "1", DSH_TUI_WORKSPACE_TARGET = root },
			on_exit = function()
				s.exited = true
				if sessions[root] == s then
					sessions[root] = nil
				end
			end,
		})
	end)
	if not ok or type(job) ~= "number" or job <= 0 then
		pcall(vim.api.nvim_buf_delete, s.buf, { force = true })
		return nil, "Could not launch DSH: " .. tostring(job)
	end
	s.job = job
	local pid_ok, pid = pcall(vim.fn.jobpid, job)
	if not pid_ok or type(pid) ~= "number" or pid <= 0 then
		pcall(vim.fn.jobstop, job)
		pcall(vim.api.nvim_buf_delete, s.buf, { force = true })
		return nil, "DSH process exited at startup"
	end
	s.pid = pid
	sessions[root] = s
	-- The transient buffer context may have had tiny dimensions. Visible
	-- terminal windows subsequently get their real size from Neovim.
	pcall(vim.fn.jobresize, job, math.max(20, vim.o.columns), math.max(6, vim.o.lines - 2))
	return s
end

function M.open(root)
	local s, err = ensure(root)
	if not s then
		return nil, err
	end
	local win = vim.fn.bufwinid(s.buf)
	if win == -1 then
		local api = vim.api
		local function layout()
			local cols, rows = vim.o.columns, math.max(1, vim.o.lines - vim.o.cmdheight)
			local width = math.max(1, math.min(cols - 2, math.floor(cols * 0.88)))
			local height = math.max(1, math.min(rows - 2, math.floor(rows * 0.82)))
			return {
				relative = "editor", width = width, height = height,
				row = math.max(0, math.floor((rows - height - 2) / 2)),
				col = math.max(0, math.floor((cols - width - 2) / 2)),
				style = "minimal", border = "rounded", title = " DSH Chat ", title_pos = "center",
				footer = " F6 hide ", footer_pos = "right",
			}
		end
		win = api.nvim_open_win(s.buf, true, layout())
		local resize = api.nvim_create_autocmd("VimResized", {
			callback = function()
				if api.nvim_win_is_valid(win) then api.nvim_win_set_config(win, layout()) end
			end,
		})
		api.nvim_create_autocmd("WinClosed", {
			pattern = tostring(win), once = true,
			callback = function() api.nvim_del_autocmd(resize) end,
		})
		vim.keymap.set({ "t", "n" }, "<F6>", function()
			api.nvim_win_hide(api.nvim_get_current_win())
		end, { buffer = s.buf, desc = "Hide DSH chat" })
	else
		vim.api.nvim_set_current_win(win)
	end
	vim.cmd.startinsert()
	return s
end

-- A successful callback (nil, "draft") means that one append frame was
-- written, NOT that the TUI has acknowledged it or that an agent turn ran.
function M.deliver(root, text, callback)
	if type(text) ~= "string" or not text:find("%S") then
		return callback("Cannot append empty prompt text")
	end
	local s, err = ensure(root)
	if not s then
		return callback(err)
	end
	if s.sending then
		return callback("Previous draft append is still in progress")
	end
	s.sending = true
	local function finish(send_err)
		s.sending = false
		if send_err then
			return callback(send_err)
		end
		callback(nil, "draft")
	end
	-- TUI cannot report its existing draft. Keep all existing characters,
	-- separate our text from them, never send a clear or submit command.
	require("dsh_nvim.transport").send({
		root = s.root,
		pid = s.pid,
		inject_dir = config.inject_dir,
		timeout_ms = config.timeout_ms,
		is_live = function()
			return not s.exited and sessions[s.root] == s
		end,
	}, "\n" .. text .. "\n", finish)
end

return M
