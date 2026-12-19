local error_messages = require("nattlua.error_messages")
local cli = require("nattlua.cli.init")
local io = require("io")
local colors = require("nattlua.cli.colors")
local fs = require("nattlua.other.fs")
local path = require("nattlua.other.path")
local TEST_DIR = "./test/tests/cli_temp"
local CONFIG_FILE = TEST_DIR .. "/nlconfig.lua"
local SAMPLE_FILE = TEST_DIR .. "/sample.nlua"
local OUTPUT_FILE = TEST_DIR .. "/output.lua"
-- Disable colors for tests
colors.set_enabled(false)

-- Setup test environment
local function setup()
	-- Create test directory
	fs.create_directory(TEST_DIR)
	-- Create a sample NattLua file
	fs.write(
		SAMPLE_FILE,
		[[
--!strict
local function add(a: number, b: number): number
    return a + b
end

return {
    add = add,
}
]]
	)
	-- Create a test config file
	fs.write(
		CONFIG_FILE,
		[[
local config = {}

config.compiler = {
    type_annotations = true,
}

config.emit = {
    pretty_print = false,
}

config.commands = {
    test_custom = function(...)
        return "test_custom", {...}
    end,
}

return config
]]
	)
end

-- Clean up test environment
local function teardown()
	if fs.is_file(SAMPLE_FILE) then fs.remove_file(SAMPLE_FILE) end

	if fs.is_file(CONFIG_FILE) then fs.remove_file(CONFIG_FILE) end

	if fs.is_file(OUTPUT_FILE) then fs.remove_file(OUTPUT_FILE) end

	if fs.is_directory(TEST_DIR) then fs.remove_directory(TEST_DIR) end
end

-- Capture output
local function capture_output(func, ...)
	local original_write = io.write
	local original_stderr = io.stderr
	local output = {}
	local stderr_output = {}
	io.write = function(...)
		for i = 1, select("#", ...) do
			table.insert(output, tostring(select(i, ...)))
		end
	end
	-- Create a temporary stderr replacement with a write method
	local temp_stderr = {}

	function temp_stderr:write(...)
		for i = 1, select("#", ...) do
			table.insert(stderr_output, tostring(select(i, ...)))
		end
	end

	io.stderr = temp_stderr
	local success, result = pcall(func, ...)
	io.write = original_write
	io.stderr = original_stderr
	return table.concat(output), table.concat(stderr_output), success, result
end

-- Test helpers
local function assert_contains(haystack, needle)
	assert(
		haystack:find(needle, 1, true),
		"Expected to find '" .. needle .. "' in '" .. haystack .. "'"
	)
end

test("help", function()
	local stdout, stderr = capture_output(function()
		cli.help()
	end)
	assert(stdout ~= "", "Help output should not be empty")
	assert(stdout:find("Usage"), "Help output should contain 'Usage'")
	assert(stdout:find("Commands"), "Help output should contain 'Commands'")
end)

test("version", function()
	local stdout, stderr = capture_output(function()
		cli.version()
	end)
	assert(stdout ~= "", "Version output should not be empty")
	assert(stdout:find("NattLua version"), "Version output should contain version info")
	assert(stdout:find("LuaJIT"), "Version output should mention LuaJIT")
end)

test(
	"load config",
	function()
		local config = cli.load_config(CONFIG_FILE)
		assert(type(config) == "table", "Config should be a table")
		assert(type(config.compiler) == "table", "Config should have compiler options")
		assert(type(config.emit) == "table", "Config should have emit options")
		assert(type(config.commands) == "table", "Config should have commands")
		assert(
			type(config.commands.test_custom) == "function",
			"Config should have test_custom command"
		)
	end,
	setup,
	teardown
)

