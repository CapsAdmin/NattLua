-- luajit ../../../nattlua.lua check                                checks all of it from src/main.nlua
-- luajit ../../../nattlua.lua build src/main.nlua dist/main.lua    builds the game, nix-shell -p love --run "love dist"
local config = {commands = {}}
config.entry_point = "./src/main.nlua"
config.entry_point_config = {
	parser = {skip_import = false, working_directory = "./src/"},
	analyzer = {working_directory = "./src/"},
}
-- dist/main.lua is plain lua for love, without the types
config.emitter = {omit_invalid_code = true, type_annotations = false}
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
