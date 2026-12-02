local M = {}
local api = vim.api

-- A private scratch buffer, never a terminal. Do not send on InsertLeave or
-- BufLeave: closing the window, switching tabs, etc. must not submit a prompt.
function M.open(ctx, kind, submit, initial, draft)
	local title = ({ chat = "Ask", edit = "Suggest edit (whole lines)", explain = "Explain" })[kind]
	local width = math.min(76, vim.o.columns - 4)
	local height = math.min(5, vim.o.lines - vim.o.cmdheight - 4)
	if width < 16 or height < 1 then
		return vim.notify("DSH: screen too small for prompt", vim.log.levels.WARN)
	end
	local buf = api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].swapfile = false
	vim.bo[buf].undolevels = -1
	local seed = initial or ({ chat = "", edit = "Suggest a minimal fix.", explain = "Explain this diagnostic or code." })[kind]
	api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(seed, "\n", { plain = true }))
	local win = api.nvim_open_win(buf, true, {
		relative = "cursor", row = 1, col = 0, width = width, height = height,
		style = "minimal", border = "rounded", title = " " .. title .. " · " .. vim.fn.strtrans(ctx.label) .. " ",
		footer = draft and " Ctrl-S run · Ctrl-G append to TUI draft · Esc cancel " or " Ctrl-S run · Esc cancel ",
	})
	vim.wo[win].wrap = true
	vim.wo[win].winfixbuf = true
	local function close()
		vim.cmd.stopinsert()
		if api.nvim_win_is_valid(win) then api.nvim_win_close(win, true) end
	end
	local function confirm(deliver)
		local text = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
		if vim.trim(text) == "" then return vim.notify("DSH: enter a prompt", vim.log.levels.INFO) end
		if #text > 8192 then return vim.notify("DSH: prompt exceeds 8 KiB", vim.log.levels.WARN) end
		close()
		deliver(text)
	end
	vim.keymap.set({ "i", "n" }, "<C-s>", function() confirm(submit) end, { buffer = buf, desc = "Run DSH prompt" })
	if draft then
		vim.keymap.set({ "i", "n" }, "<C-g>", function() confirm(draft) end, { buffer = buf, desc = "Append to TUI draft without sending" })
	end
	vim.keymap.set({ "i", "n" }, "<Esc>", close, { buffer = buf, desc = "Cancel DSH prompt" })
	vim.cmd("startinsert!")
	return buf, win
end

return M
