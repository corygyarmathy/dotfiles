-- Keybinds for the Quickshell desktop
-- Deployed as shell-binds.lua when cg.home.desktop.shell is "quickshell".

local mod = "SUPER"

---------------------------------------------------------------------------
-- Launcher
---------------------------------------------------------------------------
hl.bind(mod .. " + R", hl.dsp.exec_cmd("qs ipc -c desktop call launcher toggle apps"), { description = "Applications" })
hl.bind(
	mod .. " + W",
	hl.dsp.exec_cmd("qs ipc -c desktop call launcher toggle windows"),
	{ description = "Open windows" }
)
hl.bind(mod .. " + P", hl.dsp.exec_cmd("qs ipc -c desktop call launcher toggle projects"), { description = "Projects" })
hl.bind(
	mod .. " + SHIFT + V",
	hl.dsp.exec_cmd("qs ipc -c desktop call launcher toggle clipboard"),
	{ description = "Clipboard history" }
)
hl.bind(
	mod .. " + slash",
	hl.dsp.exec_cmd("qs ipc -c desktop call launcher toggle keybinds"),
	{ description = "Keybinds" }
)

---------------------------------------------------------------------------
-- Panels
---------------------------------------------------------------------------
-- SHIFT + the first letter of the domain, which keeps the plain letters for
-- their applications (B = firefox, W = window picker, A = togglesplit).
-- S is for screen, and E for energy. The calendar holds the messages, M, and
-- the system panel the information, I.
hl.bind(
	mod .. " + SHIFT + W",
	hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle network"),
	{ description = "Network" }
)
hl.bind(
	mod .. " + SHIFT + B",
	hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle bluetooth"),
	{ description = "Bluetooth" }
)
hl.bind(mod .. " + SHIFT + A", hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle audio"), { description = "Audio" })
hl.bind(
	mod .. " + SHIFT + E",
	hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle battery"),
	{ description = "Battery" }
)
hl.bind(
	mod .. " + SHIFT + S",
	hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle display"),
	{ description = "Display" }
)
hl.bind(
	mod .. " + M",
	hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle calendar"),
	{ description = "Calendar and notifications" }
)
hl.bind(mod .. " + I", hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle system"), { description = "System" })
hl.bind(
	mod .. " + escape",
	hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle session"),
	{ description = "Lock, suspend or power off" }
)

---------------------------------------------------------------------------
-- Notifications
---------------------------------------------------------------------------
hl.bind(
	mod .. " + N",
	hl.dsp.exec_cmd("qs ipc -c desktop call modes toggleDoNotDisturb"),
	{ description = "Do not disturb" }
)

---------------------------------------------------------------------------
-- Volume and brightness keys
---------------------------------------------------------------------------
-- The shell makes the change and shows it. These work while locked too.
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("qs ipc -c desktop call keys mute"), { locked = true, description = "Mute" })
hl.bind(
	"XF86AudioMicMute",
	hl.dsp.exec_cmd("qs ipc -c desktop call keys muteMicrophone"),
	{ locked = true, description = "Mute microphone" }
)
hl.bind(
	"XF86AudioRaiseVolume",
	hl.dsp.exec_cmd("qs ipc -c desktop call keys volumeUp"),
	{ locked = true, repeating = true, description = "Volume up" }
)
hl.bind(
	"XF86AudioLowerVolume",
	hl.dsp.exec_cmd("qs ipc -c desktop call keys volumeDown"),
	{ locked = true, repeating = true, description = "Volume down" }
)
hl.bind(
	"XF86MonBrightnessUp",
	hl.dsp.exec_cmd("qs ipc -c desktop call keys brightnessUp"),
	{ locked = true, repeating = true, description = "Brightness up" }
)
hl.bind(
	"XF86MonBrightnessDown",
	hl.dsp.exec_cmd("qs ipc -c desktop call keys brightnessDown"),
	{ locked = true, repeating = true, description = "Brightness down" }
)
