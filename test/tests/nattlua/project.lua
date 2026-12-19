-- the example projects are checked without any diagnostics, and the filesystem project is run
local nl = require("nattlua")

local function check(dir, file)
	local compiler = assert(
		nl.File(
			dir .. file,
			{
				parser = {working_directory = dir},
				analyzer = {working_directory = dir},
			}
		)
	)
	local diagnostics = {}

	function compiler:OnDiagnostic(code, msg, severity)
		diagnostics[#diagnostics + 1] = severity .. ": " .. tostring(msg)
	end

	assert(compiler:Lex())
	assert(compiler:Parse())
	assert(compiler:Analyze())
	assert(#diagnostics == 0, dir .. file .. "\n" .. table.concat(diagnostics, "\n"))
	return compiler
end

do
	local dir = "examples/projects/filesystem/src/"
	local run = assert(load(assert(check(dir, "test.nlua"):Emit()), "@" .. dir .. "test.nlua"))
	-- attest is of the analyzer, the code that is emitted still calls it
	setfenv(run, setmetatable({attest = {equal = function() end}}, {__index = _G}))
	run()
end

check("examples/projects/love2d/src/", "main.nlua")
