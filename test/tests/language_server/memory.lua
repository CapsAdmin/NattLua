-- what the language server keeps when documents are closed and changed. A file that is loaded keeps the
-- compiler that it was loaded with, and that keeps all of the files that it imports, so what is kept is
-- not the file but everything around it
local EditorHelper = require("language_server.editor_helper")
local path_util = require("nattlua.other.path")
local LSPClient = require("test.helpers.lsp_client")
local LSP = require("test.helpers.lsp_process")
local lsp = require("language_server.lsp")

local function helper_with(files)
	local helper = EditorHelper.New()
	helper:Initialize()

	for name, text in pairs(files) do
		helper:SetFileContent(name, text)
	end

	return helper
end

do -- what a document imported is not kept when it is closed
	local helper = helper_with{
		["./memory_a.nlua"] = "return 1",
		["./memory_b.nlua"] = "return 2",
	}
	helper:OpenFile(
		"./memory_main.nlua",
		"local a = import(\"./memory_a.nlua\")\nlocal b = import(\"./memory_b.nlua\")\n"
	)
	assert(helper:IsLoaded("./memory_a.nlua"), "the import is not loaded while the document is open")
	assert(helper:IsLoaded("./memory_b.nlua"), "the import is not loaded while the document is open")
	helper:CloseFile("./memory_main.nlua")
	assert(not helper:IsLoaded("./memory_a.nlua"), "the import of a document that was closed is still loaded")
	assert(not helper:IsLoaded("./memory_b.nlua"), "the import of a document that was closed is still loaded")
end

do -- what a document does not import any more is not kept
	local helper = helper_with{
		["./memory_a.nlua"] = "return 1",
		["./memory_b.nlua"] = "return 2",
	}
	helper:OpenFile(
		"./memory_main.nlua",
		"local a = import(\"./memory_a.nlua\")\nlocal b = import(\"./memory_b.nlua\")\n"
	)
	assert(helper:IsLoaded("./memory_b.nlua"))
	helper:UpdateFile("./memory_main.nlua", "local a = import(\"./memory_a.nlua\")\n")
	assert(helper:Recompile("./memory_main.nlua"))
	assert(helper:IsLoaded("./memory_a.nlua"), "an import that is still imported is not loaded")
	assert(
		not helper:IsLoaded("./memory_b.nlua"),
		"an import that the document does not have any more is still loaded"
	)
end

do -- what another document that is open imports is kept
	local helper = helper_with{
		["./memory_a.nlua"] = "return 1",
		["./memory_b.nlua"] = "return 2",
	}
	helper:OpenFile(
		"./memory_one.nlua",
		"local a = import(\"./memory_a.nlua\")\nlocal b = import(\"./memory_b.nlua\")\n"
	)
	helper:OpenFile("./memory_two.nlua", "local b = import(\"./memory_b.nlua\")\n")
	helper:CloseFile("./memory_one.nlua")
	assert(not helper:IsLoaded("./memory_a.nlua"), "an import that no document that is open has is loaded")
	assert(helper:IsLoaded("./memory_b.nlua"), "an import of a document that is open was not kept")
	helper:CloseFile("./memory_two.nlua")
	assert(not helper:IsLoaded("./memory_b.nlua"), "an import of no document that is open is loaded")
end

do -- the compiled traces of luajit keep what was compiled, so they are flushed after a long compile
	local helper = helper_with{}
	local flushes = 0
	local flush = jit.flush

	jit.flush = function()
		flushes = flushes + 1
	end

	local ok, err = pcall(function()
		helper.Now = function()
			return 0
		end
		helper:OpenFile("./memory_main.nlua", "local a = 1\n")
		assert(flushes == 0, "the traces were flushed for a compile that took no time")
		local now = 0

		helper.Now = function()
			now = now + 1
			return now
		end

		assert(helper:Recompile("./memory_main.nlua"))
		assert(flushes > 0, "the traces were not flushed for a compile that took long")
	end)

	jit.flush = flush

	if not ok then error(err, 0) end
