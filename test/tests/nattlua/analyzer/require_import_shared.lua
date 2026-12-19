local dir = "test/tests/nattlua/analyzer/file_importing/require_cache/"

-- a file that is both required and imported is one module, the type that is imported has the
-- fields that the code which required it added to it
analyze(
	[[
    local a = require("]] .. dir .. [[shared_module")
    local type b = import("~/]] .. dir .. [[shared_module.lua")
    §assert(env.runtime.a == env.typesystem.b)
]]
)

analyze(
	[[
    local type b = import("~/]] .. dir .. [[shared_module.lua")
    local a = require("]] .. dir .. [[shared_module")
    §assert(env.runtime.a == env.typesystem.b)
]]
)

-- a file that is imported through .. from another directory is the same module as when it is imported directly
do
	local dir = "test/tests/nattlua/analyzer/file_importing/parent_path/"
	local code = [[
		local a = import("]] .. dir .. [[shared.lua")
		local b = import("]] .. dir .. [[sub/a.lua")
		§assert(env.runtime.a == env.runtime.b)
	]]
	analyze(code)
	local _, count = assert(require("nattlua").Compiler(code):Emit()):gsub("IMPORTS%['[^']*shared%.lua'%] = ", "")
	equal(count, 1)
end
