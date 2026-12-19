-- code can be analyzed with global environments of its own, like a program that runs the same files in several lua
-- states (see examples/projects/gmod/nattlua/states.nlua)
local RUN_IN_STATES = [[
	analyzer function RunInStates(path: string)
		local environment = require("nattlua.analyzer.base.environment")
		local base_runtime = environment.GetDefaultEnvironment(analyzer, "runtime")
		local base_typesystem = environment.GetDefaultEnvironment(analyzer, "typesystem")
		local trees = {}

		for i, is_a in ipairs({true, false}) do
			local runtime, typesystem = types.Table(), types.Table()

			for _, kv in ipairs(base_runtime:GetData()) do runtime:Set(kv.key, kv.val) end
			for _, kv in ipairs(base_typesystem:GetData()) do typesystem:Set(kv.key, kv.val) end

			typesystem.string_metatable = base_typesystem.string_metatable
			typesystem:Set(types.LString("IS_A"), is_a and types.True() or types.False())
			typesystem:Set(types.LString("STATE_VALUE"), types.Number())
			typesystem:Set(types.LString("StateType"), types.Number())
			environment.SetDefaultEnvironment(analyzer, runtime, "runtime")
			environment.SetDefaultEnvironment(analyzer, typesystem, "typesystem")
			trees[i] = analysis.ParseFile(analyzer, path:GetData())
			analysis.AnalyzeRootStatement(analyzer, trees[i])
		end

		environment.SetDefaultEnvironment(analyzer, base_runtime, "runtime")
		environment.SetDefaultEnvironment(analyzer, base_typesystem, "typesystem")
		assert(trees[1] == trees[2], "the file was parsed twice")
	end

	RunInStates("test/tests/nattlua/analyzer/file_importing/environments/state.lua")
]]

test("a file that is run again is parsed once, so an if that differs between runs is not constant", function()
	local diagnostics = diagnose(RUN_IN_STATES)

	for _, d in ipairs(diagnostics) do
		assert(not d.msg:find("always", nil, true), d.msg)
	end
end)

test("a function has the globals of where it was made, also when it is analyzed after they are gone", function()
	local diagnostics = diagnose(RUN_IN_STATES)

	for _, d in ipairs(diagnostics) do
		assert(not d.msg:find("not defined", nil, true), d.msg)
	end

	equal(#diagnostics, 0)
end)
