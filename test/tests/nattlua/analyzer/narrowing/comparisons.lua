local variables = require("nattlua.analyzer.base.variables")

test("nested >= comparisons remove the numbers below each limit from a union of numbers", function()
	analyze[[
		local x: -3 | -2 | -1 | 0 | 1 | 2 | 3

		if x >= 0 then
			attest.equal<|x, 0|1|2|3|>
			if x >= 1 then
				attest.equal<|x, 1|2|3|>
			end
		end
	]]
end)

test("nested ifs that compare the same variable take one literal at a time out of the union", function()
	analyze[[
		local x: 1 | 2 | 3
		if x == 1 then
			attest.equal(x, 1)
		else
			attest.equal(x, _ as 2 | 3)
			if x == 2 then
				attest.equal(x, 2)
			else
				attest.equal(x, 3)
			end
		end
	]]
end)

test("a string that is not equal to a literal is still a string", function()
	analyze[[
		local function f(s: false | string)
			if s == "x" then
				attest.equal(s, _ as "x")
			elseif s == "y" then
				attest.equal(s, _ as "y")
			else
				attest.equal(s, _ as false | string)
			end
		end
	]]
end)

-- TODO: might be a duplicate of "a variable is narrowed by its truthiness and by a literal" in truthiness.lua
test("a comparison with a constant narrows to the constant", function()
	analyze[[
		local function f(s: false | string)
			if s == "x" then
				attest.equal(s, _ as "x")
			end
		end
	]]
end)

test("a comparison with < > <= >= narrows numbers and ranges", function()
	analyze[[
		local function f(x: number, y: 1 | 2 | 3)
			if x > 0 then attest.equal(x, _ as 0<..inf) end

			if 2 < y then attest.equal(y, 3) end
		end
	]]
end)

test("in a loop over a known list t[i] is the value at i where a comparison says i is above 1", function()
	analyze[[
		local t = {1, 2, 3}
		for i = 1, #t do
			if i > 1 then
				attest.equal(t[i], i)
			end
		end
	]]
end)

test("a comparison with what the analysis gave of a call narrows like one with the constant it is", function()
	analyze[[
		local function get() return "b" end
		local function f(k: "a" | "b" | "c", l: "a" | "b")
			if k == get() then
				attest.equal(k, _ as "b")
			end
			if k == l then
				attest.equal(k, _ as "a" | "b")
			end
		end
	]]
end)

test("what a condition says in a loop that runs any number of times is not widened", function()
	analyze[[
		local function f(list: {[number] = string})
			for _, v in ipairs(list) do
				if v == ".." then attest.equal(v, "..") end
			end
		end
	]]
end)

test("a variable that is one number narrows what it is compared with like the number does", function()
	analyze[[
		local function f(n: number)
			local m = 1
			if n < m then error("") end
			attest.equal(n, _ as 1 .. inf | nan)
		end
		local function g(n: number, min: ref (0 | 1))
			if n < min then error("") end
			return n
		end
		attest.equal(g(_ as number, 1), _ as 1 .. inf | nan)
	]]
end)

-- a function from the source of nattlua that comparing the loop variable with something that is a
-- union of ranges made the variable it was compared with empty
-- TODO: looks off, the only check is that a type is not printed as "|"
test("comparing a loop variable with a union of ranges does not make the variable it was compared with empty", function()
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
end)

test("only tables without __eq are told apart by what they are, the others say it themselves", function()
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
end)

test("what x == y says of two variables holds where it is true, and x ~= y where it is false", function()
	analyze[[
		local function g1(a: "a" | "b", b: "a" | "b")
			if a == b then
				if a == "a" then attest.equal(b, _ as "a") end
			end
		end
		local function g2(a: "a" | "b", b: "a" | "b")
			if a ~= b then return end
			if a == "a" then attest.equal(b, _ as "a") end
		end
		local function g3(a: "a" | "b", b: "a" | "b")
			if a ~= b then return end
			attest.equal(b, _ as "a" | "b")
		end
	]]
end)

test("two variables or fields that are equal narrow each other until one is given another value", function()
	analyze[[
		-- also for a field of each, and after an or that returns when either part of it is true, and not when one of them
		-- is given another value or after an if they are the same in
		local type AB = "a" | "b"
		local function reassigned(a: AB, b: AB, c: AB)
			if a ~= b then return end
			a = c
			if a == "a" then attest.equal(b, _ as AB) end
		end
		local function after_eq(a: AB, b: AB)
			if a == b then end
			if a == "a" then attest.equal(b, _ as AB) end
		end
		local function no_return(a: AB, b: AB)
			if a ~= b then local x = 1 end
			if a == "a" then attest.equal(b, _ as AB) end
		end
		local function in_else(a: AB, b: AB)
			if a ~= b then
				if a == "a" then attest.equal(b, _ as "b") end
			else
				if a == "a" then attest.equal(b, _ as "a") else attest.equal(b, _ as "b") end
			end
		end
		local function with_or(a: AB, b: AB, c: boolean)
			if a ~= b or c then return end
			if a == "a" then attest.equal(b, _ as "a") end
		end
		local function nested_return(a: AB, b: AB, c: boolean)
			if a ~= b then
				if c then return end
			end
			if a == "a" then attest.equal(b, _ as AB) end
		end
		local type A = {Type = "a", x = number}
		local type B = {Type = "b", y = string}
		local function fields(a: A | B, b: A | B)
			if a.Type ~= b.Type then return end
			if a.Type == "a" then
				attest.equal(a, _ as A)
				attest.equal(b, _ as A)
				attest.equal(b.x, _ as number)
			else
				attest.equal(b, _ as B)
			end
		end
		local function in_branch(a: A | B, b: A | B)
			if a.Type == b.Type then
				if b.Type == "b" then attest.equal(a, _ as B) end
			end
		end
	]]
end)

test("x == 1 makes x 1 in the if, and x is what it was after it", function()
	analyze([[
		local x: 1 | 2 | 3

		if x == 1 then
			attest.equal(x, 1)
		end

		attest.equal(x, _ as 1 | 2 | 3)
	]])
end)

test("x ~= 1 takes 1 out of x in the if, and x is what it was after it", function()
	analyze([[
		local x: 1 | 2 | 3

		if x ~= 1 then
			attest.equal(x, _ as 2 | 3)
		end

		attest.equal(x, _ as 1 | 2 | 3)
	]])
end)

test("x == a string makes x that string in the if", function()
	analyze([[
		local cmd_type: "move" | "stop"

		if cmd_type == "move" then
			attest.equal(cmd_type, "move")
		end
	]])
end)

test("any number is 10 in an if on x == 10, and any number again after it", function()
	analyze([[
		local x: number

		if x == 10 then
			attest.equal(x, 10)
		end

		-- After equality block, x widens back to number
		attest.equal(x, _ as number)
	]])
end)

test("comparing with something that can be nil does not change what the other side is", function()
	local diagnostics = diagnose[=[
		local function use(s: string) end

		local function f(a: string, b: string | nil)
			if b ~= a then use(a) end
			if a ~= b then use(a) end
			if b == a then use(a) else use(a) end
		end
	]=]
	equal(#diagnostics, 0)
end)

test("comparing two unions narrows each to the ones that can be equal", function()
	local diagnostics = diagnose[=[
		local function f(a: 1 | 2 | 3, b: 2 | 3 | 4)
			if a == b then
				attest.equal(a, _ as 2 | 3)
				attest.equal(b, _ as 2 | 3)
			end
		end
	]=]
	equal(#diagnostics, 0)
end)
