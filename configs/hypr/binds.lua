-- Keybinds
-- https://wiki.hypr.land/Configuring/Basics/Binds/

local mod = "SUPER"

---------------------------------------------------------------------------
-- Applications
---------------------------------------------------------------------------
-- Binds that open something of the desktop shell's are in shell-binds.lua,
-- which depends on the shell that is running. The descriptions are what the
-- keybind sheet shows.
-- Terminals open in the running Ghostty instance; see configs/ghostty/config.
hl.bind(mod .. " + T", hl.dsp.exec_cmd("ghostty +new-window"), { description = "New terminal" })
hl.bind(mod .. " + B", hl.dsp.exec_cmd("firefox"), { description = "Firefox" })
hl.bind(
	mod .. " + E",
	hl.dsp.exec_cmd("ghostty +new-window --working-directory=$HOME -e yazi"),
	{ description = "File manager" }
)
hl.bind(mod .. " + S", hl.dsp.exec_cmd("pgrep hyprlock || hyprlock"), { description = "Lock the screen" })

hl.bind(
	mod .. " + Q",
	hl.dsp.exec_cmd("project-launcher close"),
	{ description = "Close every window of this project" }
)

---------------------------------------------------------------------------
-- Dictation (Hex)
---------------------------------------------------------------------------
-- Hex registers its shortcuts through the GlobalShortcuts portal, and
-- Hyprland fires a portal shortcut only when a bind names it: the key chosen
-- inside Hex does nothing here. `hyprctl globalshortcuts` lists the ids.
-- A global bind passes both press and release, so Hex's hold-to-talk works.
hl.bind(mod .. " + D", hl.dsp.global("anomaly.hex:dictation"), { description = "Dictate while held" })
hl.bind(mod .. " + SHIFT + D", hl.dsp.global("anomaly.hex:paste-last"), { description = "Paste the last dictation" })
hl.bind(mod .. " + CTRL + D", hl.dsp.global("anomaly.hex:capture"), { description = "Annotate" }) -- Annotate

---------------------------------------------------------------------------
-- Window management
---------------------------------------------------------------------------
hl.bind(mod .. " + C", hl.dsp.window.close(), { description = "Close window" })
hl.bind(mod .. " + F", hl.dsp.window.fullscreen(), { description = "Fullscreen" })
hl.bind(mod .. " + V", hl.dsp.window.float({ action = "toggle" }), { description = "Float or tile window" })
hl.bind(mod .. " + A", hl.dsp.layout("togglesplit"), { description = "Turn the split" })
hl.bind(mod .. " + SHIFT + F", hl.dsp.window.pin(), { description = "Keep floating window on every workspace" }) -- F for Fix

-- Groups
hl.bind(mod .. " + G", hl.dsp.group.toggle(), { description = "Group windows, or ungroup" })
hl.bind(mod .. " + SHIFT + N", hl.dsp.group.next(), { description = "Next window in group" })
hl.bind(mod .. " + SHIFT + P", hl.dsp.group.prev(), { description = "Previous window in group" })

---------------------------------------------------------------------------
-- Focus navigation (vim-motions)
---------------------------------------------------------------------------
hl.bind(mod .. " + H", hl.dsp.focus({ direction = "left" }), { description = "Focus left" })
hl.bind(mod .. " + L", hl.dsp.focus({ direction = "right" }), { description = "Focus right" })
hl.bind(mod .. " + K", hl.dsp.focus({ direction = "up" }), { description = "Focus up" })
hl.bind(mod .. " + J", hl.dsp.focus({ direction = "down" }), { description = "Focus down" })

---------------------------------------------------------------------------
-- Move windows (swap position)
---------------------------------------------------------------------------
hl.bind(mod .. " + SHIFT + H", hl.dsp.window.move({ direction = "l" }), { description = "Move window left" })
hl.bind(mod .. " + SHIFT + L", hl.dsp.window.move({ direction = "r" }), { description = "Move window right" })
hl.bind(mod .. " + SHIFT + K", hl.dsp.window.move({ direction = "u" }), { description = "Move window up" })
hl.bind(mod .. " + SHIFT + J", hl.dsp.window.move({ direction = "d" }), { description = "Move window down" })

---------------------------------------------------------------------------
-- Move windows (across next or previous workspaces)
---------------------------------------------------------------------------
hl.bind(
	mod .. " + SHIFT + bracketleft",
	hl.dsp.window.move({ workspace = "m-1" }),
	{ description = "Move window to the previous workspace" }
)
hl.bind(
	mod .. " + SHIFT + bracketright",
	hl.dsp.window.move({ workspace = "m+1" }),
	{ description = "Move window to the next workspace" }
)

