local M = {}
local uv = vim.uv

-- TUI 0.20.2 registers channel.cwd (not a "workspace" key). Canonicalize
-- existing directories so symlink aliases match, but never match ancestors.
local function realpath(path)
	if type(path) ~= "string" or path == "" or path:find("\0", 1, true) then
		return nil
	end
	return uv.fs_realpath(path)
end

local function discover(file, pid, root)
	local f = io.open(file, "rb")
	if not f then
		return nil
	end
	local data = f:read("*a")
	f:close()
	local ok, rows = pcall(vim.json.decode, data)
	if not ok or type(rows) ~= "table" then
		return nil -- DSH rewrites the file in place; a partial read is retryable.
	end
	local match
	for _, row in ipairs(rows) do
		if type(row) == "table" and row.pid == pid and realpath(row.cwd) == root then
			if type(row.socketPath) == "string" and row.socketPath ~= "" and not row.socketPath:find("\0", 1, true) then
				if match then
					return nil, "Ambiguous DSH sessions for this PID and root"
				end
				match = row.socketPath
			end
		end
	end
	return match
end

-- Callback runs once on the main loop. Success means written, not acknowledged:
-- the TUI does not reply. Never replay a write, even if its outcome is unknown.
function M.send(opts, text, callback)
	local reply = vim.schedule_wrap(callback)
	local root = realpath(opts.root)
	local pid = opts.pid
	local timeout = opts.timeout_ms or 2000
	if not root or type(pid) ~= "number" or pid <= 0 or pid % 1 ~= 0 then
		return reply("Expected an existing project root and positive DSH PID")
	end
	if type(timeout) ~= "number" or timeout <= 0 or timeout % 1 ~= 0 or type(text) ~= "string" then
		return reply("Expected a positive timeout_ms and prompt text")
	end
	local dir = opts.inject_dir or (uv.os_homedir() .. "/.dsh-tui/inject")
	local file = dir .. "/servers.json"
	local ok, json = pcall(vim.json.encode, { type = "prompt.append", text = text })
	if not ok then
		return reply("Could not encode draft text")
	end
	local frame = json .. "\n"
	local timer, timer_err = uv.new_timer()
	if not timer then
		return reply(timer_err)
	end
	local pipe, done, writing, last_error
	local deadline = uv.hrtime() + timeout * 1e6
	local function close_pipe()
		if pipe then
			pipe:close()
			pipe = nil
		end
	end
	local function finish(err)
		if done then
			return
		end
		done = true
		timer:stop()
		timer:close()
		close_pipe()
		reply(err)
	end
	local function tick()
		if done then
			return
		end
		if opts.is_live and not opts.is_live() then
			return finish(writing and "DSH exited during write; delivery unknown" or "DSH session has exited")
		end
		if uv.hrtime() >= deadline then
			return finish(writing and "DSH write timed out; delivery unknown" or last_error or "No matching DSH session")
		end
		if pipe then
			return -- already connecting or writing
		end
		local path, err = discover(file, pid, root)
		if not path then
			if err then
				finish(err)
			end
			return
		end
		pipe, err = uv.new_pipe(false)
		if not pipe then
			return finish(err)
		end
		local function on_connect(connect_err)
			if done then
				return
			end
			if connect_err then
				last_error = "DSH socket connection failed: " .. connect_err
				return close_pipe() -- safe to retry: no write attempted
			end
			if opts.is_live and not opts.is_live() then
				return finish("DSH session has exited")
			end
			writing = true
			local req, write_err = pipe:write(frame, finish)
			if not req then
				finish(write_err)
			end
		end
		local req, connect_err = pipe:connect(path, on_connect)
		if not req then
			on_connect(connect_err)
		end
	end
	timer:start(0, math.min(50, timeout), tick)
end

return M
