return function(root)
	local file = vim.api.nvim_buf_get_name(0)
	if vim.bo.buftype ~= "" or file == "" then
		return nil, "Open a named file to attach context."
	end
	local mode = vim.fn.mode()
	local row = vim.fn.line(".")
	local first, last = row, row
	local lines
	if mode == "v" or mode == "V" or mode == "\22" then
		local anchor = vim.fn.line("v")
		first, last = math.min(row, anchor), math.max(row, anchor)
		lines = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), {
			type = mode,
			exclusive = vim.o.selection == "exclusive",
		})
	else
		lines = { vim.api.nvim_get_current_line() }
	end
	local label = vim.fs.relpath(root, file) or file
	local out = { ("%s:%d-%d%s"):format(label, first, last, vim.bo.modified and " (unsaved buffer)" or "") }
	vim.list_extend(out, lines)
	for _, d in ipairs(vim.diagnostic.get(0)) do
		if d.lnum < last and (d.end_lnum or d.lnum) >= first - 1 then
			out[#out + 1] = ("Diagnostic L%d: %s"):format(d.lnum + 1, d.message)
		end
	end
	-- Strip control bytes before rendering in the prompt.
	local text = table.concat(out, "\n"):gsub("[%z\1-\8\11-\31\127]", " ")
	if #text > 32768 then
		return nil, "Context exceeds 32 KiB; select a smaller region."
	end
	return text
end
