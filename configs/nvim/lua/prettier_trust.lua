-- Prettier for projects without a formatter of their own, without running the
-- code of a repository that has not been approved.
--
-- A repository can supply code in two places: node_modules/.bin/prettier, which
-- conform.nvim prefers over the installed Prettier, and the Prettier config,
-- which may be JavaScript or name a module to load. Each is used only once
-- Neovim's trust database holds its current contents. Until then the installed
-- Prettier formats the file, following .editorconfig, and a config that is only
-- data is followed without asking.
--
-- Approval covers the one file that was read, not the modules it loads.
local M = {}

-- In the order Prettier looks for them within a directory.
local CONFIG_NAMES = {
	"package.json",
	"package.yaml",
	".prettierrc",
	".prettierrc.json",
	".prettierrc.yml",
	".prettierrc.yaml",
	".prettierrc.json5",
	".prettierrc.js",
	"prettier.config.js",
	".prettierrc.ts",
	"prettier.config.ts",
	".prettierrc.mjs",
	"prettier.config.mjs",
	".prettierrc.mts",
	"prettier.config.mts",
	".prettierrc.cjs",
	"prettier.config.cjs",
	".prettierrc.cts",
	"prettier.config.cts",
	".prettierrc.toml",
}

local refused = {} -- paths asked about and not approved, this session

-- Asks at most once a session about a file that is not trusted. Neovim offers to
-- view the file rather than to allow it, so approval comes later, from `:trust`;
-- the database is therefore read every time, with the question answered "ignore"
-- once it has been asked. Approving a file makes a later change to it ask again.
local function trusted(path)
	local confirm = vim.fn.confirm
	vim.fn.confirm = function(...)
		if refused[path] then
			return 1
		end
		vim.schedule(function()
			vim.notify(
				("Prettier: not using %s, which is not trusted. To allow it, open it, read it and run :trust"):format(
					path
				),
				vim.log.levels.WARN
			)
		end)
		return confirm(...)
	end
	local ok, contents = pcall(vim.secure.read, path)
	vim.fn.confirm = confirm
	refused[path] = not (ok and contents) or nil
	return not refused[path]
end

local function read(path)
	local file = io.open(path, "r")
	local text = file and file:read("*a")
	if file then
		file:close()
	end
	return text or ""
end

-- Whether a YAML, JSON or TOML config is certain to be only options. Prettier
-- loads a config that is a bare string as a module, and those in `plugins`. A
-- backslash could spell either differently. Anything unclear counts as code.
local function only_options(path)
	local text = read(path)
	if text:find("plugin", 1, true) or text:find("\\", 1, true) then
		return false
	end
	if vim.endswith(path, ".toml") then
		return true -- always a table
	end
	local stripped
	repeat -- blank lines, comments and the start-of-document marker
		stripped = text
		text = text:gsub("^%s+", ""):gsub("^#[^\r\n]*", ""):gsub("^%-%-%-%s", "")
	until text == stripped
	return text == "" or text:find("^{") ~= nil or text:find("^[\"']?[%w$]+[\"']?%s*:%s") ~= nil
end

-- The config Prettier would use for a file, and whether loading it runs code.
local function find_config(filename)
	for dir in vim.fs.parents(filename) do
		for _, name in ipairs(CONFIG_NAMES) do
			local path = vim.fs.joinpath(dir, name)
			local stat = vim.uv.fs_stat(path)
			if stat and stat.type == "file" then
				if name == "package.json" then
					local ok, package = pcall(vim.json.decode, read(path))
					local config = ok and type(package) == "table" and package.prettier
					if type(config) == "table" then
						return path, vim.json.encode(config):find("plugin", 1, true) ~= nil
					elseif type(config) == "string" and config ~= "" then
						return path, true
					end
				elseif name == "package.yaml" then
					if read(path):find("prettier", 1, true) then
						return path, true
					end
				elseif
					name:find("^%.prettierrc$")
					or name:find("%.json5?$")
					or name:find("%.ya?ml$")
					or name:find("%.toml$")
				then
					return path, not only_options(path)
				else
					return path, true
				end
			end
		end
	end
end

-- The repository's Prettier, or nil and the config to give the installed one.
local function choose(self, ctx)
	local config, runs_code = find_config(ctx.filename)
	if runs_code and not trusted(config) then
		-- An empty config. Unlike --no-config, it leaves .editorconfig in effect.
		return nil, "/dev/null"
	end
	-- The repository's Prettier loads the config too, so it comes second.
	local program = require("conform.formatters.prettier").command(self, ctx)
	if program ~= "prettier" and trusted(program) then
		return program
	end
	return nil, config or "/dev/null"
end

M.formatter = {
	command = function(self, ctx)
		return choose(self, ctx) or "prettier"
	end,
	-- Always naming a config stops the installed Prettier searching for one, so it
	-- cannot find one that was not checked here.
	append_args = function(self, ctx)
		local program, config = choose(self, ctx)
		return program and {} or { "--config", config }
	end,
	-- Replaces LazyVim's, which runs `prettier --file-info` for filetypes it does
	-- not list, and that loads the config.
	condition = function(_, ctx)
		local formatters = require("conform").formatters_by_ft[vim.bo[ctx.buf].filetype]
		return type(formatters) == "table" and vim.list_contains(formatters, "prettier")
	end,
}

return M
