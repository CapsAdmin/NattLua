local error_handling = require("nattlua.analyzer.base.error_handling")
local nl = require("nattlua")
local BuildBaseEnvironment = require("nattlua.base_environment").BuildBaseEnvironment

test("import is still a call when imports are not followed, which is the default of the cli", function()
	-- when imports are not followed (the default for the cli), import("path") is still a call
	local runtime_env, typesystem_env = BuildBaseEnvironment()
	local compiler = nl.Compiler(
		[[
	local system = import("goluwa/system.lua")
	local x = system.foo
	local y = import("a", "b")
]],
		"import_skipped",
		{parser = {skip_import = true}}
	)
	assert(compiler:Lex())
	assert(compiler:Parse())
	compiler:SetEnvironments(runtime_env, typesystem_env)
	local ok, err = compiler:Analyze()
	assert(ok, err)

	for _, diagnostic in ipairs(error_handling.GetDiagnostics(compiler.analyzer)) do
		assert(not diagnostic.msg:find("__call"), diagnostic.msg)
	end
end)
