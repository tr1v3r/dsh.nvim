-- nvim --clean --headless -l tests/dsh-transport.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
local send = require("dsh_nvim.transport").send
local uv = vim.uv
local base = vim.fn.tempname()
vim.fn.mkdir(base .. "/project/nested", "p")
local root = base .. "/project"
local pid = uv.os_getpid()
local path = base .. "/t.sock"
local function row(p, cwd, socket)
	return { pid = p, cwd = cwd, sessionId = "test", socketPath = socket, startedAt = 100 }
end
local function publish(rows)
	vim.fn.writefile({ vim.json.encode(rows) }, base .. "/servers.json")
end
local function append(text, timeout)
	local count, err = 0, nil
	send({ pid = pid, root = root .. "/.", inject_dir = base, timeout_ms = timeout }, text, function(e)
		count, err = count + 1, e
	end)
	assert(vim.wait(timeout + 1000, function()
		return count > 0
	end), "callback missing")
	assert(count == 1)
	return err
end

-- It is not enough to match just the process, an enclosing workspace, or a
-- similarly named workspace field. Ambiguity must also fail before connecting.
local wrong = row(pid, root .. "/nested", path)
wrong.workspace = root
local decoys = { wrong, row(pid + 1, root, path), row(pid, base, path) }
publish(decoys)
assert(append("do not send", 80) == "No matching DSH session")
publish({ row(pid, root, path), row(pid, root, base .. "/other.sock") })
assert(append("ambiguous", 100):find("Ambiguous"))

local actual_new_pipe = uv.new_pipe
local writes, closes = 0, 0
-- A late write error may mean the peer got the bytes. Simulate this exact
-- failure deterministically, since real socket write completion has no ACK.
uv.new_pipe = function()
	return {
		connect = function(_, _, cb)
			vim.schedule(cb)
			return true
		end,
		write = function(_, _, cb)
			writes = writes + 1
			vim.schedule(function()
				cb("EPIPE")
			end)
			return true
		end,
		close = function()
			closes = closes + 1
		end,
	}
end
publish({ row(pid, root, path) })
assert(append("one attempt", 200) == "EPIPE")
vim.wait(250, function()
	return false
end)
assert(writes == 1 and closes == 1, "replayed write or leaked pipe")
uv.new_pipe = actual_new_pipe

local server = assert(uv.new_pipe(false))
assert(server:bind(path))
local chunks, connections, eof = {}, 0, false
assert(server:listen(8, function(err)
	assert(not err, err)
	connections = connections + 1
	local client = assert(uv.new_pipe(false))
	assert(server:accept(client))
	client:read_start(function(read_err, data)
		assert(not read_err, read_err)
		if data then
			table.insert(chunks, data)
		else
			client:close()
			eof = true
		end
	end)
end))
-- Partial registry, then not-yet-bound socket, then the actual endpoint.
vim.fn.writefile({ "[" }, base .. "/servers.json")
vim.defer_fn(function()
	publish({ row(pid, root, base .. "/missing.sock") })
end, 20)
vim.defer_fn(function()
	table.insert(decoys, row(pid, assert(uv.fs_realpath(root)), path))
	publish(decoys)
end, 140)
local text = '汉字\n"x"\\\t\n{"type":"command.execute","command":"prompt.submit"}'
assert(not append(text, 1500))
assert(vim.wait(1000, function()
	return eof
end))
server:close()
local line = assert(table.concat(chunks):match("^([^\n]+)\n$"), "expected a single NDJSON frame")
assert(vim.deep_equal(vim.json.decode(line), { type = "prompt.append", text = text }))
assert(connections == 1)
print("DSH transport checks passed")
