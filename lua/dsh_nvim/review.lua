local M = {}
local api = vim.api
local limit = 65536

local function warn(msg)
	vim.notify("DSH: " .. msg, vim.log.levels.WARN)
end

local function current(ctx)
	local b = ctx.buf
	return type(b) == "number" and b > 0 and api.nvim_buf_is_valid(b) and api.nvim_buf_is_loaded(b)
		and (ctx.file == nil or api.nvim_buf_get_name(b) == ctx.file)
		and vim.bo[b].buftype == "" and api.nvim_buf_get_changedtick(b) == ctx.changedtick
		and type(ctx.first) == "number" and ctx.first % 1 == 0 and ctx.first >= 1
		and type(ctx.last) == "number" and ctx.last % 1 == 0 and ctx.first <= ctx.last
		and ctx.last <= api.nvim_buf_line_count(b)
end

local function close(win)
	if api.nvim_win_is_valid(win) then api.nvim_win_close(win, true) end
end

local function popup(title, lines, ft)
	local b = api.nvim_create_buf(false, true)
	vim.bo[b].bufhidden = "wipe"
	vim.bo[b].swapfile = false
	vim.bo[b].modeline = false
	api.nvim_buf_set_lines(b, 0, -1, false, lines)
	vim.bo[b].modifiable = false
	local win = api.nvim_open_win(b, true, {
		relative = "editor", border = "rounded", style = "minimal", title = " " .. title .. " ",
		row = 1, col = 1, width = math.max(1, math.min(vim.o.columns - 4, 100)),
		height = math.max(1, math.min(vim.o.lines - 6, #lines)),
	})
	if ft then vim.bo[b].filetype = ft end
	vim.wo[win].wrap = true
	return b, win
end

local pending = {}

function M.open_result()
	local open = table.remove(pending, 1)
	if open then return open() end
	warn("No queued result.")
end

local function copy(target, source, first, last, prefix)
	for i = first, last do target[#target + 1] = prefix and prefix .. source[i] or source[i] end
end

local function review_view(ctx, instruction, kind, original, value)
	if not current(ctx) then return warn("Discarded stale result: source changed.") end
	local edit = kind == "edit"
	local lines = { (ctx.label or ("Lines %d–%d"):format(ctx.first, ctx.last)),
		edit and "x: toggle hunk   a: apply checked   q: reject   gC: draft" or "q: close   gC: copy to DSH draft", "" }
	local hunks, answer = {}, value
	if edit then
		local before = table.concat(original, "\n") .. "\n"
		local after = #value == 0 and "" or table.concat(value, "\n") .. "\n"
		answer = vim.text.diff(before, after, { result_type = "unified", ctxlen = 3 })
		for _, span in ipairs(vim.text.diff(before, after, { result_type = "indices" })) do
			local old, removed, new, added = unpack(span)
			-- xdiff reports the preceding position for an empty interval.
			if removed == 0 then old = old + 1 end
			if added == 0 then new = new + 1 end
			local h = { row = #lines + 1, old = old, removed = removed, new = new, added = added, checked = true }
			hunks[#hunks + 1] = h
			h.title = ("@@ source L%d: -%d +%d @@"):format(ctx.first + old - 1, removed, added)
			lines[#lines + 1] = "[x] " .. h.title
			copy(lines, original, old, old + removed - 1, "-")
			copy(lines, value, new, new + added - 1, "+")
		end
	else
		vim.list_extend(lines, vim.split(answer, "\n", { plain = true }))
	end
	local b, win = popup(edit and "DSH · review" or "DSH · answer", lines, edit and "diff" or nil)
	local function map(key, fn) vim.keymap.set("n", key, fn, { buffer = b, nowait = true, silent = true }) end
	map("q", function() close(win) end)
	map("<Esc>", function() close(win) end)
	if edit then
		api.nvim_win_set_cursor(win, { hunks[1].row, 0 })
		map("x", function()
			local row = api.nvim_win_get_cursor(win)[1]
			for i = #hunks, 1, -1 do
				local h = hunks[i]
				if row >= h.row then
					h.checked = not h.checked
					vim.bo[b].modifiable = true
					api.nvim_buf_set_lines(b, h.row - 1, h.row, true, { (h.checked and "[x] " or "[ ] ") .. h.title })
					vim.bo[b].modifiable = false
					break
				end
			end
		end)
		map("a", function()
			if not current(ctx) or not vim.bo[ctx.buf].modifiable or vim.bo[ctx.buf].readonly then
				close(win)
				return warn("Not applied: source changed or is read-only.")
			end
			local result, start, selected = {}, 1, false
			for _, h in ipairs(hunks) do
				if h.checked then
					copy(result, original, start, h.old - 1)
					copy(result, value, h.new, h.new + h.added - 1)
					start, selected = h.old + h.removed, true
				end
			end
			if selected then
				copy(result, original, start, #original)
				api.nvim_buf_set_lines(ctx.buf, ctx.first - 1, ctx.last, true, result)
			end
			close(win)
		end)
	end
	map("gC", function()
		local message = table.concat({ ctx.text, instruction, answer }, "\n\n")
		if #message > limit then return warn("Handoff exceeds 64 KiB; narrow the selection.") end
		require("dsh_nvim.session").deliver(ctx.root, message, function(send_err)
			if send_err then return warn(send_err) end
			vim.notify("DSH: copied to chat draft (not submitted).")
		end)
	end)
end

function M.request(ctx, instruction, kind)
	if type(ctx) ~= "table" or not current(ctx) then return warn("Source changed; reopen the prompt.") end
	if kind ~= "edit" and kind ~= "explain" then return warn("Unknown proposal kind.") end
	if type(instruction) ~= "string" or vim.trim(instruction) == "" or #instruction > 8192 then
		return warn("Provide a nonempty instruction (8 KiB maximum).")
	end
	ctx = vim.deepcopy(ctx)
	local original = api.nvim_buf_get_lines(ctx.buf, ctx.first - 1, ctx.last, true)
	local before = table.concat(original, "\n")
	if #before > limit or type(ctx.text) ~= "string" or #ctx.text > limit then return warn("Context too large or missing.") end
	if kind == "edit" and ctx.excerpt ~= before then return warn("Selection must match the full source lines.") end
	local completed = false
	require("dsh_nvim.proposal").request(ctx, instruction, kind, function(err, raw)
		if completed then return end
		completed = true
		if err then return warn(err) end
		local value, why = require("dsh_nvim.proposal").validate(kind, raw)
		if not value then return warn(why) end
		if not current(ctx) then return warn("Discarded stale result: source changed.") end
		if kind == "edit" and vim.deep_equal(original, value) then return warn("No changes proposed.") end
		local function open() review_view(ctx, instruction, kind, original, value) end
		if api.nvim_get_current_buf() == ctx.buf and api.nvim_get_mode().mode == "n" then return open() end
		if #pending == 16 then table.remove(pending, 1) end
		pending[#pending + 1] = open
		vim.notify("DSH: result ready; use :DshResult to review.")
	end)
end

return M
