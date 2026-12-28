-- These run when a file is opened, so none may run code its repository supplies.
return {
	"mfussenegger/nvim-lint",
	opts = {
		linters = {
			["markdownlint-cli2"] = {
				args = {
					"--config",
					function()
						return require("markdownlint").config(vim.api.nvim_buf_get_name(0))
					end,
					"-",
				},
				cwd = require("markdownlint").cwd,
				-- As when formatting: a skill carries no h1 by spec.
				condition = function(ctx)
					return ctx.filename:sub(-8) ~= "SKILL.md"
				end,
			},
			sqlfluff = {
				args = vim.list_extend({ "lint", "--format=json", "-" }, require("sqlfluff").args),
				condition = function()
					return require("sqlfluff").safe(0)
				end,
			},
			golangcilint = {
				-- A config can name a shared library for golangci-lint to load, and it
				-- has no option to refuse only that. This lints with its default rules.
				-- The "=true" matters: the flag goes before the subcommand.
				prepend_args = { "--no-config=true" },
			},
		},
	},
}
