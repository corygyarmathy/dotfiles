-- Keybinds for the classic desktop: waybar and rofi
-- Quickshell's are in shell-binds-quickshell.lua, which replaces this file.

local mod = "SUPER"

---------------------------------------------------------------------------
-- Launcher and menus
---------------------------------------------------------------------------
hl.bind(mod .. " + R", hl.dsp.exec_cmd("rofi -show drun -show-icons"), { description = "Applications" })
hl.bind(mod .. " + W", hl.dsp.exec_cmd("rofi -show window -show-icons"), { description = "Open windows" })
hl.bind(mod .. " + P", hl.dsp.exec_cmd("project-launcher pick"), { description = "Projects" })
hl.bind(mod .. " + SHIFT + V", hl.dsp.exec_cmd("clipboard-menu"), { description = "Clipboard history" })
hl.bind(mod .. " + slash", hl.dsp.exec_cmd("keybind-sheet"), { description = "Keybinds" })
hl.bind(mod .. " + escape", hl.dsp.exec_cmd("power-menu"), { description = "Lock, suspend or power off" })

---------------------------------------------------------------------------
-- Device menus
---------------------------------------------------------------------------
-- SHIFT + the first letter of the domain, which keeps the plain letters for
-- their applications (B = firefox, W = window picker, A = togglesplit).
hl.bind(mod .. " + SHIFT + W", hl.dsp.exec_cmd("network-menu"), { description = "Network" })
hl.bind(mod .. " + SHIFT + B", hl.dsp.exec_cmd("bluetooth-menu"), { description = "Bluetooth" })
hl.bind(mod .. " + SHIFT + A", hl.dsp.exec_cmd("audio-menu"), { description = "Audio" })

---------------------------------------------------------------------------
-- Notifications
---------------------------------------------------------------------------
hl.bind(mod .. " + N", hl.dsp.exec_cmd("dunstctl set-paused toggle"), { description = "Do not disturb" })

---------------------------------------------------------------------------
-- Volume and brightness keys
---------------------------------------------------------------------------
-- Volume and brightness now go through swayosd-client: it performs
-- the change *and* shows the OSD, so the key has immediate confirmation.
-- That replaces wpctl here and brillo on the brightness keys - brightnessctl
-- was already the tool everywhere else, and now it is the tool here too.
hl.bind(
	"XF86AudioMute",
	hl.dsp.exec_cmd("swayosd-client --output-volume mute-toggle"),
	{ locked = true, description = "Mute" }
)
hl.bind(
	"XF86AudioMicMute",
	hl.dsp.exec_cmd("swayosd-client --input-volume mute-toggle"),
	{ locked = true, description = "Mute microphone" }
)

-- Volume (repeating)
hl.bind(
	"XF86AudioRaiseVolume",
	hl.dsp.exec_cmd("swayosd-client --output-volume +5"),
	{ locked = true, repeating = true, description = "Volume up" }
)
hl.bind(
	"XF86AudioLowerVolume",
	hl.dsp.exec_cmd("swayosd-client --output-volume -5"),
	{ locked = true, repeating = true, description = "Volume down" }
)

-- Brightness (repeating)
hl.bind(
	"XF86MonBrightnessUp",
	hl.dsp.exec_cmd("swayosd-client --brightness +5"),
	{ locked = true, repeating = true, description = "Brightness up" }
)
hl.bind(
	"XF86MonBrightnessDown",
	hl.dsp.exec_cmd("swayosd-client --brightness -5"),
	{ locked = true, repeating = true, description = "Brightness down" }
)
