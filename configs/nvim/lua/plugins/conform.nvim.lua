-- The formatters for files whose project does not declare its own. A project
-- with a treefmt.toml is formatted by that instead, so rules about one project's
-- files belong there and not here (lua/project_fmt.lua, ADR 0008).
return {
	"stevearc/conform.nvim",
	opts = {
		formatters = {
			["markdownlint-cli2"] = {
				-- The dotfiles rules, for Markdown outside any project with rules of
				-- its own. They reach this path through a symlink in the nvim config
				-- to the repo-root .markdownlint-cli2.yaml, so nothing here names
				-- where the repo is checked out.
				command = "markdownlint-cli2",
				args = {
					"--config",
					vim.fn.expand("$HOME/.config/nvim/.markdownlint-cli2.yaml"),
					"--fix",
					"$FILENAME",
				},
				stdin = false,
				-- The skill frontmatter-plus-prose format carries no h1 by spec.
				condition = function(_, ctx)
					return ctx.filename:sub(-8) ~= "SKILL.md"
				end,
			},
			prettier = require("prettier_trust").formatter,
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
