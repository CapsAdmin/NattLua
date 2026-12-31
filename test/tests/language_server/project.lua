_G.TEST = true
local EditorHelper = require("language_server.editor_helper")
local fs = require("nattlua.other.fs")
local shared = require("nattlua.types.shared")
local Union = require("nattlua.types.union").Union
local Nil = require("nattlua.types.symbol").Nil
local LString = require("nattlua.types.string").LString
local LNumber = require("nattlua.types.number").LNumber
-- a project is analyzed once from its entry points, and then only the files that are edited. The rest of the project has what it
-- was made with before, which is still to be the same classes and modules
local VECTOR_CODE = [[
local META = {}
META.__index = META
type META.@Name = "Vector"
type META.@SelfArgument = {x = number, others = List<|self|>}
local type Vector = META.@SelfArgument
function META.New(x: number): Vector
	return setmetatable({x = x, others = {}}, META)
end
function META:Add(other: Vector): Vector
	return META.New(self.x + other.x)
end
return META
]]
local METHODS_CODE = [[
local META = require("vector_of_test")
function META:Double(): number
	return self.x * 2
end
return true
]]
local MAIN_CODE = [[
local vector = require("vector_of_test")
require("methods_of_test")
local double = require("double_of_test")
local type { New } = import("./vector_of_test.nlua")
local type Vector = vector.@SelfArgument
local a = vector.New(1)
local function add(b: Vector): Vector
	return a:Add(b)
end
local n: number = add(vector.New(2)):Double()
local m: number = double(2)
return {add = add}
]]
local DOUBLE_CODE = "return function(n: number): number return n * 2 end\n"
local dir = os.tmpname()
os.remove(dir)
assert(os.execute("mkdir -p " .. dir))
local old_path = package.path
package.path = dir .. "/?.nlua;" .. package.path
local paths, MAIN, VECTOR, DOUBLE
local count = 0

