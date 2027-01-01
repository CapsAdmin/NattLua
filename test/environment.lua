local error_handling = require("nattlua.analyzer.base.error_handling")
local io = require("io")
local io_write = io.write
local diff = require("nattlua.other.diff")
local fs = require("nattlua.other.fs")
local Table = require("nattlua.types.table").Table
local debug = require("debug")
local pcall = _G.pcall
local type = _G.type
local ipairs = _G.ipairs
local xpcall = _G.xpcall
local assert = _G.assert
local loadfile = _G.loadfile
local get_time = require("test.helpers.get_time")
local profiler_module = require("test.helpers.jit_profiler")
local profiler = profiler_module.New()
local jit = _G.jit
local table = _G.table
local memory = require("nattlua.other.memory")
local ansi = require("nattlua.other.ansi")
local BuildBaseEnvironment = require("nattlua.base_environment").BuildBaseEnvironment
local error_messages = require("nattlua.error_messages")
local callstack = require("nattlua.other.callstack")
local system = require("nattlua.other.system")
local callstack = require("nattlua.other.callstack")
local nl = require("nattlua")
-- disable colors at test time
require("nattlua.other.formating").SetColor(false)
local total_test_count = 0

function _G.test(name, cb, start, stop)
	total_test_count = total_test_count + 1

	if start and stop then
		local ok_start, err_start = xpcall(start, callstack.traceback)
		local ok_cb, err_cb = xpcall(cb, callstack.traceback)
		local ok_stop, err_stop = xpcall(stop, callstack.traceback)

		-- Report errors in priority order, but only after all functions have run
		if not ok_start then
			error(string.format("Test '%s' setup failed: %s", name, err_start), 2)
		elseif not ok_cb then
			error(string.format("Test '%s' failed: %s", name, err_cb), 2)
		elseif not ok_stop then
			error(string.format("Test '%s' teardown failed: %s", name, err_stop), 2)
		end
	else
		-- If setup/teardown not provided, just run the test
		local ok_cb, err_cb = xpcall(cb, callstack.traceback)

		if not ok_cb then
			error(string.format("Test '%s' failed: %s", name, err_cb), 2)
		end
	end
end

-- what does not work yet, a function or what analyze is given. It is run, and fails when it works as it is a test from then on
function _G.pending(code, ...)
	local TEST = _G.TEST
	local ok

	if type(code) == "function" then
		ok = pcall(code)
	else
		ok = pcall(_G.analyze, code, ...)
	end

	_G.TEST = TEST

	if ok then error("this works, so it does not have to be pending", 2) end
end

-- reports the diagnostics of the functions that were not called too, and fails when there are not count of them
function _G.assert_diagnostic_count(analyzer, count)
	require("nattlua.analyzer.base.analysis").AnalyzeUnreachableCode(analyzer)

	if #require("nattlua.analyzer.base.error_handling").GetDiagnostics(analyzer) ~= (count or 0) then
		error("expected " .. (count or 0) .. " diagnostics reported", 2)
	end
end

function _G.equal(a, b, level)
	level = level or 1

	if a ~= b then
		if type(a) == "string" then a = string.format("%q", a) end

		if type(b) == "string" then b = string.format("%q", b) end

		error("\n" .. tostring(a) .. "\n~=\n" .. tostring(b), level + 1)
	end
end

function _G.diff(input, expect)
	print(diff.diff(input, expect))
end

