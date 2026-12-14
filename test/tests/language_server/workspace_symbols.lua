_G.TEST = true
local EditorHelper = require("language_server.editor_helper")
local fs = require("nattlua.other.fs")
-- what is looked for in the files of the workspace: the functions and methods that they have, and the tables and
-- types that they are made of, and not what is for the file itself
local dir = os.tmpname()
os.remove(dir)
assert(os.execute("mkdir -p " .. dir .. "/lib " .. dir .. "/ignored " .. dir .. "/.git " .. dir .. "/node_modules/dep"))
fs.write(
	dir .. "/lib/a.lua",
	"local fs = require(\"nattlua.other.fs\")\nlocal count = 1\nlocal M = {}\nM.__index = M\nfunction M.helper() local inner = 1 end\nfunction M:Method() end\nlocal function private_fn() end\nGLOBAL = 1\nfunction global_fn() end\nreturn M\n"
)
fs.write(dir .. "/lib/b.nlua", "type Point = {x = number}\nlocal function helper_two() end\n")
fs.write(dir .. "/ignored/c.lua", "function ignored_fn() end\n")
fs.write(dir .. "/.git/d.lua", "function git_fn() end\n")
fs.write(dir .. "/node_modules/dep/e.lua", "function dep_fn() end\n")
fs.write(dir .. "/lib/text.txt", "function not_lua() end\n")
local helper = EditorHelper.New()
helper:SetWorkingDirectory(dir)
helper.ConfigFunction = function() return {ignorefiles = {"^%./ignored/"}} end
helper:Initialize()

local function found(query)
	local list = {}

	for _, symbol in ipairs(helper:GetWorkspaceSymbols(query)) do
		list[#list + 1] = symbol.kind .. " " .. symbol.name .. " " .. symbol.path:sub(#dir + 2) .. ":" .. (symbol.range.start.line + 1)
	end

	return table.concat(list, ", ")
end

-- everything, the files are in order and so is what is in them. The locals that are not tables, functions or types
-- are not what the file gives, nor is what is inside of a function
equal(
	"Variable M lib/a.lua:3, Variable M.__index lib/a.lua:4, Function M.helper lib/a.lua:5, Method M:Method lib/a.lua:6, " ..
		"Function private_fn lib/a.lua:7, Variable GLOBAL lib/a.lua:8, Function global_fn lib/a.lua:9, " ..
		"Variable Point lib/b.nlua:1, Function helper_two lib/b.nlua:2",
	found("")
)
-- the best of what is like it first: the name, what it starts with, what it has, and the letters in the order of it
equal("Function M.helper lib/a.lua:5, Function helper_two lib/b.nlua:2", found("helper"))
equal("Function helper_two lib/b.nlua:2", found("HELPER_T"))
equal("Function M.helper lib/a.lua:5, Function helper_two lib/b.nlua:2", found("hlp"))
equal("", found("nothing like it"))
-- a method is told from a function, and what is in the table is what it is called as
equal("Method M:Method lib/a.lua:6", found("method"))
-- what the project does not have is not looked for
equal("", found("ignored_fn"))
equal("", found("git_fn"))
equal("", found("dep_fn"))
equal("", found("not_lua"))
-- the name is the best of them, and then the one that starts with it
equal("Variable GLOBAL lib/a.lua:8, Function global_fn lib/a.lua:9", found("global"))

-- what the editor has of a file that is open is what is looked at, when it is not what is on disk
helper:OpenFile(dir .. "/lib/b.nlua", "function from_the_editor() end\n")
equal("Function from_the_editor lib/b.nlua:1", found("from_the"))
equal("", found("helper_two"))
-- and it is the file again when it is closed
helper:CloseFile(dir .. "/lib/b.nlua")
equal("Function helper_two lib/b.nlua:2", found("helper_two"))
-- a file that is changed on disk is looked at again
fs.write(dir .. "/lib/b.nlua", "function changed_on_disk_with_a_longer_name() end\n")
equal("Function changed_on_disk_with_a_longer_name lib/b.nlua:1", found("changed_on"))
-- a file that is new is, and a file that is gone is not
fs.write(dir .. "/lib/new.lua", "function brand_new() end\n")
equal("Function brand_new lib/new.lua:1", found("brand_new"))
os.remove(dir .. "/lib/new.lua")
equal("", found("brand_new"))
-- a file that can not be read is left as it was
helper:OpenFile(dir .. "/lib/a.lua", "function M.helper() end\nfunction (((\n")
equal("Function M.helper lib/a.lua:5", found("m.helper"))

-- the methods that a function gives to a table are in the files that have them, also when the function is the field of a
-- table, as the code of a class that is made by a function is
fs.write(dir .. "/lib/wrap.lua", "return {\n\tCall = function(META)\n\t\tfunction META:WrappedMethod() end\n\t\tlocal function hidden() end\n\tend,\n\tPlainField = function() local inner = 1 end,\n}\n")
equal("Method META:WrappedMethod lib/wrap.lua:3", found("wrappedmethod"))
equal("Function PlainField lib/wrap.lua:6", found("plainfield"))
equal("", found("hidden"))
equal("", found("inner"))

-- the place of a name is as characters are counted by the editor, which is not bytes
fs.write(dir .. "/lib/u.lua", "local s = \"é€\"; function go_unicode() end\n")
local symbol = helper:GetWorkspaceSymbols("go_unicode")[1]
equal(25, symbol.range.start.character)
equal(35, symbol.range["end"].character)
os.execute("rm -rf " .. dir)
