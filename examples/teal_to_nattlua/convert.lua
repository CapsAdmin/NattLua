-- converts the .tl files of a Teal project to .lua files with NattLua types in comments
-- luajit examples/teal_to_nattlua/convert.lua <teal project> <output directory> [directory in the project]
-- a file a/b.tl of the project is the module a.b, which require("a.b") in other files is
-- a declaration a/b.d.tl of a module that has no a/b.tl is the types of what a/b.lua (if any) is, it becomes a/b.nlua
-- which the nlconfig.lua of the output says require("a.b") gives, and a/b.lua is copied as it is
package.path = "./?.lua;" .. package.path
local nl = require("nattlua")
local fs = require("nattlua.other.fs")
local teal_translate = require("nattlua.parser.teal_translate")
local convert = {}

function convert.Files(root_dir--[[#: string]], sub_dir--[[#: string | nil]])--[[#: List<|{path = string, relative = string, name = string, module = string, declaration = boolean}|>]]
	local files = {}

	for _, path in ipairs(fs.get_files_recursive(sub_dir and root_dir .. "/" .. sub_dir or root_dir)) do
		local declaration = path:sub(-5) == ".d.tl"

		if
			path:sub(-3) == ".tl" and
			(
				not declaration or
				not fs.is_file(path:sub(1, -6) .. ".tl")
			)
		then
			local relative = path:sub(#root_dir + 2)
			local name = relative:sub(1, declaration and -6 or -4)
			table.insert(
				files,
				{path = path, relative = relative, name = name, module = (name:gsub("/", ".")), declaration = declaration}
			)
		end
	end

	table.sort(files, function(a, b)
		return a.path < b.path
	end)

	return files
end

-- the NattLua code of each file, with the types of the other files known for x is T
function convert.Convert(files)
	local roots = {}

	for _, file in ipairs(files) do
		local compiler = nl.Compiler(fs.read(file.path), file.path, {parser = {teal = true, skip_teal_translate = true}})
		assert(compiler:Parse())
		file.compiler = compiler
		roots[file.module] = compiler.SyntaxTree

		if file.module:sub(-5) == ".init" then roots[file.module:sub(1, -6)] = compiler.SyntaxTree end
	end

	local index = teal_translate.Index(roots)

	for _, file in ipairs(files) do
		local compiler = file.compiler
		local parser = require("nattlua.parser.parser").New(compiler.Tokens, compiler.Code, {})
		teal_translate.Translate(compiler.SyntaxTree, parser, index)
		file.code = compiler:Emit({pretty_print = true, force_parenthesis = true, type_annotations = true, comment_type_annotations = true})
	end

	return files
end

if arg and arg[0] and arg[0]:find("teal_to_nattlua/convert.lua", 1, true) then
	local src, dst = assert(arg[1], "teal project"), assert(arg[2], "output directory")

	local module_definitions = {}

	for _, file in ipairs(convert.Convert(convert.Files(src, arg[3]))) do
		local out = dst .. "/" .. file.name .. (file.declaration and ".nlua" or ".lua")
		fs.create_directory_recursive(fs.get_parent_directory(out))
		fs.write(out, file.code)

		if file.declaration then
			table.insert(module_definitions, string.format("[%q] = %q", file.module, file.name .. ".nlua"))
			local lua = fs.read(src .. "/" .. file.name .. ".lua")

			if lua then fs.write(dst .. "/" .. file.name .. ".lua", lua) end
		end
	end

	table.sort(module_definitions)
	-- nil is a value of every type in Teal
	fs.write(
		dst .. "/nlconfig.lua",
		"return {analyzer = {unchecked_nil = true, module_definitions = {\n\t" .. table.concat(module_definitions, ",\n\t") .. ",\n}}}\n"
	)
end

return convert
