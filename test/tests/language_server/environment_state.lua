_G.TEST = true
local EditorHelper = require("language_server.editor_helper")
-- what a document declares as a global or as a type is not kept for the analysis that comes after it, when the
-- declaration is taken away from the text, and it is not there for the other documents either
local helper = EditorHelper.New()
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

local function says(path)
	helper:RefreshDirtyFiles()
	assert(helper:EnsureAnalyzed(path))
	return table.concat(messages[path] or {}, "\n")
end

local a = "environment_state_a.nlua"
local b = "environment_state_b.nlua"
helper:OpenFile(a, "type Foo = number\nlocal x: Foo = 1\nSOME_GLOBAL = 1\n")
assert(not says(a):find("is not defined", 1, true), says(a))
helper:UpdateFile(a, "local x: Foo = 1\nlocal y = SOME_GLOBAL\n")
local text = says(a)
assert(text:find("type \"Foo\" is not defined", 1, true), text)
assert(text:find("global \"SOME_GLOBAL\" is not defined", 1, true), text)
helper:OpenFile(b, "local z: Foo = 1\nlocal w = SOME_GLOBAL\n")
text = says(b)
assert(text:find("type \"Foo\" is not defined", 1, true), text)
assert(text:find("global \"SOME_GLOBAL\" is not defined", 1, true), text)
-- what is declared is there for the rest of the document that declares it
helper:UpdateFile(b, "type Bar = number\nlocal z: Bar = 1\n")
assert(says(b) == "", says(b))
