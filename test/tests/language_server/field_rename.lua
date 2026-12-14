_G.TEST = true
local EditorHelper = require("language_server.editor_helper")
local fs = require("nattlua.other.fs")
-- what is renamed when a field is: every place that is the field of the same table, which is what the table is
-- wherever it was copied to, and what the type of it says. Each case is the text before, with the cursor at ^, and
-- the text after the field is renamed to RENAMED, in the file that has the cursor and in the files it imports
-- a field that is made by a function from a string that it is given, as GetSet is
local HELPER = "local META = {}\nMETA.__index = META\nlocal function GetSet(meta, name, default)\n\tmeta[name] = default\n\tmeta[\"Get\" .. name] = function(self) return self[name] end\n\tmeta[\"Set\" .. name] = function(self, val) self[name] = val return self end\nend\nGetSet(META, \"Origin\", false)\nlocal obj = setmetatable({}, META)\n"
local cases = {
	{
		name = "a string that is the key of a field is the same field as the name of it",
		files = {
			["main.nlua"] = {
				before = "local t = {[\"foo\"] = 1}\nprint(t[\"foo\"], t.^foo)\nt[\"foo\"] = 2\nlocal k = \"foo\"\nprint(t[k])\n",
				after = "local t = {[\"RENAMED\"] = 1}\nprint(t[\"RENAMED\"], t.RENAMED)\nt[\"RENAMED\"] = 2\nlocal k = \"foo\"\nprint(t[k])\n",
			},
		},
	},
	{
		name = "the name of a field is renamed from a string that is the key of it",
		files = {
			["main.nlua"] = {
				before = "local t = {foo = 1}\nprint(t[\"^foo\"])\n",
				after = "local t = {RENAMED = 1}\nprint(t[\"RENAMED\"])\n",
			},
		},
	},
	{
		name = "a field of a constructor is the field of the variables that have the table",
		files = {
			["main.nlua"] = {
				before = "local t = {^foo = 1}\nprint(t.foo)\nt.foo = 2\nlocal u = t\nprint(u.foo)\n",
				after = "local t = {RENAMED = 1}\nprint(t.RENAMED)\nt.RENAMED = 2\nlocal u = t\nprint(u.RENAMED)\n",
			},
		},
	},
	{
		name = "the same field is renamed from where it is used",
		files = {
			["main.nlua"] = {
				before = "local t = {foo = 1}\nprint(t.^foo)\nt.foo = 2\n",
				after = "local t = {RENAMED = 1}\nprint(t.RENAMED)\nt.RENAMED = 2\n",
			},
		},
	},
	{
		name = "a field of a type is the field of the tables that are given the type",
		files = {
			["main.nlua"] = {
				before = "type Point = {^x = number, y = number}\nlocal function len(p: Point) return p.x + p.y end\nlocal p: Point = {x = 1, y = 2}\nprint(p.x)\n",
				after = "type Point = {RENAMED = number, y = number}\nlocal function len(p: Point) return p.RENAMED + p.y end\nlocal p: Point = {RENAMED = 1, y = 2}\nprint(p.RENAMED)\n",
			},
		},
	},
	{
		name = "a table that is given to a function is the table of the type of the parameter",
		files = {
			["main.nlua"] = {
				before = "type Opts = {^size = number}\nlocal function f(o: Opts) return o.size end\nprint(f({size = 3}))\n",
				after = "type Opts = {RENAMED = number}\nlocal function f(o: Opts) return o.RENAMED end\nprint(f({RENAMED = 3}))\n",
			},
		},
	},
	{
		name = "tables that are not the same table do not share a field of the same name",
		files = {
			["main.nlua"] = {
				before = "local a = {^name = \"a\"}\nlocal b = {name = \"b\"}\nprint(a.name, b.name)\n",
				after = "local a = {RENAMED = \"a\"}\nlocal b = {name = \"b\"}\nprint(a.RENAMED, b.name)\n",
			},
		},
	},
	{
		name = "two types with a field of the same name are not the same field",
		files = {
			["main.nlua"] = {
				before = "type Point = {^x = number}\ntype Vec = {x = number}\nlocal p: Point = {x = 1}\nlocal v: Vec = {x = 2}\nprint(p.x, v.x)\n",
				after = "type Point = {RENAMED = number}\ntype Vec = {x = number}\nlocal p: Point = {RENAMED = 1}\nlocal v: Vec = {x = 2}\nprint(p.RENAMED, v.x)\n",
			},
		},
	},
	{
		name = "a field that is read through a union is the field of all of them",
		files = {
			["main.nlua"] = {
				before = "type A = {^kind = \"a\"}\ntype B = {kind = \"b\"}\nlocal function f(v: A | B) return v.kind end\n",
				after = "type A = {RENAMED = \"a\"}\ntype B = {RENAMED = \"b\"}\nlocal function f(v: A | B) return v.RENAMED end\n",
			},
		},
	},
	{
		name = "a field of a table that a function returns",
		files = {
			["main.nlua"] = {
				before = "local function make() return {^id = 1} end\nlocal x = make()\nprint(x.id)\nlocal y = make()\nprint(y.id)\n",
				after = "local function make() return {RENAMED = 1} end\nlocal x = make()\nprint(x.RENAMED)\nlocal y = make()\nprint(y.RENAMED)\n",
			},
		},
	},
	{
		name = "a method is the method of the values of the class, and not of another class",
		files = {
			["main.nlua"] = {
				before = "local A = {}\nA.__index = A\nfunction A:^Update() end\nlocal B = {}\nB.__index = B\nfunction B:Update() end\nlocal a = setmetatable({}, A)\nlocal b = setmetatable({}, B)\na:Update()\nb:Update()\n",
				after = "local A = {}\nA.__index = A\nfunction A:RENAMED() end\nlocal B = {}\nB.__index = B\nfunction B:Update() end\nlocal a = setmetatable({}, A)\nlocal b = setmetatable({}, B)\na:RENAMED()\nb:Update()\n",
			},
		},
	},
	{
		name = "a method of a class that is called on a value of a class that has it as its metatable",
		files = {
			["main.nlua"] = {
				before = "local Base = {}\nBase.__index = Base\nfunction Base:^Run() end\nlocal Sub = setmetatable({}, {__index = Base})\nSub.__index = Sub\nlocal s = setmetatable({}, Sub)\ns:Run()\n",
				after = "local Base = {}\nBase.__index = Base\nfunction Base:RENAMED() end\nlocal Sub = setmetatable({}, {__index = Base})\nSub.__index = Sub\nlocal s = setmetatable({}, Sub)\ns:RENAMED()\n",
			},
		},
	},
	{
		name = "a field that a method gives to self is the field of the values of the class, also if it is never called",
		files = {
			["main.nlua"] = {
				before = "local META = {}\nMETA.__index = META\nfunction META:Add() self.^n = (self.n or 0) + 1 end\nlocal obj = setmetatable({n = 0}, META)\nprint(obj.n)\n",
				after = "local META = {}\nMETA.__index = META\nfunction META:Add() self.RENAMED = (self.RENAMED or 0) + 1 end\nlocal obj = setmetatable({RENAMED = 0}, META)\nprint(obj.RENAMED)\n",
			},
		},
	},
	{
		name = "a field that is made by a function from a string is renamed with the string and the names that are made of it",
		files = {
			["main.nlua"] = {
				before = HELPER .. "print(obj.^Origin)\nprint(obj:GetOrigin())\nobj:SetOrigin(true)\n",
				after = (HELPER:gsub("\"Origin\"", "\"RENAMED\"")) .. "print(obj.RENAMED)\nprint(obj:GetRENAMED())\nobj:SetRENAMED(true)\n",
			},
		},
		new_name = "RENAMED",
	},
	{
		name = "a name that is made of strings is renamed from the part of it that is the string it is given",
		new_name = "GetFoo",
		files = {
			["main.nlua"] = {
				before = HELPER .. "print(obj.Origin)\nprint(obj:^GetOrigin())\nobj:SetOrigin(true)\n",
				after = (HELPER:gsub("\"Origin\"", "\"Foo\"")) .. "print(obj.Foo)\nprint(obj:GetFoo())\nobj:SetFoo(true)\n",
			},
		},
	},
	{
		name = "a name that is renamed where the code that makes it has the text is renamed where it is written only",
		new_name = "FetchOrigin",
		files = {
			["main.nlua"] = {
				before = HELPER .. "print(obj.Origin)\nprint(obj:^GetOrigin())\nobj:SetOrigin(true)\n",
				after = HELPER .. "print(obj.Origin)\nprint(obj:FetchOrigin())\nobj:SetOrigin(true)\n",
			},
		},
		notes = true,
	},
	{
		name = "a function of a module that is imported",
		files = {
			["lib.nlua"] = {
				before = "local lib = {}\nfunction lib.double(n: number) return n * 2 end\nreturn lib\n",
				after = "local lib = {}\nfunction lib.RENAMED(n: number) return n * 2 end\nreturn lib\n",
			},
			["main.nlua"] = {
				before = "local lib = import(\"./lib.nlua\")\nprint(lib.^double(2))\n",
				after = "local lib = import(\"./lib.nlua\")\nprint(lib.RENAMED(2))\n",
			},
		},
		open_all = true,
	},
	{
		name = "a field of a type of a module that is imported, from the table that is given to a function of it",
		files = {
			["lib.nlua"] = {
				before = "local lib = {}\ntype lib.Config = {size = number}\nfunction lib.make(c: lib.Config) return c.size end\nreturn lib\n",
				after = "local lib = {}\ntype lib.Config = {RENAMED = number}\nfunction lib.make(c: lib.Config) return c.RENAMED end\nreturn lib\n",
			},
			["main.nlua"] = {
				before = "local lib = import(\"./lib.nlua\")\nprint(lib.make({^size = 3}))\n",
				after = "local lib = import(\"./lib.nlua\")\nprint(lib.make({RENAMED = 3}))\n",
			},
		},
		open_all = true,
	},
}

