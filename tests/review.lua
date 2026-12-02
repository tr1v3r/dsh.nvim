-- nvim --clean --headless -l tests/review.lua (from plugin root)
vim.opt.rtp:prepend(vim.fn.getcwd())
local api = vim.api
local review = require("dsh_nvim.review")
local validate = require("dsh_nvim.proposal").validate
local source = api.nvim_get_current_buf()
api.nvim_buf_set_lines(source, 0, -1, false, { "preserve A", "edit B", "edit C", "preserve D" })
local function lines() return api.nvim_buf_get_lines(source, 0, -1, true) end
local function ctx()
	return { buf = source, changedtick = api.nvim_buf_get_changedtick(source), first = 2, last = 3,
		excerpt = table.concat(api.nvim_buf_get_lines(source, 1, 3, true), "\n"), text = "synthetic context", root = "/fixture" }
end
local called, reply, handoff, warning = 0, nil, nil, nil
vim.notify = function(msg) warning = msg end
package.loaded["dsh_nvim.backend"] = { request = function(prompt, cb)
	assert(prompt:find("synthetic context", 1, true))
	called = called + 1
	reply = cb
end }
package.loaded["dsh_nvim.session"] = { deliver = function(root, text, cb)
	assert(root == "/fixture")
	handoff = text
	cb(nil)
end }
local function request(kind, raw)
	review.request(ctx(), "my instruction", kind)
	reply(nil, raw)
	assert(vim.wait(1000, function() return api.nvim_get_current_buf() ~= source end))
end
local function key(k)
	local cb = vim.fn.maparg(k, "n", false, true).callback
	assert(type(cb) == "function", k)
	cb()
end
for _,raw in ipairs({ "{}", '```json\n{"lines":[]}\n```', '{"lines":{},"path":"X"}',
	'{"lines":{}}', '{"lines":[null]}', '{"lines":["x\\ny"]}', '{"lines":["\\u001b"]}',
	'{"lines":["ok"],"command":"x"}', string.rep("x", 65537) }) do
	assert(not validate("edit", raw), raw)
end
assert(not validate("explain", '{"answer":""}'))
assert(validate("edit", '{"lines":[]}'))
local init = lines()
request("edit", '{"lines":["NEW B", "NEW C"]}')
assert(vim.deep_equal(lines(), init) and not vim.bo.modifiable)
local display = table.concat(api.nvim_buf_get_lines(0, 0, -1, true), "\n")
assert(display:find("-edit B", 1, true) and display:find("+NEW C", 1, true))
assert(not handoff)
key("q")
assert(vim.deep_equal(lines(), init) and api.nvim_get_current_buf() == source)
request("edit", '{"lines":["replace both"]}')
key("a")
assert(vim.deep_equal(lines(), { "preserve A", "replace both", "preserve D" }))
api.nvim_buf_set_lines(source, 0, -1, false, init)
request("edit", '{"lines":[]}')
api.nvim_buf_set_lines(source, 0, 1, false, { "new unrelated edit" })
key("a")
assert(lines()[2] == "edit B" and warning:find("Not applied", 1, true))
review.request(ctx(), "my instruction", "edit")
api.nvim_buf_set_lines(source, 0, 1, false, { "changed while waiting" })
reply(nil, '{"lines":[]}')
assert(vim.wait(500, function() return warning:find("stale", 1, true) end))
assert(api.nvim_get_current_buf() == source)
request("explain", '{"answer":"the answer"}')
assert(vim.fn.maparg("a", "n") == "")
key("gC")
assert(handoff:find("the answer", 1, true) and handoff:find("my instruction", 1, true))
key("q")
review.request(ctx(), "my instruction", "edit")
reply("synthetic backend error")
assert(vim.wait(500, function() return warning:find("synthetic backend error",1,true) end))
assert(api.nvim_get_current_buf() == source and lines()[2] == "edit B")
assert(called == 6)
-- Returning after a buffer switch or in Insert mode must not intercept typing.
local other = api.nvim_create_buf(true, false)
review.request(ctx(), "my instruction", "explain")
api.nvim_set_current_buf(other)
reply(nil, '{"answer":"queued"}')
assert(vim.wait(500, function() return warning:find(":DshResult", 1, true) end))
assert(api.nvim_get_current_buf() == other)
review.open_result()
assert(api.nvim_get_current_buf() ~= other)
key("q")
assert(api.nvim_get_current_buf() == other)
api.nvim_set_current_buf(source)
local get_mode = api.nvim_get_mode
api.nvim_get_mode = function() return { mode = "i" } end
warning = ""
review.request(ctx(), "my instruction", "explain")
reply(nil, '{"answer":"queued while typing"}')
assert(vim.wait(500, function() return warning:find(":DshResult", 1, true) end))
api.nvim_get_mode = get_mode
assert(api.nvim_get_current_buf() == source)
review.open_result()
key("q")

-- A buffer rename need not change the tick; the captured path is a separate guard.
local captured = ctx()
captured.file = api.nvim_buf_get_name(source)
review.request(captured, "my instruction", "edit")
reply(nil, '{"lines":[]}')
assert(vim.wait(500, function() return api.nvim_get_current_buf() ~= source end))
api.nvim_buf_set_name(source, "renamed-synthetic-buffer")
key("a")
assert(warning:find("Not applied", 1, true) and lines()[2] == "edit B")

-- Keep insertion at beginning and end; reject middle deletion. All decisions
-- are staged until a single source buffer operation and checked against one tick.
local base = { "outside", "keep A", "cut", "keep B", "end" }
api.nvim_buf_set_lines(source, 0, -1, false, base)
captured = ctx()
captured.last = 4
captured.excerpt = "keep A\ncut\nkeep B"
review.request(captured, "my instruction", "edit")
reply(nil, '{"lines":["lead","keep A","keep B","tail"]}')
assert(vim.wait(500, function() return api.nvim_get_current_buf() ~= source end))
local function locate(s)
	for i,l in ipairs(api.nvim_buf_get_lines(0, 0, -1, false)) do if l == s then return i end end
	error("missing line: " .. s)
end
api.nvim_win_set_cursor(0, { locate("-cut"), 0 })
key("x")
assert(vim.deep_equal(lines(), base))
key("a")
assert(vim.deep_equal(lines(), { "outside", "lead", "keep A", "cut", "keep B", "tail", "end" }))
print("DSH proposal and review checks passed")
