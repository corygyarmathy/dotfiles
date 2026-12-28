-- The formatters for files whose project does not declare its own. A project
-- with a treefmt.toml is formatted by that instead, so rules about one project's
-- files belong there and not here (lua/project_fmt.lua, ADR 0008).
return {
	"stevearc/conform.nvim",
	opts = {
		formatters = {
			["markdownlint-cli2"] = {
				-- The rules, and why this is not run in the repository: lua/markdownlint.lua.
				command = "markdownlint-cli2",
				args = function(_, ctx)
					return { "--config", require("markdownlint").config(ctx.filename), "--format" }
				end,
				cwd = function()
					return require("markdownlint").cwd
				end,
				stdin = true,
				-- The skill frontmatter-plus-prose format carries no h1 by spec.
				condition = function(_, ctx)
					return ctx.filename:sub(-8) ~= "SKILL.md"
				end,
			},
			prettier = require("prettier_trust").formatter,
			sqlfluff = {
				append_args = require("sqlfluff").args,
				condition = function(_, ctx)
					return require("sqlfluff").safe(ctx.buf)
				end,
			},
			-- The project's own formatter; lua/project_fmt.lua decides when it runs.
			project_fmt = {
				command = "project-fmt",
				args = { "--stdin", "$FILENAME" },
				stdin = true,
			},
		},
		formatters_by_ft = {
			-- The ruff LSP would format Python otherwise, and it disagrees with black.
			python = { "black" },
		},
	},
}
