-- Format with the project's own formatter, after the save instead of during it.
--
-- A project with a treefmt.toml beside its flake.nix has already decided how
-- its files are formatted, and its CI holds them to it (ADR 0008). Its buffers
-- are formatted by `project-fmt` (packages/project-fmt), not by the
-- per-language formatters conform.nvim falls back to everywhere else.
--
-- Prettier and black take over half a second to start, so nothing here waits
-- for them: the save writes what is in the buffer, and the formatted text is
-- applied and written when it arrives. If the buffer was edited meanwhile the
-- result is dropped, and the next save formats it.
local M = {}

-- How long quitting waits for a format still running, so `:wq` formats too.
local EXIT_TIMEOUT_MS = 2000

local requested = {} -- asked for by LazyVim, not started yet
local running = {}
local again = {} -- saved while running
local applying = {}

local function has_project_formatter(buf)
	local name = vim.api.nvim_buf_get_name(buf)
	if name == "" or vim.bo[buf].buftype ~= "" or vim.fn.executable("project-fmt") == 0 then
		return false
	end
	-- Resolved, because ~/.config/nvim is a symlink into a project.
	local root = vim.fs.root(vim.uv.fs_realpath(name) or name, "treefmt.toml")
	return root ~= nil and vim.uv.fs_stat(root .. "/flake.nix") ~= nil
end

local function run(buf, write)
	-- Wait for the running job rather than let conform kill it: a killed treefmt
	-- leaves its temporary file beside the one being edited.
	if running[buf] then
		again[buf] = { write = write }
		return
	end
	running[buf] = true
	require("conform").format(
		{ bufnr = buf, async = true, formatters = { "project_fmt" }, lsp_format = "never" },
		function(err, did_edit)
			running[buf] = nil
			local valid = vim.api.nvim_buf_is_valid(buf)
			if valid and write and did_edit and not err then
				applying[buf] = true
				pcall(vim.api.nvim_buf_call, buf, function()
					vim.cmd("silent update")
				end)
				applying[buf] = nil
			end
			local next_run = again[buf]
			again[buf] = nil
			if valid and next_run then
				run(buf, next_run.write)
			end
		end
	)
end

function M.setup()
	-- Primary, and ahead of conform's own entry (100), so LazyVim uses this one
	-- where it applies. Its format toggles and <leader>cf keep working.
	LazyVim.format.register({
		name = "project-fmt",
		primary = true,
		priority = 200,
		sources = function(buf)
			return has_project_formatter(buf) and { "project-fmt" } or {}
		end,
		format = function(buf)
			if applying[buf] then
				return
			end
			-- LazyVim calls this both before a save and for <leader>cf. A save
			-- reaches BufWritePost before the scheduled function runs, so what
			-- is left for that function is the manual case, which does not write.
			requested[buf] = true
			vim.schedule(function()
				if requested[buf] then
					requested[buf] = nil
					if vim.api.nvim_buf_is_valid(buf) then
						run(buf, false)
					end
				end
			end)
		end,
	})

	local group = vim.api.nvim_create_augroup("project_fmt", { clear = true })
	vim.api.nvim_create_autocmd("BufWritePost", {
		group = group,
		callback = function(args)
			if requested[args.buf] then
				requested[args.buf] = nil
				run(args.buf, true)
			end
		end,
	})
	-- conform compares changedtick before applying, and Neovim resets it while
	-- exiting; conform reads this copy instead.
	vim.api.nvim_create_autocmd("BufWinLeave", {
		group = group,
		callback = function(args)
			vim.b[args.buf].last_changedtick = vim.api.nvim_buf_get_changedtick(args.buf)
		end,
	})
	vim.api.nvim_create_autocmd("VimLeavePre", {
		group = group,
		callback = function()
			vim.wait(EXIT_TIMEOUT_MS, function()
				return next(running) == nil
			end, 10)
		end,
	})
end

return M
