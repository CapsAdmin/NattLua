-- generates nattlua/glua_base.nlua from the json release of https://github.com/luttje/glua-api-snippets,
-- a scrape of the garry's mod wiki. run from this folder: luajit build_glua_base.lua
-- the release is downloaded to nattlua/wiki/, delete it to download the latest one
package.path = "../../../?.lua;../../../?/init.lua;" .. package.path
-- where the definitions of lua are loaded from, set by nattlua.lua when it is the entry point
_G.ROOT_PATH = "../../../"
local BuildBaseEnvironment = require("nattlua.base_environment").BuildBaseEnvironment
local LString = require("nattlua.types.string").LString
local json = require("language_server.json")
local fs = require("nattlua.other.fs")
local wiki_directory = "nattlua/wiki/"

local function run(cmd)
	local status = os.execute(cmd)
	return status == 0 or status == true
end

if not fs.is_directory(wiki_directory) then
	local release = io.popen(
		"curl --fail --silent --show-error --location https://api.github.com/repos/luttje/glua-api-snippets/releases/latest"
	)
	local info = json.decode(assert(release):read("*all"))
	release:close()
	local url

	for _, asset in ipairs(info.assets) do
		if asset.name:find("%.json%.zip$") then url = asset.browser_download_url end
	end

	assert(url, "no json release found")
	local zip = "nattlua/wiki.zip"
	assert(run("curl --fail --silent --show-error --location --output " .. zip .. " " .. url))
	assert(
		run("unzip -q -o " .. zip .. " -d " .. wiki_directory) or
			run("python3 -m zipfile -e " .. zip .. " " .. wiki_directory),
		"unzip or python3 is needed to extract " .. zip
	)
	os.remove(zip)
	fs.write(wiki_directory .. "release.txt", info.tag_name)
end

local release = fs.read(wiki_directory .. "release.txt") or "unknown release"
local pages = {}

for _, path in ipairs(fs.get_files_recursive(wiki_directory)) do
	if path:sub(-5) == ".json" and not path:find("__metadata", nil, true) then
		local data = json.decode(assert(fs.read(path)))

		-- a page is one entry or, for a page that has several, a list of them
		if data.type then data = {data} end

		for _, entry in ipairs(data) do
			table.insert(pages, entry)
		end
	end
end

table.sort(pages, function(a, b)
	return a.address < b.address
end)

local by_type = {}

for _, type in ipairs{"class", "classfunc", "panel", "panelfunc", "library", "libraryfunc", "hook", "struct", "enum"} do
	by_type[type] = {}
end

for _, page in ipairs(pages) do
	table.insert(by_type[page.type], page)
end

-- a class with hooks is the table a scripted entity, weapon or gamemode is defined in, not a class of values
local scripted_classes = {}

for _, page in ipairs(by_type.hook) do
	scripted_classes[page.parent] = true
end

local classes = {}
local structs = {}

for _, page in ipairs(by_type.class) do
	if not scripted_classes[page.name] then classes[page.name] = page end
end

for _, page in ipairs(by_type.panel) do
	classes[page.name] = page
end

for _, page in ipairs(by_type.struct) do
	structs[page.name] = page
end

-- the wiki names a few types differently where it uses them
local type_aliases = {
	file_class = "File",
	Material = "IMaterial",
	-- NULL is the entity that is not valid
	NULL = "Entity",
	-- ControlPanel:ColorPicker is the only user, the panel is CtrlColor in the code of gmod
	CtrlColor = "Panel",
}

local function class_type(name)
	-- the classes are prefixed so a global function like Entity(index) does not hide the class Entity
	if name:match("^I%u") then return name end

	return "I" .. name
end

-- what FindMetaTable(name) gives in gmod, where the methods of the class are
local function meta_type(name)
	return "MetaTables." .. name
end

local code = {}

