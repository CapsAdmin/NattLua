-- a workspace of files on disk, which the editor opens some of: what the server does with files that
-- import each other, with the files that are saved, and with the configuration of the project
local error_messages = require("nattlua.error_messages")
local LSP = require("test.helpers.lsp_process")
local A = require("test.helpers.lsp_assert")
local json = require("language_server.json")

local function session(callback, options)
	local client = LSP.New(options):Start()
	local ok, err = xpcall(function()
		client:Initialize()
		callback(client)
		local code = client:Stop()
		assert(code == 0, "the server did not end with the exit code 0, it ended with " .. tostring(code))
		assert(
			#client.protocol_errors == 0,
			"the server broke the protocol: " .. table.concat(client.protocol_errors, "\n")
		)
	end, debug.traceback)

	if not ok then
		client:Kill()
		error(err, 0)
	end
end

local function json_of(value)
	return json.encode(value)
end

local function open(client, name, text, options)
	local document = client:Open(name, text, options)
	client:Show(document)
	document.diagnostics = client:WaitForDiagnostics(document)
	return document
end

-- the diagnostics that a document has when the server has had the time to say them, which is none if it
-- never said anything
local function settled(client, document)
	client:Settle()
	local last = {}

	for _, message in ipairs(client:Notifications("textDocument/publishDiagnostics", document.since)) do
		if message.params.uri == document.uri then last = message.params.diagnostics end
	end

	return last
end

local function at(document, pattern)
	return {textDocument = {uri = document.uri}, position = A.PositionOf(document.text, pattern)}
end

local LIB = "local lib = {}\nfunction lib.double(n: number): number\n\treturn n * 2\nend\nlib.value = 21\nreturn lib\n"
local MAIN = "local lib = import(\"./lib.nlua\")\nlocal r = lib.double(lib.value)\nlocal bad: string = r\n"

