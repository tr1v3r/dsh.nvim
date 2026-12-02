-- Opt-in: real DSH host and model selection, synthetic response only.
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.env.DSH_NVIM_PROBE = "1"
local done, failure, result
local stop = require("dsh_nvim.backend").request("Synthetic probe, no provider call", function(err, answer)
	failure, result, done = err, answer, true
end)
if not vim.wait(20000, function() return done end) then
	if stop then stop() end
	error("DSH model host never completed its no-model probe")
end
assert(not failure, failure)
assert(require("dsh_nvim.proposal").validate("explain", result) == "probe")
print("Real tool-free DSH model host started and returned a synthetic response")
