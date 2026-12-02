local M = { context = require("dsh_nvim.context") }
local sessions = {}
local opts = { cmd = { "dsh", "--profile", "tui" }, timeout_ms = 10000 }

local function project()
	local file = vim.api.nvim_buf_get_name(0)
	local root = vim.b.dsh_root or vim.fs.root(0, ".git") or (file ~= "" and vim.fs.dirname(file)) or vim.fn.getcwd()
	return vim.uv.fs_realpath(root) or root
end

local function focus(root)
	local s = sessions[root]
	if s and vim.api.nvim_buf_is_valid(s.buf) and vim.fn.jobwait({ s.job }, 0)[1] == -1 then
		local win = vim.fn.bufwinid(s.buf)
		if win == -1 then
			vim.cmd("botright vertical sbuffer " .. s.buf)
		else
			vim.api.nvim_set_current_win(win)
		end
	else
		if vim.fn.executable(opts.cmd[1]) ~= 1 then
			return nil, "Executable not found: " .. opts.cmd[1]
		end
		vim.cmd("botright vnew")
		s = { buf = vim.api.nvim_get_current_buf() }
		local ok, job = pcall(vim.fn.jobstart, opts.cmd, {
			cwd = root,
			term = true,
			on_exit = function()
				if sessions[root] == s then
					sessions[root] = nil
				end
			end,
		})
		if not ok or job <= 0 then
			vim.cmd.close()
			return nil, "Could not launch DSH: " .. tostring(job)
		end
		s.job = job
		s.pid = vim.fn.jobpid(job)
		sessions[root] = s
		vim.bo[s.buf].bufhidden = "hide"
		vim.b[s.buf].dsh_root = root
	end
	vim.cmd.startinsert()
	return s
end

function M.open()
	local _, err = focus(project())
	if err then
		vim.notify(err, vim.log.levels.ERROR)
	end
end

function M.ask()
	local root = project()
	local text, err = M.context(root)
	if not text then
		return vim.notify(err, vim.log.levels.WARN)
	end
	local s, launch_err = focus(root)
	if not s then
		return vim.notify(launch_err, vim.log.levels.ERROR)
	end
	if s.sending then
		return vim.notify("DSH: previous context is still being delivered", vim.log.levels.WARN)
	end
	s.sending = true
	require("dsh_nvim.transport").send({
		root = root,
		pid = s.pid,
		inject_dir = opts.inject_dir,
		timeout_ms = opts.timeout_ms,
	}, text .. "\n", function(send_err)
		s.sending = false
		if send_err then
			vim.notify("DSH: " .. send_err, vim.log.levels.ERROR)
		end
	end)
end

function M.setup(config)
	opts = vim.tbl_extend("force", opts, config or {})
	vim.api.nvim_create_user_command("DshOpen", M.open, { desc = "Open project DSH session" })
	vim.api.nvim_create_user_command("DshAsk", M.ask, { desc = "Append current line and diagnostics to DSH" })
end

return M