test(
	"custom command",
	function()
		-- Since we can't easily test command redirection from nlconfig.lua,
		-- we'll just test the custom command function directly
		local config = cli.load_config(CONFIG_FILE)
		local cmd_name, args = config.commands.test_custom("arg1", "arg2")
		assert(cmd_name == "test_custom", "Custom command name should be returned")
		assert(#args == 2, "Custom command should get 2 arguments")
		assert(args[1] == "arg1", "First argument should be 'arg1'")
		assert(args[2] == "arg2", "Second argument should be 'arg2'")
	end,
	setup,
	teardown
)

test("colors", function()
	local colors = require("nattlua.cli.colors")
	-- Test with colors enabled
	colors.set_enabled(true)
	local text = "test"
	local colored_text = colors.red(text)
	assert(colored_text ~= text, "Colored text should be different from original")
	assert(colored_text:find("\27"), "Red text should contain ANSI escape code")
	assert(colored_text:find("0m"), "Colored text should contain reset code")
	-- Test with colors disabled
	colors.set_enabled(false)
	colored_text = colors.red(text)
	assert(colored_text == text, "With colors disabled, text should be unchanged")
	-- Test other color functions
	colors.set_enabled(true)
	assert(colors.green(text) ~= text, "Green text should be colored")
	assert(colors.blue(text) ~= text, "Blue text should be colored")
	assert(colors.yellow(text) ~= text, "Yellow text should be colored")
	assert(colors.cyan(text) ~= text, "Cyan text should be colored")
	assert(colors.magenta(text) ~= text, "Magenta text should be colored")
	-- Test style functions
	assert(colors.bold(text) ~= text, "Bold text should be styled")
	assert(colors.underline(text) ~= text, "Underlined text should be styled")
	-- Reset for other tests
	colors.set_enabled(true)
end)

test(
	"check without a path checks the entry point of the config",
	function()
		local Compiler = require("nattlua.compiler")
		local old_from_file = Compiler.FromFile
		local checked = {}
		local received_config
		Compiler.FromFile = function(path, config)
			table.insert(checked, path)
			received_config = config
			return {
				Analyze = function()
					return true
				end,
			}
		end
		local config = cli.get_config()
		config.entry_point = SAMPLE_FILE
		config.entry_point_config = {parser = {skip_import = false}}
		local ok, err = pcall(config.commands.check.cb, {}, {}, config, cli)
		Compiler.FromFile = old_from_file
		assert(ok, err)
		assert(#checked == 1, "expected only the entry point, got " .. #checked .. " files")
		assert(checked[1] == SAMPLE_FILE)
		-- what the project wants for checking from the entry point is used for that
		assert(received_config.parser.skip_import == false, "expected the imports to be followed")
		-- and is not what the config is for anything else
		assert(config.parser.skip_import == true, "expected the config itself to be left as it was")
	end,
	setup,
	teardown
)

-- runs the check in a process of its own, as what is wanted is what the person who runs it sees
local function run_check(code)
	local file = TEST_DIR .. "/check_me.nlua"
	fs.write(file, code)
	-- the exit code is printed last, as the shell is what knows it
	local interpreter = arg and arg[-1] or "luajit"
	local handle = io.popen(interpreter .. " nattlua.lua check " .. file .. " 2>&1; echo \"exit:$?\"")
	local output = handle:read("*all")
	handle:close()
	fs.remove_file(file)
	output = output:gsub("\27%[[0-9;]*m", "")
	return output, tonumber(output:match("exit:(%d+)%s*$"))
end

local function count(str, pattern)
	return select(2, str:gsub(pattern, ""))
end

test(
	"check reports a syntax error once and fails",
	function()
		local output, code = run_check("local function f(a)\n\tif a then\n\t\tprint(1)\n\nprint(f(1))\n")
		assert(code == 1, "expected the check to fail, got exit code " .. tostring(code))
		assert(count(output, "fatal") == 1, "expected one syntax error, got:\n" .. output)
		assert(
			count(output, "expected ❲elseif❳, ❲else❳ or ❲end❳ but got the end of the file") == 1,
			"expected the message once, got:\n" .. output
		)
		assert(not output:find("Failed to execute command", nil, true), output)
	end,
	setup,
	teardown
)

test(
	"check fails when it finds an error and succeeds when it does not",
	function()
		local output, code = run_check("local x: number = \"a\"\n")
		assert(code == 1, "expected the check to fail, got exit code " .. tostring(code))
		assert(count(output, "string " .. error_messages.phrases.mismatch .. " number") == 1, output)
		local output, code = run_check("local x: number = 1\n")
		assert(code == 0, "expected the check to succeed, got:\n" .. output)
		assert(output == "exit:0\n", "expected nothing to be printed, got:\n" .. output)
	end,
	setup,
	teardown
)

-- runs the formatter the way the editor does, from a directory that is not the one of the code
local function run_fmt(code, stdin_path)
	local file = TEST_DIR .. "/fmt_me.lua"
	fs.write(file, code)
	local interpreter = arg and arg[-1] or "luajit"
	local handle = io.popen(
		interpreter .. " nattlua.lua fmt - --stdin-path=" .. stdin_path .. " < " .. file .. " 2>&1; echo \"exit:$?\""
	)
	local output = handle:read("*all")
	handle:close()
	fs.remove_file(file)
	output = output:gsub("\27%[[0-9;]*m", "")
	return output, tonumber(output:match("exit:(%d+)%s*$"))
end

test(
	"fmt formats code that imports files that are not where it is run from",
	function()
		local output, code = run_fmt(
			"local a = import(\"does/not/exist/anywhere.lua\")\nlocal b=1\nreturn   a",
			"/some/other/project/file.lua"
		)
		assert(code == 0, "expected the formatting to succeed, got:\n" .. output)
		assert(not output:find("fatal", nil, true), output)
		assert(output:find("local b = 1", nil, true), "expected the code to be formatted, got:\n" .. output)
	end,
	setup,
	teardown
)

test(
	"the files of a directory are found with or without a slash at the end of it",
	function()
		local expected = TEST_DIR .. "/sample.nlua"
		equal(table.concat(cli.get_files{path = TEST_DIR, ext = {".nlua"}}, ";"), expected)
		equal(table.concat(cli.get_files{path = TEST_DIR .. "/", ext = {".nlua"}}, ";"), expected)
	end,
	setup,
	teardown
)
