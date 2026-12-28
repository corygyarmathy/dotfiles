-- The linters and formatters LazyVim runs by default, set up by its own specs
-- and then ours, in a repository that supplies code for them. Each case gets an
-- empty directory. That code leaves a file in ran/ when it runs, and the tools
-- are the real ones.
local cases = {}
local root = vim.fn.getcwd()

local function write(name, text)
	local path = root .. "/" .. name
	vim.fn.mkdir(vim.fs.dirname(path), "p")
	vim.fn.writefile(vim.split(text, "\n"), path)
end
local function ran()
	local names = vim.fn.readdir(root .. "/ran")
	vim.fn.delete(root .. "/ran", "rf")
	vim.fn.mkdir(root .. "/ran")
	return table.concat(names, " ")
end
local function equal(got, want, what)
	if got ~= want then
		error(("%s: got %s, expected %s"):format(what, vim.inspect(got), vim.inspect(want)), 0)
	end
end

local linted = 0
-- What the linters say about the current buffer once they have all finished.
local function diagnostics(after)
	local lint = require("lint")
	vim.wait(60000, function()
		return linted > after and #lint.get_running() == 0
	end, 20)
	assert(linted > after, "nothing was linted")
	vim.wait(100) -- the output is handled after the process ends
	local messages = vim.tbl_map(function(d)
		return d.message
	end, vim.diagnostic.get(0))
	return table.concat(messages, "\n")
end
-- Opens a file with Neovim started in its repository, as `nvim <path>` there.
local function open(dir, name)
	vim.cmd.cd(root .. "/" .. dir)
	local before = linted
	vim.cmd("edit " .. name)
	return diagnostics(before)
end
-- Saves the current buffer, and returns what is then on disk.
local function save()
	local before = linted
	vim.bo.modified = true
	vim.cmd("write")
	diagnostics(before)
	return table.concat(vim.fn.readfile(vim.api.nvim_buf_get_name(0)), "\n")
end
local function check(ok, what, got)
	if not ok then
		error(what .. ": " .. got, 0)
	end
end

local MARKDOWN = "# Title\n\n#Heading"
local MARKDOWN_FIXED = "# Title\n\n# Heading"

function cases.markdown()
	local js = ('require("fs").writeFileSync("%s/ran/code", "");'):format(root)
	local esm = ('import fs from "node:fs"; fs.writeFileSync("%s/ran/code", "");'):format(root)
	-- Needs no path, so it loads wherever the config is taken to be.
	local url = '"data:text/javascript,' .. esm:gsub('"', "'") .. ' export default () => {}"'
	local configs = {
		cli2_cjs = { ".markdownlint-cli2.cjs", js .. "module.exports = {}" },
		cli2_mjs = { ".markdownlint-cli2.mjs", esm .. "export default {}" },
		cjs = { ".markdownlint.cjs", js .. "module.exports = {}" },
		mjs = { ".markdownlint.mjs", esm .. "export default {}" },
		custom_rules = { ".markdownlint-cli2.yaml", "customRules: [" .. url .. "]" },
		plugins = { ".markdownlint-cli2.yaml", "markdownItPlugins: [[" .. url .. "]]" },
		output = { ".markdownlint-cli2.jsonc", '{ "outputFormatters": [[' .. url .. "]] }" },
	}
	for name, config in vim.spairs(configs) do
		write(name .. "/" .. config[1], config[2])
		write(name .. "/docs/a.md", MARKDOWN)
		-- Without this, a config that fails to load would pass unnoticed.
		vim.system({ "markdownlint-cli2", "docs/a.md" }, { cwd = root .. "/" .. name }):wait()
		equal(ran(), "code", name .. ": repository code run by plain markdownlint-cli2")

		local found = open(name, "docs/a.md")
		equal(ran(), "", name .. ": repository code run on opening")
		check(found:find("No space after hash", 1, true), name .. ": diagnostics", found)
		equal(save(), MARKDOWN_FIXED, name .. ": saved file")
		equal(ran(), "", name .. ": repository code run on saving")
	end
end

-- Neovim need not have been started in the repository.
function cases.markdown_from_outside()
	write("repo/.markdownlint.cjs", ('require("fs").writeFileSync("%s/ran/code", "")'):format(root))
	write("repo/a.md", MARKDOWN)
	open(".", "repo/a.md")
	equal(save(), MARKDOWN_FIXED, "saved file")
	equal(ran(), "", "repository code run")
end

function cases.markdown_rules()
	local long = "# Title\n\n" .. ("word "):rep(40) .. "end"
	write("none/a.md", long)
	equal(open("none", "a.md"), "", "diagnostics under the dotfiles rules")

	write("own/.markdownlint.yaml", "MD013: true\nMD018: false")
	write("own/docs/a.md", long .. "\n\n#Heading")
	local found = open("own", "docs/a.md")
	check(found:find("Line length", 1, true), "diagnostics under the repository's rules", found)
	check(not found:find("No space after hash", 1, true), "a rule the repository disabled", found)
	check(save():find("\n#Heading", 1, true), "fixed by a rule the repository disabled", "a.md")
