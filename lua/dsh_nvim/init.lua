local M = {}
local context = require("dsh_nvim.context")
local session = require("dsh_nvim.session")

-- Public compatibility API: formatted, exact editor selection and diagnostics.
function M.context(root)
	local ctx, err = context.capture(root or context.root())
	return ctx and ctx.text, err
end

function M.open()
	local _, err = session.open(context.root())
	if err then vim.notify("DSH: " .. err, vim.log.levels.ERROR) end
end

local function append(ctx, input)
	session.deliver(ctx.root, ctx.text .. "\n\n" .. input, function(err)
		if err then return vim.notify("DSH: " .. err, vim.log.levels.ERROR) end
		vim.notify("DSH: wrote to the TUI draft, not submitted. Use :DshOpen to check it.")
	end)
end

local function compose(ctx, kind)
	require("dsh_nvim.composer").open(ctx, kind, function(input)
		if not vim.api.nvim_buf_is_valid(ctx.buf) or vim.api.nvim_buf_get_changedtick(ctx.buf) ~= ctx.changedtick then
			return vim.notify("DSH: source changed. Reopen the prompt to capture the current text.", vim.log.levels.WARN)
		end
		require("dsh_nvim.review").request(ctx, input, kind == "edit" and "edit" or "explain")
	end, nil, kind == "chat" and function(input) append(ctx, input) end or nil)
end

local function capture()
	local ctx, err = context.capture(context.root())
	if not ctx then vim.notify("DSH: " .. err, vim.log.levels.WARN) end
	return ctx
end

function M.ask()
	local ctx = capture()
	if ctx then compose(ctx, "chat") end
end

function M.edit()
	local ctx = capture()
	if ctx then compose(ctx, "edit") end
end

function M.code_action()
	local ctx = context.capture(context.root())
	if not ctx then return vim.lsp.buf.code_action() end
	require("dsh_nvim.actions").open(ctx, function(kind) compose(ctx, kind) end)
end

function M.setup(config)
	session.setup(config or {})
	require("dsh_nvim.backend").setup(config or {})
	vim.api.nvim_create_user_command("DshOpen", M.open, { desc = "Open project DSH chat" })
	vim.api.nvim_create_user_command("DshAsk", M.ask, { desc = "Ask from an editor prompt" })
	vim.api.nvim_create_user_command("DshResult", function() require("dsh_nvim.review").open_result() end, { desc = "Open a queued DSH result" })
	vim.api.nvim_create_user_command("DshEdit", M.edit, { desc = "Request a reviewable edit to the current line" })
	vim.api.nvim_create_user_command("DshCodeAction", M.code_action, { desc = "List LSP and DSH code actions" })
end

return M