for _, case in ipairs(cases) do
	local dir = os.tmpname()
	os.remove(dir)
	assert(os.execute("mkdir -p " .. dir))
	local helper = EditorHelper.New()
	helper:SetWorkingDirectory(dir)
	helper:Initialize()
	local main = dir .. "/main.nlua"
	local cursor_line, cursor_character
	local texts = {}

	for name, file in pairs(case.files) do
		local before = file.before
		local at = before:find("^", 1, true)

		if at then
			local upto = before:sub(1, at - 1)
			cursor_line = select(2, upto:gsub("\n", ""))
			cursor_character = #upto - (upto:match(".*\n()") or 1) + 1

			if not upto:find("\n") then cursor_character = #upto end

			before = before:sub(1, at - 1) .. before:sub(at + 1)
			assert(name == "main.nlua", "the cursor is in main.nlua")
		end

		texts[name] = before
		fs.write(dir .. "/" .. name, before)
	end

	helper:OpenFile(main, texts["main.nlua"])
	assert(helper:EnsureAnalyzed(main))

	-- the files are open in the editor, each of them analyzed for itself
	if case.open_all then
		for name in pairs(case.files) do
			if name ~= "main.nlua" then
				helper:OpenFile(dir .. "/" .. name, texts[name])
				assert(helper:EnsureAnalyzed(dir .. "/" .. name))
			end
		end
	end

	local edits, notes = helper:GetRenameInstructions(main, cursor_line, cursor_character, case.new_name or "RENAMED")
	assert(edits)
	-- what could not be followed is told, and nothing else is
	assert((#notes > 0) == (case.notes == true), case.name .. ": " .. table.concat(notes, "; "))
	local by_file = {}

	for _, edit in ipairs(edits) do
		local name = (edit.path or main):gsub("^" .. dir .. "/", "")
		by_file[name] = by_file[name] or {}
		table.insert(by_file[name], edit)
	end

	for name, file in pairs(case.files) do
		local text = texts[name]
		local list = by_file[name] or {}
		-- from the end, as what is before it is not moved
		table.sort(list, function(a, b) return a.start > b.start end)

		for _, edit in ipairs(list) do
			text = text:sub(1, edit.start - 1) .. edit.to .. text:sub(edit.stop + 1)
		end

		local expected = file.after:gsub("%^", "")

		if text ~= expected then
			error(case.name .. " (" .. name .. ")\nexpected:\n" .. expected .. "\ngot:\n" .. text, 0)
		end
	end

	os.execute("rm -rf " .. dir)
end
