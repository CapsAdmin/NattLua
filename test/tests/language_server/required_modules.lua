_G.TEST = true
local EditorHelper = require("language_server.editor_helper")
local fs = require("nattlua.other.fs")
-- what is required is analyzed once and kept for the documents that come after, which is not so when what it
-- is required from is changed in the editor, where the text is not on disk
local dir = os.tmpname()
os.remove(dir)
assert(os.execute("mkdir -p " .. dir))
local old_path = package.path
package.path = dir .. "/?.lua;" .. package.path
local lib_path = dir .. "/required_lib_for_test.lua"
local main_path = dir .. "/main.lua"
local main_code = "local lib = require(\"required_lib_for_test\")\nlocal s: string = lib.x\n"
fs.write(lib_path, "return {x = 1}\n")
local helper = EditorHelper.New()
helper:SetWorkingDirectory(dir)
helper:Initialize()
local messages = {}

function helper:OnDiagnostics(name, data)
	messages[name] = {}

	for _, diagnostic in ipairs(data) do
		table.insert(messages[name], diagnostic.message:match("^[^\n]*"))
	end
end

function helper:OnClearDiagnostics(name)
	messages[name] = {}
end

local function main_says()
	helper:RefreshDirtyFiles()
	assert(helper:EnsureAnalyzed(main_path))
	return table.concat(messages[main_path] or {}, "\n")
end

helper:OpenFile(main_path, main_code)
assert(main_says():find("does not match", 1, true), "the number is not a string")
helper:OpenFile(lib_path, "return {x = 1}\n")
helper:UpdateFile(lib_path, "return {x = \"a\"}\n")
assert(main_says() == "", "the text of the file that is required is not what is analyzed: " .. main_says())
helper:UpdateFile(lib_path, "return {x = 2}\n")
assert(main_says():find("does not match", 1, true), "the change back is not seen")
package.path = old_path
os.execute("rm -rf " .. dir)
