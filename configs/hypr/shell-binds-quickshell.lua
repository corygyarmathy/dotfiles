-- Keybinds for the Quickshell desktop
-- Deployed as shell-binds.lua when cg.home.desktop.shell is "quickshell".

local mod = "SUPER"

---------------------------------------------------------------------------
-- Quick settings
---------------------------------------------------------------------------
-- SHIFT + the first letter of the domain, which keeps the plain letters for
-- their applications (B = firefox, W = window picker, A = togglesplit).
hl.bind(mod .. " + SHIFT + W", hl.dsp.exec_cmd("qs ipc -c desktop call panels quickSettings wifi"))
hl.bind(mod .. " + SHIFT + B", hl.dsp.exec_cmd("qs ipc -c desktop call panels quickSettings bluetooth"))
hl.bind(mod .. " + SHIFT + A", hl.dsp.exec_cmd("qs ipc -c desktop call panels quickSettings audio"))