do
	-- reuse an existing environment to speed up tests
	profiler:StartSection("base environment")
	local _, typesystem_env = BuildBaseEnvironment()
	_G.TEST_TYPESYSTEM_ENV = typesystem_env
	profiler:StopSection()

	-- for a plain comparison of a message, where analyze matches a pattern
	function _G.phrased(text) return error_messages.ExpandPhrases(text, false) end

	function _G.analyze(code, expect_error, expect_warning)
		if type(expect_error) == "string" then expect_error = error_messages.ExpandPhrases(expect_error) end

		if type(expect_warning) == "string" then expect_warning = error_messages.ExpandPhrases(expect_warning) end

		total_test_count = total_test_count + 1
		local path = callstack.get_line(2)
		local name = path:match("(test/tests/.+)") or path

		if not _G.HOTRELOAD then _G.loading_indicator() end

		_G.TEST = true
		local compiler = nl.Compiler(code, nil, nil, 3)
		profiler:StartSection("lexer")
		compiler:Lex()
		profiler:StopSection()
		profiler:StartSection("parser")
		compiler:Parse()
		profiler:StopSection()
		compiler:SetEnvironments(Table({}), typesystem_env)
		_G.TEST_GARBAGE = {}
		profiler:StartSection("analyzer")
		local ok, err = compiler:Analyze()
		profiler:StopSection()

		-- an attest.expect_diagnostic that nothing after it reported, like one at the end of a block
		if ok and compiler.analyzer and compiler.analyzer.expect_diagnostic then
			local expected = compiler.analyzer.expect_diagnostic[1]

			if expected then
				error("expected to find diagnostic: " .. expected.msg .. " (" .. expected.severity .. "), it was not reported", 2)
			end
		end

		do
			local tbl = {}

			for k, v in pairs(_G.TEST_GARBAGE) do
				tbl[k.Hash or tostring(k)] = v
			end

			for hash, v in pairs(tbl) do
				if v and v.Type == "symbol" and v:IsNil() then tbl[hash] = nil end
			end

			if next(tbl) then
				table.print(tbl)
				error("garbage not collected", 2)
			end
		end

		_G.TEST = false

		if expect_warning then
			local str = ""

			for _, diagnostic in ipairs(error_handling.GetDiagnostics(compiler.analyzer)) do
				if diagnostic.msg:find(expect_warning) then return compiler end

				str = str .. diagnostic.msg .. "\n"
			end

			if str == "" then error("expected warning, got\n\n\n" .. str, 2) end

			error("expected warning '" .. expect_warning .. "' got:\n>>\n" .. str .. "\n<<", 3)
		end

		if expect_error then
			if not err or err == "" then
				error(
					"expected error, got nothing\n\n\n[" .. tostring(ok) .. ", " .. tostring(err) .. "]",
					3
				)
			elseif type(expect_error) == "string" then
				if not err:find(expect_error) then
					error("expected error '" .. expect_error .. "' got:\n>>\n" .. err .. "\n<<", 3)
				end
			elseif type(expect_error) == "function" then
				local ok, msg = pcall(expect_error, err)

				if not ok then
					error("error did not pass: " .. msg .. "\n\nthe error message was:\n" .. err, 3)
				end
			else
				error("invalid expect_error argument", 3)
			end
		else
			if not ok then error(err, 3) end

			-- everything that is reported has to be expected with attest.expect_diagnostic
			local unexpected = {}

			for _, diagnostic in ipairs(error_handling.GetDiagnostics(compiler.analyzer)) do
				local msg = diagnostic.msg

				-- most tests have untyped parameters and globals, which say nothing of what is tested. What a pcall in
				-- the code catches is not reported to the user, and warnings of what it imports are not about the code
				if
					msg ~= "argument is untyped" and
					not msg:find("^_G%[") and
					not diagnostic.protected_call and
					(
						diagnostic.severity == "error" or
						diagnostic.code == compiler.Code
					)
				then
					local line = compiler.Code:SubPosToLineChar(diagnostic.start, diagnostic.stop).line_start
					table.insert(unexpected, diagnostic.severity .. " on line " .. line .. ": " .. msg)
				end
			end

			if unexpected[1] then
				error("reported and not expected:\n" .. table.concat(unexpected, "\n"), 3)
			end
		end

		return compiler.analyzer, compiler.SyntaxTree, compiler.AnalyzedResult
	end
end

