-- Monitor configuration
-- https://wiki.hypr.land/Configuring/Basics/Monitors/

-- Named monitor descriptors (keeps workspace rules readable)
local ultrawide = "desc:Dell Inc. DELL U3419W 1Y9Q5T2"
local secondary = "desc:Dell Inc. DELL U2515H X48H66CQ0D1L"

-- Fallback for any unrecognised monitor
hl.monitor({
	output = "",
	mode = "preferred",
	position = "auto",
	scale = 1,
})

-- The config is re-evaluated on reload as well as at startup (a rebuild
-- replaces the Home Manager symlinks, which Hyprland watches and reloads), so
-- decide the lid state here instead of in a one-shot hyprland.start handler.
-- The switch bindings below then handle transitions while running.
local function lid_closed()
	local handle = io.open("/proc/acpi/button/lid/LID0/state", "r")
	if not handle then
		return false
	end
	local state = handle:read("*a")
	handle:close()
	return state ~= nil and state:find("closed") ~= nil
end

-- Laptop built-in display
if lid_closed() then
	hl.monitor({ output = "eDP-1", disabled = true })
else
	hl.monitor({
		output = "eDP-1",
		mode = "preferred",
		position = "auto",
		scale = 1,
	})
end

-- Lid switch
hl.bind("switch:on:Lid Switch", function()
	hl.monitor({ output = "eDP-1", disabled = true })
end, { locked = true })

hl.bind("switch:off:Lid Switch", function()
	-- hl.monitor updates the rule already there, so `disabled` has to be undone.
	hl.monitor({ output = "eDP-1", disabled = false, mode = "preferred", position = "auto", scale = 1 })
end, { locked = true })

-- External displays
hl.monitor({
	output = ultrawide,
	mode = "preferred",
	position = "auto-left",
	scale = 1,
})

hl.monitor({
	output = secondary,
	mode = "preferred",
	position = "auto-right",
	scale = 1,
})

-- Workspace → monitor assignments
-- 1-5 on the ultrawide, 6-10 on the secondary
for i = 1, 5 do
	hl.workspace_rule({ workspace = tostring(i), monitor = ultrawide })
end

for i = 6, 10 do
	hl.workspace_rule({ workspace = tostring(i), monitor = secondary })
end
