local M = {}
local api, lsp = vim.api, vim.lsp
local method = "textDocument/codeAction"

-- getregionpos normalizes direction, 'selection', and multibyte endpoints.
-- Columns are inclusive byte positions; LSP uses exclusive character offsets.
local function selection()
	local mode = vim.fn.mode()
	local cursor = api.nvim_win_get_cursor(0)
	if mode ~= "v" and mode ~= "V" and mode ~= "\22" then
		return { cursor[1], cursor[2] }, { cursor[1], cursor[2] }
	end
	local region = vim.fn.getregionpos(vim.fn.getpos("v"), vim.fn.getpos("."), {
		type = mode,
		exclusive = vim.o.selection == "exclusive",
		eol = true,
	})
	if #region == 0 or (mode == "\22" and #region > 1) then
		return -- A rectangle cannot be represented by one LSP Range.
	end
	local a, b = region[1][1], region[#region][2]
	local finish = { b[2], b[3] }
	local line_len = #api.nvim_buf_get_lines(0, b[2] - 1, b[2], true)[1]
	if finish[2] > line_len then
		if b[2] < api.nvim_buf_line_count(0) then
			finish = { b[2] + 1, 0 }
		else
			finish[2] = line_len
		end
	end
	return { a[2], math.max(a[3] - 1, 0) }, finish
end

local function position(buf, mark, encoding)
	local line = api.nvim_buf_get_lines(buf, mark[1] - 1, mark[1], true)[1]
	return { line = mark[1] - 1, character = vim.str_utfindex(line, encoding, mark[2], false) }
end

local function before(a, b)
	return a.line < b.line or (a.line == b.line and a.character < b.character)
end

local function overlaps(a, b)
	if vim.deep_equal(a.start, a["end"]) then
		return not before(a.start, b.start) and (before(a.start, b["end"]) or vim.deep_equal(a.start, b.start))
	elseif vim.deep_equal(b.start, b["end"]) then
		return not before(b.start, a.start) and before(b.start, a["end"])
	end
	return before(a.start, b["end"]) and before(b.start, a["end"])
end

local function diagnostics(client, buf, range)
	local namespaces = { [lsp.diagnostic.get_namespace(client.id)] = true }
	local function pull(cap)
		namespaces[lsp.diagnostic.get_namespace(client.id, true, cap.identifier)] = true
	end
	-- Same enumeration as buf.code_action: dynamic pull registrations can have
	-- independent namespaces. Older runtimes expose only the static provider.
	if client._provider_foreach then
		client:_provider_foreach("textDocument/diagnostic", pull)
	elseif type(client.server_capabilities.diagnosticProvider) == "table" then
		pull(client.server_capabilities.diagnosticProvider)
	end
	local result = {}
	for ns in pairs(namespaces) do
		for _, d in ipairs(vim.diagnostic.get(buf, { namespace = ns })) do
			local raw = d.user_data and d.user_data.lsp
			if raw and raw.range and overlaps(range, raw.range) then
				result[#result + 1] = raw
			end
		end
	end
	return result
end

local function run(item, valid)
	local client = lsp.get_client_by_id(item.ctx.client_id)
	local buf, action = item.ctx.bufnr, item.action
	local function apply(a)
		if not valid() or not client or not client.attached_buffers[buf] or not a then
			return
		end
		if a.disabled then
			return vim.notify(a.disabled.reason, vim.log.levels.WARN)
		end
		if a.edit then
			lsp.util.apply_workspace_edit(a.edit, client.offset_encoding)
		end
		if a.command then
			client:exec_cmd(type(a.command) == "string" and a or a.command, item.ctx)
		end
	end
	if not client or not client.attached_buffers[buf] then
		return vim.notify("LSP client detached; run code actions again", vim.log.levels.WARN)
	end
	if action.disabled or type(action.command) == "string" or (action.edit and action.command)
		or not client:supports_method("codeAction/resolve", buf) then
		return apply(action)
	end
	client:request("codeAction/resolve", action, function(err, resolved)
		if err and not (action.edit or action.command) then
			return vim.notify(err.message, vim.log.levels.WARN)
		end
		apply(err and action or resolved)
	end, buf)
end

-- Call synchronously from the normal/visual mapping, before changing mode.
function M.open(ctx, dispatch)
	local buf = ctx.buf
	if buf ~= api.nvim_get_current_buf() or not api.nvim_buf_is_loaded(buf) then
		return
	end
	local tick, name = api.nvim_buf_get_changedtick(buf), api.nvim_buf_get_name(buf)
	local function valid()
		if api.nvim_buf_is_loaded(buf) and api.nvim_buf_get_changedtick(buf) == tick and api.nvim_buf_get_name(buf) == name then
			return true
		end
		vim.notify("Source buffer changed; run code actions again", vim.log.levels.WARN)
		return false
	end
	local function show(results)
		if not valid() then
			return
		end
		local items = {}
		for id, result in pairs(results) do
			local client = lsp.get_client_by_id(id)
			if client and type(result.result) == "table" then
				for _, action in ipairs(result.result) do
					local title = action.title:gsub("[\r\n]+", " ")
					local label = ("%s [%s]%s"):format(title, client.name, action.disabled and " (disabled)" or "")
					items[#items + 1] = { label = label, action = action, ctx = result.context }
				end
			end
		end
		table.sort(items, function(a, b) return a.label < b.label end)
		if ctx.has_diagnostics then
			items[#items + 1] = { label = "DSH: Explain diagnostics…", kind = "explain" }
		end
		if ctx.visual or ctx.has_diagnostics then
			items[#items + 1] = { label = ctx.visual and "DSH: Edit selection…" or "DSH: Suggest a fix…", kind = "edit" }
		end
		items[#items + 1] = { label = "DSH: Ask about this code…", kind = "chat" }
		vim.ui.select(items, {
			prompt = "Code actions:", kind = "dsh_actions", format_item = function(item) return item.label end,
		}, function(item)
			if not item or not valid() then return end
			if item.kind then dispatch(item.kind) else run(item, valid) end
		end)
	end
	local first, last = selection()
	if not first or #lsp.get_clients({ bufnr = buf, method = method }) == 0 then
		return show({})
	end
	-- 0.12 has no additional-provider option for vim.lsp.buf.code_action.
	-- Share its request aggregation, workspace-edit and command implementations;
	-- never intercept vim.ui.select globally, even temporarily.
	lsp.buf_request_all(buf, method, function(client)
		local range = { start = position(buf, first, client.offset_encoding), ["end"] = position(buf, last, client.offset_encoding) }
		return {
			textDocument = { uri = vim.uri_from_bufnr(buf) }, range = range,
			context = { triggerKind = lsp.protocol.CodeActionTriggerKind.Invoked, diagnostics = diagnostics(client, buf, range) },
		}
	end, show)
end

return M
