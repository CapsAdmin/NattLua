local dir = "test/tests/nattlua/analyzer/file_importing/import_data/"

-- the data of a file is the text of it, it is only code if it is a file of code
analyze(
	[[
    local type data = import_data("~/]] .. dir .. [[text.txt")
    attest.equal(data, "hello {{{ this is not lua\n")
]]
)

-- a file that is not there is an error, it does not stop the analysis because of what is missing
analyze(
	[[
    local type data = import_data("~/]] .. dir .. [[missing.lua")
]],
	"error importing file"
)

-- nor is what can not be read, like a directory
analyze(
	[[
    local type data = import("~/]] .. dir .. [[")
]],
	"reason: [^\n]*import_data/?: "
)

do -- a file that a require did not follow, as it is over the limit of what is read, is read by import_data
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
	assert(c:Parse())
end

do -- the text of a file of code is its own, also when the file is imported as code before it
	local dir = "test/tests/nattlua/analyzer/file_importing/"
	local path = dir .. "import_data/code.lua"
	local c = require("nattlua").Compiler(
		"local a = import(\"./" .. path .. "\")\nlocal b = import_data(\"./" .. path .. "\")",
		"test"
	)
	local code = assert(assert(c:Parse()):Emit())
	assert(code:find("IMPORTS['DATA_./" .. path .. "'] = ", nil, true), code)
	assert(code:find("IMPORTS['./" .. path .. "'] = ", nil, true), code)
end
