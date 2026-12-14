_G.TEST = true
local EditorHelper = require("language_server.editor_helper")
local fs = require("nattlua.other.fs")
-- a block folds from the line that opens it to the line before the one that closes it, as the line that closes it is
-- what is left to be seen. Each range is first line-last line (the lines are of the text, from 1), and comments
-- have the kind comment
local function ranges_of(helper, path)
	local list = {}

	for _, range in ipairs(helper:GetFoldingRanges(path)) do
		list[#list + 1] = (range.startLine + 1) .. "-" .. (range.endLine + 1) .. (range.kind and (" " .. range.kind) or "")
	end

	return table.concat(list, ", ")
end

local helper = EditorHelper.New()
helper:Initialize()
local text = [=[
local function f(a)
	if a then
		return 1
	elseif a == 2 then
		return 2
	else
		return 3
	end
end
for i = 1, 3 do
	print(i)
end
for k, v in pairs({}) do
	print(k)
end
while true do
	break
end
repeat
	local x = 1
until x
do
	local y = {
		1,
		2,
	}
end
local t = function()
	return 1
end
type T = {
	a = number,
}
--[[ a
multi
line ]]
-- one
-- two

-- three
local z = f(1)
--[[#
local type U = number
local type V = string
]]
local one_line = function() return 1 end
local also = {1, 2}
]=]
local path = "folding.nlua"
helper:OpenFile(path, text)
assert(helper:EnsureParsed(path))
equal(
	"1-8, 2-3, 4-5, 6-7, 10-11, 13-14, 16-17, 19-20, 22-26, 23-25, 28-29, 31-32, 34-36 comment, 37-38 comment, 42-44",
	ranges_of(helper, path)
)

-- what is imported is the code of another file, which is not folded in this one
local dir = os.tmpname()
os.remove(dir)
assert(os.execute("mkdir -p " .. dir))
local lib = "local lib = {}\nfunction lib.a()\n\tlocal x = 1\n\tlocal y = 2\n\treturn x + y\nend\nfunction lib.b()\n\tlocal x = 1\n\tlocal y = 2\n\treturn x + y\nend\nreturn lib\n"
fs.write(dir .. "/lib.nlua", lib)
local main = "local lib = import(\"./lib.nlua\")\nlocal function f()\n\treturn lib.a()\nend\n"
helper = EditorHelper.New()
helper:SetWorkingDirectory(dir)
helper:Initialize()
helper:OpenFile(dir .. "/main.nlua", main)
assert(helper:EnsureAnalyzed(dir .. "/main.nlua"))
equal("2-3", ranges_of(helper, dir .. "/main.nlua"))
os.execute("rm -rf " .. dir)
