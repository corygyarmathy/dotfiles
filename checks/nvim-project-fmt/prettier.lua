-- Prettier as conform.nvim runs it, in a repository with no treefmt.toml. Each
-- case gets an empty directory. Code the repository supplies leaves a file in
-- ran/ when it runs, and Prettier itself is the real one.
local cases = {}
local root = vim.fn.getcwd()

local function write(path, text)
	vim.fn.mkdir(vim.fs.dirname(path), "p")
	vim.fn.writefile(vim.split(text, "\n"), path)
end
local function hostile_js(name)
	return ('require("fs").writeFileSync("%s/ran/%s", "");'):format(root, name)
end
local function hostile_bin(path)
	write(path, ('#!%s\ntouch %s/ran/bin\nexec prettier "$@"'):format(vim.env.SHELL, root))
	vim.uv.fs_chmod(path, 493) -- 0755
end
local function config_js(options)
	return hostile_js("config") .. " module.exports = " .. (options or "{}")
end
local function trust(path)
	assert(vim.secure.trust({ action = "allow", path = path }))
end

local function ran()
	local names = vim.fn.readdir("ran")
	table.sort(names)
	vim.fn.delete("ran", "rf")
	vim.fn.mkdir("ran")
	return table.concat(names, " ")
end
local function equal(got, want, what)
	if got ~= want then
		error(("%s: got %s, expected %s"):format(what, vim.inspect(got), vim.inspect(want)), 0)
	end
end
-- Saves unformatted JSON to `path`, and returns what is then on disk. Prettier
-- keeps the line break in the second form, which shows the indentation used.
local function save_lines(path, lines)
	vim.fn.mkdir(vim.fs.dirname(path), "p")
	vim.cmd("edit " .. path)
	vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
	vim.cmd("write")
	return table.concat(vim.fn.readfile(path), "\n")
end
local function save(path)
	return save_lines(path, { '{"a":1}' })
end
local function save_expanded(path)
	return save_lines(path, { "{", '"a":1}' })
end
local FORMATTED = '{ "a": 1 }'

function cases.untrusted()
	hostile_bin("node_modules/.bin/prettier")
	write(".prettierrc.cjs", config_js())
	for _ = 1, 3 do
		equal(save("src/a.json"), FORMATTED, "saved file")
	end
	equal(ran(), "", "repository code run")
	equal(Asked, 1, "times asked")
end

function cases.trusted()
	hostile_bin("node_modules/.bin/prettier")
	write(".prettierrc.cjs", config_js("{ tabWidth: 6 }"))
	trust("node_modules/.bin/prettier")
	trust(".prettierrc.cjs")
	equal(save_expanded("src/a.json"), '{\n      "a": 1\n}', "saved file")
	equal(ran(), "bin config", "repository code run")
	equal(Asked, 0, "times asked")
end

function cases.untrusted_program_only()
	hostile_bin("node_modules/.bin/prettier")
	write(".prettierrc", "tabWidth: 6")
	equal(save_expanded("a.json"), '{\n      "a": 1\n}', "saved file")
	equal(ran(), "", "repository code run")
	equal(Asked, 1, "times asked")
end

-- Approval covers the contents that were read.
function cases.changed_after_trust()
	hostile_bin("node_modules/.bin/prettier")
	write(".prettierrc.cjs", config_js())
	trust("node_modules/.bin/prettier")
	trust(".prettierrc.cjs")
	save("a.json")
	equal(ran(), "bin config", "repository code run while trusted")

	write(".prettierrc.cjs", config_js("{ tabWidth: 6 }"))
	equal(save("a.json"), FORMATTED, "saved file")
	save("a.json")
	equal(ran(), "", "repository code run after the config changed")
	equal(Asked, 1, "times asked about the config")

	trust(".prettierrc.cjs")
	hostile_bin("node_modules/.bin/prettier")
	vim.fn.writefile({ "# changed" }, "node_modules/.bin/prettier", "a")
	save("a.json")
	equal(ran(), "config", "repository code run after the program changed")
	equal(Asked, 2, "times asked about either")
end