test("what is imported has the diagnostics of its own analysis, also for the functions that are not called", function()
	session(function(client)
		local lib = "local lib = {}\nfunction lib.unused(n: number) local s: string = n end\nreturn lib\n"
		client.workspace:Write("lib.nlua", lib)
		local main = open(client, "main.nlua", "local lib = import(\"./lib.nlua\")\n")
		assert(#main.diagnostics == 0, json_of(main.diagnostics))
		-- the imported file is looked at later, and is analyzed itself then
		local document = open(client, "lib.nlua", lib)
		assert(#document.diagnostics == 1, json_of(document.diagnostics))
		assert(document.diagnostics[1].message:find("does not match", 1, true), json_of(document.diagnostics))
	end)
end)

test("a document that imports another is analyzed with what it imports", function()
	session(function(client)
		client.workspace:Write("lib.nlua", LIB)
		local document = open(client, "main.nlua", MAIN)
		local messages = {}

		for _, diagnostic in ipairs(document.diagnostics) do
			table.insert(messages, diagnostic.message:match("^[^\n]*"))
		end

		-- the number that is returned by the function of the other file is not a string
		assert(#messages == 1 and messages[1] == "number " .. error_messages.phrases.mismatch .. " string", json_of(messages))
		local hover = client:Request("textDocument/hover", at(document, "lib.|double"))
		local text = hover.contents.value
		assert(text:find("number", 1, true), "the hover of what is imported is not its type: " .. text:sub(1, 200))
	end)
end)

test("definition of what is imported goes to the file it is made in", function()
	session(function(client)
		client.workspace:Write("lib.nlua", LIB)
		local document = open(client, "main.nlua", MAIN)
		local result, err = client:Request("textDocument/definition", at(document, "lib.|double"))
		assert(not err, json_of(err))
		A.Location(result)
		assert(result.uri == client:Uri("lib.nlua"), "the definition is not in the file it is imported from: " .. result.uri)
		assert(A.TextOfRange(LIB, result.range) == "double", "the definition is of '" .. A.TextOfRange(LIB, result.range) .. "'")
		-- what the import is made of is declared in the document that imports
		local result, err = client:Request("textDocument/definition", at(document, "= |lib.double"))
		assert(not err, json_of(err))
		assert(result.uri == document.uri and result.range.start.line == 0)
	end)
end)

test("a change of a file that is open is seen by the files that import it", function()
	session(function(client)
		client.workspace:Write("lib.nlua", LIB)
		local main = open(client, "main.nlua", MAIN)
		local lib = client:Open("lib.nlua", LIB, {write = false})
		-- both of them are shown, like in two editors next to each other
		client:Show(main, lib)
		client:Settle()
		-- the value that is passed to the function is a string now, which is in the file that is changed, and
		-- the document that imports it is not changed
		main.since = #client.inbox
		client:Change(lib, (LIB:gsub("lib.value = 21", "lib.value = \"text\"")))
		local diagnostics = client:WaitForDiagnostics(main, function(diagnostics)
			for _, diagnostic in ipairs(diagnostics) do
				if diagnostic.message:find("\"text\" " .. error_messages.phrases.mismatch .. " number", 1, true) then return true end
			end
		end, 8)
		assert(diagnostics, "the change of the file that is imported was not seen")
	end)
end)

test("the editor is asked to tell when the files of the project are changed, if it can", function()
	local client = LSP.New():Start()
	local ok, err = xpcall(function()
		client:Initialize({
			capabilities = {workspace = {didChangeWatchedFiles = {dynamicRegistration = true}}},
		})
		local request = client:WaitFor(function(message)
			return message.method == "client/registerCapability" and message.id ~= nil
		end)
		assert(request, "the editor was not asked to watch any files")
		local registration = request.params.registrations[1]
		assert(registration.method == "workspace/didChangeWatchedFiles", json_of(registration))
		assert(json_of(registration.registerOptions):find("{lua,nlua}", 1, true), json_of(registration))
		client:Send({jsonrpc = "2.0", id = request.id, result = json.null})
		assert(client:Stop() == 0)
		assert(#client.protocol_errors == 0, table.concat(client.protocol_errors, "\n"))
	end, debug.traceback)

	if not ok then
		client:Kill()
		error(err, 0)
	end
end)

test("a file that is imported and changed on disk is seen by the files that import it", function()
	session(function(client)
		client.workspace:Write("lib.nlua", LIB)
		local main = open(client, "main.nlua", MAIN)
		assert(#main.diagnostics == 1, json_of(main.diagnostics))
		main.since = #client.inbox
		-- a formatter, or git, writes the file and the editor says so
		client.workspace:Write("lib.nlua", (LIB:gsub("lib.value = 21", "lib.value = \"text\"")))
		client:Notify("workspace/didChangeWatchedFiles", {changes = {{uri = client:Uri("lib.nlua"), type = 2}}})
		local diagnostics = client:WaitForDiagnostics(main, function(diagnostics)
			for _, diagnostic in ipairs(diagnostics) do
				if diagnostic.message:find("\"text\" " .. error_messages.phrases.mismatch .. " number", 1, true) then return true end
			end
		end, 8)
		assert(diagnostics, "the change of the file on disk was not seen")
	end)
end)

test("a file that is created is seen by a document that imported it before it was there", function()
	session(function(client)
		local main = open(client, "main.nlua", MAIN)
		assert(#main.diagnostics > 0, "the file that is not there is not an error")
		main.since = #client.inbox
		client.workspace:Write("lib.nlua", LIB)
		client:Notify("workspace/didChangeWatchedFiles", {changes = {{uri = client:Uri("lib.nlua"), type = 1}}})
		local diagnostics = client:WaitForDiagnostics(main, function(diagnostics)
			for _, diagnostic in ipairs(diagnostics) do
				if diagnostic.message:find("number " .. error_messages.phrases.mismatch .. " string", 1, true) then return true end
			end
		end, 8)
		assert(diagnostics, "the file that was created was not seen")
	end)
end)

test("the documents that are seen when the server starts are the only ones looked at when they are opened", function()
	local client = LSP.New():Start()
	local ok, err = xpcall(function()
		client:Initialize({
			initializationOptions = {visibleUris = {client:Uri("seen.nlua")}},
		})
		-- an editor sends every document that is open, before it says anything else
		local hidden = client:Open("hidden.nlua", "local b: string = 1\n")
		local seen = client:Open("seen.nlua", "local b: string = 1\n")
		assert(client:WaitForDiagnostics(seen, nil, 8), "the document that is seen was not looked at")
		client:Settle()
		assert(
			#client:Notifications("textDocument/publishDiagnostics", hidden.since) == 1,
			"the document that is not seen was looked at: " .. json_of(client:Notifications("textDocument/publishDiagnostics", hidden.since))
		)
		assert(client:Stop() == 0)
	end, debug.traceback)

	if not ok then
		client:Kill()
		error(err, 0)
	end
end)

test("saving a document keeps the errors it has", function()
	session(function(client)
		local text = "local b: string = 1\n"
		local document = open(client, "main.nlua", text)
		assert(#document.diagnostics > 0)
		document.since = #client.inbox
		client:Notify("textDocument/didSave", {textDocument = {uri = document.uri}})
		client:Settle()

		for _, message in ipairs(client:Notifications("textDocument/publishDiagnostics", document.since)) do
			if message.params.uri == document.uri then
				assert(#message.params.diagnostics > 0, "the errors were taken back when the document was saved")
			end
		end
	end)
end)

test("documents are given the diagnostics that are theirs", function()
	session(function(client)
		local first = open(client, "first.nlua", "local a: string = 1\n")
		local second = open(client, "second.nlua", "local b: number = 2\n")
		local third = open(client, "third.nlua", "local c: number = \"x\"\n")
		assert(#first.diagnostics == 1 and #third.diagnostics == 1)
		assert(#second.diagnostics == 0, "a document without errors has diagnostics: " .. json_of(second.diagnostics))
		assert(A.TextOfRange("local a: string = 1\n", first.diagnostics[1].range) == "1")
		assert(A.TextOfRange("local c: number = \"x\"\n", third.diagnostics[1].range) == "\"x\"")
	end)
end)

test("a document that is opened before the server is told that it is shown is looked at once", function()
	session(function(client)
		-- what an editor does when the server starts: it opens the documents that are shown, and then says
		-- which they are
		local document = client:Open("main.nlua", "local b: string = 1\n")
		client:Show(document)
		assert(client:WaitForDiagnostics(document, function(diagnostics)
			return #diagnostics > 0
		end), "the document was not looked at")
		client:Settle()
		local published = 0

		for _, message in ipairs(client:Notifications("textDocument/publishDiagnostics", document.since)) do
			if message.params.uri == document.uri then published = published + 1 end
		end

		assert(published == 1, "the document was looked at " .. published .. " times")
	end)
end)

test("a document that is not visible is looked at when it becomes visible", function()
	session(function(client)
		local first = open(client, "first.nlua", "local a: string = 1\n")
		-- opened, but it is a tab that is not shown
		local second = client:Open("second.nlua", "local b: string = 2\n")
		client:Settle()
		local before = client:Notifications("textDocument/publishDiagnostics", second.since)

		for _, message in ipairs(before) do
			if message.params.uri == second.uri then
				assert(#message.params.diagnostics == 0, "a document that is not shown was analyzed")
			end
		end

		client:Show(first, second)
		local diagnostics = client:WaitForDiagnostics(second, function(diagnostics)
			return #diagnostics > 0
		end, 8)
		assert(diagnostics, "the document was not looked at when it was shown")
	end)
end)

test("closing and opening a document again gives the same diagnostics", function()
	session(function(client)
		local text = "local b: string = 1\n"
		local document = open(client, "main.nlua", text)
		client:Close(document)
		client:WaitForDiagnostics(document, function(diagnostics)
			return #diagnostics == 0
		end)
		local again = open(client, "main.nlua", text)
		assert(again.diagnostics and #again.diagnostics == #document.diagnostics, json_of(again.diagnostics))
	end)
end)

test("the project can say that its files are only read and not analyzed", function()
	session(function(client)
		client.workspace:Write(
			"nlconfig.lua",
			[[
local config = {}
config.commands = {}
config.commands["get-compiler-config"] = function()
	return {lsp = {analyze = false}}
end
return config
]]
		)
		local types = client:Open("types.nlua", "local b: string = 1\n")
		client:Show(types)
		local diagnostics = settled(client, types)
		assert(#diagnostics == 0, "a type error was found in a project that is only read: " .. json_of(diagnostics))
		-- what can not be read is still an error
		local syntax = client:Open("syntax.nlua", "local b = = 1\n")
		client:Show(syntax)
		-- an editor asks for the tokens of a document that is opened, which is when it is read
		client:Request("textDocument/semanticTokens/full", {textDocument = {uri = syntax.uri}})
		local found = settled(client, syntax)
		assert(#found > 0, "a syntax error was not found")
		-- unless the file says that it is analyzed
		local forced = client:Open("forced.nlua", "--ANALYZE\nlocal b: string = 1\n")
		client:Show(forced)
		client:Request("textDocument/semanticTokens/full", {textDocument = {uri = forced.uri}})
		-- which is when it is saved
		client:Notify("textDocument/didSave", {textDocument = {uri = forced.uri}})
		local diagnostics = client:WaitForDiagnostics(forced, function(diagnostics)
			for _, diagnostic in ipairs(diagnostics) do
				if diagnostic.message:find("number " .. error_messages.phrases.mismatch .. " string", 1, true) then return true end
			end
		end)
		assert(diagnostics, "a file with ANALYZE was not analyzed")
	end)
end)

test("the files that a project ignores are not analyzed", function()
	session(function(client)
		client.workspace:Write(
			"nlconfig.lua",
			[[
local config = {}
config.ignorefiles = {"/ignored/"}
config.commands = {}
config.commands["get-compiler-config"] = function()
	return {}
end
return config
]]
		)
		local ignored = client:Open("ignored/main.nlua", "local b: string = 1\n")
		client:Show(ignored)
		local diagnostics = settled(client, ignored)
		assert(#diagnostics == 0, "a file that is ignored was analyzed: " .. json_of(diagnostics))
		local kept = open(client, "kept/main.nlua", "local b: string = 1\n")
		assert(#kept.diagnostics > 0, "a file that is not ignored was not analyzed")
	end)
end)

test("a file with a name that has spaces and characters of more than a byte is a file", function()
	session(function(client)
		local name = "my folder/ünï cödé.nlua"
		local text = "local b: string = 1\n"
		local document = open(client, name, text)
		assert(#document.diagnostics > 0, "no diagnostics for a file with a name that is not simple")
		local result, err = client:Request("textDocument/documentSymbol", {textDocument = {uri = document.uri}})
		assert(not err and #result > 0, json_of(err))
		-- the uri of the diagnostics is what the editor gave
		local messages = client:Notifications("textDocument/publishDiagnostics", 0)

		for _, message in ipairs(messages) do
			A.Uri(message.params.uri)
		end
	end)
end)

-- a field that is made by a function from a string that it is given, as GetSet is
local HELPER = "local META = {}\nMETA.__index = META\nlocal function GetSet(meta, name, default)\n\tmeta[name] = default\n\tmeta[\"Get\" .. name] = function(self) return self[name] end\nend\nGetSet(META, \"Origin\", false)\nlocal obj = setmetatable({}, META)\n"
local HELPER_USES = "print(obj.Origin)\nprint(obj:GetOrigin())\n"

test("what is made of the same string as a field is asked about when it is renamed, if the editor can ask", function()
	local client = LSP.New():Start()
	local ok, err = xpcall(function()
		client:Initialize({
			capabilities = {
				workspace = {workspaceEdit = {documentChanges = true, changeAnnotationSupport = {groupsOnLabel = false}}},
			},
		})
		local text = HELPER .. HELPER_USES
		local document = client:Open("main.nlua", text, {version = 4})
		client:Show(document)
		client:WaitForDiagnostics(document)
		local result, rename_err = client:Request(
			"textDocument/rename",
			{textDocument = {uri = document.uri}, position = A.PositionOf(text, "obj.|Origin"), newName = "Source"}
		)
		assert(not rename_err, json_of(rename_err))
		assert(result.changes == nil, "the editor said that it asks, and was given changes: " .. json_of(result))
		assert(result.changeAnnotations.generated.needsConfirmation == true, json_of(result.changeAnnotations))
		local change = result.documentChanges[1]
		assert(change.textDocument.uri == document.uri and change.textDocument.version == 4, json_of(change.textDocument))
		local asked, certain = 0, 0

		for _, edit in ipairs(change.edits) do
			if edit.annotationId == "generated" then
				asked = asked + 1
			else
				certain = certain + 1
			end
		end

		-- the place that names the field is certain, and the string and the name that is made of it are asked about
		assert(certain == 1 and asked == 2, "certain " .. certain .. ", asked " .. asked .. ": " .. json_of(change.edits))
		local renamed = A.ApplyEdits(text, change.edits)
		assert(renamed == (text:gsub("Origin", "Source")), "all of them are renamed when they are all said yes to:\n" .. renamed)
		assert(client:Stop() == 0)
	end, debug.traceback)

	if not ok then
		client:Kill()
		error(err, 0)
	end
end)

test("what is made of the same string as a field is not renamed when the editor can not ask, and it is told", function()
	session(function(client)
		local text = HELPER .. HELPER_USES
		local document = open(client, "main.nlua", text)
		local mark = client:Mark()
		local result, rename_err = client:Request(
			"textDocument/rename",
			{textDocument = {uri = document.uri}, position = A.PositionOf(text, "obj.|Origin"), newName = "Source"}
		)
		assert(not rename_err, json_of(rename_err))
		assert(result.documentChanges == nil and result.changeAnnotations == nil, json_of(result))
		local renamed = A.ApplyEdits(text, result.changes[document.uri])
		assert(renamed == (text:gsub("obj%.Origin", "obj.Source")), "only the place that names the field is renamed:\n" .. renamed)
		client:Settle()
		local messages = client:Notifications("window/showMessage", mark)
		assert(#messages == 1, json_of(messages))
		assert(messages[1].params.type == 2, "the message is a warning: " .. json_of(messages[1]))
		assert(messages[1].params.message:find("2 places", 1, true) and messages[1].params.message:find("not renamed", 1, true), json_of(messages[1]))
	end)
end)

test("a field of a type is renamed from the table that is given to a function of the file that has the type", function()
	session(function(client)
		local lib_text = "local lib = {}\ntype lib.Config = {size = number}\nfunction lib.make(c: lib.Config) return c.size end\nreturn lib\n"
		local main_text = "local lib = import(\"./lib.nlua\")\nprint(lib.make({size = 3}))\n"
		client.workspace:Write("lib.nlua", lib_text)
		local main = open(client, "main.nlua", main_text)
		local lib = client:Open("lib.nlua", lib_text, {write = false})
		client:Show(main, lib)
		client:Settle()
		local params = {
			textDocument = {uri = main.uri},
			position = A.PositionOf(main_text, "{|size = 3}"),
			newName = "length",
		}
		local result, err = client:Request("textDocument/rename", params)
		assert(not err, json_of(err))
		assert(result.changes[client:Uri("lib.nlua")], "no edits in lib: " .. json_of(result))
		assert(A.ApplyEdits(main_text, result.changes[client:Uri("main.nlua")]) == main_text:gsub("size", "length"))
		assert(A.ApplyEdits(lib_text, result.changes[client:Uri("lib.nlua")]) == lib_text:gsub("size", "length"))
		params.newName = nil
		params.context = {includeDeclaration = true}
		local references = client:Request("textDocument/references", params)
		assert(#references == 3, "three places are expected: " .. json_of(references))
	end)
end)

test("the symbols of all of the files of the workspace are looked for, also the ones that are not open", function()
	session(function(client)
		client.workspace:Write("lib.nlua", "local lib = {}\nfunction lib.double(n: number) return n * 2 end\nfunction lib:Method() end\nreturn lib\n")
		client.workspace:Write("other/util.lua", "function util_helper() end\nlocal private = 1\n")
		assert(client.initialize_result.capabilities.workspaceSymbolProvider == true)
		local open_text = "function in_the_editor() end\n"
		client:Show(open(client, "main.nlua", open_text))

		local function names(query)
			local result, err = client:Request("workspace/symbol", {query = query})
			assert(not err, json_of(err))
			local list = {}

			for _, symbol in ipairs(result) do
				A.Uri(symbol.location.uri)
				A.Range(symbol.location.range)
				assert(type(symbol.kind) == "number" and symbol.kind >= 1 and symbol.kind <= 26, json_of(symbol))
				list[#list + 1] = symbol.name .. "@" .. symbol.location.uri:match("[^/]*$")
			end

			return table.concat(list, ", "), result
		end

		-- all of the files that are not open, and the one that is as the editor has it
		local all = names("")
		assert(all:find("lib.double@lib.nlua", 1, true), all)
		assert(all:find("util_helper@util.lua", 1, true), all)
		assert(all:find("in_the_editor@main.nlua", 1, true), all)
		assert(not all:find("private", 1, true), "a local that is for the file is not what it gives: " .. all)
		-- what is looked for
		local method, result = names("method")
		assert(method == "lib:Method@lib.nlua", method)
		-- a method is told from a function, and the place is the name of it
		assert(result[1].kind == 6, json_of(result[1]))
		assert(A.TextOfRange("function lib:Method() end", {start = {line = 0, character = result[1].location.range.start.character}, ["end"] = {line = 0, character = result[1].location.range["end"].character}}) == "lib:Method")
		assert(names("zzz") == "")
	end)
end)

test("the files of the workspace are looked at for symbols when nothing is asked, and told when it is done", function()
	local client = LSP.New({env = {NATTLUA_LSP_INDEX_DELAY = "0.05"}}):Start()
	local ok, err = xpcall(function()
		client.workspace:Write("lib.nlua", "local lib = {}\nfunction lib.double(n: number) return n * 2 end\nreturn lib\n")
		client.workspace:Write("other/util.lua", "function util_helper() end\n")
		client:Initialize({trace = "messages"})
		-- no one asked for anything
		local traced = client:WaitForNotification("$/logTrace", function(params)
			return params.message:find("indexed", 1, true) ~= nil
		end, 10)
		assert(traced, "the files were not looked at when nothing was asked")
		assert(traced.params.message:find("indexed 2 files", 1, true), traced.params.message)
		local result, request_err = client:Request("workspace/symbol", {query = "util_helper"})
		assert(not request_err and #result == 1 and result[1].name == "util_helper", json_of(result))
		assert(client:Stop() == 0)
	end, debug.traceback)

	if not ok then
		client:Kill()
		error(err, 0)
	end
end)

test("a field that is a function is renamed, referenced and highlighted in all of the files that use it", function()
	session(function(client)
		client.workspace:Write("lib.nlua", LIB)
		local main_text = "local lib = import(\"./lib.nlua\")\nlocal r = lib.double(lib.value)\nlocal other = lib.double(2)\n"
		local main = open(client, "main.nlua", main_text)
		local lib = client:Open("lib.nlua", LIB, {write = false})
		client:Show(main, lib)
		client:Settle()

		-- from a place where it is used, and from the place where it is declared
		for _, where in ipairs{{main, main_text, "lib.|double(lib.value)"}, {lib, LIB, "lib.|double(n"}} do
			local document, text, pattern = where[1], where[2], where[3]
			local params = {textDocument = {uri = document.uri}, position = A.PositionOf(text, pattern), newName = "twice"}
			local result, err = client:Request("textDocument/rename", params)
			assert(not err, json_of(err))
			assert(result.changes[client:Uri("main.nlua")], "no edits in main: " .. json_of(result))
			assert(result.changes[client:Uri("lib.nlua")], "no edits in lib: " .. json_of(result))
			local renamed_main = A.ApplyEdits(main_text, result.changes[client:Uri("main.nlua")])
			local renamed_lib = A.ApplyEdits(LIB, result.changes[client:Uri("lib.nlua")])
			assert(renamed_main == main_text:gsub("double", "twice"), "the uses are not all renamed:\n" .. renamed_main)
			assert(renamed_lib == LIB:gsub("double", "twice"), "the declaration is not renamed:\n" .. renamed_lib)
			-- the references are the same places
			params.newName = nil
			params.context = {includeDeclaration = true}
			local references = client:Request("textDocument/references", params)
			assert(#references == 3, "three places are expected: " .. json_of(references))
		end

		-- and the highlights are the ones in the file
		local highlights = client:Request(
			"textDocument/documentHighlight",
			{textDocument = {uri = main.uri}, position = A.PositionOf(main_text, "lib.|double(lib.value)")}
		)
		assert(#highlights == 2, "the two uses in this file are expected: " .. json_of(highlights))
	end)
end)
