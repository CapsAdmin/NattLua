-- Analyzes the sources of a pinned commit with the analyzer and the definitions of the working tree, and compares what
-- it says with what was recorded. The sources never change, so a difference is a change of the analysis.
--
-- luajit test/self_check_baseline.lua            compare
-- luajit test/self_check_baseline.lua --update   record what it says now
local expected_path = "test/fixtures/self_check_baseline.txt"
local child_root, child_output = ...

if child_root and child_root:sub(1, 1) == "/" then
	-- runs in the directory of the pinned sources. What is analyzed is found there and what analyzes it in the root
	table.insert(package.loaders, 1, function(name)
		if not (name:find("^nattlua%f[.%z]") or name:find("^test%.")) then return end

		local path = package.searchpath(name, child_root .. "?.lua;" .. child_root .. "?/init.lua")
		return path and assert(loadfile(path))
	end)

	_G.ROOT_PATH = child_root
	require("nattlua.other.jit_options").SetOptimized()
	require("nattlua.other.lua_compat")
	local cli = require("nattlua.cli.init")
	local lines = {}
	local statuses = {}

	for _, name in ipairs({"print_success", "print_error"}) do
		cli[name] = function(msg)
			table.insert(statuses, msg)
		end
	end

	local function location(code, start, stop)
		local pos = code:SubPosToLineChar(start, stop)
		return code:GetName():gsub("^@", ""):gsub("^%./", "") .. ":" .. pos.line_start .. ":" .. pos.character_start .. "-" .. pos.line_stop .. ":" .. pos.character_stop
	end

	local analyzer = require("test.helpers.self_check")(
		assert(loadfile(child_root .. "nlconfig.lua"))(),
		cli,
		{
			"./nattlua.lua",
			"./language_server/main.lua",
			"./language_server/lsp.lua",
			"./nattlua/definitions/lua/ffi/main.lua",
			"./nattlua/other/utf8.lua",
		},
		function(compiler)
			compiler.OnDiagnostic = function(_, code, msg, severity, start, stop)
				local where = code and location(code, start, stop) or "?"
				local line = severity .. " " .. where .. " " .. tostring(msg):gsub("%s+", " ")
				table.insert(lines, (line:gsub(child_root, "", nil, true)))
			end
		end,
		-- how busy the computer is can't be what decides where the analysis stops
		{type_report = true, first_error_per_function = false, max_time_seconds = math.huge}
	)
	table.sort(lines)
	local expressions = {}
	local files = {}

	for node, obj in pairs(analyzer.type_report.last) do
		local code = node:GetCode()
		local where = location(code, node:GetStartStop())
		local path = where:match("^(.-):%d")

		-- the definitions are those of the working tree
		if path:sub(1, 1) ~= "/" then
			local file = files[path] or {kinds = {}, expressions = {}}
			files[path] = file
			file.kinds[obj.Type] = (file.kinds[obj.Type] or 0) + 1
			local kind = obj.Type

			if kind == "union" then
				kind = kind .. " of " .. #obj:GetData()
			elseif kind == "number" or kind == "string" or kind == "range" or kind == "symbol" then
				kind = kind .. " " .. tostring(obj):gsub("%s+", " ")
			end

			local line = where .. " " .. node.Type .. " " .. kind
			table.insert(file.expressions, line)
			table.insert(expressions, line)
		end
	end

	table.sort(expressions)

	for path, file in pairs(files) do
		table.sort(file.expressions)
		local hash = 0

		for _, line in ipairs(file.expressions) do
			for i = 1, #line do
				hash = (hash * 31 + line:byte(i)) % 4294967296
			end
		end

		local kinds = {}

		for kind, count in pairs(file.kinds) do
			table.insert(kinds, kind .. "=" .. count)
		end

		table.sort(kinds)
		table.insert(statuses, ("file %s %08x %s"):format(path, hash, table.concat(kinds, " ")))
	end

	table.sort(statuses)

	for name, list in pairs({
		summary = {table.concat(lines, "\n"), table.concat(statuses, "\n")},
		expressions = expressions,
	}) do
		local f = assert(io.open(child_output .. "." .. name, "w"))
		f:write(table.concat(list, "\n"), "\n")
		f:close()
	end

	return
end

local function read(path)
	local f = assert(io.open(path, "r"))
	local str = f:read("*a")
	f:close()
	return str
end

local function run(command)
	local ok = os.execute(command)
	assert(ok == 0 or ok == true, "failed to run: " .. command)
end

local expected = read(expected_path)
local commit, expected_summary = expected:match("^commit (%x+)\n(.*)$")
assert(commit, expected_path .. " does not start with the pinned commit")
local root = io.popen("pwd"):read("*l") .. "/"
local directory = "tmp/self_check_baseline/" .. commit
local sources = directory .. "/sources"

if not io.open(sources .. "/nattlua.lua", "r") then
	run("mkdir -p '" .. sources .. "'")
	run("git archive -o '" .. directory .. "/sources.tar' " .. commit)
	run("tar -x -C '" .. sources .. "' -f '" .. directory .. "/sources.tar'")
end

local output = root .. directory .. "/actual"
run(
	"cd '" .. sources .. "' && luajit '" .. root .. "test/self_check_baseline.lua' '" .. root .. "' '" .. output .. "'"
)
local summary = read(output .. ".summary")
-- every expression and its type is too much to keep in the repository, it is what was recorded on this computer
local recorded = root .. directory .. "/recorded.expressions"

if child_root == "--update" then
	local f = assert(io.open(expected_path, "w"))
	f:write("commit " .. commit .. "\n" .. summary)
	f:close()
	run("cp '" .. output .. ".expressions' '" .. recorded .. "'")
	print("recorded what the analysis of " .. commit .. " says")
	return
end

if summary == expected_summary then
	print("the analysis of " .. commit .. " is what was recorded")
	return
end

local function print_differences(before, after, limit)
	local counts = {}

	for line in before:gmatch("[^\n]+") do
		counts[line] = (counts[line] or 0) - 1
	end

	for line in after:gmatch("[^\n]+") do
		counts[line] = (counts[line] or 0) + 1
	end

	local differences = {}

	for line, count in pairs(counts) do
		if count ~= 0 then
			table.insert(differences, line .. (count < 0 and "\n  - recorded" or "\n  + now"))
		end
	end

	table.sort(differences)

	for i = 1, math.min(#differences, limit) do
		print(differences[i])
	end

	if #differences > limit then
		print("... " .. #differences - limit .. " more, see " .. directory)
	end
end

print("the analysis of " .. commit .. " is not what was recorded:")
print_differences(expected_summary, summary, 100)

if io.open(recorded, "r") then
	print("\nthe expressions that have another type:")
	print_differences(read(recorded), read(output .. ".expressions"), 100)
end

os.exit(1)