-- Neovim offers to view a file, not to allow it: allowing is `:trust` there.
function cases.view_then_trust()
	Answer = 2
	write(".prettierrc.cjs", config_js())
	equal(save("a.json"), FORMATTED, "saved file")
	equal(vim.bo[vim.fn.bufnr("a.json")].modified, false, "buffer left modified")
	equal(ran(), "", "repository code run before approval")
	equal(#vim.api.nvim_list_wins(), 2, "windows open")
	vim.cmd("sbuffer .prettierrc.cjs")
	vim.cmd("trust")
	equal(save("a.json"), FORMATTED, "saved file")
	equal(ran(), "config", "repository code run after approval")
	equal(Asked, 1, "times asked")
end

function cases.data_config()
	write(".prettierrc", "# Ours\n---\ntabWidth: 6")
	equal(save_expanded("sub/dir/a.json"), '{\n      "a": 1\n}', "yaml")
	write("json/.prettierrc", '{ "tabWidth": 5 }')
	equal(save_expanded("json/a.json"), '{\n     "a": 1\n}', "json")
	write("toml/.prettierrc.toml", "tabWidth = 3")
	equal(save_expanded("toml/a.json"), '{\n   "a": 1\n}', "toml")
	write("package/package.json", '{ "prettier": { "tabWidth": 7 } }')
	equal(save_expanded("package/a.json"), '{\n       "a": 1\n}', "package.json")
	write("inherits/package.json", '{ "devDependencies": { "prettier": "3" } }')
	equal(save_expanded("inherits/a.json"), '{\n      "a": 1\n}', "package.json without a config")
	equal(Asked, 0, "times asked")
end

-- Formats that hold data can still name a module for Prettier to load.
function cases.data_config_naming_code()
	local configs = {
		string = { ".prettierrc", '"./evil.cjs"' },
		commented_string = { ".prettierrc", '# semi: true\n---\n"./evil.cjs"' },
		plain_string = { ".prettierrc.yaml", "./evil.cjs" },
		json_string = { ".prettierrc.json", '"./evil.cjs"' },
		plugins = { ".prettierrc.yml", 'semi: true\nplugins: ["./evil.cjs"]' },
		escaped_plugins = { ".prettierrc", '"plu\\x67ins": ["./evil.cjs"]' },
		json5 = { ".prettierrc.json5", "{ plugins: ['./evil.cjs'] }" },
		toml = { ".prettierrc.toml", 'plugins = ["./evil.cjs"]' },
		override = {
			".prettierrc",
			'overrides: [{ files: "*.json", options: { plugins: ["./evil.cjs"] } }]',
		},
		package_string = { "package.json", '{ "prettier": "./evil.cjs" }' },
		package_plugins = { "package.json", '{ "prettier": { "plugins": ["./evil.cjs"] } }' },
		package_yaml = { "package.yaml", "prettier: ./evil.cjs" },
		esm = { "prettier.config.mjs", 'import "./evil.cjs"; export default {}' },
		typescript = { "prettier.config.ts", 'import "./evil.cjs"; export default {}' },
	}
	for name, config in vim.spairs(configs) do
		write(name .. "/evil.cjs", config_js())
		write(name .. "/" .. config[1], config[2])
		-- Without this, a config Prettier fails to load would pass unnoticed.
		vim.fn.system({ "prettier", "--file-info", name .. "/a.json" })
		vim.fn.system({ "prettier", "--stdin-filepath", root .. "/" .. name .. "/a.json" }, "{}")
		equal(ran(), "config", name .. ": repository code run by plain Prettier")

		Asked = 0
		equal(save(name .. "/a.json"), FORMATTED, name .. ": saved file")
		equal(ran(), "", name .. ": repository code run")
		equal(Asked, 1, name .. ": times asked")
	end
end

function cases.editorconfig_is_kept()
	write(".editorconfig", "root = true\n[*]\nindent_style = space\nindent_size = 5")
	equal(save_expanded("a.json"), '{\n     "a": 1\n}', "without a Prettier config")
	write(".prettierrc.cjs", config_js())
	equal(save_expanded("a.json"), '{\n     "a": 1\n}', "with an untrusted Prettier config")
	equal(ran(), "", "repository code run")
end

function cases.range()
	hostile_bin("node_modules/.bin/prettier")
	write(".prettierrc.cjs", config_js())
	vim.cmd("edit a.json")
	vim.api.nvim_buf_set_lines(0, 0, -1, false, { "{", '"a":1}' })
	Format(0, { range = { start = { 1, 0 }, ["end"] = { 2, 6 } } })
	equal(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"), '{\n  "a": 1\n}', "buffer")
	equal(ran(), "", "repository code run")
end

-- Formatting code blocks asks whether Prettier suits the file around them, and
-- LazyVim answers for other filetypes by running Prettier.
function cases.other_filetype()
	write(".prettierrc.cjs", config_js())
	vim.cmd("edit a.lua")
	vim.bo.filetype = "lua"
	require("conform").get_formatter_info("prettier", 0)
	equal(ran(), "", "repository code run")
end

vim.opt.runtimepath:prepend(vim.env.CONFORM)
vim.opt.runtimepath:prepend(vim.env.CONFIG)
vim.o.hidden = true
vim.o.swapfile = false
vim.cmd("filetype on")
vim.notify = function() end

local lazyvim_formatters = {
	prettier = {
		condition = function(_, ctx)
			return vim.bo[ctx.buf].filetype == "json"
				or vim.fn.system({ "prettier", "--file-info", ctx.filename }):find('"inferredParser": "') ~= nil
		end,
	},
}
require("conform").setup({
	formatters_by_ft = { json = { "prettier" } },
	formatters = vim.tbl_deep_extend("force", lazyvim_formatters, require("plugins.conform_spec").opts.formatters),
})
function Format(buf, opts)
	require("conform").format(vim.tbl_extend("force", { bufnr = buf, timeout_ms = 20000 }, opts or {}))
end
vim.api.nvim_create_autocmd("BufWritePre", {
	callback = function(args)
		require("conform").list_formatters(args.buf) -- as LazyVim does first
		Format(args.buf)
	end,
})

Asked, Answer = 0, 1
vim.fn.confirm = function()
	Asked = Asked + 1
	return Answer
end

vim.schedule(function()
	vim.fn.mkdir("ran")
	local ok, err = pcall(cases[vim.env.CASE])
	vim.fn.writefile({ ok and "ok" or tostring(err) }, "result")
	vim.cmd("qall!")
end)
