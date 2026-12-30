-- the language server as a process, spoken to over its stdin and stderr the way an editor speaks to it:
-- what the transport and the lifecycle of the protocol require, whatever the features do
local LSP = require("test.helpers.lsp_process")
local A = require("test.helpers.lsp_assert")
local json = require("language_server.json")
local process_now = require("test.helpers.process").Now
local DEFAULT_CODE = "local a = 1\nlocal function foo(x: number)\n\treturn x + a\nend\n"

-- a started and initialized server that is stopped when the function is done, and killed if the function
-- fails. Whatever it did not say by the protocol is a failure too
local function session(callback, options)
	local client = LSP.New(options):Start()
	local ok, err = xpcall(function()
		client:Initialize()
		callback(client)
		local code = client:Stop()
		assert(code == 0, "the server did not end with the exit code 0 after shutdown and exit, it ended with " .. tostring(code))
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

test("initialize says what the server can do", function()
	local client = LSP.New():Start()
	local ok, err = xpcall(function()
		local result, err = client:Request("initialize", {
			processId = 1,
			rootUri = "file://" .. client.workspace.path,
			workspaceFolders = {{uri = "file://" .. client.workspace.path, name = "workspace"}},
			capabilities = {},
		})
		assert(result, err and err.message)
		assert(type(result.capabilities) == "table", "no capabilities")
		local sync = result.capabilities.textDocumentSync
		-- documents are sent whole when they change, or in parts, and the server has to take what it says
		assert(
			sync == 1 or
				sync == 2 or
				(
					type(sync) == "table" and
					(
						sync.change == 1 or
						sync.change == 2
					)
				),
			"the text document sync is not told: " .. json_of(sync)
		)
		assert(
			type(result.capabilities.semanticTokensProvider.legend.tokenTypes) == "table",
			"the legend of the semantic tokens is not told"
		)
		-- what the server says it can do is what a server can do, and not what an editor can
		local known = {
			positionEncoding = true, textDocumentSync = true, notebookDocumentSync = true,
			completionProvider = true, hoverProvider = true, signatureHelpProvider = true,
			declarationProvider = true, definitionProvider = true, typeDefinitionProvider = true,
			implementationProvider = true, referencesProvider = true, documentHighlightProvider = true,
			documentSymbolProvider = true, codeActionProvider = true, codeLensProvider = true,
			documentLinkProvider = true, colorProvider = true, documentFormattingProvider = true,
			documentRangeFormattingProvider = true, documentOnTypeFormattingProvider = true,
			renameProvider = true, foldingRangeProvider = true, selectionRangeProvider = true,
			executeCommandProvider = true, callHierarchyProvider = true, linkedEditingRangeProvider = true,
			semanticTokensProvider = true, monikerProvider = true, typeHierarchyProvider = true,
			inlineValueProvider = true, inlayHintProvider = true, diagnosticProvider = true,
			workspaceSymbolProvider = true, workspace = true, experimental = true,
		}

		for name in pairs(result.capabilities) do
			assert(known[name], "the server says it has a capability that is not one of a server: " .. name)
		end

		-- a server is told by what it is as serverInfo
		assert(
			result.serverInfo == nil or type(result.serverInfo.name) == "string",
			"serverInfo has no name: " .. json_of(result.serverInfo)
		)
	end, debug.traceback)
	client:Kill()

	if not ok then error(err, 0) end
end)

test("everything the server says it can do is something it does", function()
	session(function(client)
		local document = client:Open("main.nlua", DEFAULT_CODE)
		client:Show(document)
		client:WaitForDiagnostics(document)
		local text_document = {uri = document.uri}
		local position = {line = 2, character = 8}
		local calls = {
			hoverProvider = {"textDocument/hover", {textDocument = text_document, position = position}},
			definitionProvider = {"textDocument/definition", {textDocument = text_document, position = position}},
			referencesProvider = {
				"textDocument/references",
				{textDocument = text_document, position = position, context = {includeDeclaration = true}},
			},
			renameProvider = {
				"textDocument/rename",
				{textDocument = text_document, position = position, newName = "y"},
			},
			documentSymbolProvider = {"textDocument/documentSymbol", {textDocument = text_document}},
			foldingRangeProvider = {"textDocument/foldingRange", {textDocument = text_document}},
			workspaceSymbolProvider = {"workspace/symbol", {query = ""}},
			documentHighlightProvider = {
				"textDocument/documentHighlight",
				{textDocument = text_document, position = position},
			},
			documentFormattingProvider = {
				"textDocument/formatting",
				{textDocument = text_document, options = {tabSize = 4, insertSpaces = true}},
			},
			completionProvider = {"textDocument/completion", {textDocument = text_document, position = position}},
			signatureHelpProvider = {
				"textDocument/signatureHelp",
				{textDocument = text_document, position = position},
			},
			inlayHintProvider = {
				"textDocument/inlayHint",
				{
					textDocument = text_document,
					range = {start = {line = 0, character = 0}, ["end"] = {line = 4, character = 0}},
				},
			},
			codeActionProvider = {
				"textDocument/codeAction",
				{
					textDocument = text_document,
					range = {start = {line = 0, character = 0}, ["end"] = {line = 0, character = 1}},
					context = {diagnostics = {}},
				},
			},
			inlineValueProvider = {
				"textDocument/inlineValue",
				{
					textDocument = text_document,
					range = {start = {line = 0, character = 0}, ["end"] = {line = 4, character = 0}},
					context = {frameId = 1, stoppedLocation = {start = {line = 0, character = 0}, ["end"] = {line = 0, character = 1}}},
				},
			},
		}
		-- the capabilities were told by initialize, which session did
		local told = client.initialize_result.capabilities

		for capability, call in pairs(calls) do
			if told[capability] then
				local result, err = client:Request(call[1], call[2])
				assert(
					not err,
					capability .. " is told but " .. call[1] .. " gives the error " .. json_of(err)
				)
			end
		end

		local semantic = told.semanticTokensProvider

		if semantic and semantic.full then
			local result, err = client:Request("textDocument/semanticTokens/full", {textDocument = text_document})
			assert(not err, "semantic tokens are told but the error is " .. json_of(err))

			if type(semantic.full) == "table" and semantic.full.delta then
				local delta, err = client:Request(
					"textDocument/semanticTokens/full/delta",
					{textDocument = text_document, previousResultId = result.resultId}
				)
				assert(not err, "semantic token deltas are told but the error is " .. json_of(err))
			end
		end
	end)
end)

test("what the server says is jsonrpc 2.0, with headers that are Content-Length", function()
	session(function(client)
		local document = client:Open("main.nlua", "local x: string = 1\n")
		client:Show(document)
		-- a notification is something that the server says without being asked
		assert(client:WaitForDiagnostics(document), "no diagnostics were published")

		for _, message in ipairs(client.inbox) do
			assert(message.jsonrpc == "2.0", "a message does not have jsonrpc 2.0: " .. json_of(message))
		end
	end)
end)

test("a request that is not known is an error with the id of it", function()
	session(function(client)
		local result, err, response = client:Request("nattlua/nothing", {})
		assert(result == nil)
		A.ResponseError(err)
		-- -32601 is that the method was not found
		assert(err.code == -32601, "the code is not -32601: " .. json_of(err))
		assert(response.id == client.next_id)
	end)
end)

test("a notification that is not known is not answered", function()
	session(function(client)
		local mark = client:Mark()
		client:Notify("nattlua/nothing", {})
		client:Notify("$/nothing", {})
		-- a request after them is answered, so what they would have been answered with is before it
		client:Request("textDocument/documentSymbol", {textDocument = {uri = client:Uri("nothing.nlua")}})

		for _, message in ipairs(client:Messages(mark)) do
			assert(message.error == nil, "an error was said for a notification: " .. json_of(message))
			assert(
				message.id == client.next_id or message.method ~= nil,
				"something was said that is not an answer: " .. json_of(message)
			)
		end
	end)
end)

test("json that is not json is a parse error and the server goes on", function()
	session(function(client)
		local mark = client:Mark()
		client:SendRaw("Content-Length: 5\r\n\r\n{bad}")
		local response = client:WaitFor(function(message)
			return message.error ~= nil
		end, nil, mark)
		assert(response, "no answer to json that is not json")
		A.ResponseError(response.error)
		assert(response.error.code == -32700, "the code is not -32700: " .. json_of(response.error))
		-- the id is null when it is not known
		assert(response.id == nil or response.id == json.null)
		-- and it is still a server
		local result, err = client:Request("textDocument/documentSymbol", {textDocument = {uri = client:Uri("nothing.nlua")}})
		assert(not (err and err.timed_out), "the server does not answer after json that is not json")
	end)
end)

test("a request that is not a request is an error with the id of it when it has one", function()
	session(function(client)
		local mark = client:Mark()
		client:Send({jsonrpc = "1.0", id = 90, method = "textDocument/documentSymbol"})
		client:Send({jsonrpc = "2.0", id = 91, method = 5})
		client:Send({jsonrpc = "2.0", id = 92})
		local ids = {}

		for _, id in ipairs{90, 91, 92} do
			local response = client:WaitForResponse(id, 3, mark)
			assert(response, "no answer with the id " .. id .. " to a request that is not valid")
			A.ResponseError(response.error)
			assert(response.error.code == -32600, "the code is not -32600: " .. json_of(response.error))
		end
	end)
end)

test("a message that comes a byte at a time is the same message", function()
	session(function(client)
		local document = client:Open("main.nlua", DEFAULT_CODE)
		local message = client:Frame({
			jsonrpc = "2.0",
			id = 500,
			method = "textDocument/documentSymbol",
			params = {textDocument = {uri = document.uri}},
		})

		for i = 1, #message do
			client:SendRaw(message:sub(i, i))
		end

		local response = client:WaitForResponse(500, 10)
		assert(response and response.result and #response.result > 0, "no symbols to a message that came in parts")
	end)
end)

test("messages that come in one write are all answered", function()
	session(function(client)
		local document = client:Open("main.nlua", DEFAULT_CODE)
		local frames = {}

		for id = 600, 604 do
			table.insert(
				frames,
				client:Frame({
					jsonrpc = "2.0",
					id = id,
					method = "textDocument/documentSymbol",
					params = {textDocument = {uri = document.uri}},
				})
			)
		end

		local mark = client:Mark()
		client:SendRaw(table.concat(frames))

		for id = 600, 604 do
			assert(client:WaitForResponse(id, 10, mark), "no answer to " .. id)
		end
	end)
end)

test("a message with characters that are more than a byte has the length of its bytes", function()
	session(function(client)
		local text = "local s = \"åäö 日本語 😀\"\nlocal function über(x) return x end\n"
		local document = client:Open("unicode.nlua", text)
		local result, err = client:Request("textDocument/documentSymbol", {textDocument = {uri = document.uri}})
		assert(not err, json_of(err))
		local names = {}

		for _, symbol in ipairs(result) do
			A.DocumentSymbol(symbol)
			names[symbol.name] = true
		end

		assert(names["über"], "the function with a name that is not ascii is not a symbol: " .. json_of(result))
	end)
end)

test("a document of a megabyte is taken", function()
	session(function(client)
		local lines = {}

		for i = 1, 20000 do
			lines[i] = "local variable_" .. i .. " = " .. i
		end

		lines[#lines + 1] = "local last_marker = 1"
		local text = table.concat(lines, "\n") .. "\n"
		assert(#text > 500000)
		local document = client:Open("big.nlua", text)
		local result, err = client:Request("textDocument/documentSymbol", {textDocument = {uri = document.uri}}, 60)
		assert(not err, json_of(err))
		assert(#result >= 20001, "not all of the symbols are given: " .. #result)
	end)
end)

test("a request that throws is an error and the server is still a server", function()
	session(function(client)
		-- the document is not opened, and not a file either
		local result, err = client:Request(
			"textDocument/hover",
			{textDocument = {uri = client:Uri("never_opened.nlua")}, position = {line = 0, character = 0}}
		)
		assert(not (err and err.timed_out), "no answer to a hover of a document that is not opened")

		if err then A.ResponseError(err) end

		local document = client:Open("main.nlua", DEFAULT_CODE)
		local symbols, err = client:Request("textDocument/documentSymbol", {textDocument = {uri = document.uri}})
		assert(not err, "the server does not work after a request that is not for a document: " .. json_of(err))
		assert(#symbols > 0)
	end)
end)

test("a request that is cancelled before it is begun is answered as cancelled", function()
	session(function(client)
		local document = client:Open("main.nlua", DEFAULT_CODE)
		client:Show(document)
		client:WaitForDiagnostics(document)
		local mark = client:Mark()
		-- in one write, so they are all there when the server looks, the one in the middle is not begun
		local first = client:Frame({
			jsonrpc = "2.0",
			id = 700,
			method = "textDocument/documentSymbol",
			params = {textDocument = {uri = document.uri}},
		})
		local second = client:Frame({
			jsonrpc = "2.0",
			id = 701,
			method = "textDocument/documentSymbol",
			params = {textDocument = {uri = document.uri}},
		})
		local cancel = client:Frame({jsonrpc = "2.0", method = "$/cancelRequest", params = {id = 701}})
		client:SendRaw(first .. second .. cancel)
		local response = client:WaitForResponse(700, 10, mark)
		assert(response and response.result, "the request that was not cancelled is not answered")
		local cancelled = client:WaitForResponse(701, 10, mark)
		assert(cancelled, "the request that was cancelled is not answered")
		assert(cancelled.error and cancelled.error.code == -32800, "it is not answered as cancelled: " .. json_of(cancelled))
	end)
end)

test("a cancel that comes after the answer is not kept for a request that comes later", function()
	session(function(client)
		local document = client:Open("main.nlua", DEFAULT_CODE)
		client:Show(document)
		client:WaitForDiagnostics(document)
		local params = {textDocument = {uri = document.uri}}
		local id = client:RequestAsync("textDocument/documentSymbol", params)
		assert(client:WaitForResponse(id, 10), "no answer")
		-- an editor cancels what it asked for and has the answer to, as the answer and the cancel cross
		client:Notify("$/cancelRequest", {id = id})
		client:Wait(0.1)
		-- the same number is a new request (it should not be, but a stale cancel is kept for ever)
		local mark = client:Mark()
		client:Send({jsonrpc = "2.0", id = id, method = "textDocument/documentSymbol", params = params})
		local answer = client:WaitForResponse(id, 10, mark)
		assert(answer, "no answer to the request that came later")
		assert(answer.result, "the request is cancelled by a cancel that came after the answer: " .. json_of(answer))
	end)
end)

test("a cancel of a request that is not there does nothing", function()
	session(function(client)
		client:Notify("$/cancelRequest", {id = 123456})
		client:Notify("$/cancelRequest", {})
		local document = client:Open("main.nlua", DEFAULT_CODE)
		local result, err = client:Request("textDocument/documentSymbol", {textDocument = {uri = document.uri}})
		assert(not err, json_of(err))
		assert(#result > 0)
	end)
end)

test("shutdown is answered with null, and exit ends the server with 0", function()
	local client = LSP.New():Start()
	local ok, err = xpcall(function()
		client:Initialize()
		local result, err, response = client:Request("shutdown", nil, 5)
		assert(not err, "shutdown is an error: " .. json_of(err))
		-- the result of shutdown is null, which is there and is not anything
		assert(response.result == json.null, "the result of shutdown is not null: " .. json_of(response))
		client:Notify("exit")
		local code = client.process:Wait(5)
		assert(code == 0, "the server did not end with 0 after shutdown and exit: " .. tostring(code))
		client.process:Kill()
	end, debug.traceback)
	client:Kill()

	if not ok then error(err, 0) end
end)

test("exit without shutdown ends the server with 1", function()
	local client = LSP.New():Start()
	local ok, err = xpcall(function()
		client:Initialize()
		client:Notify("exit")
		local code = client.process:Wait(5)
		assert(code == 1, "the server did not end with 1 after exit without shutdown: " .. tostring(code))
	end, debug.traceback)
	client:Kill()

	if not ok then error(err, 0) end
end)

test("a request after shutdown is an invalid request", function()
	local client = LSP.New():Start()
	local ok, err = xpcall(function()
		client:Initialize()
		client:Request("shutdown", nil, 5)
		local result, err = client:Request("textDocument/documentSymbol", {textDocument = {uri = client:Uri("x.nlua")}}, 5)
		assert(result == nil and err and err.code == -32600, "a request after shutdown is not an invalid request: " .. json_of(err))
	end, debug.traceback)
	client:Kill()

	if not ok then error(err, 0) end
end)

test("the server ends when its input ends", function()
	local client = LSP.New():Start()
	local ok, err = xpcall(function()
		client:Initialize()
		client.process:CloseInput()
		local code = client.process:Wait(5)
		assert(code ~= nil, "the server is still running after its input ended")
	end, debug.traceback)
	client:Kill()

	if not ok then error(err, 0) end
end)

test("what is printed is not what is said to the editor", function()
	session(function(client)
		local document = client:Open("main.nlua", DEFAULT_CODE)
		client:Show(document)
		client:WaitForDiagnostics(document)
		client:Request("textDocument/hover", {textDocument = {uri = document.uri}, position = {line = 0, character = 6}})
		client:Request("textDocument/completion", {textDocument = {uri = document.uri}, position = {line = 2, character = 8}})
		-- the editor reads stdout as the text of the server and stderr as protocol
		client.process:Pump(0.1)
		assert(
			not client.process.stdout:find("Content%-Length"),
			"a message of the protocol is on stdout"
		)
	end)
end)

test("the editor is asked to ask again when the server looked at the text, if it can be asked", function()
	local client = LSP.New():Start()
	local ok, err = xpcall(function()
		client:Initialize({
			capabilities = {
				workspace = {
					semanticTokens = {refreshSupport = true},
					inlayHint = {refreshSupport = true},
				},
			},
		})
		local document = client:Open("main.nlua", DEFAULT_CODE)
		client:Show(document)
		client:WaitForDiagnostics(document)
		local mark = client:Mark()
		client:Change(document, DEFAULT_CODE .. "local y = 1\n")
		local request = client:WaitFor(function(message)
			return message.method == "workspace/semanticTokens/refresh" and message.id ~= nil
		end, 5, mark)
		assert(request, "the editor was not asked to refresh the semantic tokens")
		local hints = client:WaitFor(function(message)
			return message.method == "workspace/inlayHint/refresh" and message.id ~= nil
		end, 5, mark)
		assert(hints, "the editor was not asked to refresh the inlay hints")
		-- the editor answers what it was asked, which is not answered by the server
		local after = client:Mark()
		client:Send({jsonrpc = "2.0", id = request.id, result = json.null})
		client:Send({jsonrpc = "2.0", id = hints.id, result = json.null})
		client:Settle()

		for _, message in ipairs(client:Messages(after)) do
			assert(message.error == nil, "the answer of the editor was answered with an error: " .. json_of(message))
		end

		client:Stop()
	end, debug.traceback)
	client:Kill()

	if not ok then error(err, 0) end
end)

-- the messages of progress the server sent, in the order they came
local function progress_of(client)
	local list = {}

	for _, message in ipairs(client.inbox) do
		if message.method == "window/workDoneProgress/create" then
			table.insert(list, "create " .. tostring(message.params.token))
		elseif message.method == "$/progress" then
			table.insert(list, message.params.value.kind .. " " .. tostring(message.params.token))
		end
	end

	return list
end

test("the editor is told of a compile that takes a while, if it can show it", function()
	local client = LSP.New({env = {NATTLUA_LSP_PROGRESS_DELAY = "0"}}):Start()
	local ok, err = xpcall(function()
		client:Initialize({capabilities = {window = {workDoneProgress = true}}})
		local document = client:Open("main.nlua", DEFAULT_CODE)
		client:Show(document)
		client:WaitForDiagnostics(document)
		client:Settle()
		local list = progress_of(client)
		local token = list[1] and list[1]:match("^create (.+)$")
		assert(token, "the editor was not asked to make progress: " .. table.concat(list, ", "))
		assert(list[2] == "begin " .. token, table.concat(list, ", "))
		-- every compile that was told of is told to be over, also the last
		assert(list[#list]:find("^end "), table.concat(list, ", "))
		local begun, ended = 0, 0

		for _, entry in ipairs(list) do
			if entry:find("^begin ") then begun = begun + 1 end

			if entry:find("^end ") then ended = ended + 1 end
		end

		assert(begun == ended, "a progress was never ended: " .. table.concat(list, ", "))
		local message

		for _, m in ipairs(client.inbox) do
			if m.method == "$/progress" and m.params.value.kind == "begin" then message = m.params.value end
		end

		assert(message.title == "NattLua" and message.message:find("main.nlua", 1, true), json_of(message))
		assert(client:Stop() == 0)
		assert(#client.protocol_errors == 0, table.concat(client.protocol_errors, "\n"))
	end, debug.traceback)

	if not ok then
		client:Kill()
		error(err, 0)
	end
end)

test("the editor is not told of progress when it did not say that it can show it", function()
	local client = LSP.New({env = {NATTLUA_LSP_PROGRESS_DELAY = "0"}}):Start()
	local ok, err = xpcall(function()
		client:Initialize()
		local document = client:Open("main.nlua", DEFAULT_CODE)
		client:Show(document)
		client:WaitForDiagnostics(document)
		client:Settle()
		assert(#progress_of(client) == 0, table.concat(progress_of(client), ", "))
		assert(client:Stop() == 0)
	end, debug.traceback)

	if not ok then
		client:Kill()
		error(err, 0)
	end
end)

test("a compile that is over before anyone could read it is not told of", function()
	local client = LSP.New():Start()
	local ok, err = xpcall(function()
		client:Initialize({capabilities = {window = {workDoneProgress = true}}})
		local document = client:Open("main.nlua", DEFAULT_CODE)
		client:Show(document)
		client:WaitForDiagnostics(document)
		client:Settle()
		assert(#progress_of(client) == 0, table.concat(progress_of(client), ", "))
		assert(client:Stop() == 0)
	end, debug.traceback)

	if not ok then
		client:Kill()
		error(err, 0)
	end
end)

local function traces_since(client, mark)
	local list = {}

	for _, message in ipairs(client:Notifications("$/logTrace", mark)) do
		table.insert(list, message.params)
	end

	return list
end

local function find_trace(list, text)
	for _, params in ipairs(list) do
		if params.message:find(text, 1, true) then return params end
	end
end

test("the server says what it does when it is asked to", function()
	session(function(client)
		local document = client:Open("main.nlua", DEFAULT_CODE)
		client:Show(document)
		client:WaitForDiagnostics(document)
		client:Settle()
		local hover = {textDocument = {uri = document.uri}, position = {line = 2, character = 8}}
		assert(#traces_since(client, 0) == 0, "the server traced when it was not asked to")
		-- a value that is not a level is not one
		client:Notify("$/setTrace", {value = "bogus"})
		client:Request("textDocument/hover", hover)
		assert(#traces_since(client, 0) == 0, "a value that is not a level turned the trace on")
		client:Notify("$/setTrace", {value = "messages"})
		local mark = client:Mark()
		client:Request("textDocument/hover", hover)
		client:Settle()
		local list = traces_since(client, mark)
		local traced = find_trace(list, "textDocument/hover")
		assert(traced and traced.message:find("took", 1, true), json_of(list))
		assert(traced.verbose == nil, "the details were sent when only the messages were asked for")
		-- a compile is told of with how long it took
		mark = client:Mark()
		client:Type(document, DEFAULT_CODE .. "local y = 1\n")
		assert(find_trace(traces_since(client, mark), "main.nlua in"), json_of(traces_since(client, mark)))
		client:Notify("$/setTrace", {value = "verbose"})
		mark = client:Mark()
		client:Request("textDocument/hover", hover)
		client:Settle()
		traced = find_trace(traces_since(client, mark), "textDocument/hover")
		assert(traced and traced.verbose and traced.verbose:find("textDocument/hover", 1, true), json_of(traced))
		client:Notify("$/setTrace", {value = "off"})
		client:Settle()
		mark = client:Mark()
		client:Request("textDocument/hover", hover)
		client:Settle()
		assert(#traces_since(client, mark) == 0, json_of(traces_since(client, mark)))
	end)
end)

test("the server traces from the start when the editor says so in initialize", function()
	local client = LSP.New():Start()
	local ok, err = xpcall(function()
		client:Initialize({trace = "messages"})
		local document = client:Open("main.nlua", DEFAULT_CODE)
		client:Show(document)
		client:WaitForDiagnostics(document)
		client:Settle()
		assert(find_trace(traces_since(client, 0), "main.nlua in"), json_of(traces_since(client, 0)))
		assert(client:Stop() == 0)
	end, debug.traceback)

	if not ok then
		client:Kill()
		error(err, 0)
	end
end)

test("the editor is not asked to refresh anything when it did not say that it can", function()
	session(function(client)
		local document = client:Open("main.nlua", DEFAULT_CODE)
		client:Show(document)
		client:WaitForDiagnostics(document)
		local mark = client:Mark()
		client:Change(document, DEFAULT_CODE .. "local y = 1\n")
		client:Settle()

		for _, message in ipairs(client:Messages(mark)) do
			assert(not (message.method and message.id ~= nil), "the editor was asked something: " .. json_of(message))
		end
	end)
end)

test("a request that is being worked on is cancelled at once, also when the work is a lot of analysis", function()
	session(function(client)
		local shown = client:Open("shown.nlua", DEFAULT_CODE)
		client:Show(shown)
		client:WaitForDiagnostics(shown)
		-- a document that is not shown is not analyzed until something asks for it
		local lines = {}

		for i = 1, 20000 do
			lines[i] = "local variable_" .. i .. " = " .. i .. " + 1"
		end

		local big = client:Open("big.nlua", table.concat(lines, "\n") .. "\n")
		local mark = client:Mark()
		local id = client:RequestAsync("textDocument/hover", {
			textDocument = {uri = big.uri},
			position = {line = 5, character = 8},
		})
		-- it is being worked on when this is said
		client:Wait(0.4)
		local cancelled_at = process_now()
		client:Notify("$/cancelRequest", {id = id})
		local response = client:WaitForResponse(id, 10, mark)
		assert(response, "no answer to a request that was cancelled")
		assert(response.error and response.error.code == -32800, "it is not answered as cancelled: " .. json_of(response))
		assert(
			response.received_at - cancelled_at < 3,
			"the answer to the cancel took " .. (response.received_at - cancelled_at) .. " seconds"
		)
		-- the server works after it
		local symbols, err = client:Request("textDocument/documentSymbol", {textDocument = {uri = shown.uri}}, 30)
		assert(not err, json_of(err))
		assert(#symbols > 0)
	end)
end)

-- a text that takes the server some seconds to analyze, which begins with a line to ask about
local function slow_code()
	local code = {"local target = 1337"}

	for i = 1, 60000 do
		code[#code + 1] = "local variable_" .. i .. " = target + " .. i
	end

	return table.concat(code, "\n") .. "\n"
end

test("what is asked while a slow document is analyzed again is answered with what it was before", function()
	session(function(client)
		local code = slow_code()
		local document = client:Open("slow.nlua", code)
		client:Show(document)
		assert(client:WaitForDiagnostics(document, nil, 60) ~= nil)
		local mark = client:Mark()
		-- a line is written above the variable
		client:Change(document, "-- written\n" .. code)
		-- the server has started to look at it
		client:Wait(client.refresh_delay + 0.3)
		assert(#client:Notifications("textDocument/publishDiagnostics", mark) == 0, "it is not slow enough to test with")
		local started = process_now()
		local hover, err = client:Request("textDocument/hover", {textDocument = {uri = document.uri}, position = {line = 1, character = 8}})
		local took = process_now() - started
		assert(hover and hover.contents, "no hover: " .. json_of(err))
		assert(hover.contents.value:find("target: 1337", 1, true), json_of(hover))
		assert(hover.range.start.line == 1, "it is not where it is in the text of now")
		assert(#client:Notifications("textDocument/publishDiagnostics", mark) == 0, "it was answered after the analysis")
		assert(took < 0.5, "it took " .. took .. " seconds")
		-- and what the document is after that is what is said when it is done
		assert(
			client:WaitForNotification(
				"textDocument/publishDiagnostics",
				function(params) return params.uri == document.uri and params.version == document.version end,
				60,
				mark
			),
			"the changed text was never analyzed"
		)
	end)
end)

test("a server that nobody listens to anymore ends in the middle of its work", function()
	local client = LSP.New():Start()
	client:Initialize()
	local document = client:Open("slow.nlua", slow_code())
	client:Show(document)
	client:Wait(0.3)
	client.process:CloseInput()
	local code = client.process:Wait(5)
	client:Kill()
	assert(code == 1, "it ended with " .. tostring(code))
end)
