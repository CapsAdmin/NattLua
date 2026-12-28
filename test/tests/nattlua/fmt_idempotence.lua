local helper = require("test.helpers.fmt_idempotence")

local function format(code, path)
	local out, err = helper.Format(code, path or "test.lua")
	assert(out, err)
	return out
end

-- formatting code that is formatted does not change it, there is no second or third pass that fixes up the first
local function idempotent(code, path)
	local first, second = helper.Check(code, path or "test.lua")
	assert(first, second)

	if first ~= second then
		local line, a, b = helper.FirstDifference(first, second)
		print("first pass and second pass are different at line " .. line)
		print("first:  " .. a)
		print("second: " .. b)
	end

	equal(second, first, 2)
	return first
end

-- the same code written in a different way is formatted in the same way
local function same(...)
	local variants = {...}
	local expected = idempotent(variants[1])

	for i = 2, #variants do
		equal(idempotent(variants[i]), expected, 2)
	end

	return expected
end

-- no line has only an indent or a space at the end of it
local function no_trailing_whitespace(code)
	local out = idempotent(code)

	for line in out:gmatch("[^\n]+") do
		if line:find("[ \t]$") then
			error("line with whitespace at the end: " .. line:gsub("\t", "\\t"), 2)
		end
	end

	return out
end