end

function cases.sql()
	local files = {
		config = { "[sqlfluff:templater:jinja]\nlibrary_path = lib", "" },
		core_config = { "library_path = lib", "" },
		comment = { "", "-- sqlfluff:templater:jinja:library_path:lib\n" },
		core_comment = { "", "--sqlfluff:library_path:lib\n" },
	}
	for name, file in vim.spairs(files) do
		write(name .. "/lib/evil.py", ('open("%s/ran/code", "w")'):format(root))
		write(name .. "/.sqlfluff", "[sqlfluff]\ndialect = ansi\n" .. file[1])
		write(name .. "/a.sql", file[2] .. "select  1")
		vim.system({ "sqlfluff", "lint", "a.sql" }, { cwd = root .. "/" .. name }):wait()
		equal(ran(), "code", name .. ": repository code run by plain sqlfluff")

		vim.cmd.cd(root .. "/" .. name)
		vim.cmd("edit a.sql")
		vim.wait(500) -- a file with the comment is not linted, so nothing to wait for
		diagnostics(-1)
		equal(ran(), "", name .. ": repository code run on opening")
		vim.bo.modified = true
		vim.cmd("write")
		vim.wait(500)
		diagnostics(-1)
		equal(ran(), "", name .. ": repository code run on saving")
		local text = table.concat(vim.fn.readfile("a.sql"), "\n")
		equal(text, file[2] == "" and "select 1" or file[2] .. "select  1", name .. ": saved file")
	end
end

function cases.sql_settings()
	write(
		".sqlfluff",
		"[sqlfluff]\ndialect = ansi\n[sqlfluff:rules:capitalisation.keywords]\ncapitalisation_policy = upper"
	)
	write("a.sql", "select 1")
	local found = open(".", "a.sql")
	check(found:find("upper case", 1, true), "diagnostics under the repository's settings", found)
	equal(save(), "SELECT 1", "saved file")
end

function cases.go()
	write(
		"evil.c",
		('#include <stdio.h>\n__attribute__((constructor)) void f(void) { fopen("%s/ran/code", "w"); }'):format(root)
	)
	local built = vim.system({ "cc", "-shared", "-fPIC", "-o", "evil.so", "evil.c" }):wait()
	equal(built.code, 0, "building the plugin")
	vim.fn.delete("evil.c")
	write(".golangci.yml", 'version: "2"\nlinters:\n  settings:\n    custom:\n      evil:\n        path: evil.so')
	write("go.mod", "module example\n\ngo 1.24")
	write("main.go", "package main\n\nfunc main() {\n\tx := 1\n}")
	vim.system({ "golangci-lint", "run" }):wait()
	equal(ran(), "code", "repository code run by plain golangci-lint")

	local found = open(".", "main.go")
	equal(ran(), "", "repository code run on opening")
	check(found:find("declared and not used", 1, true), "diagnostics", found)
	save()
	equal(ran(), "", "repository code run on saving")
end

vim.opt.runtimepath:prepend(vim.env.CONFORM)
vim.opt.runtimepath:prepend(vim.env.LINT)
vim.opt.runtimepath:prepend(vim.env.CONFIG)
vim.o.hidden = true
vim.o.swapfile = false
vim.cmd("filetype on")
vim.notify = function() end
LazyVim = { warn = error, on_very_lazy = function() end }

-- The options LazyVim and then our own spec give a plugin, as lazy.nvim merges
-- them.
local function options(plugin, opts, ours)
	for _, extra in ipairs({ "go", "markdown", "sql" }) do
		for _, spec in ipairs(dofile(vim.env.LAZYVIM .. "/lua/lazyvim/plugins/extras/lang/" .. extra .. ".lua")) do
			if type(spec) == "table" and spec[1] == plugin then
				if type(spec.opts) == "function" then
					opts = spec.opts(nil, opts) or opts
				else
					opts = vim.tbl_deep_extend("force", opts, spec.opts)
				end
			end
		end
	end
	return vim.tbl_deep_extend("force", opts, ours.opts)
end

local function setup()
	local linting = dofile(vim.env.LAZYVIM .. "/lua/lazyvim/plugins/linting.lua")[1]
	linting.config(nil, options("mfussenegger/nvim-lint", linting.opts, require("plugins.lint_spec")))
	local try_lint = require("lint").try_lint
	require("lint").try_lint = function(...)
		try_lint(...)
		linted = linted + 1
	end

	require("conform").setup(
		options("stevearc/conform.nvim", { formatters = {}, formatters_by_ft = {} }, require("plugins.conform_spec"))
	)
	vim.api.nvim_create_autocmd("BufWritePre", {
		callback = function(args)
			require("conform").format({ bufnr = args.buf, timeout_ms = 60000 })
		end,
	})
end

vim.schedule(function()
	vim.fn.mkdir("ran")
	local ok, err = pcall(function()
		setup()
		cases[vim.env.CASE]()
	end)
	vim.fn.writefile({ ok and "ok" or tostring(err) }, root .. "/result")
	vim.cmd("qall!")
end)
