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
local running = {} -- buf -> { write = whether the result is saved }
local again = {} -- asked for while running, likewise
local applying = {}
local declined = {} -- project roots not trusted when last asked, this session

local function project_root(buf)
	local name = vim.api.nvim_buf_get_name(buf)
	if name == "" or vim.bo[buf].buftype ~= "" or vim.fn.executable("project-fmt") == 0 then
		return nil
	end
	-- Resolved, because ~/.config/nvim is a symlink into a project.
	return vim.fs.root(vim.uv.fs_realpath(name) or name, function(entry, dir)
		return entry == "treefmt.toml" and vim.uv.fs_stat(dir .. "/flake.nix") ~= nil
	end)
end

-- The formatter is whatever program the project's flake declares, so running it
-- runs the project's code. Neovim asks once per project and remembers a yes.
-- Without one nothing formats the file: conform's Prettier would run the
-- project's code too, from node_modules or a .prettierrc.cjs.
local function trusted(buf, ask_again)
	local root = project_root(buf)
	if not root or (declined[root] and not ask_again) then
		return false
	end
	declined[root] = vim.secure.read(root) ~= true or nil
	return not declined[root]
end

local function run(buf, write)
	-- Wait for the running job rather than let conform kill it: a killed treefmt
	-- leaves its temporary file beside the one being edited.
	local job = running[buf]
	if job then
		-- The text just saved may be what that job is formatting, in which case
		-- its result is the one to write. If not, conform drops it.
		job.write = job.write or write
		again[buf] = { write = write or (again[buf] or {}).write }
		return
	end
	-- Edited since the save that asked for this: writing the result would save
	-- edits the user has not. Their next save formats.
	if write and vim.bo[buf].modified then
		return
	end

	job = { write = write }
	running[buf] = job
	local name = vim.api.nvim_buf_get_name(buf)

	local function finish()
		running[buf] = nil
		local next_run = again[buf]
		again[buf] = nil
		if next_run and vim.api.nvim_buf_is_loaded(buf) then
			run(buf, next_run.write)
		end
	end

	require("conform").format(
		{ bufnr = buf, async = true, formatters = { "project_fmt" }, lsp_format = "never" },
		function(err, did_edit)
			if job.write and not vim.api.nvim_buf_is_loaded(buf) then
				-- Closed since the save, so there is no later save to format it.
				vim.system(
					{ "project-fmt", name },
					{},
					vim.schedule_wrap(function()
						vim.cmd("silent! checktime")
						finish()
					end)
				)
				return
			end
			if job.write and did_edit and not err then
				applying[buf] = true
				pcall(vim.api.nvim_buf_call, buf, function()
					vim.cmd("silent update")
				end)
				applying[buf] = nil
			end
			finish()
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
			return project_root(buf) and { "project-fmt" } or {}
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
					if vim.api.nvim_buf_is_valid(buf) and trusted(buf, true) then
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
			local wanted = requested[args.buf]
			requested[args.buf] = nil
			-- `:w other` writes a copy; the buffer's own file was not saved.
			if wanted and args.match == vim.api.nvim_buf_get_name(args.buf) and trusted(args.buf) then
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