local function e(str)
	code[#code + 1] = str
end

local unknown_types = {}
local emit_type
local emit_function_type

local function split_union(str)
	local parts = {}
	local depth = 0
	local start = 1

	for i = 1, #str do
		local c = str:sub(i, i)

		if c == "<" or c == "{" then
			depth = depth + 1
		elseif c == ">" or c == "}" then
			depth = depth - 1
		elseif c == "|" and depth == 0 then
			table.insert(parts, str:sub(start, i - 1))
			start = i + 1
		end
	end

	table.insert(parts, str:sub(start))
	return parts
end

local function emit_single_type(str, callback)
	str = str:gsub("^%s+", ""):gsub("%s+$", "")
	str = type_aliases[str] or str
	local container, inner = str:match("^(%w+)(%b<>)$")

	if container == "table" then
		inner = inner:sub(2, -2)
		local key, value = inner:match("^([^,]+),%s*(.+)$")

		if key then
			e("{[")
			emit_type(key)
			e("] = ")
			emit_type(value)
			e("}")
		else
			e("{[number] = ")
			emit_type(inner:match("^Structures/") and inner or (inner:gsub("/", "|")))
			e("}")
		end

		return
	end

	-- number{ENUM} is one of an enum, table{Struct} a struct and Panel{DButton} a panel of that class
	local base, name = str:match("^(%w+){(.+)}$")

	if base == "number" then
		e("number")
	elseif base == "table" then
		if structs[name] then e("Struct_" .. name) else e("{[any] = any}") end
	elseif base then
		emit_single_type(classes[name] and name or base)
	elseif str:match("^Structures/") then
		emit_single_type("table{" .. str:match("^Structures/(.+)") .. "}")
	elseif str == "number" or str == "string" or str == "boolean" or str == "any" or str == "nil" then
		e(str)
	elseif str == "table" then
		e("{[any] = any}")
	elseif str == "function" then
		if callback then
			emit_function_type(callback.arguments, callback.returns)
		else
			e("function=(...any)>(...any)")
		end
	elseif str == "vararg" then
		e("...any")
	elseif str == "userdata" or str == "thread" then
		e("any")
	elseif str:match("^I%u") and not classes[str] then
		e(str)
	elseif classes[str] then
		e(class_type(str))
	elseif structs[str] then
		e("Struct_" .. str)
	else
		unknown_types[str] = true
		e("any")
	end
end

-- what a function in the type is called with and returns is the callback of the argument or field, when it has one
function emit_type(str, callback)
	for i, part in ipairs(split_union(str)) do
		if i > 1 then e(" | ") end

		emit_single_type(part, callback)
	end
end

local keywords = {}

for word in ("and break do else elseif end false for function goto if in local nil not or repeat return then true until while type"):gmatch("%S+") do
	keywords[word] = true
end

function emit_function_type(arguments, returns, self_type, optional_returns)
	e("function=(")
	local i = 1

	if self_type then
		e(self_type)
		i = i + 1
	end

	local rest_is_optional = false

	for _, arg in ipairs(arguments or {}) do
		if i > 1 then e(", ") end

		if arg.type == "vararg" or arg.name == "..." then
			e("...any")
		else
			if arg.name and arg.name:match("^[%a_][%w_]*$") and not keywords[arg.name] then
				e(arg.name .. ": ")
			end

			emit_type(arg.type, arg.callback)

			if arg.altType then
				e(" | ")
				emit_type(arg.altType)
			end

			-- an argument after one that has a default can be left out too
			if arg.default or rest_is_optional then
				rest_is_optional = true
				e(" | nil")
			end
		end

		i = i + 1
	end

	e(")>(")

	for i, ret in ipairs(returns or {}) do
		if i > 1 then e(", ") end

		if ret.type == "vararg" then
			e("...any")
		else
			emit_type(ret.type)

			if optional_returns then e(" | nil") end
		end
	end

	e(")")
end

local function emit_function(page, self_type, optional_returns)
	local overloads = page.arguments or {}

	if #overloads == 0 then overloads = {{args = {}}} end

	for i, overload in ipairs(overloads) do
		if i > 1 then e(" | ") end

		emit_function_type(overload.args, page.returns, self_type, optional_returns)
	end
end

local function emit_description(page, indent)
	local desc = page.description

	if not desc or desc == "" then return end

	desc = desc:gsub("\r", ""):gsub("^%s+", ""):gsub("%s+$", "")
	local level = ""

	while desc:find("]" .. level .. "]", nil, true) do
		level = level .. "="
	end

	e(indent .. "--[" .. level .. "[ " .. desc:gsub("\n", "\n" .. indent) .. " ]" .. level .. "]\n")
end

local realm_guards = {
	shared = "CLIENT or SERVER",
	client = "CLIENT",
	server = "SERVER",
	menu = "MENU",
	["client and menu"] = "CLIENT or MENU",
	["shared and menu"] = "CLIENT or SERVER or MENU",
}

local function realm_guard(page)
	return realm_guards[page.realm or ""] or "CLIENT or SERVER or MENU"
end

-- emits what each page gives, inside an if of the realms it exists in, the pages of one realm together
local function emit_guarded(pages, emit_page)
	local guards = {}
	local order = {}

	for _, page in ipairs(pages) do
		local guard = realm_guard(page)

		if not guards[guard] then
			guards[guard] = {}
			table.insert(order, guard)
		end

		table.insert(guards[guard], page)
	end

	table.sort(order)

	for _, guard in ipairs(order) do
		e("if " .. guard .. " then\n")

		for _, page in ipairs(guards[guard]) do
			emit_description(page, "\t")
			e("\t")
			emit_page(page)
			e("\n")
		end

		e("end\n")
	end
end

local _, base_env = BuildBaseEnvironment()

local function exists_in_lua(address)
	local obj = base_env

	for key in address:gmatch("[^%.]+") do
		obj = obj and obj.Type == "table" and obj:Get(LString(key))

		if not obj then return false end
	end

	return true
end

e("-- generated by build_glua_base.lua from glua-api-snippets " .. release .. ", do not edit\n")
local class_names = {}

for name in pairs(classes) do
	table.insert(class_names, name)
end

table.sort(class_names)

-- an instance of a class is a table whose metatable has the methods, and the metatable of a subclass falls back to
-- the one of its base class, so an instance of a subclass is one of the base class too
e("type MetaTables = {}\n")

for _, name in ipairs(class_names) do
	local t, m = class_type(name), meta_type(name)
	e("type " .. m .. " = {}\n")
	e("type " .. m .. ".@Name = \"" .. name .. "\"\n")
	e("type " .. m .. ".__index = " .. m .. "\n")
	e("type " .. t .. " = {}\n")
	e("type " .. t .. ".@Name = \"" .. t .. "\"\n")
	e("type " .. t .. ".@MetaTable = " .. m .. "\n")
end

for _, name in ipairs(class_names) do
	local parent = classes[name].parent

	if parent and classes[parent] then
		e("type " .. meta_type(name) .. ".@MetaTable = {__index = " .. meta_type(parent) .. "}\n")
	end
end

-- what the wiki has as fields in the description of the class, and the operators it has no pages for
e([[
type IVector.x = number
type IVector.y = number
type IVector.z = number
type MetaTables.Vector.__add = function=(IVector, IVector)>(IVector)
type MetaTables.Vector.__sub = function=(IVector, IVector)>(IVector)
type MetaTables.Vector.__mul = function=(IVector, IVector | number)>(IVector)
type MetaTables.Vector.__div = function=(IVector, IVector | number)>(IVector)
type MetaTables.Vector.__unm = function=(IVector)>(IVector)
type IAngle.p = number
type IAngle.y = number
type IAngle.r = number
type MetaTables.Angle.__add = function=(IAngle, IAngle)>(IAngle)
type MetaTables.Angle.__sub = function=(IAngle, IAngle)>(IAngle)
type MetaTables.Angle.__mul = function=(IAngle, IAngle | number)>(IAngle)
type MetaTables.Angle.__div = function=(IAngle, IAngle | number)>(IAngle)
type MetaTables.Angle.__unm = function=(IAngle)>(IAngle)
type MetaTables.VMatrix.__mul = function=(IVMatrix, IVMatrix | IVector)>(IVMatrix | IVector)
type MetaTables.VMatrix.__add = function=(IVMatrix, IVMatrix)>(IVMatrix)
type MetaTables.VMatrix.__sub = function=(IVMatrix, IVMatrix)>(IVMatrix)
type IColor.r = number
type IColor.g = number
type IColor.b = number
type IColor.a = number
]])
-- a struct given to a function is a table of options, the fields that have a default can be left out. One a hook
-- or a function gives has every field
local argument_structs = {}

for _, page in ipairs(pages) do
	if page.type ~= "hook" then
		for _, overload in ipairs(page.arguments or {}) do
		for _, arg in ipairs(overload.args) do
			for _, part in ipairs(split_union(arg.type)) do
				local name = part:match("^table{(.+)}$") or part:match("^Structures/(.+)$")

				if name then argument_structs[name] = true end
			end
		end
	end
	end
end

for _, page in ipairs(by_type.struct) do
	e("type Struct_" .. page.name .. " = {}\n")
end

for _, page in ipairs(by_type.struct) do
	for _, field in ipairs(page.fields or {}) do
		if field.name:match("^[%a_][%w_]*$") then
			e("type Struct_" .. page.name .. "." .. field.name .. " = ")

			emit_type(field.type, field.callback)

			if field.default and argument_structs[page.name] then e(" | nil") end

			e("\n")
		end
	end
end

do
	local members = {}

	for _, page in ipairs(by_type.classfunc) do
		if classes[page.parent] then table.insert(members, page) end
	end

	for _, page in ipairs(by_type.panelfunc) do
		if classes[page.parent] then table.insert(members, page) end
	end

	emit_guarded(members, function(page)
		e("type " .. meta_type(page.parent) .. "." .. page.name .. " = ")
		emit_function(page, class_type(page.parent))
	end)
end

do
	local functions = {}
	local tables = {}
	local table_names = {}

	for _, page in ipairs(by_type.libraryfunc) do
		-- a page name can have a part of the path too, like worldpicker.Start in util
		local address = page.parent == "_G" and page.name or page.parent .. "." .. page.name

		if not exists_in_lua(address) then
			local path = ""

			for part in address:gmatch("([^%.]+)%.") do
				path = path == "" and part or path .. "." .. part

				if not tables[path] and not exists_in_lua(path) then
					tables[path] = true
					table.insert(table_names, path)
				end
			end

			-- in the typesystem string is the type, the library is the value of it
			page.lua_address = address:gsub("^string%.", "^string.")
			table.insert(functions, page)
		end
	end

	table.sort(table_names)

	for _, name in ipairs(table_names) do
		e("type " .. name .. " = {}\n")
	end

	emit_guarded(functions, function(page)
		e("type " .. page.lua_address .. " = ")
		emit_function(page)
	end)
end

do
	-- what the gamemode is called with, which hook.Add takes functions for
	local hooks = {}

	for _, page in ipairs(by_type.hook) do
		if page.parent == "GM" or page.parent == "SANDBOX" then table.insert(hooks, page) end
	end

	e("type EventCallbacks = {}\n")

	emit_guarded(hooks, function(page)
		e("type EventCallbacks." .. page.name .. " = ")
		-- a hook that returns nothing lets the next hook and the gamemode run
		emit_function(page, nil, true)
	end)
end

for _, page in ipairs(by_type.enum) do
	local tables = {}

	for _, item in ipairs(page.items) do
		local value = tonumber(item.value) and tostring(tonumber(item.value)) or "number"
		local table_name, key = item.key:match("^([%a_][%w_]*)%.([%a_][%w_]*)$")

		if table_name then
			if not tables[table_name] then
				tables[table_name] = true
				e("type " .. table_name .. " = {}\n")
			end

			e("type " .. table_name .. "." .. key .. " = " .. value .. "\n")
		elseif item.key:match("^[%a_][%w_]*$") and not exists_in_lua(item.key) then
			e("type " .. item.key .. " = " .. value .. "\n")
		end
	end
end

-- once a class has all of its methods its metatable is its own contract, so a method it does not have is an error
for _, name in ipairs(class_names) do
	e("type " .. meta_type(name) .. ".@Contract = " .. meta_type(name) .. "\n")
end

local names = {}

for name in pairs(unknown_types) do
	table.insert(names, name)
end

table.sort(names)

if names[1] then
	io.write("types the wiki uses that are not known, emitted as any: ", table.concat(names, ", "), "\n")
end

assert(fs.write("nattlua/glua_base.nlua", table.concat(code)))
