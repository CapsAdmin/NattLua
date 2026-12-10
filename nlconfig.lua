local config = {}
config.entry_point = "./nattlua.lua"
config.ignorefiles = {
	"test_focus_result%.lua",
	"test_focus%.lua",
	"build_output%.lua",
	"^%./tmp/",
	"^tmp/",
	"nattlua_for_ai%.lua",
	"language_server/json%.lua",
	"examples/benchmarks/temp/.+",
	"examples/projects/luajit/out%.lua",
	"examples/projects/love2d/love%-api/.*",
	"test/tests/nattlua/analyzer/file_importing/deep_error/.*",
}
-- what is wanted when all of the project is checked from the entry point, and not for the other commands
config.entry_point_config = {
	parser = {
		-- the sources use import to get the types of other files
		skip_import = false,
	},
	analyzer = {
		-- checking all of the project is a lot more work than what the defaults are for
		max_iterations = 5000000,
		max_time_seconds = 300,
		-- the project prints a lot as a program, which is not what checking it is for
		disable_print = true,
	},
}
config.commands = {}

do -- custom commands specific for nattlua
	config.commands["build-vscode"] = {
		description = "Build and install the NattLua VSCode extension",
		cb = function()
			os.execute(
				"cd vscode_extension && yarn && yarn build && code --install-extension nattlua-0.0.1.vsix"
			)
		end,
	}
	config.commands["install"] = {
		description = "Install NattLua binary to ~/.local/bin (Linux only)",
		cb = function()
			config.commands.build.cb({"fast"})
			os.execute("mkdir -p ~/.local/bin")
			os.execute("cp build_output.lua ~/.local/bin/nattlua")
			os.execute("chmod +x ~/.local/bin/nattlua")
		end,
	}
	config.commands["test"] = {
		description = "Run NattLua test suite with optional test filter",
		cb = function(args)
			require("test.run")(args[1], true)
			os.exit() -- no need to wait for gc to complete
		end,
	}
	config.commands["profile"] = {
		description = "Run the profiler on the test suite with optional test filter",
		cb = function(args)
			require("test.run")(args[1], true, true)
			os.exit() -- no need to wait for gc to complete
		end,
	}
	config.commands["remove-coverage"] = {
		description = "Remove all .coverage files from the project directory",
		cb = function(args)
			local util = require("examples.util")
			local paths = util.GetFilesRecursively("./", "lua.coverage")

			for _, path in ipairs(paths) do
				os.remove(path)
			end
		end,
	}
	config.commands["coverage"] = {
		description = "Generate code coverage reports by running tests with instrumentation",
		cb = function(args)
			local covered = {}
			local fs = require("nattlua.other.fs")
			local preprocess = require("test.helpers.preprocess")
			local coverage = require("test.helpers.coverage")
			preprocess.Init(
				(
					function()
						local tbl = {}

						for k, v in pairs(package.loaded) do
							if k:find("nattlua") then table.insert(tbl, k) end
						end

						return tbl
					end
				)()
			)

			function preprocess.Preprocess(code, name, path, from)
				if from == "package" then
					if path and path:find("^nattlua/") then
						covered[name] = path
						return coverage.Preprocess(code, name)
					end
				end

				return code
			end

			require("test.run")()

			for name, path in pairs(covered) do
				local content = coverage.Collect(name)

				if content then
					local f = assert(io.open(path .. ".coverage", "w"))
					f:write(content)
					f:close()
				else
					print("unable to find coverage information for " .. name)
				end
			end
		end,
	}
	config.commands["build-markdown"] = {
		description = "Generate markdown documentation for AI assistants (modes: all, core, minimal, tests)",
		cb = function(args)
			local mode = args[1]
			-- this is just for something like a single file you can paste into gemini 1.5 or chatgpt. gemini's ai studio interface kind of doesn't work with many files, so this is easier.
			local paths = {}

			for path in (
				io.popen("git ls-tree --full-tree --name-only -r HEAD"):read("*a")
			):gmatch("(.-)\n") do
				if path:find("%.lua") or path:find("%.nlua") then
					table.insert(paths, path)
				end
			end

			if mode == "all" then

			elseif mode == "core" or mode == "minimal" then
				local new_paths = {}

				for _, path in ipairs(paths) do
					if path:sub(1, #"nattlua/") == "nattlua/" then
						table.insert(new_paths, path)
					end
				end

				paths = new_paths
			elseif mode == "tests" then
				local new_paths = {}

				for _, path in ipairs(paths) do
					if path:sub(1, #"test/tests/nattlua/analyzer/") == "test/tests/nattlua/analyzer/" then
						table.insert(new_paths, path)
					end
				end

				paths = new_paths
			end

			local summarize = {
				["other/fs.lua"] = "a file system library, very similar to lua's io library",
				["other/utf8.lua"] = "a polyfill utf8 library",
				["other/bit.lua"] = "a polyfill bit library",
				["nattlua/parser/teal.lua"] = "parser code for dealing with teal syntax, not very relevant",
				["nattlua/definitions/glua.nlua"] = "garry's mode lua type defintions, not very relevant",
				["nattlua/cli/"] = "code for handling command line arguments, not very relevant",
				["nattlua/lexer/"] = "tokenizes the code into a table",
				["nattlua/emitter/"] = "emits a root node back to lua code",
				["nattlua/parser/"] = "parses lua code into an AST",
			}
			local tokens = {}
			local f = io.open("nattlua.md", "w")

			for _, path in ipairs(paths) do
				local str

				if mode == "minimal" then
					for k, v in pairs(summarize) do
						if path:find(k, nil, true) then
							str = v

							break
						end
					end
				end

				if not str then
					str = io.open(path):read("*a")
					str = str:gsub("\n+", "\n")
					str = str:gsub("\t", " ")
				end

				local ext = path:match(".+%.(.+)")
				str = "### " .. path .. " ###\n" .. "```" .. ext .. "\n" .. str .. "\n```\n"
				f:write(str)
				table.insert(tokens, {path = path, count = #str / 2.5})
			end

			f:close()

			table.sort(tokens, function(a, b)
				return a.count < b.count
			end)

			local total_tokens = 0

			for path, info in ipairs(tokens) do
				print("added " .. info.path .. ": " .. info.count .. " tokens")
				total_tokens = total_tokens + info.count
			end

			print("roughly " .. math.floor(total_tokens) .. "k tokens for claude")
		end,
	}
	config.commands["self-check"] = {
		description = "Analyze the whole project starting from multiple entry points and output statistics",
		options = {
			{name = "error-only", description = "only output errors"},
			{
				name = "max-errors",
				description = "maximum number of errors to output before exiting (only applies with --error-only)",
				arg = "number",
			},
		},
		cb = function(args, options, config, cli)
			-- it checks from the entry points, so it wants what is wanted for that
			config = cli.copy_and_deep_merge(config, config.entry_point_config or {})
			local prof = require("test.helpers.jit_profiler").New{
				file_url = "vscode://file/" .. io.popen("pwd"):read() .. "/${path}:${line}:1",
			}
			local Compiler = require("nattlua.compiler")
			local entry_points = {
				config.entry_point or
				"./nattlua.lua",
				"./language_server/main.lua",
				"./language_server/lsp.lua",
			}
			local all_files = cli.get_files{
				path = "./*",
				ignorefiles = config.ignorefiles,
				ext = {".lua", ".nlua"},
			}
			-- filter out examples and other non-core files
			local filtered = {}

			for _, path in ipairs(all_files) do
				if not path:find("^examples/") and not path:find("^%./examples/") then
					table.insert(filtered, path)
				end
			end

			all_files = filtered
			local analyzer_config = {}

			for k, v in pairs(config.analyzer or {}) do
				analyzer_config[k] = v
			end

			analyzer_config.working_directory = ("./")
			local analyzer = require("nattlua.analyzer.analyzer").New(analyzer_config)

			for _, entry_point in ipairs(entry_points) do
				cli.print_success("Analyzing from entry point: " .. entry_point)
				local compiler = Compiler.FromFile(entry_point, config)

				do
					local count = 0
					local original_OnDiagnostic = compiler.OnDiagnostic
					compiler.OnDiagnostic = function(self, code, msg, severity, ...)
						if not options["error-only"] or (severity == "error" or severity == "fatal") then
							local t = table.pack{original_OnDiagnostic(self, code, msg, severity, ...)}
							local max = tonumber(options["max-errors"])
							os.exit(1)

							if max and count >= max then
								print("too many errors (> " .. max .. "), exiting")
								os.exit(1)
							end

							count = count + 1
							return table.unpack(t)
						end
					end
				end

				analyzer.parsed_paths[entry_point] = true
				analyzer.parsed_paths["./" .. entry_point] = true
				local ok, err = compiler:Analyze(analyzer)

				if not ok then
					cli.print_error("Analysis failed for entry point " .. entry_point .. ": " .. tostring(err))
				end
			end

			local total_statement_count = analyzer.statement_count or 0
			local files_checked_via_imports = 0
			local final_tracked = {}

			for path, _ in pairs(analyzer.parsed_paths) do
				local clean = path:gsub("^%./", "")
				final_tracked[clean] = true
			end

			files_checked_via_imports = 0

			for _ in pairs(final_tracked) do
				files_checked_via_imports = files_checked_via_imports + 1
			end

			local unchecked_list = {}

			for _, path in ipairs(all_files) do
				local path_clean = path:gsub("^%./", "")

				if not final_tracked[path_clean] then
					table.insert(unchecked_list, path)
				end
			end

			cli.print_success("Self-check completed")
			io.write(
				"Files checked (visited via imports from entry points): " .. files_checked_via_imports .. "\n"
			)
			io.write("Total statements crawled: " .. total_statement_count .. "\n")
			io.write("Files left unchecked (not in dependency graph): " .. #unchecked_list .. "\n")

			if #unchecked_list > 0 then
				io.write("Unchecked files:\n")

				for _, path in ipairs(unchecked_list) do
					io.write("  " .. path .. "\n")
				end
			end

			prof:Stop()
		end,
	}
end

do -- these override existing commands and should probably be made more generic
	config.commands["build"] = {
		description = "Build NattLua into a single distributable Lua file with optional modes (fast)",
		cb = function(args)
			local mode = args[1]
			local Compiler = require("nattlua.compiler")
			io.write("parsing " .. config.entry_point)
			local c = assert(
				Compiler.New(
					[[
					_G.ARGS = {...}

					require("nattlua.other.lua_compat")

					require("nattlua.syntax.runtime")
					require("nattlua.syntax.typesystem")
					require("nattlua.types.range")
					
					require("nattlua.definitions.lua.ffi.parser")
					require("nattlua.definitions.lua.ffi.emitter")
					require("nattlua.definitions.lua.ffi.analyzer")
					require("nattlua.definitions.lua.ffi.main")
					require("examples.util")
		
					return require("nattlua")
				]],
					"nattlua",
					{
						emitter = {
							type_annotations = false,
						},
						parser = {
							inline_require = true,
							emit_environment = true,
						},
					}
				)
			)
			local lua_code = assert(
				c:Emit{
					pretty_print = true,
					string_quote = "\"",
					no_semicolon = true,
					omit_invalid_code = true,
					comment_type_annotations = true,
					type_annotations = true,
					force_parenthesis = true,
					module_encapsulation_method = "loadstring",
					no_newlines = false,
					extra_indent = {
						Start = {to = "Stop"},
						Toggle = "toggle",
					},
				}
			)
			lua_code = "_G.BUNDLE = true\n" .. lua_code
			lua_code = lua_code:gsub("%#%!%/usr%/local%/bin%/luajit\n", "\n")
			io.write(" - OK\n")
			io.write("output is " .. #lua_code .. " bytes\n")
			-- double check that the lua_code is valid
			io.write("checking if lua_code is loadable")
			local func, err = loadstring(lua_code)

			if not func then
				io.write(" - FAILED\n")
				io.write(err .. "\n")
				local f = io.open("temp_build_output.lua", "w")
				f:write(lua_code)
				f:close()
				Compiler.FromFile("temp_build_output.lua"):Parse()
				return
			end

			io.write(" - OK\n")

			local function command_succeeded(...)
				local ok, why, code = ...

				if type(ok) == "number" then return ok == 0 end

				if ok == true then return true end

				if why == "exit" then return code == 0 end

				return false
			end

			if mode ~= "fast" then
				-- run tests before we write the file
				local f = io.open("temp_build_output.lua", "w")
				f:write(lua_code)
				f:close()
				io.write("running tests with temp_build_output.lua ")
				io.flush()
				local build_test_script = [[
					local old_require = require
					old_require("temp_build_output")
					assert(require == old_require, "bundle changed require")

					_G.REUSE_BASE_ENV = true
					old_require("test.run")()
				]]
				local script_path = "temp_build_test.lua"
				local script_file = assert(io.open(script_path, "w"))
				script_file:write(build_test_script)
				script_file:close()
				local ok, why, code = os.execute("luajit " .. script_path)
				os.remove(script_path)

				if not command_succeeded(ok, why, code) then
					io.write(" - FAIL\n")
					return
				end

				io.write(" - OK\n")
				io.write("checking if file can be required outside of the working directory")
				io.flush()
				local ok, why, code = os.execute("cd .github && luajit -e 'local nl = loadfile(\"../temp_build_output.lua\")'")

				if not command_succeeded(ok, why, code) then
					io.write(" - FAIL\n")
					return
				end

				io.write(" - OK\n")
			end

			io.write("writing build_output.lua")
			local f = assert(io.open("build_output.lua", "w"))
			local shebang = "#!/usr/bin/env luajit\n"
			f:write(shebang .. lua_code)
			f:close()
			os.execute("chmod +x ./build_output.lua")
			io.write(" - OK\n")
			os.remove("temp_build_output.lua")
		end,
	}
end

return config
