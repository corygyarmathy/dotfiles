-- Keybinds for the Quickshell desktop
-- Deployed as shell-binds.lua when cg.home.desktop.shell is "quickshell".

local mod = "SUPER"

---------------------------------------------------------------------------
-- Panels
---------------------------------------------------------------------------
-- SHIFT + the first letter of the domain, which keeps the plain letters for
-- their applications (B = firefox, W = window picker, A = togglesplit).
-- S is for screen, and E for energy. The calendar holds the messages, M.
hl.bind(mod .. " + SHIFT + W", hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle network"))
hl.bind(mod .. " + SHIFT + B", hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle bluetooth"))
hl.bind(mod .. " + SHIFT + A", hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle audio"))
hl.bind(mod .. " + SHIFT + E", hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle battery"))
hl.bind(mod .. " + SHIFT + S", hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle display"))
hl.bind(mod .. " + M", hl.dsp.exec_cmd("qs ipc -c desktop call panels toggle calendar"))

---------------------------------------------------------------------------
-- Notifications
---------------------------------------------------------------------------
hl.bind(mod .. " + N", hl.dsp.exec_cmd("qs ipc -c desktop call modes toggleDoNotDisturb"))
