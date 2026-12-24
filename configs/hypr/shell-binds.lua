-- Keybinds for the classic desktop: waybar and rofi
-- Quickshell's are in shell-binds-quickshell.lua, which replaces this file.

local mod = "SUPER"

---------------------------------------------------------------------------
-- Device menus
---------------------------------------------------------------------------
-- SHIFT + the first letter of the domain, which keeps the plain letters for
-- their applications (B = firefox, W = window picker, A = togglesplit).
hl.bind(mod .. " + SHIFT + W", hl.dsp.exec_cmd("network-menu"))
hl.bind(mod .. " + SHIFT + B", hl.dsp.exec_cmd("bluetooth-menu"))
hl.bind(mod .. " + SHIFT + A", hl.dsp.exec_cmd("audio-menu"))

---------------------------------------------------------------------------
-- Notifications
---------------------------------------------------------------------------
hl.bind(mod .. " + N", hl.dsp.exec_cmd("dunstctl set-paused toggle"))

---------------------------------------------------------------------------
-- Volume and brightness keys
---------------------------------------------------------------------------
-- Volume and brightness now go through swayosd-client: it performs
-- the change *and* shows the OSD, so the key has immediate confirmation.
-- That replaces wpctl here and brillo on the brightness keys - brightnessctl
-- was already the tool everywhere else, and now it is the tool here too.
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("swayosd-client --output-volume mute-toggle"), { locked = true })
hl.bind("XF86AudioMicMute", hl.dsp.exec_cmd("swayosd-client --input-volume mute-toggle"), { locked = true })

-- Volume (repeating)
hl.bind(
	"XF86AudioRaiseVolume",
	hl.dsp.exec_cmd("swayosd-client --output-volume +5"),
	{ locked = true, repeating = true }
)
hl.bind(
	"XF86AudioLowerVolume",
	hl.dsp.exec_cmd("swayosd-client --output-volume -5"),
	{ locked = true, repeating = true }
)

-- Brightness (repeating)
hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd("swayosd-client --brightness +5"), { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("swayosd-client --brightness -5"), { locked = true, repeating = true })
