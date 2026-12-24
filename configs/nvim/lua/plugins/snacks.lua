return {
	"folke/snacks.nvim",
	---@type snacks.Config
	opts = {
		image = {
			img_dirs = { "img", "images", "assets", "static", "public", "media", "attachments", "files", "Files" },
		},
		picker = {
			-- Leave `hidden`/`ignored` at Snacks' defaults: setting hidden=true
			-- walked every dot directory under the cwd (.cache, .local/share,
			-- .venv, ...) and made the file picker take seconds from $HOME.
			-- Toggle them inside the picker with <a-h> / <a-i> when needed.
		},
		scroll = {
			enabled = false,
		},
	},
}
