local M = {}

function M.root()
	local file = vim.api.nvim_buf_get_name(0)
	local path = vim.b.dsh_root or vim.fs.root(0, ".git") or (file ~= "" and vim.fs.dirname(file)) or vim.fn.getcwd()
	return vim.uv.fs_realpath(path) or path
end

function M.capture(root)
	local buf = vim.api.nvim_get_current_buf()
	local file = vim.api.nvim_buf_get_name(buf)
	if vim.bo[buf].buftype ~= "" or file == "" then
		return nil, "Open a named file to attach context."
	end
	local mode = vim.fn.mode()
	local visual = mode == "v" or mode == "V" or mode == "\22"
	-- During startup a populated window can still report cursor line zero.
	local row = math.max(1, math.min(vim.fn.line("."), vim.api.nvim_buf_line_count(buf)))
	local first, last = row, row
	if visual then
		local anchor = vim.fn.line("v")
		first, last = math.min(first, anchor), math.max(last, anchor)
	end
	-- Bound the full-line edit snapshot too, even for a one-character selection.
	if vim.api.nvim_buf_get_offset(buf, last) - vim.api.nvim_buf_get_offset(buf, first - 1) > 32768 then
		return nil, "Context exceeds 32 KiB; select a smaller region."
	end
	local full = vim.api.nvim_buf_get_lines(buf, first - 1, last, false)
	local selected = visual and vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), {
		type = mode,
		exclusive = vim.o.selection == "exclusive",
	}) or full
	local label = ("%s:%d-%d%s"):format(vim.fs.relpath(root, file) or file, first, last, vim.bo.modified and " (unsaved buffer)" or "")
	local out, diagnostics = { label }, {}
	vim.list_extend(out, selected)
	for _, d in ipairs(vim.diagnostic.get(buf)) do
		if d.lnum < last and (d.end_lnum or d.lnum) >= first - 1 then
			diagnostics[#diagnostics + 1] = d
			out[#out + 1] = ("Diagnostic L%d: %s"):format(d.lnum + 1, d.message)
		end
	end
	local text = table.concat(out, "\n"):gsub("[%z\1-\8\11-\31\127]", " ")
	if #text > 32768 then
		return nil, "Context exceeds 32 KiB; select a smaller region."
	end
	return {
		buf = buf, file = file, root = root, first = first, last = last, visual = visual,
		changedtick = vim.api.nvim_buf_get_changedtick(buf), label = label, text = text,
		excerpt = table.concat(full, "\n"), diagnostics = diagnostics, has_diagnostics = #diagnostics > 0,
	}
end

return M
