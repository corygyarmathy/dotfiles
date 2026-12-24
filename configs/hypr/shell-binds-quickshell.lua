-- Keybinds for the Quickshell desktop
-- Deployed as shell-binds.lua when cg.home.desktop.shell is "quickshell".

-- The names after "desktop:" are in configs/quickshell/services/Shortcuts.qml.

local mod = "SUPER"

---------------------------------------------------------------------------
-- Launcher
---------------------------------------------------------------------------
hl.bind(mod .. " + R", hl.dsp.global("desktop:launcher-apps"), { description = "Applications" })
hl.bind(mod .. " + W", hl.dsp.global("desktop:launcher-windows"), { description = "Open windows" })
hl.bind(mod .. " + P", hl.dsp.global("desktop:launcher-projects"), { description = "Projects" })
hl.bind(mod .. " + SHIFT + V", hl.dsp.global("desktop:launcher-clipboard"), { description = "Clipboard history" })
hl.bind(mod .. " + slash", hl.dsp.global("desktop:launcher-keybinds"), { description = "Keybinds" })

---------------------------------------------------------------------------
-- Panels
---------------------------------------------------------------------------
-- SHIFT + the first letter of the domain, which keeps the plain letters for
-- their applications (B = firefox, W = window picker, A = togglesplit).
-- S is for screen, and E for energy. The calendar holds the messages, M, and
-- the system panel the information, I.
hl.bind(mod .. " + SHIFT + W", hl.dsp.global("desktop:panel-network"), { description = "Network" })
hl.bind(mod .. " + SHIFT + B", hl.dsp.global("desktop:panel-bluetooth"), { description = "Bluetooth" })
hl.bind(mod .. " + SHIFT + A", hl.dsp.global("desktop:panel-audio"), { description = "Audio" })
hl.bind(mod .. " + SHIFT + E", hl.dsp.global("desktop:panel-battery"), { description = "Battery" })
hl.bind(mod .. " + SHIFT + S", hl.dsp.global("desktop:panel-display"), { description = "Display" })
hl.bind(mod .. " + M", hl.dsp.global("desktop:panel-calendar"), { description = "Calendar and notifications" })
hl.bind(mod .. " + I", hl.dsp.global("desktop:panel-system"), { description = "System" })
hl.bind(mod .. " + escape", hl.dsp.global("desktop:panel-session"), { description = "Lock, suspend or power off" })

---------------------------------------------------------------------------
-- Notifications
---------------------------------------------------------------------------
hl.bind(mod .. " + N", hl.dsp.global("desktop:do-not-disturb"), { description = "Do not disturb" })

---------------------------------------------------------------------------
-- Volume and brightness keys
---------------------------------------------------------------------------
-- The shell makes the change and shows it. These work while locked too.
hl.bind("XF86AudioMute", hl.dsp.global("desktop:mute"), { locked = true, description = "Mute" })
hl.bind(
	"XF86AudioMicMute",
	hl.dsp.global("desktop:mute-microphone"),
	{ locked = true, description = "Mute microphone" }
)
hl.bind(
	"XF86AudioRaiseVolume",
	hl.dsp.global("desktop:volume-up"),
	{ locked = true, repeating = true, description = "Volume up" }
)
hl.bind(
	"XF86AudioLowerVolume",
	hl.dsp.global("desktop:volume-down"),
	{ locked = true, repeating = true, description = "Volume down" }
)
hl.bind(
	"XF86MonBrightnessUp",
	hl.dsp.global("desktop:brightness-up"),
	{ locked = true, repeating = true, description = "Brightness up" }
)
hl.bind(
	"XF86MonBrightnessDown",
	hl.dsp.global("desktop:brightness-down"),
	{ locked = true, repeating = true, description = "Brightness down" }
)
