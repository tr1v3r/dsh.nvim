-- Run in plugin root: nvim --clean --headless -l tests/actions.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.o.swapfile = false
local api, lsp = vim.api, vim.lsp
local actions = require("dsh_nvim.actions")
local buf = api.nvim_get_current_buf()
api.nvim_buf_set_name(buf, vim.fn.tempname() .. ".lua")
api.nvim_buf_set_lines(buf, 0, -1, false, { "a汉🙂z", "next" })
local ctx = { buf = buf, first = 1, last = 1, has_diagnostics = true, visual = false }
local menu, picked
vim.ui.select = function(items, opts, choose)
	-- Pickers may reserve 'codeaction' for native LSP action/context pairs.
	assert(opts.kind ~= "codeaction")
	for _, item in ipairs(items) do assert(opts.format_item(item) == item.label) end
	menu = { items = items, choose = choose }
end
local function show()
	menu, picked = nil, nil
	actions.open(ctx, function(k) picked = k end)
	assert(vim.wait(1000, function() return menu ~= nil end), "no menu")
end
local function choose(label)
	for _, item in ipairs(menu.items) do
		if item.label:find(label, 1, true) then menu.choose(item); return end
	end
	error("Missing " .. label)
end
show()
assert(#menu.items == 3)
choose("Explain"); assert(picked == "explain")
ctx.has_diagnostics = false
show(); assert(#menu.items == 1)
choose("Ask"); assert(picked == "chat")

local params, resumes, executed, ids = {}, {}, {}, {}
local function attach(enc)
	local cmd = "actions.test." .. enc
	local id = assert(lsp.start({
		name = enc, root_dir = vim.fn.getcwd(),
		cmd = function(handlers)
			local closed = false
			return {
				request = function(method, p, cb)
					local result
					if method == "initialize" then
						result = { capabilities = { positionEncoding = enc, codeActionProvider = { resolveProvider = true } } }
					elseif method == "textDocument/codeAction" then
						params[enc] = p
						result = {
							{ title = "Raw", command = cmd },
							{ title = "Fix", kind = "quickfix", data = true },
							{ title = "Disabled", disabled = { reason = "Disabled for test" }, command = { command = cmd } },
						}
					elseif method == "codeAction/resolve" then
						resumes[enc] = function()
							local r = { line = 0, character = 1 }
							cb(nil, { title = "Fix", edit = { changes = { [vim.uri_from_bufnr(buf)] = {
								{ range = { start = r, ["end"] = r }, newText = "!" },
							} } }, command = { title = "Fix", command = cmd } })
						end
						return true, 7
					end
					vim.schedule(function() cb(nil, result) end)
					return true, 1
				end,
				notify = function() return true end,
				is_closing = function() return closed end,
				terminate = function() closed = true; handlers.on_exit(0, 0) end,
			}
		end,
		commands = { [cmd] = function(_, c)
			assert(c.bufnr == buf)
			executed[enc] = api.nvim_get_current_line()
		end },
	}, { bufnr = buf }))
	ids[#ids + 1] = id
	assert(vim.wait(1000, function() return lsp.get_client_by_id(id).initialized end))
	local ns = lsp.diagnostic.get_namespace(id)
	local raw = { message = enc, data = { source = enc }, range = {
		start = { line = 0, character = 1 }, ["end"] = { line = 0, character = enc == "utf-8" and 8 or 4 },
	} }
	vim.diagnostic.set(ns, buf, { { lnum = 0, col = 1, end_col = 8, message = enc, user_data = { lsp = raw } } })
end
attach("utf-8"); attach("utf-16")
ctx.has_diagnostics, ctx.visual = true, true
vim.cmd.normal({ args = { vim.keycode("<Esc>") .. "0llvh" }, bang = true })
show()
for enc, p in pairs(params) do
	assert(p.range.start.character == 1 and p.range["end"].character == (enc == "utf-8" and 8 or 4), vim.inspect(p.range))
	assert(#p.context.diagnostics == 1 and p.context.diagnostics[1].data.source == enc)
end
assert(params["utf-8"] and params["utf-16"] and #menu.items == 9)
choose("Edit selection"); assert(picked == "edit")
-- Exclusive ends, reversed above and forward below, must not bisect UTF-8.
vim.o.selection = "exclusive"
vim.cmd.normal({ args = { vim.keycode("<Esc>") .. "0lvl" }, bang = true })
show(); assert(params["utf-16"].range.start.character == 1 and params["utf-16"].range["end"].character == 2)
assert(params["utf-8"].range["end"].character == 4)
vim.o.selection = "inclusive"
-- Don't offer native edits for an enclosing span that wasn't selected.
vim.cmd.normal({ args = { vim.keycode("<Esc>") .. "0" .. vim.keycode("<C-v>") .. "j" }, bang = true })
show(); assert(#menu.items == 3)
vim.cmd.normal({ args = { vim.keycode("<Esc>") .. "gg0", }, bang = true })
ctx.visual = false
show()
choose("Disabled [utf-8]"); assert(not resumes["utf-8"] and not executed["utf-8"])
choose("Raw [utf-8]"); assert(executed["utf-8"] == "a汉🙂z")
choose("Fix [utf-16]"); assert(resumes["utf-16"]); resumes["utf-16"]()
assert(executed["utf-16"] == "a!汉🙂z", "workspace edit must be applied before command")
vim.cmd.normal({ args = { vim.keycode("<Esc>") .. "0" }, bang = true })
ctx.visual = false
show(); assert(vim.deep_equal(params["utf-16"].range.start, params["utf-16"].range["end"]))
assert(#params["utf-16"].context.diagnostics == 0)
choose("Fix [utf-8]"); assert(resumes["utf-8"])
api.nvim_buf_set_lines(buf, 0, 1, false, { "new source" })
resumes["utf-8"](); choose("Ask")
assert(api.nvim_get_current_line() == "new source" and not picked and executed["utf-8"] == "a汉🙂z")
for _, id in ipairs(ids) do lsp.get_client_by_id(id):stop(true) end
print("DSH combined action tests passed")
