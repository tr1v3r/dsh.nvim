vim.opt.runtimepath:prepend(vim.fn.getcwd())
local backend = require("dsh_nvim.backend")
local run, sent, closed
local original = { vim.fn.jobstart, vim.fn.chansend, vim.fn.chanclose }
vim.fn.jobstart = function(cmd, opts)
	assert(cmd[2] == "--profile" and cmd[3] == "headless" and cmd[4] == "--patch")
	assert(vim.uv.fs_stat(cmd[5]) and opts.cwd == vim.fs.dirname(cmd[5]))
	run = opts
	return 42
end
vim.fn.chansend = function(_, data) sent = data; return 1 end
vim.fn.chanclose = function(_, stream) closed = stream end
local answer, failure
local function start()
	sent, closed, answer, failure = nil, nil, nil, nil
	backend.request("private prompt", function(err, value) failure, answer = err, value end)
	assert(not sent and not closed)
end
start()
run.on_stdout(42, { "unrelated output", "" })
run.on_exit(42, 0)
assert(vim.wait(500, function() return failure ~= nil end) and not sent and not answer)
start()
run.on_stdout(42, { '{"type":"rea' })
assert(not sent)
run.on_stdout(42, { 'dy"}', '' })
assert(sent == "private prompt" and closed == "stdin")
run.on_stdout(42, { '{"type":"answer","text":"ok"}', '' })
run.on_exit(42, 0)
assert(vim.wait(500, function() return answer ~= nil end) and answer == "ok" and not failure)
start()
run.on_stdout(42, { '{"type":"error","message":"NO_ADAPTER"}', '' })
run.on_exit(42, 1)
assert(vim.wait(500, function() return failure ~= nil end) and failure == "NO_ADAPTER" and not sent)
vim.fn.jobstart, vim.fn.chansend, vim.fn.chanclose = unpack(original)
print("DSH subprocess handshake, partial frames and fail-closed checks passed")