---------------------------------------------------------------------------
-- Resize submap
---------------------------------------------------------------------------
hl.bind(mod .. " + SHIFT + R", hl.dsp.submap("resize"), { description = "Resize with H J K L, then Escape" })

hl.define_submap("resize", function()
	hl.bind("H", hl.dsp.window.resize({ x = -30, y = 0, relative = true }), { repeating = true })
	hl.bind("L", hl.dsp.window.resize({ x = 30, y = 0, relative = true }), { repeating = true })
	hl.bind("K", hl.dsp.window.resize({ x = 0, y = -30, relative = true }), { repeating = true })
	hl.bind("J", hl.dsp.window.resize({ x = 0, y = 30, relative = true }), { repeating = true })
	hl.bind("escape", hl.dsp.submap("reset"))
end)

---------------------------------------------------------------------------
-- Workspace navigation
---------------------------------------------------------------------------
-- Switch and move-to workspaces 1-10
for i = 1, 10 do
	local key = i % 10 -- 10 maps to key 0
	hl.bind(mod .. " + " .. key, hl.dsp.focus({ workspace = i }), { description = "Go to workspace" })
	hl.bind(
		mod .. " + SHIFT + " .. key,
		hl.dsp.window.move({ workspace = i }),
		{ description = "Move window to workspace" }
	)
end

-- Cycle workspaces on current monitor
hl.bind(
	mod .. " + bracketleft",
	hl.dsp.focus({ workspace = "m-1" }),
	{ description = "Previous workspace on this monitor" }
)
hl.bind(
	mod .. " + bracketright",
	hl.dsp.focus({ workspace = "m+1" }),
	{ description = "Next workspace on this monitor" }
)

-- Cross-monitor focus and workspace moves

hl.bind(
	mod .. " + CTRL + bracketleft",
	hl.dsp.focus({ monitor = "l" }),
	{ description = "Focus the monitor to the left" }
)
hl.bind(
	mod .. " + CTRL + bracketright",
	hl.dsp.focus({ monitor = "r" }),
	{ description = "Focus the monitor to the right" }
)
hl.bind(
	mod .. " + CTRL + ALT + bracketleft",
	hl.dsp.workspace.move({ monitor = "l" }),
	{ description = "Move workspace to the monitor on the left" }
)
hl.bind(
	mod .. " + CTRL + ALT + bracketright",
	hl.dsp.workspace.move({ monitor = "r" }),
	{ description = "Move workspace to the monitor on the right" }
)

---------------------------------------------------------------------------
-- Scratchpad (special workspace)
---------------------------------------------------------------------------
hl.bind(
	mod .. " + grave",
	hl.dsp.workspace.toggle_special("scratchpad"),
	{ description = "Show or hide the scratchpad" }
)
hl.bind(
	mod .. " + SHIFT + grave",
	hl.dsp.window.move({ workspace = "special:scratchpad" }),
	{ description = "Move window to the scratchpad" }
)

---------------------------------------------------------------------------
-- Mouse binds
---------------------------------------------------------------------------
hl.bind(mod .. " + mouse:272", hl.dsp.window.drag(), { mouse = true, description = "Move window" })
hl.bind(mod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true, description = "Resize window" })
hl.bind(mod .. " + ALT + mouse:272", hl.dsp.window.resize(), { mouse = true, description = "Resize window" })

---------------------------------------------------------------------------
-- Screenshot
---------------------------------------------------------------------------
-- Print stays the common case -
-- region to clipboard, unchanged. The other three capture to a file, and
-- their notification offers to annotate it; SUPER+SHIFT+C picks a colour.
hl.bind("Print", hl.dsp.exec_cmd("screenshot area-copy"), { description = "Copy an area of the screen" })
hl.bind(mod .. " + Print", hl.dsp.exec_cmd("screenshot area-save"), { description = "Screenshot an area to a file" })
hl.bind(mod .. " + SHIFT + Print", hl.dsp.exec_cmd("screenshot window"), { description = "Screenshot this window" })
hl.bind(mod .. " + CTRL + Print", hl.dsp.exec_cmd("screenshot monitor"), { description = "Screenshot this monitor" })
hl.bind(mod .. " + SHIFT + C", hl.dsp.exec_cmd("hyprpicker -a"), { description = "Pick a colour" })

---------------------------------------------------------------------------
-- Media keys
--------------------------------------------------------------------------
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true, description = "Play or pause" })
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"), { locked = true, description = "Previous track" })
hl.bind("XF86AudioNext", hl.dsp.exec_cmd("playerctl next"), { locked = true, description = "Next track" })