end

do -- going to a definition does not open the file that it is in, as an open file is kept with what it imports
	local workspace = LSP.MakeWorkspace()
	local ok, err = pcall(function()
		workspace:Write("lib.nlua", "local function value() return 1 end\nreturn {value = value}\n")
		local main_text = "local lib = import(\"./lib.nlua\")\nlocal x = lib.value()\n"
		workspace:Write("main.nlua", main_text)
		local client = LSPClient.New()
		client:SetWorkingDirectory(workspace.path)
		client:Initialize(lsp, "file://" .. workspace.path)
		local main_uri = "file://" .. workspace.path .. "/main.nlua"
		client:Notify(
			lsp,
			"textDocument/didOpen",
			{textDocument = {uri = main_uri, languageId = "nattlua", version = 1, text = main_text}}
		)
		local result = client:Call(
			lsp,
			"textDocument/definition",
			{textDocument = {uri = main_uri}, position = {line = 1, character = 16}}
		)
		assert(
			result and result.uri and result.uri:find("lib.nlua", 1, true),
			"the definition is not in the file that is imported"
		)
		assert(
			not lsp.editor_helper.OpenFiles[workspace.path .. "/lib.nlua"],
			"the file that the definition is in was opened"
		)
		client:Notify(lsp, "textDocument/didClose", {textDocument = {uri = main_uri}})
		assert(
			not lsp.editor_helper:IsLoaded(workspace.path .. "/lib.nlua"),
			"the file that was imported is loaded when no document is open"
		)
	end)

	workspace:Cleanup()

	if not ok then error(err, 0) end
end

do -- a file that is not analyzed is not compiled again for every request that is made of it
	local helper = helper_with{}
	local compiles = 0
	local compile = helper.CompileFile

	helper.CompileFile = function(self, ...)
		compiles = compiles + 1
		return compile(self, ...)
	end

	helper:OpenFile("./memory_plain.lua", "local a = 1\n")

	for _ = 1, 5 do
		helper:EnsureAnalyzed("./memory_plain.lua")
	end

	assert(compiles <= 2, "a file that is not analyzed was compiled " .. compiles .. " times")
	-- it is when it is changed
	local before = compiles
	helper:UpdateFile("./memory_plain.lua", "local a = 2\n")
	helper:EnsureAnalyzed("./memory_plain.lua")
	assert(compiles > before, "a file that was changed was not compiled")
end

do -- the memory of what was released is given back when it is much, as the collector would wait for more
	local files = {}
	local imports = {}

	for i = 1, 30 do
		files["./memory_many_" .. i .. ".nlua"] = "return " .. i
		imports[i] = "local a" .. i .. " = import(\"./memory_many_" .. i .. ".nlua\")"
	end

	local helper = helper_with(files)

	-- a compile that takes long is collected after too, which is not what this is about
	helper.Now = function()
		return 0
	end

	helper:OpenFile("./memory_main.nlua", table.concat(imports, "\n") .. "\n")
	local collects = 0
	local collect = collectgarbage

	_G.collectgarbage = function(what, ...)
		if what ~= "count" then collects = collects + 1 end

		return collect(what, ...)
	end

	local ok, err = pcall(function()
		helper:OpenFile("./memory_small.nlua", "local a = 1\n")
		helper:CloseFile("./memory_small.nlua")
		assert(not helper.HasGarbage, "the memory is to be collected for a file that released nothing")
		helper:CloseFile("./memory_main.nlua")
		assert(collects == 0, "the memory was collected while the editor waits for the document to be closed")
		assert(helper.HasGarbage, "the memory of the files that were released is not to be collected")
		helper:CollectGarbage()
		assert(collects > 0, "the memory of the files that were released was not collected")
		assert(not helper.HasGarbage, "the memory is collected again and again")
	end)

	_G.collectgarbage = collect

	if not ok then error(err, 0) end