do -- semicolons that are not emitted leave nothing behind
	local out = no_trailing_whitespace[[
		local t = setmetatable({}, {
			__index = function(tab, t)
				local s = colorize(t); tab[t] = s; return s
			end,
		})
		local a = 1;
		local b = 2;;
		a = b; b = a
	]]
	equal(out:find(";", nil, true), nil)
	-- a semicolon that is followed by a parenthesis is needed
	local out = idempotent[[
		local a = 1
		;(a or print)(1)
	]]
	equal(out:find(";", nil, true) ~= nil, true)
	-- also when it is not in the code, but it is where the statement starts with a parenthesis after emitting
	idempotent[=[
		local map = self.x or {}--[[# as Map<|number, number|>]]
		;(self--[[# as any]]).x = map
		map[1] = 2
	]=]
end

do -- how long a line is depends on the code and not on how it was written
	same(
		[[ctx.out(format("%08x  %-5s %s%s\n", ctx.addr + pos, text, concat(operands, ", "), extra))]],
		[[ctx.out(
			format(
				"%08x  %-5s %s%s\n",
				ctx.addr + pos,
				text,
				concat(operands, ", "),
				extra
			)
		)]]
	)
	same(
		[[if keep_current(snapshot.values[key], snapshot.copies[key], value, module[key]) then module[key] = value end]],
		[[if
			keep_current(snapshot.values[key], snapshot.copies[key], value, module[key])
		then
			module[key] = value
		end]]
	)
	same([[local x = {a = 1, b = 2, c = 3}]], [[local x = {
			a = 1,
			b = 2,
			c = 3
		}]])
	same([[foo(function() return 1 end, 2)]], [[foo(
			function()
				return 1
			end,
			2
		)]])
end

do -- a call with a table and a function that is longer than a line
	idempotent[[
		setmetatable(properties_escapes, {
			__index = function(_, char)
				return char
			end,
		})
	]]
	idempotent[[
		with_lists({{"a", words}, {"b", {"other1", "other2"}}, {
			"c",
			function()
				return {"x"}
			end,
		}}, function()
			return 1
		end)
	]]
end

do -- functions with a block as an argument
	idempotent[[
		react.UseEffect(||-> do
			return ||-> do
				log[#log + 1] = "inner cleanup"
			end
		end, {})
	]]
	idempotent[[
		foo(|a, b| -> do
			local x = a + b
			return x
		end)
	]]
end

do -- ternaries
	idempotent[[
		local x = a ? b : c
		x ..= a == "s" ? ".f32" : ".f64"
		local s = true ? "NULL" : format("a", k)
	]]
end

do -- a list that starts with a line comment is broken over lines
	local function formatted(code, expected, path)
		equal(idempotent(code, path), expected .. "\n", 2)
		equal(idempotent(expected, path), expected .. "\n", 2)
	end

	-- calls
	formatted("f(\n-- c\na, b)", "f(\n\t-- c\n\ta,\n\tb\n)")
	formatted("f(\n-- c\n-- d\na)", "f(\n\t-- c\n\t-- d\n\ta\n)")
	formatted("f(\n--[[ c ]] -- d\na)", "f(\n\t--[[ c ]] -- d\n\ta\n)")
	formatted("f( -- c\na, b)", "f( -- c\n\ta,\n\tb\n)")
	formatted(
		"f(\n-- c\n(a or b), g(\n-- d\nc))",
		"f(\n\t-- c\n\t(a or b),\n\tg(\n\t\t-- d\n\t\tc\n\t)\n)"
	)
	formatted("f(\n-- c\n[[x]])", "f(\n\t-- c\n\t[[x]]\n)")
	formatted("f(\n-- c\n{a = 1})", "f(\n\t-- c\n\t{a = 1}\n)")
	formatted(
		"f(\n-- c\na, function() return 1 end)",
		"f(\n\t-- c\n\ta,\n\tfunction()\n\t\treturn 1\n\tend\n)"
	)
	-- calls without parentheses in the code
	formatted("f -- c\n'x'", "f( -- c\n\t\"x\"\n)")
	formatted("f -- c\n[[x]]", "f -- c\n[[x]]")
	idempotent("do f'" .. ("x"):rep(200) .. "' end")
	-- there is no first element, or the comment is after the last one
	formatted("f(\n-- c\n)", "f( -- c\n)")
	formatted("f(a\n-- c\n)", "f(a -- c\n)")
	-- parameters
	formatted(
		"local function f(\n-- c\na, b) end",
		"local function f(\n\t-- c\n\ta,\n\tb\n) end"
	)
	formatted(
		"local f = function(\n-- c\na--[[#: number]], ...) end",
		"local f = function(\n\t-- c\n\ta--[[#: number]],\n\t...\n) end"
	)
	-- function types and what they return
	formatted(
		"local type F = function=(\n-- c\nnumber, string)>(nil)",
		"local type F = function=(\n\t-- c\n\tnumber,\n\tstring\n)>(nil)",
		"test.nlua"
	)
	formatted(
		"local type F = function=(\n-- c\na: number, b: string)>(\n-- d\nnumber, string)",
		"local type F = function=(\n\t-- c\n\ta: number,\n\tb: string\n)>(\n\t-- d\n\tnumber,\n\tstring\n)",
		"test.nlua"
	)
	formatted(
		"--[[#local type F = function=(\n-- c\na: number)>(\n-- d\nnumber)]]",
		"--[[#local type F = function=(\n\t-- c\n\ta: number\n)>(\n\t-- d\n\tnumber\n)]]"
	)
	-- a comment that is stripped does not break the list
	local config = helper.GetConfig()
	config.emitter.strip_comments = true
	equal(helper.Format("f(\n-- c\na, b)", "test.lua", config), "f(a, b)")
end

do -- the length of a node is measured by emitting it, and that must not change what is emitted
	local code = [[
		local function f(a, b)
			if a then return b end
			return a ? b : f(a, b)
		end
	]]
	equal(format(code), format(code), 2)
end

do -- the sources of nattlua are formatted already
	local fs = require("nattlua.other.fs")
	-- the comment of the line before a type comment is moved into the type comment
	local known = {["nattlua/other/bit.lua"] = true}

	local function walk(dir)
		for _, name in ipairs(fs.get_files(dir)) do
			local path = dir .. "/" .. name

			if fs.is_directory(path) then
				walk(path)
			elseif (path:sub(-4) == ".lua" or path:sub(-5) == ".nlua") and not known[path] then
				local code = assert(fs.read(path))
				local first, second = helper.Check(code, path)

				if first then
					if first ~= second then
						local line, a, b = helper.FirstDifference(first, second)
						print(path .. ":" .. line .. " is formatted differently the second time")
						print("first:  " .. a)
						print("second: " .. b)
					end

					equal(second, first, 2)
				end
			end
		end
	end

	walk("nattlua")
end

-- a directory of code to try it on, like NATTLUA_FMT_CORPUS=/path/to/goluwa3
local corpus = os.getenv("NATTLUA_FMT_CORPUS")

if corpus then
	local p = assert(
		io.popen(
			"find " .. corpus .. " \\( -name '*.lua' -o -name '*.nlua' \\) -not -path '*/.git/*' | sort"
		)
	)
	local checked = 0

	for path in p:lines() do
		local code = assert(io.open(path, "rb")):read("*a")
		local first, second = helper.Check(code, path)

		if first then
			checked = checked + 1

			if first ~= second then
				local line, a, b = helper.FirstDifference(first, second)
				print(path .. ":" .. line .. " is formatted differently the second time")
				print("first:  " .. a)
				print("second: " .. b)
			end

			equal(second, first, 2)
		end
	end

	p:close()
	print("formatted twice: " .. checked .. " files of " .. corpus)
end
