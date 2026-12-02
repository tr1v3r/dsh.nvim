-- One-shot, tool-free DSH model call. Never feed a prompt to an unverified
-- headless stdin reader; the plugin host must announce itself first.
local M = {}
local executable = "dsh"
local patch = vim.fs.joinpath(vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)))), "host", "review.patch.yml")
function M.setup(opts)
	executable = opts.executable or "dsh"
end

function M.request(prompt, callback)
	local job, timer, done, ready, result, failure
	local pending, seen = "", 0
	local function settle(err, answer)
		if done then return end
		done = true
		if timer then timer:stop(); timer:close() end
		vim.schedule(function() callback(err, answer) end)
	end
	local function abort(err)
		settle(err)
		if job and job > 0 then pcall(vim.fn.jobstop, job) end
	end
	local function line(s)
		if done or s == "" then return end
		local ok, frame = pcall(vim.json.decode, s)
		if not ok or type(frame) ~= "table" then return end -- launcher diagnostics
		if frame.type == "ready" and not ready then
			ready = true
			local wrote, n = pcall(vim.fn.chansend, job, prompt)
			if not wrote or n == 0 then return abort("DSH input pipe closed") end
			pcall(vim.fn.chanclose, job, "stdin")
		elseif frame.type == "answer" and ready and type(frame.text) == "string" then
			result = frame.text
		elseif frame.type == "error" then
			failure = tostring(frame.message or "Model request failed"):sub(1, 600)
		end
	end
	if not vim.uv.fs_stat(patch) then return settle("Missing DSH review overlay; reinstall dsh.nvim") end
	local ok
	ok, job = pcall(vim.fn.jobstart, { executable, "--profile", "headless", "--patch", patch }, {
		cwd = vim.fs.dirname(patch), -- don't boot from a project-controlled cwd or .env
		on_stdout = function(_, chunks)
			if done then return end
			for i, part in ipairs(chunks) do
				if i > 1 then line(pending); pending = "" end
				seen = seen + #part
				if seen > 1024 * 1024 then return abort("DSH output limit exceeded") end
				pending = pending .. part
			end
		end,
		on_stderr = function() end, -- never surface provider secrets or source in logs
		on_exit = function(_, code)
			if done then return end
			line(pending)
			if failure then return settle(failure) end
			if code == 0 and result then return settle(nil, result) end
			settle(ready and "DSH model request ended without an answer" or "Could not start the DSH review host; check the headless profile and plugin version")
		end,
	})
	if not ok or type(job) ~= "number" or job <= 0 then
		job = nil
		return settle("Could not start DSH: check executable and PATH")
	end
	timer = vim.uv.new_timer()
	timer:start(180000, 0, vim.schedule_wrap(function() if not done then abort("DSH request timed out") end end))
	return function() if not done then abort("DSH request cancelled") end end
end

return M
