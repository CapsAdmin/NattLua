-- analyzed once with IS_A true and once with it false, each time with a global environment of its own
if IS_A then
	local a = STATE_VALUE + 1
else
	local b = STATE_VALUE + 2
end

local function uncalled(x--[[#: StateType]])
	return STATE_VALUE + x
end
