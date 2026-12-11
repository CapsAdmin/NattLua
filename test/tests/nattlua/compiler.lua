local Compiler = require("nattlua.compiler")

test("compilers made from one config each have their own file", function()
	local config = {analyzer = {}}
	local a = assert(Compiler.FromFile("./nattlua/types/union.lua", config))
	local b = assert(Compiler.FromFile("./nattlua/types/table.lua", config))
	equal("@./nattlua/types/union.lua", a:GetCode():GetName())
	equal("@./nattlua/types/table.lua", b:GetCode():GetName())
	equal("./nattlua/types/table.lua", b.Config.analyzer.file_path)
	equal(nil, config.file_path)
	equal(nil, config.analyzer.file_path)
end)