local function new_helper()
	-- the tests share the base environment, which is where the modules that were required are
	count = count + 1

	local function named(code)
		return (code:gsub("_of_test", "_of_test" .. count))
	end

	MAIN, VECTOR, DOUBLE = named(MAIN_CODE), VECTOR_CODE, DOUBLE_CODE
	paths = {
		main = dir .. "/main" .. count .. ".nlua",
		vector = dir .. named("/vector_of_test.nlua"),
		methods = dir .. named("/methods_of_test.nlua"),
		double = dir .. named("/double_of_test.nlua"),
	}
	fs.write(paths.main, MAIN)
	fs.write(paths.vector, VECTOR)
	fs.write(paths.methods, named(METHODS_CODE))
	fs.write(paths.double, DOUBLE)
	local helper = EditorHelper.New()
	helper:SetWorkingDirectory(dir)

	helper:SetConfigFunction(function()
		return {
			config_dir = dir .. "/",
			["get-compiler-config"] = function()
				return {lsp = {project = {paths.main:sub(#dir + 2)}}}
			end,
		}
	end)

	helper.InteractiveRefreshDelay = 0
	helper.said = {}

	function helper:OnDiagnostics(path, diagnostics)
		self.said[path] = {}

		for i, diagnostic in ipairs(diagnostics) do
			self.said[path][i] = diagnostic.severity .. ": " .. diagnostic.message
		end
	end

	function helper:OnClearDiagnostics(path)
		self.said[path] = {}
	end

	-- what the server does when nothing is asked
	function helper:Idle()
		while self:RefreshDirtyFiles() or self:HasProjectWork() do
			self:RefreshProjectFile()
		end
	end

	-- what is said of an open file, once it is looked at
	function helper:Says(path)
		self:Idle()
		return table.concat(assert(self.said[path], "nothing was said of " .. path), "\n")
	end

	return helper
end

local function analyzed_helper()
	local helper = new_helper()
	helper:RequestProject()
	assert(helper.ProjectState == "wanted")
	helper:AnalyzeProject()
	assert(helper.ProjectState == "ready", "the project was not analyzed")
	return helper
end

test("the files of the project are known without being compiled on their own", function()
	local helper = analyzed_helper()

	for name, path in pairs(paths) do
		assert(helper:IsAnalyzed(path), name .. " is not analyzed")
	end

	local compiled = 0
	local Compiler = helper.CollectDiagnostics

	function helper:CollectDiagnostics(...)
		compiled = compiled + 1
		return Compiler(self, ...)
	end

	helper:OpenFile(paths.main, MAIN, false)
	helper:MarkDue(paths.main)
	assert(helper:Says(paths.main) == "", helper:Says(paths.main))
	assert(compiled == 0, "a file that was not changed is compiled again")
	helper:UpdateFile(paths.main, "local s: string = 1\n" .. MAIN)
	helper:Idle()
	assert(compiled == 1)
end)

test("a class of a file that is analyzed again is the class that the others have", function()
	local helper = analyzed_helper()
	helper:OpenFile(paths.main, MAIN, false)
	helper:OpenFile(paths.vector, VECTOR, false)

	-- more than once, as it is the one of the time before that is not to be compared with
	for i = 1, 3 do
		helper:UpdateFile(paths.vector, VECTOR .. ("\n"):rep(i))
		assert(helper:Says(paths.vector) == "", helper:Says(paths.vector))
		-- it has the method that another file gives it too
		assert(helper:Says(paths.main) == "", helper:Says(paths.main))
	end

	helper:UpdateFile(paths.main, MAIN .. "\n")
	assert(helper:Says(paths.main) == "", helper:Says(paths.main))
	-- what is changed of it is seen by the others
	helper:UpdateFile(paths.vector, (VECTOR:gsub("Add", "Sum")))
	assert(helper:Says(paths.main):find("Add", 1, true), "the method that is gone is not missed: " .. helper:Says(paths.main))
	helper:UpdateFile(paths.vector, VECTOR)
	assert(helper:Says(paths.main) == "", helper:Says(paths.main))
end)

-- otherwise unions get a member for each time that the file was edited, and comparing them gets slower with each
test("a value that was made before its class was analyzed again is Equal to one that is made after", function()
	local helper = analyzed_helper()
	local vector = helper.Project.Defined[paths.vector].module
	local before = vector:GetSelfArgument():NewInstance()
	helper:OpenFile(paths.vector, VECTOR, false)
	helper:UpdateFile(paths.vector, (VECTOR:gsub("{x = number,", "{x = number, y = nil | number,")))
	assert(helper:Says(paths.vector) == "", helper:Says(paths.vector))
	local after = vector:GetSelfArgument():NewInstance()
	assert(#before:GetData() ~= #after:GetData(), "the class was not changed")
	assert(shared.Equal(before, after))
	assert(#Union({before, after}):GetData() == 1)
	assert(shared.IsSubsetOf(before, Union({after, Nil()})))
	-- one that was written to is not only what its class is
	after:Set(LString("x"), LNumber(1), true)
	assert(not shared.Equal(before, after))
end)

test("a module that is not a table is replaced", function()
	local helper = analyzed_helper()
	helper:OpenFile(paths.main, MAIN, false)
	helper:OpenFile(paths.double, DOUBLE, false)
	helper:UpdateFile(paths.double, "return function(n: number): string return \"a\" end\n")
	assert(helper:Says(paths.main):find("does not match number", 1, true), helper:Says(paths.main))
	helper:UpdateFile(paths.double, DOUBLE)
	assert(helper:Says(paths.main) == "", helper:Says(paths.main))
end)

test("a file that is not open is analyzed again when it is changed on the disk or closed without being saved", function()
	local helper = analyzed_helper()
	local wrong = "return function(n: number): string return \"a\" end\n"
	helper:OpenFile(paths.main, MAIN, false)
	helper:Idle()
	fs.write(paths.double, wrong)
	helper:ChangedOnDisk(paths.double, false)
	helper:Idle()
	assert(helper:Says(paths.main):find("does not match number", 1, true), helper:Says(paths.main))
	assert(not helper.said[paths.double], "what is wrong with a file that is not open is told")
	fs.write(paths.double, DOUBLE)
	helper:ChangedOnDisk(paths.double, false)
	assert(helper:Says(paths.main) == "", helper:Says(paths.main))
	helper:OpenFile(paths.double, DOUBLE, false)
	helper:UpdateFile(paths.double, wrong)
	assert(helper:Says(paths.main):find("does not match number", 1, true), helper:Says(paths.main))
	helper:CloseFile(paths.double)
	helper:Idle()
	assert(helper:Says(paths.main) == "", helper:Says(paths.main))
end)

test("the errors that an edit makes in files that nobody sees are told, and taken back", function()
	local helper = analyzed_helper()
	local wrong = "return function(n: number): string return \"a\" end\n"
	local looked_at = 0
	local compile = helper.CompileFile

	function helper:CompileFile(path, ...)
		if path == paths.main then
			assert(not self.said[path], "an error is told before it is made sure of")
			looked_at = looked_at + 1
		end

		return compile(self, path, ...)
	end

	helper:OpenFile(paths.double, DOUBLE, false)
	helper:UpdateFile(paths.double, wrong)
	helper:Idle()
	assert(helper.said[paths.main][1]:find("does not match number", 1, true))
	assert(looked_at == 2)
	helper.CompileFile = compile
	-- compiling another file does not take it back
	helper:OpenFile(paths.vector, VECTOR, false)
	helper:UpdateFile(paths.vector, VECTOR .. "\n")
	helper:RefreshDirtyFiles()
	assert(helper.said[paths.main][1])
	helper:Idle()
	assert(helper.said[paths.main][1])
	-- and closing it does not either
	helper:OpenFile(paths.main, MAIN, false)
	helper:CloseFile(paths.main)
	assert(helper.said[paths.main][1])
	helper:UpdateFile(paths.double, DOUBLE)
	helper:Idle()
	assert(not helper.said[paths.main][1])
end)

test("a document that is open and not seen is analyzed again after the ones that are seen", function()
	local helper = analyzed_helper()
	helper:OpenFile(paths.main, MAIN, false)
	helper:OpenFile(paths.double, DOUBLE, false)
	helper:SetVisibleFiles({paths.double})
	helper:UpdateFile(paths.double, "return function(n: number): string return \"a\" end\n")
	assert(not helper:HasProjectWork())
	helper:RefreshDirtyFiles()
	assert(not helper.said[paths.main])
	assert(helper:HasProjectWork())
	-- what is typed goes first
	helper.InteractiveRefreshDelay = 1000
	helper:UpdateFile(paths.double, DOUBLE)
	assert(not helper:HasProjectWork(), "a file that nobody sees is analyzed while somebody types")
	helper.InteractiveRefreshDelay = 0
	helper:UpdateFile(paths.double, "return function(n: number): string return \"b\" end\n")
	assert(helper:Says(paths.main):find("does not match number", 1, true), helper:Says(paths.main))
	assert(not helper:IsDirty(paths.main))
end)

test("the files nearest to the one that was changed are analyzed first", function()
	local helper = analyzed_helper()
	local order = {}
	local compile = helper.CompileFile

	function helper:CompileFile(path, ...)
		table.insert(order, path)
		return compile(self, path, ...)
	end

	-- main imports both, and methods imports only vector
	helper:OpenFile(paths.vector, VECTOR, false)
	helper:UpdateFile(paths.vector, (VECTOR:gsub("{x = number,", "{x = number, y = nil | number,")))
	helper:Idle()
	assert(#order == 3, #order)
	assert(order[1] == paths.vector)
	assert(order[2] == paths.methods)
	assert(order[3] == paths.main)
	-- what is in a function that says what it takes and returns, and a comment, is not seen by the ones that import it
	helper:Idle()
	order = {}
	helper:UpdateFile(paths.vector, "-- a class\n" .. VECTOR:gsub("{x = number,", "{x = number, y = nil | number,"):gsub("self%.x %+", "2 +"))
	helper:Idle()
	assert(#order == 1, #order)
	-- until they are looked at
	helper:OpenFile(paths.methods, assert(fs.read(paths.methods)), false)
	helper:MarkDue(paths.methods)
	helper:Idle()
	assert(order[2] == paths.methods)
end)

test("what a file was analyzed as is let go of when it is analyzed again", function()
	local helper = new_helper()
	-- nothing says what it takes, so its body is analyzed for each call
	fs.write(paths.double, "local last = {}\nreturn function(n) last.n = n return n * 2 end\n")
	helper:RequestProject()
	helper:AnalyzeProject()
	helper:OpenFile(paths.main, MAIN, false)
	local analyzers = setmetatable({}, {__mode = "k"})

	-- it calls functions of the other files and writes to what they made
	for i = 1, 4 do
		helper:UpdateFile(paths.main, "local added = " .. i .. "\n" .. MAIN)
		assert(helper:Says(paths.main) == "", helper:Says(paths.main))
		analyzers[assert(helper.LoadedFiles[paths.main]).compiler.analyzer] = i
	end

	jit.flush()
	collectgarbage()
	collectgarbage()
	local alive = 0

	for _ in pairs(analyzers) do
		alive = alive + 1
	end

	-- the last one, and one more that a function can still have the scope of
	assert(alive <= 2, alive .. " of 4 are kept")
end)

test("the project is analyzed anew when what the files were before takes too much memory", function()
	local helper = analyzed_helper()
	helper:CollectGarbage()
	assert(helper.ProjectState == "ready")

	helper:SetConfigFunction(function()
		return {
			config_dir = dir .. "/",
			["get-compiler-config"] = function()
				return {lsp = {project = {paths.main:sub(#dir + 2)}, max_memory_mb = 1}}
			end,
		}
	end)

	helper:CollectGarbage()
	assert(helper.ProjectState == "ready", "a project that is big from the start is analyzed over and over")
	helper.Project.FirstHeapSize = 1
	helper:CollectGarbage()
	assert(helper.ProjectState == "wanted", helper.ProjectState)
end)

test("only what can not be read is said while the project is analyzed", function()
	local helper = new_helper()
	helper:RequestProject()
	local wrong = "local s: string = 1\n" .. MAIN
	helper:OpenFile(paths.main, wrong, false)
	helper:MarkDue(paths.main)
	helper:Idle()
	assert(helper:IsAnalyzed(paths.main), "there is nothing to answer with while the project is analyzed")
	assert(not helper.said[paths.main] or not helper.said[paths.main][1], "what is wrong with the types is told already")
	helper:UpdateFile(paths.main, "local = 1\n" .. wrong)
	assert(helper:Says(paths.main):find("fatal", 1, true), helper:Says(paths.main))
	assert(helper:IsAnalyzed(paths.main), "the analysis from before is not kept")
	helper:UpdateFile(paths.main, wrong)
	assert(helper:Says(paths.main) == "")
	helper:AnalyzeProject()
	assert(helper:Says(paths.main):find("does not match string", 1, true), helper:Says(paths.main))
end)

package.path = old_path
os.execute("rm -rf " .. dir)
