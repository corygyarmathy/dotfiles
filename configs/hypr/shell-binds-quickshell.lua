-- Keybinds for the Quickshell desktop
-- Deployed as shell-binds.lua when cg.home.desktop.shell is "quickshell".

local mod = "SUPER"

---------------------------------------------------------------------------
-- Panels
---------------------------------------------------------------------------
-- SHIFT + the first letter of the domain, which keeps the plain letters for
-- their applications (B = firefox, W = window picker, A = togglesplit).
-- S is for screen, and E for energy. The calendar holds the messages, M, and
-- the system panel the information, I.
hl.bind(mod .. " + SHIFT + W", hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle network"))
hl.bind(mod .. " + SHIFT + B", hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle bluetooth"))
hl.bind(mod .. " + SHIFT + A", hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle audio"))
hl.bind(mod .. " + SHIFT + E", hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle battery"))
hl.bind(mod .. " + SHIFT + S", hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle display"))
hl.bind(mod .. " + M", hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle calendar"))
hl.bind(mod .. " + I", hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle system"))

---------------------------------------------------------------------------
-- Notifications
---------------------------------------------------------------------------
hl.bind(mod .. " + N", hl.dsp.exec_cmd("qs ipc -c desktop call modes toggleDoNotDisturb"))

---------------------------------------------------------------------------
-- Volume and brightness keys
---------------------------------------------------------------------------
-- The shell makes the change and shows it. These work while locked too.
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("qs ipc -c desktop call keys mute"), { locked = true })
hl.bind("XF86AudioMicMute", hl.dsp.exec_cmd("qs ipc -c desktop call keys muteMicrophone"), { locked = true })
hl.bind(
	"XF86AudioRaiseVolume",
	hl.dsp.exec_cmd("qs ipc -c desktop call keys volumeUp"),
	{ locked = true, repeating = true }
)
hl.bind(
	"XF86AudioLowerVolume",
	hl.dsp.exec_cmd("qs ipc -c desktop call keys volumeDown"),
	{ locked = true, repeating = true }
)
hl.bind(
	"XF86MonBrightnessUp",
	hl.dsp.exec_cmd("qs ipc -c desktop call keys brightnessUp"),
	{ locked = true, repeating = true }
)
hl.bind(
	"XF86MonBrightnessDown",
	hl.dsp.exec_cmd("qs ipc -c desktop call keys brightnessDown"),
	{ locked = true, repeating = true }
)
