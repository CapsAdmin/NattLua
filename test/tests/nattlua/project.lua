-- the filesystem example project is checked, and what it is built to is run
local nl = require("nattlua")
local dir = "examples/projects/filesystem/src/"
local compiler = assert(
	nl.File(
		dir .. "test.nlua",
		{
			parser = {working_directory = dir},
			analyzer = {working_directory = dir},
		}
	)
)
assert(compiler:Lex())
assert(compiler:Parse())
assert(compiler:Analyze())
local run = assert(load(assert(compiler:Emit()), "@" .. dir .. "test.nlua"))
-- attest is of the analyzer, the code that is emitted still calls it
setfenv(run, setmetatable({attest = {equal = function() end}}, {__index = _G}))
run()
