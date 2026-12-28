-- Which rules markdownlint-cli2 follows, without running a repository's code.
--
-- It loads JavaScript configs from the directory it runs in, from the file's
-- own and from those between, whatever --config says. So it is given the text
-- on stdin and run in `cwd`, where no repository can put one.
local M = { cwd = "/" }

-- These hold only rule settings. A .markdownlint-cli2.yaml or .jsonc can also
-- name modules to load, so those are not followed. In the order the tool looks.
local DATA_CONFIGS = {
	".markdownlint.jsonc",
	".markdownlint.json",
	".markdownlint.yaml",
	".markdownlint.yml",
}

-- The nearest such config, or else the dotfiles rules. Those are reached through
-- a symlink in the nvim config to the repo-root .markdownlint-cli2.yaml, so
-- nothing here names where the repo is checked out.
function M.config(filename)
	local found = vim.fs.find(DATA_CONFIGS, { path = vim.fs.dirname(filename), upward = true, type = "file" })
	return found[1] or vim.fn.expand("$HOME/.config/nvim/.markdownlint-cli2.yaml")
end

return M
