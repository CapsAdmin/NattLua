--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
local error_handling = require("nattlua.analyzer.base.error_handling")
local Compiler = require("nattlua.compiler")
local fs = require("nattlua.other.fs")
local path = require("nattlua.other.path")
local ansi = require("nattlua.other.ansi")
local version = "forever pre alpha"
local DEFAULT_CONFIG_NAME = "nlconfig.lua"
local config_path = "./" .. DEFAULT_CONFIG_NAME
local io = _G.io
local type = _G.type
local pairs = _G.pairs
local loadstring = _G.loadstring or _G.load

local function parse_args(args--[[#: List<|string|>]], allowed_options--[[#: List<|AnyTable|> | nil]])
	local options = {}
	local parsed_args = {}
	local option_lookup = {}

	if allowed_options then
		for _, option in ipairs(allowed_options) do
			options[option.name] = false
			option_lookup[option.name] = option
		end
	end

	for _, arg in ipairs(args) do
		if arg:sub(1, 2) == "--" then
			local option = arg:sub(3)
			local val = true
			local exp = arg:match("=(.+)$")

			if exp then
				option = option:sub(1, #option - #exp - 1)
				local option_info = option_lookup[option]

				if option_info and option_info.arg == "path" then
					val = exp
				elseif option_info and option_info.arg == "number" then
					val = tonumber(exp)
					assert(val ~= nil, "invalid number for option " .. option)
				else
					val = assert(loadstring("return " .. exp))()
				end
			end

			if allowed_options and options[option] == nil then
				error("unknown option " .. option)
			end

			options[option] = val
		else
			table.insert(parsed_args, arg)
		end
	end

	return parsed_args, options
end

local function get_compiler_config(config--[[#: AnyTable]])
	local compiler_config = {}

	for k, v in pairs(config.lexer) do
		compiler_config[k] = v
	end

	for k, v in pairs(config.parser) do
		compiler_config[k] = v
	end

	for k, v in pairs(config.analyzer) do
		compiler_config[k] = v
	end

	for k, v in pairs(config.emitter) do
		compiler_config[k] = v
	end

	return compiler_config
end

local config = {}
config.analyzer = {
	inline_require = true,
}
config.parser = {
	skip_import = true,
}
config.lexer = {}
config.emitter = {
	pretty_print = true,
	string_quote = "\"",
	no_semicolon = true,
	type_annotations = "explicit",
	force_parenthesis = true,
	omit_parentheses_for_single_table_call = true,
	trailing_newline = true,
	comment_type_annotations_in_lua_files = true,
}
config.commands = {}
local function copy_and_deep_merge(a--[[#: AnyTable]], b--[[#: AnyTable]])--[[#: AnyTable]]
	local result = {}

	for k, v in pairs(a) do
		if type(v) == "table" then
			result[k] = copy_and_deep_merge(v, {}) -- Deep copy the table
		else
			result[k] = v
		end
	end

	-- Then merge in values from 'b'
	for k, v in pairs(b) do
		local existing = result[k]

		if type(v) == "table" and type(existing) == "table" then
			-- Both 'a' and 'b' have a table at this key, so merge them recursively
			result[k] = copy_and_deep_merge(existing, v)
		elseif type(v) == "table" then
			-- 'b' has a table but 'a' doesn't have this key or has a non-table value
			result[k] = copy_and_deep_merge({}, v) -- Deep copy the table from 'b'
		else
			-- 'b' has a non-table value, which takes precedence
			result[k] = v
		end
	end

	return result
end

local cli = {}
cli.copy_and_deep_merge = copy_and_deep_merge
config.commands["run"] = {
	description = "Run a NattLua file",
	usage = "nattlua run <file> [args...]",
	options = {},
	cb = function(args--[[#: List<|string|>]])
		assert(Compiler.LoadFile((assert(args[1], "expected a file to run"))))(table.unpack(args, 2))
	end,
}
config.commands["check"] = {
	description = "type check a nattlua or lua script",
	usage = "nattlua check <file>",
	options = {
		{name = "parse-only", description = "Only parse the file, do not analyze"},
		{name = "profile", description = "Run with profiler"},
		{name = "error-only", description = "Only print errors, not warnings"},
		{name = "show-severity", description = "Show severity level for warnings"},
		{
			name = "statements",
			description = "Show how many of the statements of each file were analyzed, the least analyzed last",
		},
	},
	cb = function(args--[[#: List<|string|>]], options--[[#: AnyTable]], config--[[#: AnyTable]], cli--[[#: AnyTable]])
		local prof

		if options.profile then prof = require("test.helpers.jit_profiler").New() end

		-- what the project wants for checking all of it from its entry point is not for the other commands,
		-- a formatter for example does not follow imports
		if #args == 0 and config.entry_point and config.entry_point_config then
			config = copy_and_deep_merge(config, config.entry_point_config)
		end

		local cmp = {}--[[# as List<|any|>]]
		local entry_point = nil

		if options["show-severity"] then config.analyzer.show_severity = true end

		if options.statements then config.analyzer.count_statements = true end

		if #args == 1 and args[1] == "-" then
			cmp[1] = Compiler.New(assert(io.read("*all")), "stdin-", config)
		elseif #args == 0 and config.entry_point then
			entry_point = config.entry_point
			cmp[1] = Compiler.FromFile(entry_point, config)
		else
			args[1] = args[1] or "./*"

			for i, path in ipairs(
				cli.get_files{path = args, ignorefiles = config.ignorefiles, ext = {".lua", ".nlua"}}
			) do
				cmp[i] = Compiler.FromFile(path, config)
			end

			if not cmp[1] then
				cli.print_error("No files found to check")
				os.exit(1)
			end
		end

		local had_errors = false

		for _, cmp in ipairs(cmp) do
			if options["error-only"] then
				-- what the compiler has as OnDiagnostic
				local original_OnDiagnostic = cmp.OnDiagnostic--[[# as function=(any, any, string, string, number, number, Node | nil, number | nil)>(nil)]]
				cmp.OnDiagnostic = function(self, code, msg--[[#: string]], severity, start--[[#: number]], stop--[[#: number]], node--[[#: Node]], level--[[#: number]])
					if severity == "error" or severity == "fatal" then
						return original_OnDiagnostic(self, code, msg, severity, start, stop, node, level)
					end
				end
			end

			local ok, err

			if options["parse-only"] then
				ok, err = cmp:Parse()
			else
				ok, err = cmp:Analyze()
			end

			if not ok then
				-- what is wrong with the code is printed as it is found, only what else went wrong is printed here
				if err == table.concat(cmp.errors, "\n") then os.exit(1) end

				error(err, 0)
			end

			local analyzer = cmp.analyzer

			if analyzer then
				for _, diagnostic in ipairs(error_handling.GetDiagnostics(analyzer)) do
					if diagnostic.severity == "error" and not diagnostic.protected_call then had_errors = true end
				end
			end
		end

		if options.profile then (prof--[[# as any]]):Stop() end

		if options.statements then
			-- what AnalyzeStatement is given, the statements of a file are anywhere under its root, also in the
			-- functions of expressions, which the nodes only have as fields
			local function is_counted(node--[[#: Node]])--[[#: boolean]]
				return node.Type:sub(1, #"statement_") == "statement_" and node.Type ~= "statement_root"
			end

			local function count(value--[[#: any]], code--[[#: any]], seen--[[#: Map<|any, true|>]])--[[#: number]]
				if seen[value] then return 0 end

				seen[value] = true
				local n = 0

				if value.Type and value.code_start then
					-- the root of another file is a file that it imports
					local own = value:GetOwnCode()

					if own and own ~= code then return 0 end

					if is_counted(value) then n = 1 end
				end

				for key, child in pairs(value) do
					if type(child) == "table" and key ~= "parent" and key ~= "tokens" then
						n = n + count(child, code, seen)
					end
				end

				return n
			end

			local files = {}--[[# as Map<|Node, {analyzed = number, root = Node}|>]]

			for _, cmp in ipairs(cmp) do
				local analyzed_statements = cmp.analyzer and cmp.analyzer.analyzed_statements

				if analyzed_statements then
					for node in pairs(analyzed_statements) do
						if not is_counted(node) then goto continue end

						local root = node

						while root.parent do
							root = root.parent
						end

						local file = files[root] or {analyzed = 0, root = root}
						files[root] = file
						file.analyzed = file.analyzed + 1

						::continue::
					end
				end
			end

			local list = {}--[[# as List<|{path = string, analyzed = number, total = number, ratio = number}|>]]

			for root, file in pairs(files) do
				local total = math.max(count(root, root:GetCode(), {}), file.analyzed)
				table.insert(
					list,
					{
						path = root:GetCode():GetName():gsub("^@", ""),
						analyzed = file.analyzed,
						total = total,
						ratio = file.analyzed / total,
					}
				)
			end

			table.sort(list, function(a, b)
				return a.ratio > b.ratio
			end)

			for _, file in ipairs(list) do
				io.write(
					string.format("%3d%% %6d/%-6d %s\n", math.floor(file.ratio * 100), file.analyzed, file.total, file.path)
				)
			end
		end

		-- the errors are printed as they are found, a check that found any does not succeed
		if had_errors then os.exit(1) end
	end,
}
config.commands["infer"] = {
	description = "suggest types for the untyped parameters of functions from how their body uses them, and from the calls where the body says nothing",
	usage = "nattlua infer <file...> [--write]",
	options = {
		{name = "write", description = "write the annotations into the files"},
		{name = "reasons", description = "show what each type was found from"},
	},
	cb = function(args--[[#: List<|string|>]], options--[[#: AnyTable]], config--[[#: AnyTable]], cli--[[#: AnyTable]])
		local parameter_inference = require("nattlua.analyzer.parameter_inference")
		local paths = cli.get_files{path = args, ignorefiles = config.ignorefiles, ext = {".lua", ".nlua"}}

		if not paths[1] then
			cli.print_error("No files found to infer")
			os.exit(1)
		end

		for _, file_path in ipairs(paths) do
			local cmp = assert(Compiler.FromFile(file_path, config))
			-- what is wrong with the code is for check to say
			cmp.OnDiagnostic = function() end
			local ok, err = cmp:Analyze()

			if not ok then error(err, 0) end

			local inferences = parameter_inference.New(assert(cmp.analyzer)):InferFile(cmp.SyntaxTree)

			for _, inference in ipairs(inferences) do
				local data = cmp.Code:SubPosToLineChar(inference.parameter:GetStartStop())
				local line = file_path .. ":" .. data.line_start .. ":" .. data.character_start .. "  " .. inference.name .. ": " .. (
						inference.type and
						parameter_inference.TypeToString(inference.type) or
						"?"
					)

				if inference.conflict then
					line = ansi.wrap(ansi.yellow, line .. "  (conflicting uses)")
				elseif not inference.type then
					line = ansi.wrap(ansi.dim, line)
				end

				io.write(line, "\n")

				if options.reasons or inference.conflict or not inference.type then
					for _, reason in ipairs(inference.reasons) do
						io.write(ansi.wrap(ansi.dim, "    " .. reason), "\n")
					end
				end
			end

			if options.write then
				local code = parameter_inference.Annotate(cmp.Code:GetString(), inferences, file_path:sub(-4) == ".lua")
				local f = assert(io.open(file_path, "wb"))
				f:write(code)
				f:close()
			end
		end
	end,
}
config.commands["build"] = {
	description = "Build a NattLua file to Lua",
	usage = "nattlua build <input> <output> [options]",
	options = {
		{name = "error-only", description = "Only print errors, not warnings"},
	},
	cb = function(args--[[#: List<|string|>]], options--[[#: AnyTable]], config--[[#: AnyTable]], cli--[[#: AnyTable]])
		local input_path = args[1]
		local output_path = args[2]

		if not input_path or not output_path then
			cli.print_error("Missing input or output path")
			io.write(config.commands.build.usage .. "\n")
			os.exit(1)
		end

		if not fs.is_file(input_path) then
			cli.print_error("Input file not found: " .. input_path)
			os.exit(1)
		end

		config.parser.skip_import = false
		config.error_only = options["error-only"]
		local lua_code = assert(assert(Compiler.FromFile(input_path, config)):Emit())
		local file, err = io.open(output_path, "w")

		if not file then
			cli.print_error("Failed to open output file: " .. tostring(err))
			os.exit(1)
		end

		file:write(lua_code)
		file:close()
		cli.print_success("Built " .. input_path .. " -> " .. output_path)
	end,
}
config.commands["fmt"] = {
	description = "Format NattLua files",
	usage = "nattlua fmt <file|directory|-> [options]",
	options = {
		{name = "check", description = "checks if the files are formated"},
		{
			name = "dry-run",
			description = "formats the files without writing them, and only shows the errors",
		},
		{
			name = "stdin-path",
			description = "sets the source path when reading code from stdin",
			arg = "path",
		},
	},
	cb = function(args--[[#: List<|string|>]], options--[[#: AnyTable]], config--[[#: AnyTable]], cli--[[#: AnyTable]])
		args[1] = args[1] or "./*"
		-- the code is formatted as it is written, the files it imports are not needed for that and may not
		-- be where they are from this directory, like when the code is from another project
		config.parser = config.parser or {}
		config.parser.skip_import = true

		if #args == 1 and args[1] == "-" then
			local input = assert(io.read("*all"))
			local source_path = options["stdin-path"] or "stdin-"
			local old = config.emitter.comment_type_annotations
			config.emitter.comment_type_annotations = config.emitter.comment_type_annotations_in_lua_files and
				source_path:sub(-#".lua") == ".lua"
			io.write(assert(Compiler.New(input, source_path, config):Emit()))
			config.emitter.comment_type_annotations = old
		else
			local failed = 0

			for _, path in ipairs(
				cli.get_files{path = args, ignorefiles = config.ignorefiles, ext = {".lua", ".nlua"}}
			) do
				local old = config.emitter.comment_type_annotations
				config.emitter.comment_type_annotations = config.emitter.comment_type_annotations_in_lua_files and
					path:sub(-#".lua") == ".lua"
				local ok, err = xpcall(
					function()
						local compiler = assert(Compiler.FromFile(path, config))
						local new_lua_code = assert(compiler:Emit())
						config.emitter.comment_type_annotations = old

						if options["dry-run"] then
							-- emitting is all that is needed to know that the file can be formatted
						elseif options.check then
							local A = new_lua_code
							local B = assert(fs.read(path))

							if A ~= B then
								local a = os.tmpname()
								local b = os.tmpname()

								do
									local f = assert(io.open(a, "w"))
									f:write(A)
									f:close()
								end

								do
									local f = assert(io.open(b, "w"))
									f:write(B)
									f:close()
								end

								os.execute("git --no-pager diff --no-index " .. a .. " " .. b)
							end
						else
							fs.write(path, new_lua_code)
						end
					end,
					debug.traceback
				)

				if not ok then
					config.emitter.comment_type_annotations = old
					failed = failed + 1
					cli.print_error("Failed to format file " .. path .. ": " .. tostring(err))
				elseif not options["dry-run"] then
					cli.print_success("Formatted " .. path)
				end
			end

			if options["dry-run"] and failed > 0 then os.exit(1) end
		end
	end,
}
config.commands["init"] = {
	{
		description = "Initialize a new NattLua project",
		usage = "nattlua init [directory]",
		options = {},
	},
	cb = function(args--[[#: List<|string|>]], options--[[#: AnyTable]], cli--[[#: AnyTable]])
		local directory = args[1] or "."

		if not fs.is_directory(directory) then
			local create_result = fs.create_directory(directory)

			if not create_result then
				cli.print_error("Failed to create directory: " .. directory)
				os.exit(1)
			end
		end

		local config_path = path.Join(directory, DEFAULT_CONFIG_NAME)

		if fs.is_file(config_path) then
			cli.print_warning("Config file already exists: " .. config_path)
			io.write("Overwrite? (y/N) ")
			local answer = io.read("*l")

			if answer ~= "y" and answer ~= "Y" then return end
		end

		local template = [[
    -- NattLua Configuration File
    
    local config = {}
    config.parser = {
        inline_require = false,
    }

	config.emitter = {
		type_annotations = true,
        pretty_print = true,
        string_quote = "\"",
        no_semicolon = true,
        force_parenthesis = true,
		omit_parentheses_for_single_table_call = true,
        max_line_length = 80,
    }
    
    config.analyzer = {
        working_directory = ".",
    }
    
        config.commands["build"] = {
			description = "Build a NattLua file to Lua",
			usage = "nattlua build <input> <output> [options]",
			options = {
				{name = "minify", description = "Minify the output"},
				{name = "no-comments", description = "Remove comments from output"},
				{name = "config", description = "Specify a config file path", arg = "path"},
			},
			cb = function(args, options, cli) end,
		}
    }
    
    return config
    ]]
		local result, err = fs.write(config_path, template)

		if not result then
			cli.print_error("Failed to write config file: " .. tostring(err))
			os.exit(1)
		end

		-- Create a basic project structure
		fs.create_directory(path.Join(directory, "src"))
		fs.create_directory(path.Join(directory, "test"))
		-- Create a basic hello world file
		local main_file = path.Join(directory, "src", "main.nlua")
		fs.write(
			main_file,
			[[
    local function greet(name: string): string
        return "Hello, " .. name .. "!"
    end
    
    print(greet("NattLua"))
    ]]
		)
		-- Create a basic test file
		local test_file = path.Join(directory, "test", "test_main.nlua")
		fs.write(
			test_file,
			[[
    local main = require("src.main")
    
    assert(main.greet("Test") == "Hello, Test!")
    print("Tests passed!")
    ]]
		)
		cli.print_success("Initialized NattLua project in " .. directory)
		io.write("\nNext steps:\n")
		io.write("  1. Edit " .. config_path .. " to configure your project\n")
		io.write("  2. Add your code in the src directory\n")
		io.write("  3. Run your code with: nattlua run " .. main_file .. "\n")
	end,
}
config.commands["lsp"] = {
	description = "Start the NattLua language server",
	usage = "nattlua lsp",
	options = {
		{name = "stdio", description = "Use stdio for communication"},
		{name = "port", description = "TCP port to listen on", arg = "number"},
	},
	cb = function(args--[[#: List<|string|>]], options--[[#: AnyTable]], cli--[[#: AnyTable]])
		local options = {
			stdio = options.stdio,
			port = tonumber(options.port) or 8080,
		}
		-- the server runs when it is required
		;(require("language_server.main")--[[# as any]])(options)
	end,
}

function cli.print_error(msg--[[#: any]])
	if (_G.NATTLUA_MARKDOWN_OUTPUT--[[# as boolean | nil]]) then
		io.stderr:write("### error: " .. tostring(msg) .. "\n")
	else
		io.stderr:write(ansi.wrap(ansi.red, "error") .. ": " .. tostring(msg) .. "\n")
	end
end

function cli.print_warning(msg--[[#: any]])
	if (_G.NATTLUA_MARKDOWN_OUTPUT--[[# as boolean | nil]]) then
		io.stderr:write("### warning: " .. tostring(msg) .. "\n")
	else
		io.stderr:write(ansi.wrap(ansi.yellow, "warning") .. ": " .. tostring(msg) .. "\n")
	end
end

function cli.print_success(msg--[[#: string]])
	if (_G.NATTLUA_MARKDOWN_OUTPUT--[[# as boolean | nil]]) then
		io.write("### success: " .. msg .. "\n")
	else
		io.write(ansi.wrap(ansi.green, "success") .. ": " .. msg .. "\n")
	end
end

function cli.version()
	io.write("NattLua version " .. ansi.wrap(ansi.cyan, version) .. "\n")
	io.write("LuaJIT " .. jit.version .. "\n")
end

local function sorted_pairs(tbl--[[#: AnyTable]])
	local keys = {}

	for k in pairs(tbl) do
		table.insert(keys, k)
	end

	table.sort(keys)
	local i = 0
	return function()
		i = i + 1

		if keys[i] then return keys[i], tbl[keys[i]] end
	end
end

function cli.help(command--[[#: string | nil]])
	local commands = cli.get_config().commands

	if command and commands[command] then
		local cmd = commands[command]
		io.write(ansi.wrap(ansi.bold, cmd.description) .. "\n\n")
		io.write(ansi.wrap(ansi.bold, "Usage:") .. "\n  " .. cmd.usage .. "\n\n")

		if #cmd.options > 0 then
			io.write(ansi.wrap(ansi.bold, "Options:") .. "\n")

			for _, option in ipairs(cmd.options) do
				local option_text = "  " .. option.name

				if option.arg then
					option_text = option_text .. " <" .. option.arg .. ">"
				end

				io.write(ansi.wrap(ansi.yellow, option_text) .. "\n    " .. option.description .. "\n")
			end

			io.write("\n")
		end
	else
		cli.version()
		io.write("\n" .. ansi.wrap(ansi.bold, "Usage:") .. "\n  nattlua <command> [options]\n\n")
		io.write(ansi.wrap(ansi.bold, "Commands:") .. "\n")

		for name, cmd in sorted_pairs(commands) do
			io.write(
				"  " .. ansi.wrap(ansi.yellow, name) .. "\n    " .. (
						cmd.description or
						"*no description*"
					) .. "\n"
			)
		end

		io.write(
			"\nRun " .. ansi.wrap(ansi.yellow, "nattlua help <command>") .. " for more information about a command.\n"
		)
	end
end

function cli.get_config()
	if fs.is_file(config_path) then
		return copy_and_deep_merge(config, cli.load_config(config_path))
	end

	return copy_and_deep_merge(config, {})
end

function cli.load_config(config_path--[[#: string | nil]])--[[#: AnyTable]]
	config_path = config_path or DEFAULT_CONFIG_NAME

	if not fs.is_file(config_path) then
		if config_path ~= DEFAULT_CONFIG_NAME then
			cli.print_error("Config file not found: " .. config_path)
			os.exit(1)
		end

		return {}
	end

	local load_func, err = loadfile(config_path)

	if not load_func then
		cli.print_error("Failed to load config: " .. tostring(err))
		os.exit(1)
	end

	local success, config = pcall(load_func)

	if not success then
		cli.print_error("Failed to execute config: " .. tostring(config))
		os.exit(1)
	end

	if type(config) ~= "table" then
		cli.print_error("Config must return a table")
		os.exit(1)
	end

	return config
end

function cli.main(...--[[#: ...any]])
	local args = {...}
	local markdown_output_path = nil

	for i = #args, 1, -1 do
		if args[i]:sub(1, 13) == "--to-markdown" then
			local arg = args[i]
			table.remove(args, i)
			_G.NATTLUA_MARKDOWN_OUTPUT = true
			ansi.Disable()
			require("nattlua.other.formating").SetMarkdown(true)

			if arg:sub(14, 14) == "=" then
				markdown_output_path = arg:sub(15)
			else
				markdown_output_path = "output.md"
			end
		end
	end

	if markdown_output_path and markdown_output_path ~= "stdout" then
		local f, err = io.open(markdown_output_path, "w")

		if not f then
			cli.print_error("Failed to open output file: " .. tostring(err))
			os.exit(1)
		end

		_G.io.write = function(...--[[#: ...any]])
			-- it can be closed
			local file = f--[[# as any]]

			if file then
				file:write(...)
				file:flush()
			end
		end
		_G.io.stderr = f
		_G.io.stdout = f
		_G.print = function(...--[[#: ...any]])
			local n = select("#", ...)

			for i = 1, n do
				_G.io.write(tostring(select(i, ...)))

				if i < n then _G.io.write("\t") end
			end

			_G.io.write("\n")
		end
	end

	if ((#args)--[[# as number]]) == 0 then
		cli.help(nil)
		os.exit(0)
	end

	local command = args[1]
	table.remove(args, 1)

	if command == "help" then
		cli.help(args[1])
		os.exit(0)
	end

	if command == "version" or command == "-v" or command == "--version" then
		cli.version()
		os.exit(0)
	end

	local config = cli.get_config()

	if not config.commands[command] then
		cli.print_error("Unknown command: " .. command)
		cli.help(nil)
		os.exit(1)
	end

	local ok, args, options = pcall(parse_args, args, config.commands[command].options)

	if not ok then
		cli.print_error("Failed to parse command " .. tostring(command) .. ": " .. tostring(args))
		os.exit(1)
	end

	if options["error-only"] then _G.NATTLUA_ERROR_ONLY = true end

	local ok, err = pcall(config.commands[command].cb, args, options, config, cli)

	if not ok then
		if (_G.NATTLUA_MARKDOWN_OUTPUT--[[# as boolean | nil]]) then
			io.stderr:write(
				"### error: Failed to execute command " .. tostring(command) .. "\n\n" .. tostring(err) .. "\n"
			)
		else
			cli.print_error("Failed to execute command " .. tostring(command) .. ": " .. tostring(err))
		end

		os.exit(1)
	end
end

function cli.get_files(tbl--[[#: AnyTable]])--[[#: List<|string|>]]
	local out = {}--[[# as List<|string|>]]

	if type(tbl.path) == "table" then
		for _, path in ipairs(tbl.path) do
			for i, v in ipairs(
				cli.get_files{
					path = path,
					ext = tbl.ext,
					ignorefiles = tbl.ignorefiles,
				}
			) do
				table.insert(out, v)
			end
		end

		return out
	end

	if fs.is_file(tbl.path) then
		out[1] = tbl.path
		return out
	end

	local function is_path_allowed(path--[[#: string]])
		if not tbl.ignorefiles then return true end

		for _, pattern in ipairs(tbl.ignorefiles) do
			if path:find(pattern) then return false end
		end

		return true
	end

	local function is_ext_allowed(path--[[#: string]])
		if not tbl.ext then return true end

		for i, ext in ipairs(tbl.ext) do
			if path:sub(-#ext) == ext then return true end
		end

		return false
	end

	if tbl.path:sub(-2) == "/*" then
		for _, path in ipairs(assert(fs.get_files_recursive(tbl.path:sub(1, -2)))) do
			if is_ext_allowed(path) and is_path_allowed(path) then
				table.insert(out, path)
			end
		end
	else
		local files = assert(fs.get_files(tbl.path))
		local directory = tbl.path:sub(-1) == "/" and tbl.path or tbl.path .. "/"

		for _, path in ipairs(files) do
			path = directory .. path

			if is_ext_allowed(path) and is_path_allowed(path) then
				table.insert(out, path)
			end
		end
	end

	return out
end

return cli
