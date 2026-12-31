local nl = require("nattlua")

test("require of a module gives the types of the file the config names for it, not what the module is", function()
	-- require of a module gives the types of the file the config names for it, not what the module is
	local compiler = nl.Compiler(
		[[
		local m = require("test.tests.nattlua.analyzer.file_importing.require_cache.lib")
		attest.equal(m, _ as {a = integer, b = string})
	]],
		"main",
		{
			analyzer = {
				module_definitions = {
					["test.tests.nattlua.analyzer.file_importing.require_cache.lib"] = "test/tests/nattlua/analyzer/file_importing/require_cache/declared.nlua",
				},
			},
		}
	)
	assert(compiler:Analyze())
end)
