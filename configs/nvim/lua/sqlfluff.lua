-- sqlfluff without the Python a repository supplies. Its `library_path` setting
-- names a directory of modules to import.
local M = {}

-- Overrides the setting in every config file.
M.args = { "--library-path", "none" }

-- A comment in the SQL can set it too, and wins over the argument (4.6.1), though
-- `sqlfluff lint --help` says otherwise. sqlfluff does not run on such a file.
function M.safe(buf)
	return not table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find("library_path", 1, true)
end

return M
