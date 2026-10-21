-- formatting code that is already formatted must not change it
local Compiler = require("nattlua.compiler")
local helper = {}

function helper.GetConfig()
	return {
		analyzer = {inline_require = true},
		parser = {skip_import = true},
		emitter = {
			pretty_print = true,
			string_quote = "\"",
			no_semicolon = true,
			type_annotations = "explicit",
			force_parenthesis = true,
			omit_parentheses_for_single_table_call = true,
			trailing_newline = true,
			comment_type_annotations_in_lua_files = true,
		},
	}
end

function helper.Format(code, path, config)
	config = config or helper.GetConfig()
	-- like the cli, a .lua file keeps its types in comments
		config.emitter.comment_type_annotations = config.emitter.comment_type_annotations_in_lua_files and
		(
			path or
			""
		):sub(-4) == ".lua"
	local compiler = Compiler.New(code, path, config)
	local ok, res = pcall(function()
		return assert(compiler:Emit())
	end)

	if not ok then return nil, res end

	return res
end

-- returns nil if the code can not be formatted, or the code of the first and second pass and whether they are the same
function helper.Check(code, path, config)
	local first, err = helper.Format(code, path, config)

	if not first then return nil, err end

	local second, err = helper.Format(first, path, config)

	if not second then
		return nil, "the formatted code can not be formatted: " .. tostring(err), first
	end

	return first, second
end

-- the first line that is different, for a message
function helper.FirstDifference(a, b)
	local line = 1
	local a_lines, b_lines = {}, {}

	for l in (a .. "\n"):gmatch("(.-)\n") do
		a_lines[#a_lines + 1] = l
	end

	for l in (b .. "\n"):gmatch("(.-)\n") do
		b_lines[#b_lines + 1] = l
	end

	for i = 1, math.max(#a_lines, #b_lines) do
		if a_lines[i] ~= b_lines[i] then
			return i, a_lines[i] or "<nothing>", b_lines[i] or "<nothing>"
		end
	end
end

return helper
