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
