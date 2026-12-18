_G.TEST = true
local EditorHelper = require("language_server.editor_helper")
local fs = require("nattlua.other.fs")
-- the definition of a field is where it is said what it is: the name in the type, or in the table when it is made, or
-- where it is first written. A global is where it is first given a value, whatever the value is. Each case is the text
-- with the cursor at ^ and the place that is gone to at $ (in the file that has it, which is main.nlua if it is not
-- said)
local cases = {
	{
		name = "a string that is the key of a field in a constructor",
		main = "local t = {[$\"foo\"] = 1}\nprint(t.^foo)\n",
	},
	{
		name = "a string that is the key of a field when it is first written",
		main = "local t = {}\nt[$\"x\"] = 1\nprint(t.^x)\n",
	},
	{
		name = "a name that is made of a string is where the string is written",
		main = "local META = {}\nMETA.__index = META\nlocal function GetSet(meta, name, default)\n\tmeta[name] = default\n\tmeta[\"Get\" .. name] = function(self) return self[name] end\nend\nGetSet(META, $\"Origin\", false)\nlocal obj = setmetatable({}, META)\nprint(obj:^GetOrigin())\n",
	},
	{
		name = "the name of a field in a constructor, and not the value of it",
		main = "local t = {$foo = 1}\nprint(t.^foo)\n",
	},
	{
		name = "the name of a field in the type, and not the type of it",
		main = "type Point = {$x = number}\nlocal function f(p: Point) return p.^x end\n",
	},
	{
		name = "the type of a table that is made with the type is where the field is said",
		main = "type Point = {$x = number}\nlocal p: Point = {x = 1}\nprint(p.^x)\n",
	},
	{
		name = "a field that is written after the table is made is where it is first written",
		main = "local t = {}\nt.$x = 1\nt.x = 2\nprint(t.^x)\n",
	},
	{
		name = "a field that is given to self by a method",
		main = "local M = {}\nM.__index = M\nfunction M:Set() self.$v = 1 end\nfunction M:Get() return self.^v end\n",
	},
	{
		name = "a method that is called on a value of the class",
		main = "local M = {}\nM.__index = M\nfunction M:$Foo() end\nlocal o = setmetatable({}, M)\no:^Foo()\n",
	},
	{
		name = "the type of a module that is imported, from the table that is given to a function of it",
		lib = "local lib = {}\ntype lib.Config = {$size = number}\nfunction lib.make(c: lib.Config) return c.size end\nreturn lib\n",
		main = "local lib = import(\"./lib.nlua\")\nprint(lib.make({^size = 3}))\n",
		open_all = true,
	},
	{
		name = "a global that is given a number",
		main = "$foo = 1\nprint(^foo)\n",
	},
	{
		name = "a global that is given a string",
		main = "$foo = \"s\"\nprint(^foo)\n",
	},
	{
		name = "a global that is given a table",
		main = "$foo = {}\nprint(^foo)\n",
	},
	{
		name = "a global that is given a function",
		main = "$foo = function() end\n^foo()\n",
	},
	{
		name = "a global that is given an any, which other values are too",
		main = "$foo = _ as any\nlocal bar = _ as any\nprint(^foo, bar)\n",
	},
	{
		name = "a global that is given a value of a type",
		main = "$foo = _ as number\nprint(^foo)\n",
	},
	{
		name = "a global is where it is first given a value",
		main = "$foo = 1\nfoo = 2\nprint(^foo)\n",
	},
	{
		name = "a global that is given the value of a local, and not the local",
		main = "local x = 1\n$foo = x\nprint(^foo)\n",
	},
	{
		name = "a local that is given the value of another local, and not the other local",
		main = "local x = 1\nlocal $y = x\nprint(^y)\n",
	},
	{
		name = "a local that is given the value of a parameter, and not the parameter",
		main = "local function f(p: number)\n\tlocal $y = p\n\treturn ^y\nend\n",
	},
	{
		name = "the variable of a numeric for loop",
		main = "for $i = 1, 2 do\n\tprint(^i)\nend\n",
	},
	{
		name = "the variable of a generic for loop",
		main = "for _, $v in ipairs({1, 2}) do\n\tprint(^v)\nend\n",
	},
	{
		name = "a local function is where its name is",
		main = "local function $f() end\n^f()\n",
	},
	{
		name = "a local function that calls itself",
		main = "local function $f(n)\n\tif n > 0 then return ^f(n - 1) end\nend\n",
	},
	{
		name = "a local that a condition narrowed",
		main = "local $x = _ as number | nil\nif x then\n\tprint(^x)\nend\n",
	},
}

for _, case in ipairs(cases) do
	local dir = os.tmpname()
	os.remove(dir)
	assert(os.execute("mkdir -p " .. dir))
	local texts = {["main.nlua"] = case.main, ["lib.nlua"] = case.lib}
	local expect_name, expect_start, cursor
	local clean = {}

	for name, text in pairs(texts) do
		local marks = {}

		-- the marks are taken away from the end, so what is before it is where it was
		for _, mark in ipairs{"^", "$"} do
			local at = text:find(mark, 1, true)

			if at then
				marks[#marks + 1] = {mark = mark, at = at}
			end
		end

		table.sort(marks, function(a, b) return a.at > b.at end)

		for _, m in ipairs(marks) do
			text = text:sub(1, m.at - 1) .. text:sub(m.at + 1)
		end

		-- a mark is where it was in the text without the marks that came before it
		table.sort(marks, function(a, b) return a.at < b.at end)

		for i, m in ipairs(marks) do
			m.at = m.at - (i - 1)

			if m.mark == "^" then cursor = {name = name, at = m.at} else expect_name, expect_start = name, m.at end
		end

		clean[name] = text
		fs.write(dir .. "/" .. name, text)
	end

	local helper = EditorHelper.New()
	helper:SetWorkingDirectory(dir)
	helper:Initialize()
	local main = dir .. "/main.nlua"
	helper:OpenFile(main, clean["main.nlua"])
	assert(helper:EnsureAnalyzed(main))

	if case.open_all then
		helper:OpenFile(dir .. "/lib.nlua", clean["lib.nlua"])
		assert(helper:EnsureAnalyzed(dir .. "/lib.nlua"))
	end

	local before = clean[cursor.name]:sub(1, cursor.at - 1)
	local line = select(2, before:gsub("\n", ""))
	local character = #before - (before:match(".*\n()") or 1) + 1

	if not before:find("\n") then character = #before end

	local node = helper:GetDefinition(dir .. "/" .. cursor.name, line, character)

	if not node then error(case.name .. ": there is no definition", 0) end

	local start = node:GetStartStop()
	local source = (node:GetSourcePath() or main):gsub("^@", ""):gsub("^" .. dir .. "/", "")
	local got = source .. ":" .. start
	local expected = expect_name .. ":" .. expect_start

	if got ~= expected then error(case.name .. "\nexpected " .. expected .. "\ngot " .. got, 0) end

	os.execute("rm -rf " .. dir)
end