do
	-- analyzes the code and returns what was reported, and the compiler. text is the highlighted source code
	-- and line/column is where it starts, so tests can check that the right token is pointed at
	-- as_user reports with the severities the user of the checker sees, and not the ones of the tests
	function _G.diagnose(code, config, as_user)
		_G.TEST = not as_user
		local compiler = nl.Compiler(code, nil, config, 3)
		compiler:Lex()
		compiler:Parse()
		compiler:SetEnvironments(Table({}), _G.TEST_TYPESYSTEM_ENV)
		compiler:Analyze()
		_G.TEST = false
		assert(compiler.analyzer, "code did not parse")

		-- a crash of the analyzer is not something that was reported, it is a string
		if type(compiler.AnalyzedResult) == "string" then
			error("the analysis crashed: " .. compiler.AnalyzedResult, 2)
		end
		local out = {}

		for _, diagnostic in ipairs(error_handling.GetDiagnostics(compiler.analyzer)) do
			local pos = compiler.Code:SubPosToLineChar(diagnostic.start, diagnostic.stop)
			table.insert(
				out,
				{
					severity = diagnostic.severity,
					msg = diagnostic.msg,
					text = code:sub(diagnostic.start, diagnostic.stop),
					line = pos.line_start,
					column = pos.character_start,
				}
			)
		end

		return out, compiler
	end

	-- the only thing that is reported for the code
	function _G.diagnose_one(code)
		local diagnostics = diagnose(code)
		equal(#diagnostics, 1, 2)
		return diagnostics[1]
	end
end

function _G.find_tests(filter)
	local test_directory = fs.get_current_directory() .. "/test/tests/"
	local filtered = {}
	local files = fs.get_files_recursive(test_directory)

	if not filter or filter == "all" then
		filtered = files
	else
		for _, path in ipairs(files) do
			if path:find(filter, nil, true) then table.insert(filtered, path) end
		end
	end

	local analyzer = {}
	local analyzer_complex = {}
	local types = {}
	local other = {}

	for _, path in ipairs(filtered) do
		if fs.is_file(path) then
			if not path:find("/file_importing/", nil, true) then
				if path:find("nattlua/project.lua", nil, true) then
					table.insert(analyzer_complex, path)
				elseif path:find("nattlua/analyzer/", nil, true) then
					if path:find("analyzer/complex", nil, true) then
						table.insert(analyzer_complex, path)
					else
						table.insert(analyzer, path)
					end
				elseif path:find("nattlua/types/", nil, true) then
					table.insert(types, path)
				else
					table.insert(other, path)
				end
			end
		end
	end

	table.sort(analyzer)
	table.sort(analyzer_complex)
	table.sort(types)
	table.sort(other)
	local found = {}

	for i, v in ipairs(other) do
		table.insert(found, v)
	end

	for i, v in ipairs(types) do
		table.insert(found, v)
	end

	for i, v in ipairs(analyzer) do
		table.insert(found, v)
	end

	for i, v in ipairs(analyzer_complex) do
		table.insert(found, v)
	end

	local expanded = {}

	for i, path in ipairs(found) do
		local is_lua = path:sub(-4) == ".lua"
		local is_nl = path:sub(-5) == ".nlua"
		local name = path:gsub(test_directory, "")
		table.insert(
			expanded,
			{
				path = path,
				name = name,
				is_lua = is_lua,
				is_nl = is_nl,
			}
		)
	end

	return expanded
end

do
	local LOGGING = false
	local PROFILING = false
	local IS_TERMINAL = system.is_tty()
	local max_path_width = 0
	local current_test_name = ""

	local function format_time(seconds)
		if seconds < 1 then
			return string.format("%4d%s", math.floor(seconds * 1000), ansi.wrap(ansi.dim, " ms"))
		end

		return string.format("%4f%s", seconds, ansi.wrap(ansi.dim, " s"))
	end

	local function format_gc(kb)
		return string.format("%4d%s", math.floor(kb / 1024), ansi.wrap(ansi.dim, " mb"))
	end

	local spinner_chars = {"⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧"}
	local spinner_index = 1

	local function update_test_line(status, time_str, gc_str)
		if not LOGGING then return end

		local padded_name = current_test_name .. string.rep(" ", max_path_width - #current_test_name)
		local cr = IS_TERMINAL and "\r" or ""

		if status == "RUNNING" and IS_TERMINAL then
			local spinner = spinner_chars[spinner_index]
			io_write(string.format("%s%s %s RUNNING...", cr, padded_name, spinner))
		elseif status == "DONE" then
			io_write(string.format("%s%s %s  %s\n", cr, padded_name, time_str, gc_str))
		end

		io.flush()
	end

	function _G.loading_indicator()
		if not LOGGING then return end

		if not IS_TERMINAL then return end

		-- Advance spinner and update line
		spinner_index = (spinner_index % #spinner_chars) + 1
		update_test_line("RUNNING")
	end

	-- Call this before running tests to calculate max width
	function _G.set_test_paths(tests)
		max_path_width = 0

		for _, test in ipairs(tests) do
			max_path_width = math.max(max_path_width, #test.name)
		end

		-- Add some padding for clean alignment
		max_path_width = max_path_width + 2
	end

	local total_gc = 0
	local test_file_count = 0

	function _G.begin_tests(logging, profiling, profiling_mode)
		LOGGING = logging or false
		PROFILING = profiling or false

		if _G.STARTUP_PROFILE then profiler:StopSection() end

		if not profiler then
			profiler = profiler_module.New({mode = profiling_mode})
		end
	end

	local function run_func(func, ...)
		local gc = memory.get_usage_kb()
		local time = get_time()
		local ok, err = xpcall(func, callstack.traceback, ...)
		time = get_time() - time
		gc = memory.get_usage_kb() - gc
		-- Update final result
		update_test_line("DONE", format_time(time), format_gc(gc))
		total_gc = total_gc + gc
		return ok, err
	end

function _G.run_single_test(test)
		current_test_name = test.name

		-- You'll need to pass the expected test count somehow, or estimate it
		-- For now, setting to 0 means no progress counter shown
		if LOGGING then update_test_line("RUNNING") end

		_G.TEST = true

		if test.is_lua then
			local func, err = loadfile(test.path)

			if not func then error("failed to load " .. test.path .. ": " .. err, 2) end

			local ok, err = run_func(func)

			if not ok then error("failed to run " .. test.path .. ": " .. err, 2) end
		else
			local code, err = fs.read(test.path)

			if not code then error("failed to read " .. test.path .. ": " .. err, 2) end

			local ok, err = run_func(analyze, code)

			if not ok then error("failed to analyze " .. test.path .. ": " .. err, 2) end
		end

		_G.TEST = false

		test_file_count = test_file_count + 1
	end

	-- The tests of the language server as a process of its own mostly wait for what it says, so each file of
	-- them is run in a process of its own while the other tests run in this one. NATTLUA_TEST_SERIAL=1 runs
	-- them here, one after the other
	local function is_process_test(test)
		return test.name:find("^language_server/e2e_") ~= nil
	end

	-- the processors this process can run on, which are fewer than the machine has when it is limited to some
	local function processor_count()
		local ok, ffi = pcall(require, "ffi")

		if ok and ffi.os == "Linux" then
			pcall(ffi.cdef, "int sched_getaffinity(int pid, size_t cpusetsize, void *mask);")
			local mask = ffi.new("uint8_t[128]")
			local ok, result = pcall(function()
				return ffi.C.sched_getaffinity(0, 128, mask)
			end)

			if ok and result == 0 then
				local count = 0

				for i = 0, 127 do
					local byte = mask[i]

					while byte > 0 do
						count = count + bit.band(byte, 1)
						byte = bit.rshift(byte, 1)
					end
				end

				if count > 0 then return count end
			end
		end

		return 2
	end

	local function start_process_test(entry)
		local process = require("test.helpers.process")
		local interpreter = arg and arg[-1] or "luajit"
		-- the filter is the whole path, which only that file has
		entry.process = process.Spawn({interpreter, "nattlua.lua", "test", entry.test.path})
		entry.process:CloseInput()
		entry.started = get_time()
	end

	local function finish_process_test(entry)
		local proc = entry.process
		entry.done = true
		local output = (proc.stdout .. proc.stderr):gsub("\27%[[%d;]*m", "")
		local count = tonumber(output:match("ran (%d+) tests in"))

		if proc.exit_status ~= 0 or not count then
			entry.failed = output
			return
		end

		total_test_count = total_test_count + count
		test_file_count = test_file_count + 1
		current_test_name = entry.test.name
		update_test_line("DONE", format_time(get_time() - entry.started), ansi.wrap(ansi.dim, "  own process"))
	end

	-- takes the tests that are run in processes of their own out of the list and starts them
	function _G.start_process_tests(tests, profiling)
		local list = {queued = {}, running = {}, max = math.max(1, processor_count() - 1)}

		-- a single file is run here, and a profile is of everything
		if #tests < 2 or profiling or os.getenv("NATTLUA_TEST_SERIAL") then return list end

		for i = #tests, 1, -1 do
			if is_process_test(tests[i]) then
				table.insert(list.queued, 1, {test = table.remove(tests, i)})
			end
		end

		_G.pump_process_tests(list)
		return list
	end

	-- reads what they say, notes the ones that ended and starts the next ones
	function _G.pump_process_tests(list)
		for i = #list.running, 1, -1 do
			local entry = list.running[i]
			entry.process:Pump(0)

			if entry.process:Wait(0) ~= nil then
				finish_process_test(entry)
				table.remove(list.running, i)
				table.insert(list, entry)
			end
		end

		while list.queued[1] and #list.running < list.max do
			local entry = table.remove(list.queued, 1)
			start_process_test(entry)
			table.insert(list.running, entry)
		end
	end

	function _G.finish_process_tests(list)
		while list.running[1] or list.queued[1] do
			_G.pump_process_tests(list)

			if list.running[1] then list.running[1].process:Pump(0.05) end
		end

		for _, entry in ipairs(list) do
			if entry.failed then
				error("failed to run " .. entry.test.path .. " in a process of its own:\n" .. entry.failed, 2)
			end
		end
	end

	-- the processes are not left running when a test here failed
	function _G.kill_process_tests(list)
		for _, entry in ipairs(list.running) do
			entry.process:Kill()
		end

		list.queued = {}
		list.running = {}
	end

	function _G.end_tests()
		local luajit_startup_time = _G.EARLY_STARTUP_TIME or 0
		local actual_total = os.clock() - luajit_startup_time

		if PROFILING then profiler:Stop() end

		if test_file_count > 0 then
			local times = profiler:GetSectionTimes()

			-- base environment time is included in startup time, so remove it
			if times["startup"] then
				times["startup"].total = times["startup"].total - times["base environment"].total
			end

			local sorted = {}
			local sections_total = 0

			for name, data in pairs(times) do
				table.insert(sorted, {name = name, total = data.total})
				sections_total = sections_total + data.total
			end

			table.insert(sorted, {name = "luajit", total = luajit_startup_time})
			table.insert(sorted, {name = "untracked", total = actual_total - sections_total})

			table.sort(sorted, function(a, b)
				return a.total > b.total
			end)

			local details = {}

			for _, data in ipairs(sorted) do
				table.insert(
					details,
					ansi.wrap(ansi.dim, string.format("%s: %s", data.name, format_time(data.total)))
				)
			end

			io_write(
				"\n",
				"ran ",
				total_test_count,
				" tests in ",
				test_file_count,
				" files",
				"\n\n"
			)
			io_write(table.concat(details, ansi.wrap(ansi.dim, " +\n")), "\n")
			io_write(string.format("total: %s", format_time(actual_total)), "\n")
			io_write(string.format("memory allocated: %s\n", format_gc(total_gc)))
		end
	end
end
