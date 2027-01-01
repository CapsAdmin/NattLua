local dir = "test/tests/nattlua/analyzer/file_importing/import_data/"

test("import_data of a file that is not code gives the text of it", function()
	analyze(
		[[
	    local type data = import_data("~/]] .. dir .. [[text.txt")
	    attest.equal(data, "hello {{{ this is not lua\n")
	]]
	)
end)

-- a file that is not there is an error, it does not stop the analysis because of what is missing
test("import_data of a file that is not there is an error", function()
	analyze(
		[[
	    local type data = import_data("~/]] .. dir .. [[missing.lua")
	]],
		"error importing file"
	)
end)

test("import of a directory is an error with the reason that it can not be read", function()
	analyze(
		[[
	    local type data = import("~/]] .. dir .. [[")
	]],
		"reason: [^\n]*import_data/?: "
	)
end)

test("import_data can read a file that an import before it did not follow as it is over the limit of what is read", function()
	local path = "test/tests/nattlua/analyzer/file_importing/import_data/text.txt"
	local c = require("nattlua").Compiler(
		"local a = import(\"./" .. path .. "\")\nlocal b = import_data(\"./" .. path .. "\")",
		"test",
		{
			parser = {
				inline_require = true,
				import_budget = {max_bytes = 0, max_file_bytes = 0, max_memory_mb = 0, bytes = 0, skipped = 0},
			},
		}
	)
	local code = assert(assert(c:Parse()):Emit())
	assert(code:find("hello {{{ this is not lua", nil, true), code)
end)

test("a file that is imported both as code and as data is emitted as both", function()
	local dir = "test/tests/nattlua/analyzer/file_importing/"
	local path = dir .. "import_data/code.lua"
	local c = require("nattlua").Compiler(
		"local a = import(\"./" .. path .. "\")\nlocal b = import_data(\"./" .. path .. "\")",
		"test"
	)
	local code = assert(assert(c:Parse()):Emit())
	assert(code:find("IMPORTS['DATA_./" .. path .. "'] = ", nil, true), code)
	assert(code:find("IMPORTS['./" .. path .. "'] = ", nil, true), code)
end)

test("two files that import each other can be imported without a crash", function()
	analyze([[
        import("test/tests/nattlua/analyzer/file_importing/recursive/a.nlua")
    ]])
end)

test("a file that is imported through .. from another directory is the same module as when it is imported directly", function()
	local dir = "test/tests/nattlua/analyzer/file_importing/parent_path/"
	local code = [[
		local a = import("]] .. dir .. [[shared.lua")
		local b = import("]] .. dir .. [[sub/a.lua")
		§assert(env.runtime.a == env.runtime.b)
	]]
	analyze(code)
	local _, count = assert(require("nattlua").Compiler(code):Emit()):gsub("IMPORTS%['[^']*shared%.lua'%] = ", "")
	equal(count, 1)
end)
