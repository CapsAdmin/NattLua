-- a function from the source of nattlua that comparing the loop variable with something that is a
-- union of ranges made the variable it was compared with empty
analyze[==[
local function file_read(path: string): string return "" end
local function line_from_info(info--[[#: DebugGetInfo]], line--[[#: number]])--[[#: string | nil]]
	if info.source:sub(1, 1) == "@" then
		local lua = file_read(info.source:sub(2))
		local i = 1

		for str in (lua .. "\n"):gmatch("(.-)\n") do
			if line == i then return str end

			i = i + 1
		end
	end
end

local function func_line_from_info(
	info--[[#: DebugGetInfo]],
	line_override--[[#: number | nil]],
	fallback_info--[[#: string | nil]],
	nocomment--[[#: boolean | nil]]
)
	local line = line_from_info(info, line_override or info.linedefined)

	if line and line:find("%b()") then
		line = line:gsub("^%s*", ""):reverse():gsub("^%s*", ""):reverse() -- trim
		return line .. (
				nocomment and
				"" or
				" -- inlined function " .. (
					info.name or
					fallback_info or
					"__UNKNOWN__"
				)
			)
	end

	if info.source == "=[C]" then
		return "function " .. (info.name or fallback_info or "__UNKNOWN__") .. "(=[C])"
	end

	local str = "function " .. (info.name or fallback_info or "__UNKNOWN__")
	str = str .. "("
	local arg_line = {}

	if info.isvararg then
		table.insert(arg_line, "...")
	else
		for i = 1, info.nparams do
			local key, val = debug.getlocal(info.func--[[# as AnyFunction]], i)

			if not key then break end

			if key == "(*temporary)" then
				table.insert(arg_line, tostring(val))
			elseif key:sub(1, 1) ~= "(" then
				table.insert(arg_line, key)
			end
		end
	end

	str = str .. table.concat(arg_line, ", ")
	str = str .. ")"
	return str
end

return function(
	offset--[[#: 0 .. max | nil]],
	check_level--[[#: nil | function=(DebugGetInfo, number)>(nil | boolean)]]
)--[[#: string]]
	offset = offset or 0
	local str = ""
	local max_level = 0
	local min_level = offset

	for level = min_level, math.huge do
		if not debug.getinfo(level) then break end

		max_level = level
	end

	local extra_indent = 3
	local for_loop--[[#: string | nil]]
	local for_gen--[[#: string | nil]]

	for level = max_level, min_level, -1 do
		local info = debug.getinfo(level)

		if not info then break end

		if check_level and check_level(info, level) ~= nil then break end

		local normalized_level = -level + max_level
		local t = (" "):rep(normalized_level + extra_indent)
		if level == max_level then
			str = str .. normalized_level .. ": "
		elseif level ~= min_level then
			if info.source ~= "=[C]" then
				str = str .. "\n"
				local info = debug.getinfo(level + 1) or info
				str = str .. t .. func_line_from_info(info, info.currentline, nil, true) .. " >> \n"
			end

			str = str .. normalized_level .. ": "
			t = t:sub(4)
			str = str .. "\n"
			extra_indent = extra_indent + 1
		end
		§assert(tostring(variables.GetLocalOrGlobalValue(analyzer, types.LString("max_level"))) ~= "|", "max_level is empty")

	end

	return str
end

]==]
-- only tables without __eq are told apart by what they are, the others say it themselves
analyze[[
local type A = {kind = "a", a = number}
local type B = {kind = "b", b = number}
local type C = {kind = "c", c = number}
local x = _ as A | B | nil
local y = _ as A | C
attest.equal(x == y, _ as boolean)
attest.equal(x ~= y, _ as boolean)
local meta = {__eq = function(a: any, b: any) return "called" end}
local z = setmetatable({kind = "z"}, meta)
local both = _ as A | B | typeof z
attest.equal(both == y, _ as boolean | "called")
]]
