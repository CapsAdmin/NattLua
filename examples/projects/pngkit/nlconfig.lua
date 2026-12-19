-- luajit ../../nattlua.lua check                          checks all of it from src/main.nlua
-- luajit ../../nattlua.lua build src/main.nlua pngkit.lua  makes one lua file, luajit pngkit.lua help
local config = {commands = {}}
config.entry_point = "./src/main.nlua"
config.entry_point_config = {
	parser = {skip_import = false, working_directory = "./src/"},
	analyzer = {working_directory = "./src/"},
}
-- what the language server compiles a file of the project with
config.commands["get-compiler-config"] = {
	cb = function()
		return {
			parser = {working_directory = "./src/"},
			analyzer = {working_directory = "./src/"},
		}
	end,
}
return config
