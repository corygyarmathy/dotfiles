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