end

do -- a document that is not seen any more does not keep what it was compiled to, and is loaded when it is needed
	local helper = helper_with{
		["./memory_a.nlua"] = "return 1",
		["./memory_b.nlua"] = "return 2",
	}
	helper:OpenFile("./memory_one.nlua", "local a = import(\"./memory_a.nlua\")\n")
	helper:OpenFile("./memory_two.nlua", "local b = import(\"./memory_b.nlua\")\n")
	helper:SetVisibleFiles{"./memory_one.nlua", "./memory_two.nlua"}
	assert(helper:Recompile("./memory_one.nlua"))
	assert(helper:Recompile("./memory_two.nlua"))
	assert(helper:IsLoaded("./memory_a.nlua") and helper:IsLoaded("./memory_b.nlua"))
	-- the person went to the other document
	helper:SetVisibleFiles{"./memory_two.nlua"}
	assert(not helper:IsLoaded("./memory_one.nlua"), "a document that is not seen is loaded")
	assert(not helper:IsLoaded("./memory_a.nlua"), "what a document that is not seen imports is loaded")
	assert(helper:IsLoaded("./memory_two.nlua") and helper:IsLoaded("./memory_b.nlua"), "what is seen is not loaded")
	-- it is still a document that is open, and asking for it loads it
	assert(helper.OpenFiles[path_util.Normalize("./memory_one.nlua")], "the document is not open any more")
	assert(helper:GetFile("./memory_one.nlua").code:GetString():find("memory_a", 1, true), "the document is not loaded when it is asked for")
	-- and it is when it is seen
	helper:SetVisibleFiles{"./memory_one.nlua"}
	assert(helper:Recompile("./memory_one.nlua"))
	assert(helper:IsLoaded("./memory_a.nlua"), "what a document that is seen imports is not loaded")
	assert(not helper:IsLoaded("./memory_two.nlua"), "a document that is not seen is loaded")
	assert(not helper:IsLoaded("./memory_b.nlua"), "what a document that is not seen imports is loaded")
end

do -- what is imported over the limits is not followed, and is any
	local helper = helper_with{
		["./memory_small.nlua"] = "return 1",
		["./memory_big.nlua"] = "return 2 -- " .. string.rep("x", 200),
	}
	helper:SetConfigFunction(function()
		return {
			["get-compiler-config"] = {lsp = {max_imported_file_bytes = 100}},
		}
	end)
	local messages = {}

	function helper:OnDiagnostics(name, data)
		for _, diagnostic in ipairs(data) do
			table.insert(messages, diagnostic.message)
		end
	end

	helper:OpenFile(
		"./memory_main.nlua",
		[[
			local small = import("./memory_small.nlua")
			local big = import("./memory_big.nlua")
			attest.equal(small, 1)
			attest.equal(big, _ as any)
		]]
	)
	assert(#messages == 1, table.concat(messages, "\n"))
	assert(messages[1]:find("1 imports were not followed", 1, true), messages[1])
end

do -- the analysis stops when there is no more memory, and does not keep what it was analyzing
	local helper = helper_with{}
	helper:SetConfigFunction(function()
		return {["get-compiler-config"] = {lsp = {max_memory_mb = 1}}}
	end)
	local messages = {}

	function helper:OnDiagnostics(name, data)
		for _, diagnostic in ipairs(data) do
			table.insert(messages, diagnostic.message)
		end
	end

	local context = require("nattlua.analyzer.context")
	local depth = context:GetAnalyzerDepth()
	helper:OpenFile("./memory_main.nlua", "local a = 1\nlocal b = a\n")
	assert(table.concat(messages, "\n"):find("out of memory", 1, true), "the analysis was not stopped")
	assert(context:GetAnalyzerDepth() == depth, "the analyzer that was stopped is kept")
end
