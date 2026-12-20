-- what a person gets from the language server in an editor: the server is a process that is spoken to over
-- its stdin and stderr, with documents that are opened and changed the way an editor does it. What is asked
-- is checked against the protocol (the shapes of the answers) and against the text (what the answers are of)
local error_messages = require("nattlua.error_messages")
local LSP = require("test.helpers.lsp_process")
local A = require("test.helpers.lsp_assert")
local json = require("language_server.json")
local b64 = require("language_server.base64")
local process = require("test.helpers.process")

-- a started and initialized server that is stopped when the function is done, and killed if the function
-- fails. It also fails if the server broke the protocol or did not end when it was told to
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

-- a document that is open and visible, with the diagnostics it gets
local function open(client, name, text)
	local document = client:Open(name, text)
	client:Show(document)
	document.diagnostics = client:WaitForDiagnostics(document)
	return document
end

local function at(document, pattern)
	return {textDocument = {uri = document.uri}, position = A.PositionOf(document.text, pattern)}
end

local function severity_of(diagnostic)
	return diagnostic.severity
end

local function first_line(message)
	return (message:match("^[^\n]*"))
end

test("a type error is a diagnostic on the code that is wrong, and fixing it removes it", function()
	session(function(client)
		local document = open(client, "main.nlua", "local a = 1\nlocal b: string = a + 1\nlocal c = 2\n")
		assert(document.diagnostics, "no diagnostics were published")
		local errors = {}

		for _, diagnostic in ipairs(document.diagnostics) do
			A.Diagnostic(diagnostic)

			if diagnostic.severity == 1 then table.insert(errors, diagnostic) end
		end

		assert(#errors == 1, "one error is expected: " .. json_of(document.diagnostics))
		local error = errors[1]
		assert(
			first_line(error.message):find("number " .. error_messages.phrases.mismatch .. " string", 1, true),
			"the message is not about the types: " .. first_line(error.message)
		)
		-- the code that is highlighted is the code that is wrong
		assert(
			A.TextOfRange(document.text, error.range) == "a + 1",
			"the highlighted code is not 'a + 1': " .. A.TextOfRange(document.text, error.range)
		)
		assert(error.range.start.line == 1)
		client:Type(document, "local a = 1\nlocal b: number = a + 1\nlocal c = 2\n")
		local diagnostics = client:WaitForDiagnostics(document, function(diagnostics)
			for _, diagnostic in ipairs(diagnostics) do
				if diagnostic.severity == 1 then return false end
			end

			return true
		end)
		assert(diagnostics, "the error is still there after the code was fixed")
	end)
end)

test("a .lua file is analyzed without any configuration, as its own entry point", function()
	session(function(client)
		local document = open(client, "main.lua", "local function double(n: number) return n * 2 end\nlocal s: string = double(1)\n")
		local messages = {}

		for _, diagnostic in ipairs(document.diagnostics) do
			table.insert(messages, first_line(diagnostic.message))
		end

		assert(
			#messages == 1 and messages[1] == "number " .. error_messages.phrases.mismatch .. " string",
			json_of(messages)
		)
		local hover = client:Request("textDocument/hover", at(document, "local function |double"))
		assert(hover.contents.value == "```lua\nlocal double: function=(number,)>(number,)\n```", json_of(hover))
	end)
end)

test("diagnostics say where they are from and which version of the text they are for", function()
	session(function(client)
		local document = client:Open("main.nlua", "local b: string = 1\n", {version = 7})
		client:Show(document)
		local published = client:WaitForNotification("textDocument/publishDiagnostics", function(params)
			return params.uri == document.uri and #params.diagnostics > 0
		end, nil, document.since)
		assert(published.params.version == 7, "the version is not the one the document was opened with: " .. json_of(published.params))

		for _, diagnostic in ipairs(published.params.diagnostics) do
			assert(diagnostic.source == "nattlua", json_of(diagnostic))
		end

		client:Change(document, "local b: string = 1\nlocal c: string = 2\n")
		published = client:WaitForNotification("textDocument/publishDiagnostics", function(params)
			return params.uri == document.uri and params.version == 8
		end, nil, document.since)
		assert(#published.params.diagnostics == 2, json_of(published.params))
	end)
end)

test("a change that has more than one text is the last of them", function()
	session(function(client)
		local document = open(client, "main.nlua", "local a: string = 1\n")
		assert(#document.diagnostics > 0)
		document.since = #client.inbox
		-- an editor can batch what was typed in one notification, and they are applied in order
		client:Notify(
			"textDocument/didChange",
			{
				textDocument = {uri = document.uri, version = 2},
				contentChanges = {{text = "local a: string = 1\n"}, {text = "local a: string = \"x\"\n"}},
			}
		)
		local diagnostics = client:WaitForDiagnostics(document, function(diagnostics)
			for _, diagnostic in ipairs(diagnostics) do
				if diagnostic.severity == 1 then return false end
			end

			return true
		end, 8)
		assert(diagnostics, "the first of the texts was what was analyzed")
	end)
end)

test("a changed setting is seen by the documents that are open, and the same settings are not", function()
	session(function(client)
		local document = open(client, "main.nlua", "local b: string = 1\n")
		assert(#document.diagnostics > 0)

		for _, diagnostic in ipairs(document.diagnostics) do
			assert(not diagnostic.message:find("stack traceback", 1, true))
		end

		document.since = #client.inbox
		client:Notify("workspace/didChangeConfiguration", {settings = {nattlua = {diagnosticTraces = true}}})
		local diagnostics = client:WaitForDiagnostics(document, function(diagnostics)
			for _, diagnostic in ipairs(diagnostics) do
				if diagnostic.message:find("stack traceback", 1, true) then return true end
			end
		end, 8)
		assert(diagnostics, "the setting was not seen by the document that is open")
		-- the editor says the settings when it starts and when any of them is changed
		client:Settle()
		local mark = client:Mark()
		client:Notify("workspace/didChangeConfiguration", {settings = {nattlua = {diagnosticTraces = true}}})
		client:Settle()
		assert(
			#client:Notifications("textDocument/publishDiagnostics", mark) == 0,
			"the document was looked at again when the settings were what they were"
		)
	end)
end)

test("a diagnostic message has no compiler stack trace unless it is asked for", function()
	session(function(client)
		local document = open(client, "main.nlua", "local b: string = 1\n")
		assert(#document.diagnostics > 0)

		for _, diagnostic in ipairs(document.diagnostics) do
			assert(not diagnostic.message:find("stack traceback", 1, true), json_of(diagnostic))
		end
	end)
	session(function(client)
		local document = open(client, "main.nlua", "local b: string = 1\n")
		local found = false

		for _, diagnostic in ipairs(document.diagnostics) do
			if diagnostic.message:find("stack traceback", 1, true) then found = true end
		end

		assert(found, "the stack trace is not in the messages: " .. json_of(document.diagnostics))
	end, {env = {NATTLUA_LSP_DIAGNOSTIC_TRACE = "1"}})
end)

test("a hover is the declaration of what is hovered, and the compiler's view only when it is asked for", function()
	local text = "local function add(a: number, b: number)\n\treturn a + b\nend\n\nlocal x = add(1, 2)\nlocal s = \"a\\\\b\"\nlocal y = x\n"

	local function hover(client, document, pattern)
		local result = client:Request("textDocument/hover", at(document, pattern))
		return result.contents and result.contents.value, result
	end

	session(function(client)
		local document = open(client, "main.nlua", text)
		local value, result = hover(client, document, "local function |add")
		assert(result.contents.kind == "markdown")
		assert(value == "```lua\nlocal add: function=(number, number)>(number,)\n```", value)
		assert(A.TextOfRange(document.text, result.range) == "add")
		A.Range(result.range)
		value = hover(client, document, "return |a")
		assert(value == "```lua\n(parameter) a: number\n```", value)
		value = hover(client, document, "local y = |x")
		assert(value == "```lua\nlocal x: number\n```", value)
		-- a backslash is shown as it is
		value = hover(client, document, "local |s")
		assert(value == "```lua\nlocal s: \"a\\b\"\n```", value)
		-- what is not a token under the cursor shows nothing
		value = hover(client, document, "local x =| add(1, 2)")
		assert(value == nil, tostring(value))
	end)
	session(function(client)
		local document = open(client, "main.nlua", text)
		local value = hover(client, document, "local y = |x")
		assert(value:find("```lua\nlocal x: number\n```", 1, true) == 1)
		assert(value:find("mutations:", 1, true), value)
		assert(value:find("parent nodes:", 1, true), value)
	end, {env = {NATTLUA_LSP_DEBUG_HOVER = "1"}})
end)

test("a hover of a global that is given the value of a variable does not say it is that variable", function()
	local text = "local x = 1\nfoo = x\nprint(foo)\nlocal function f(p: number)\n\tbar = p\n\treturn bar\nend\n"

	session(function(client)
		local document = open(client, "main.nlua", text)

		for _, case in ipairs{{"print(|foo", "foo"}, {"return |bar", "bar"}} do
			local result = client:Request("textDocument/hover", at(document, case[1]))
			local value = result.contents and result.contents.value
			assert(value and value:find("```lua\n" .. case[2] .. ": ", 1, true) == 1, tostring(value))
		end
	end)
end)

test("an error that is still there after the text is changed is never reported as gone", function()
	session(function(client)
		local document = open(client, "main.nlua", "local b: string = 1\n")
		assert(#document.diagnostics > 0)
		-- the editor asks for the tokens of the new text, which the server reads
		client:Type(document, "local b: string = 2\n")
		client:Settle()
		local found

		for _, message in ipairs(client:Messages(document.since)) do
			if message.method == "textDocument/publishDiagnostics" and message.params.uri == document.uri then
				local diagnostics = message.params.diagnostics
				assert(#diagnostics > 0, "the error was said to be gone while the text still has it: " .. json_of(message.params))
				found = diagnostics
			end
		end

		-- and it is what the new text has
		assert(found, "the errors of the new text were not published")
		local range_text = A.TextOfRange("local b: string = 2\n", found[1].range)
		assert(range_text == "2", "the error is not on the new code: " .. range_text)
	end)
end)

test("what is wrong with a document that was changed is said when the person stops typing, without being asked", function()
	session(function(client)
		local document = open(client, "main.nlua", "local b: string = 1\n")
		assert(#document.diagnostics > 0)
		-- no request after the change, as a person who stops typing does not ask for anything
		client:Change(document, "local b: number = 1\nlocal c: string = 2\n")
		local diagnostics = client:WaitForDiagnostics(document, function(diagnostics)
			return #diagnostics == 1 and A.TextOfRange(document.text, diagnostics[1].range) == "2"
		end, 5)
		assert(diagnostics, "the errors of the changed text were not said")
	end)
end)

test("a lot of changes in a row are looked at when they are done and not one by one", function()
	session(function(client)
		local document = open(client, "main.nlua", "local b: string = 1\n")
		local publishes_before = #client:Notifications("textDocument/publishDiagnostics")

		for i = 1, 30 do
			client:Change(document, "local b: string = " .. i .. "\nlocal c: number = \"" .. i .. "\"\n")
		end

		local last = "local b: string = 30\nlocal c: number = \"30\"\n"
		local diagnostics = client:WaitForDiagnostics(document, function(diagnostics)
			return #diagnostics == 2
		end, 8)
		assert(diagnostics, "the errors of the last text were not said")
		client:Settle()
		local messages = client:Notifications("textDocument/publishDiagnostics", document.since)
		-- the text was looked at once or twice and not for every one of the changes
		assert(#messages <= 4, "the document was looked at " .. #messages .. " times for 30 changes")
		local newest = messages[#messages].params.diagnostics
		assert(#newest == 2, "the diagnostics that were said last are not of the last text: " .. json_of(newest))
		assert(A.TextOfRange(last, newest[1].range) == "30" or A.TextOfRange(last, newest[2].range) == "\"30\"")
	end)
end)

test("a syntax error is an error on the code that can not be read", function()
	session(function(client)
		local document = open(client, "main.nlua", "local a = 1\nlocal b = = 2\n")
		assert(document.diagnostics and #document.diagnostics > 0, "no diagnostics for a syntax error")

		for _, diagnostic in ipairs(document.diagnostics) do
			A.Diagnostic(diagnostic)
		end

		local diagnostic = document.diagnostics[1]
		assert(diagnostic.severity == 1, "a syntax error is not an error")
		assert(diagnostic.range.start.line == 1, "the error is not on the line that has it: " .. json_of(diagnostic.range))
	end)
end)

test("closing a document removes its diagnostics", function()
	session(function(client)
		local document = open(client, "main.nlua", "local b: string = 1\n")
		assert(#document.diagnostics > 0, "no diagnostics to remove")
		document.since = #client.inbox
		client:Close(document)
		local diagnostics = client:WaitForDiagnostics(document, function(diagnostics)
			return #diagnostics == 0
		end)
		assert(diagnostics, "the diagnostics are not removed when the document is closed")
	end)
end)

test("the diagnostics are where an editor counts them when the line has characters of more than a byte", function()
	session(function(client)
		-- 日本 are 3 bytes and 1 unit each, the emoji is 4 bytes and 2 units
		local text = "local s = \"日本😀\" local b: string = 1\n"
		local document = open(client, "unicode.nlua", text)
		local found

		for _, diagnostic in ipairs(document.diagnostics) do
			if diagnostic.severity == 1 then found = diagnostic end
		end

		assert(found, "no error: " .. json_of(document.diagnostics))
		assert(
			A.TextOfRange(text, found.range) == "1",
			"the range is not of the code that is wrong, it is of '" .. A.TextOfRange(text, found.range) .. "': " .. json_of(found.range)
		)
	end)
end)

test("an unused variable is told as something that is not used", function()
	session(function(client)
		-- it is something that is asked for, by the setting of the extension that removes it on save
		client:Notify("workspace/didChangeConfiguration", {settings = {nattlua = {removeUnusedOnSave = true}}})
		local document = open(client, "main.nlua", "local function f()\n\tlocal unused = 1\nend\nf()\n")
		local found

		for _, diagnostic in ipairs(document.diagnostics) do
			A.Diagnostic(diagnostic)

			if diagnostic.message:find("is never used", 1, true) then found = diagnostic end
		end

		assert(found, "no diagnostic for a variable that is not used: " .. json_of(document.diagnostics))
		assert(A.TextOfRange(document.text, found.range):find("unused", 1, true))
		-- 1 is that it is unnecessary, which makes an editor show it faded
		local tagged = false

		for _, tag in ipairs(found.tags or {}) do
			if tag == 1 then tagged = true end
		end

		assert(tagged, "it is not tagged as unnecessary")
	end)
end)

test("hover tells the type of what is under the cursor", function()
	session(function(client)
		local document = open(client, "main.nlua", "local a = 1\nlocal function foo(x: number)\n\treturn x\nend\nlocal s = \"text\"\n")
		local hover = client:Request("textDocument/hover", at(document, "local |a"))
		A.Hover(hover)
		local text = type(hover.contents) == "string" and hover.contents or json_of(hover.contents)
		assert(text:find("1", 1, true), "the hover of a is not about 1: " .. text:sub(1, 200))
		local hover = client:Request("textDocument/hover", at(document, "foo|(x"))
		A.Hover(hover)
		local text = type(hover.contents) == "string" and hover.contents or json_of(hover.contents)
		assert(text:find("number", 1, true), "the hover of foo does not say that it takes a number: " .. text:sub(1, 200))
		local hover = client:Request("textDocument/hover", at(document, "= \"te|xt\""))
		A.Hover(hover)
		local text = type(hover.contents) == "string" and hover.contents or json_of(hover.contents)
		assert(text:find("text", 1, true), "the hover of a string is not about it: " .. text:sub(1, 200))
	end)
end)

test("hover of nothing is nothing and not an error", function()
	session(function(client)
		local document = open(client, "main.nlua", "local a = 1\n\n\n-- a comment\n")
		local result, err = client:Request("textDocument/hover", {
			textDocument = {uri = document.uri},
			position = {line = 1, character = 0},
		})
		assert(not err, "a hover of an empty line is an error: " .. json_of(err))
		-- null or a hover that is not empty
		assert(result == nil or result == json.null or type(result) == "table")
		local result, err = client:Request("textDocument/hover", {
			textDocument = {uri = document.uri},
			position = {line = 500, character = 500},
		})
		assert(not err, "a hover of a place that is after the end of the document is an error: " .. json_of(err))
	end)
end)

test("definition goes to where a variable, a function and a parameter are made", function()
	session(function(client)
		local text = "local value = 1\nlocal function double(number_in: number)\n\treturn number_in * value\nend\nlocal result = double(value)\n"
		local document = open(client, "main.nlua", text)

		local function definition_of(pattern)
			local result, err = client:Request("textDocument/definition", at(document, pattern))
			assert(not err, json_of(err))
			assert(
				result and result ~= json.null and result.uri,
				"no definition for " .. pattern .. ": " .. json_of(result)
			)
			A.Location(result)
			return result
		end

		-- a variable that is used in a function
		local location = definition_of("number_in * |value")
		assert(location.uri == document.uri, "the definition of value is in another document: " .. location.uri)
		assert(A.TextOfRange(text, location.range) == "value", "the definition of value is of '" .. A.TextOfRange(text, location.range) .. "'")
		assert(location.range.start.line == 0)
		-- a function that is called
		local location = definition_of("= |double(value)")
		assert(location.uri == document.uri)
		assert(location.range.start.line == 1, "the definition of double is not on the line of the function: " .. json_of(location.range))
		-- a parameter that is used
		local location = definition_of("return |number_in")
		assert(location.uri == document.uri, "the definition of a parameter is in another document: " .. location.uri)
		assert(location.range.start.line == 1, "the definition of a parameter is not the parameter: " .. json_of(location.range))
	end)
end)

test("definition of something that is built in goes to a file that exists", function()
	session(function(client)
		local document = open(client, "main.nlua", "print(\"hi\")\nlocal s = string.format(\"%d\", 1)\n")

		for _, pattern in ipairs{"|print(", "string.|format("} do
			local result, err = client:Request("textDocument/definition", at(document, pattern))
			assert(not err, json_of(err))

			if result and result ~= json.null and result.uri then
				A.Location(result)
				local path = result.uri:gsub("^file://", "")
				local f = io.open(path, "rb")
				assert(f, "the definition of " .. pattern .. " is a file that does not exist: " .. result.uri)
				f:close()
			end
		end
	end)
end)

test("references are all of the places that a variable is used", function()
	session(function(client)
		local text = "local count = 1\nlocal other = 2\ncount = count + 1\nprint(count, other)\n"
		local document = open(client, "main.nlua", text)
		local params = at(document, "local |count")
		params.context = {includeDeclaration = true}
		local result, err = client:Request("textDocument/references", params)
		assert(not err, json_of(err))
		local lines = {}

		for _, location in ipairs(result) do
			A.Location(location)
			assert(location.uri == document.uri)
			assert(A.TextOfRange(text, location.range) == "count", "a reference is of '" .. A.TextOfRange(text, location.range) .. "'")
			lines[#lines + 1] = location.range.start.line
		end

		-- declared on line 0, assigned and used on line 2 (twice), used on line 3
		assert(#result == 4, "four places are expected: " .. json_of(result))
		-- without the place where it is declared
		params.context = {includeDeclaration = false}
		local result, err = client:Request("textDocument/references", params)
		assert(not err, json_of(err))

		for _, location in ipairs(result) do
			assert(location.range.start.line ~= 0, "the declaration is there when it is not wanted: " .. json_of(result))
		end

		assert(#result == 3, "three places are expected without the declaration: " .. json_of(result))
	end)
end)

test("the references of a local function without the declaration are where it is called", function()
	session(function(client)
		local text = "local function f() end\nf()\nf()\n"
		local document = open(client, "main.nlua", text)
		local params = at(document, "local function |f")
		params.context = {includeDeclaration = false}
		local result, err = client:Request("textDocument/references", params)
		assert(not err, json_of(err))

		for _, location in ipairs(result) do
			assert(location.range.start.line ~= 0, "the declaration is there when it is not wanted: " .. json_of(result))
		end

		assert(#result == 2, "the two calls are expected: " .. json_of(result))
	end)
end)

test("the references of a global are its names, and not the variable it was given the value of", function()
	session(function(client)
		local text = "local x = 1\nfoo = x\nprint(foo)\n"
		local document = open(client, "main.nlua", text)
		local params = at(document, "print(|foo")
		params.context = {includeDeclaration = true}
		local result, err = client:Request("textDocument/references", params)
		assert(not err, json_of(err))

		for _, location in ipairs(result) do
			assert(A.TextOfRange(text, location.range) == "foo", "a reference is of '" .. A.TextOfRange(text, location.range) .. "'")
		end

		assert(#result == 2, "the two names are expected: " .. json_of(result))
		params.context = {includeDeclaration = false}
		local result, err = client:Request("textDocument/references", params)
		assert(not err, json_of(err))
		assert(#result == 1 and result[1].range.start.line == 2, "only where it is read is expected: " .. json_of(result))
	end)
end)

test("rename gives the edits that rename a variable and nothing else", function()
	session(function(client)
		local text = "local count = 1\nlocal counter = 2\ncount = count + counter\nprint(\"count\", count)\n"
		local document = open(client, "main.nlua", text)
		local params = at(document, "local |count")
		params.newName = "total"
		local result, err = client:Request("textDocument/rename", params)
		assert(not err, json_of(err))
		local edits = result.changes[document.uri]
		assert(edits, "no edits for the document: " .. json_of(result))

		for _, edit in ipairs(edits) do
			A.TextEdit(edit)
		end

		local renamed = A.ApplyEdits(text, edits)
		assert(
			renamed == "local total = 1\nlocal counter = 2\ntotal = total + counter\nprint(\"count\", total)\n",
			"the text after the rename is:\n" .. renamed
		)
	end)
end)

test("rename renames the variable that is under the cursor and not the others with the same name", function()
	session(function(client)
		local text = "local function a()\n\tlocal x = 1\n\treturn x\nend\nlocal function b()\n\tlocal x = 2\n\treturn x + x\nend\nlocal x = 3\nprint(a(), b(), x)\n"
		local document = open(client, "main.nlua", text)

		local function renamed(pattern)
			local params = at(document, pattern)
			params.newName = "renamed"
			local result, err = client:Request("textDocument/rename", params)
			assert(not err, json_of(err))
			return A.ApplyEdits(text, result.changes[document.uri])
		end

		-- the one in a, from where it is declared
		assert(
			renamed("local |x = 1") == "local function a()\n\tlocal renamed = 1\n\treturn renamed\nend\nlocal function b()\n\tlocal x = 2\n\treturn x + x\nend\nlocal x = 3\nprint(a(), b(), x)\n"
		)
		-- the one in b, from where it is used
		assert(
			renamed("return |x + x") == "local function a()\n\tlocal x = 1\n\treturn x\nend\nlocal function b()\n\tlocal renamed = 2\n\treturn renamed + renamed\nend\nlocal x = 3\nprint(a(), b(), x)\n"
		)
		-- the one that is not in a function
		assert(
			renamed("print(a(), b(), |x)") == "local function a()\n\tlocal x = 1\n\treturn x\nend\nlocal function b()\n\tlocal x = 2\n\treturn x + x\nend\nlocal renamed = 3\nprint(a(), b(), renamed)\n"
		)
	end)
end)

test("a parameter is renamed, referenced and highlighted where it is declared and where it is used", function()
	session(function(client)
		local text = "local function double(number_in: number)\n\tlocal twice = number_in * 2\n\treturn number_in + twice\nend\nlocal r = double(4)\n"
		local document = open(client, "main.nlua", text)

		for _, pattern in ipairs{"double(|number_in", "twice = |number_in", "return |number_in"} do
			local params = at(document, pattern)
			params.newName = "amount"
			local result = client:Request("textDocument/rename", params)
			assert(
				A.ApplyEdits(text, result.changes[document.uri]) == "local function double(amount: number)\n\tlocal twice = amount * 2\n\treturn amount + twice\nend\nlocal r = double(4)\n",
				"the rename of a parameter from " .. pattern .. " is not all of it"
			)
			params.newName = nil
			params.context = {includeDeclaration = true}
			local references = client:Request("textDocument/references", params)
			assert(#references == 3, "three places are expected from " .. pattern .. ": " .. json_of(references))
			local highlights = client:Request("textDocument/documentHighlight", params)
			assert(#highlights == 3, "three highlights are expected from " .. pattern .. ": " .. json_of(highlights))
		end
	end)
end)

test("the symbols of a document are the things it makes, and the ones in functions are in them", function()
	session(function(client)
		local text = "local top = 1\nlocal function outer()\n\tlocal function inner()\n\t\treturn 1\n\tend\n\treturn inner\nend\nlocal t = {a = 1}\n"
		local document = open(client, "main.nlua", text)
		local result, err = client:Request("textDocument/documentSymbol", {textDocument = {uri = document.uri}})
		assert(not err, json_of(err))
		assert(#result > 0, "no symbols")
		local names = {}

		local function collect(symbols)
			for _, symbol in ipairs(symbols) do
				A.DocumentSymbol(symbol)
				names[symbol.name] = symbol
				collect(symbol.children or {})
			end
		end

		collect(result)

		for _, name in ipairs{"top", "outer", "t"} do
			assert(names[name], "no symbol for " .. name .. ": " .. json_of(result))
		end

		-- the function is from the line it starts on to the line where it ends
		assert(names.outer.range.start.line == 1 and names.outer.range["end"].line >= 6, "the range of outer is not the function: " .. json_of(names.outer.range))
	end)
end)

test("highlights are the places of the variable under the cursor", function()
	session(function(client)
		local text = "local count = 1\ncount = count + 1\nlocal other = count\n"
		local document = open(client, "main.nlua", text)
		local result, err = client:Request("textDocument/documentHighlight", at(document, "= |count + 1"))
		assert(not err, json_of(err))
		assert(#result == 4, "four places are expected: " .. json_of(result))

		for _, highlight in ipairs(result) do
			A.Range(highlight.range)
			assert(A.TextOfRange(text, highlight.range) == "count")
		end
	end)
end)

test("signature help tells the parameter that is being written", function()
	session(function(client)
		local text = "local function add(first: number, second: string)\n\treturn first\nend\nadd(1, \"a\")\n"
		local document = open(client, "main.nlua", text)
		local result, err = client:Request("textDocument/signatureHelp", at(document, "add(|1"))
		assert(not err, json_of(err))
		assert(result and result.signatures and #result.signatures > 0, "no signature: " .. json_of(result))
		assert(result.signatures[1].label:find("number", 1, true), "the signature is not of add: " .. json_of(result.signatures[1]))
		assert(result.activeParameter == 0, "the first parameter is not the active one: " .. json_of(result.activeParameter))
		local result, err = client:Request("textDocument/signatureHelp", at(document, "add(1, |\"a\""))
		assert(not err, json_of(err))
		assert(result.activeParameter == 1, "the second parameter is not the active one after the comma: " .. json_of(result.activeParameter))
	end)
end)

test("inlay hints are in the range that is asked for", function()
	session(function(client)
		local text = "local a = 1\nlocal t = {x = 1}\nlocal function f(n: number) return n end\nlocal r = f(2)\n"
		local document = open(client, "main.nlua", text)
		local result, err = client:Request("textDocument/inlayHint", {
			textDocument = {uri = document.uri},
			range = {start = {line = 3, character = 0}, ["end"] = {line = 4, character = 0}},
		})
		assert(not err, json_of(err))

		for _, hint in ipairs(result) do
			A.Position(hint.position)
			assert(hint.position.line >= 3 and hint.position.line < 4, "a hint is outside of the range: " .. json_of(hint))
			assert(type(hint.label) == "string" or type(hint.label) == "table")
		end
	end)
end)

-- the semantic tokens as they are given are the places of the text that they are of, in the numbers that an
-- editor reads: the line and the column as the difference to the token before, the length and the type
local function decode_tokens(data, text, legend)
	assert(#data % 5 == 0, "the numbers of the tokens are not a multiple of 5: " .. #data)
	local tokens = {}
	local line, character = 0, 0

	for i = 1, #data, 5 do
		local delta_line, delta_character, length, type_index, modifiers = data[i], data[i + 1], data[i + 2], data[i + 3], data[i + 4]
		assert(delta_line >= 0 and delta_character >= 0 and length > 0, "a number of a token is not valid at " .. i)

		if delta_line > 0 then
			line = line + delta_line
			character = delta_character
		else
			character = character + delta_character
		end

		local type_name = legend.tokenTypes[type_index + 1]
		assert(type_name, "the type " .. type_index .. " is not in the legend")
		local range = {start = {line = line, character = character}, ["end"] = {line = line, character = character + length}}
		table.insert(tokens, {range = range, type = type_name, text = A.TextOfRange(text, range), modifiers = modifiers})
	end

	return tokens
end

test("semantic tokens are the words of the text, also after characters that are more than a byte", function()
	session(function(client)
		local text = "local s = \"日本😀\" local function foo(x: number)\n\treturn x\nend\n-- a comment\nfoo(1)\n"
		local document = open(client, "main.nlua", text)
		local legend = client.initialize_result.capabilities.semanticTokensProvider.legend
		local result, err = client:Request("textDocument/semanticTokens/full", {textDocument = {uri = document.uri}})
		assert(not err, json_of(err))
		assert(type(result.resultId) == "string", "no resultId: " .. json_of(result))
		local tokens = decode_tokens(result.data, text, legend)
		local by_text = {}

		for _, token in ipairs(tokens) do
			by_text[token.text] = by_text[token.text] or token
		end

		for _, word in ipairs{"local", "function", "return", "end", "foo", "\"日本😀\"", "-- a comment"} do
			assert(by_text[word], "no token for " .. word .. ", the tokens are: " .. json_of(tokens):sub(1, 600))
		end

		assert(by_text["local"].type == "keyword")
		assert(by_text["-- a comment"].type == "comment")
		assert(by_text["\"日本😀\""].type == "string")
	end)
end)

test("a delta of the semantic tokens is the edit that makes the old ones the new ones", function()
	session(function(client)
		local text = "local a = 1\nlocal function foo(x: number)\n\treturn x + a\nend\n"
		local document = open(client, "main.nlua", text)
		local first = client:Request("textDocument/semanticTokens/full", {textDocument = {uri = document.uri}})
		assert(first.resultId)
		-- the same text again is no edit
		local same = client:Request(
			"textDocument/semanticTokens/full/delta",
			{textDocument = {uri = document.uri}, previousResultId = first.resultId}
		)
		assert(same.edits and #same.edits == 0, "an edit for text that is the same: " .. json_of(same))
		-- a new line in the middle of the text, and a new function
		local new_text = "local a = 1\nlocal b = 2\nlocal function foo(x: number)\n\treturn x + a + b\nend\nfoo(1)\n"
		client:Type(document, new_text)
		local expected = client:Request("textDocument/semanticTokens/full", {textDocument = {uri = document.uri}})
		-- the editor has the first tokens, and asks what changed from them
		client:Change(document, text)
		client:Type(document, new_text)
		local delta = client:Request(
			"textDocument/semanticTokens/full/delta",
			{textDocument = {uri = document.uri}, previousResultId = first.resultId}
		)
		assert(not delta.data, "the delta is whole tokens and not edits")
		assert(delta.edits, "no edits: " .. json_of(delta))
		local data = {}

		for i, number in ipairs(first.data) do
			data[i] = number
		end

		-- from the last, so the places of the others are the same
		table.sort(delta.edits, function(a, b)
			return a.start > b.start
		end)

		for _, edit in ipairs(delta.edits) do
			for _ = 1, edit.deleteCount do
				table.remove(data, edit.start + 1)
			end

			for i, number in ipairs(edit.data or {}) do
				table.insert(data, edit.start + i, number)
			end
		end

		assert(
			table.concat(data, ",") == table.concat(expected.data, ","),
			"the old tokens with the edits are not the new tokens"
		)
	end)
end)

test("formatting is the edit that makes the text the formatted text, and is nothing for text that is", function()
	session(function(client)
		local text = "local   a=1\nlocal b =   2\nif a then\nprint(1)\nend\n"
		local document = open(client, "main.nlua", text)
		local edits, err = client:Request(
			"textDocument/formatting",
			{textDocument = {uri = document.uri}, options = {tabSize = 4, insertSpaces = true}}
		)
		assert(not err, json_of(err))

		for _, edit in ipairs(edits) do
			A.TextEdit(edit)
		end

		local formatted = A.ApplyEdits(text, edits)
		assert(formatted ~= text, "the text was not changed")
		assert(formatted:find("local a = 1\n", 1, true), "the text is not formatted:\n" .. formatted)
		assert(formatted:find("local b = 2", 1, true), "the text is not formatted:\n" .. formatted)
		-- the same code, so it is a function that calls print
		assert(formatted:find("print(1)", 1, true))
		-- and it is done when it is formatted
		client:Type(document, formatted)
		local again = client:Request(
			"textDocument/formatting",
			{textDocument = {uri = document.uri}, options = {tabSize = 4, insertSpaces = true}}
		)
		assert(#again == 0 or A.ApplyEdits(formatted, again) == formatted, "formatted text is formatted again to:\n" .. A.ApplyEdits(formatted, again))
	end)
end)

test("the text is formatted the same by the server, by the format method and by the command line", function()
	session(function(client)
		local texts = {
			"local   a=1\nlocal b =   2\nif a then\nprint(1)\nend\n",
			"local function f(x:number,y: string):boolean\nreturn x>1 and y=='a'\nend\nlocal t={a=1,b={c=2},[3]=4}\nfor i=1,10 do print(i) end\n",
			"--[[#local type X = {a=number}]]\nlocal x: X = {a=1}\nlocal s = \"日本😀\" -- comment\nreturn x\n",
		}

		for i, text in ipairs(texts) do
			local name = "format" .. i .. ".nlua"
			local document = open(client, name, text)
			local edits = client:Request(
				"textDocument/formatting",
				{textDocument = {uri = document.uri}, options = {tabSize = 4, insertSpaces = true}}
			)
			local by_server = A.ApplyEdits(text, edits)
			local result, err = client:Request("nattlua/format", {textDocument = {uri = document.uri}, code = text})
			assert(not err, json_of(err))
			local by_method = b64.decode(result.code)
			-- the way the extension formats with a process of its own
			local command = process.Spawn(
				{arg and arg[-1] or "luajit", "nattlua.lua", "fmt", "-", "--stdin-path=" .. client.workspace.path .. "/" .. name},
				{}
			)
			command:Write(text)
			command:CloseInput()
			assert(command:Wait(20) == 0, "the formatter of the command line did not end well: " .. command.stdout)
			local by_command = command.stdout
			command:Kill()
			assert(by_server == by_method, "the server and the format method differ for text " .. i .. ":\n" .. by_server .. "\n~=\n" .. by_method)
			assert(by_server == by_command, "the server and the command line differ for text " .. i .. ":\n" .. by_server .. "\n~=\n" .. by_command)
		end
	end)
end)

test("text that can not be read is not formatted into something else", function()
	session(function(client)
		local text = "local a = = 1\nprint(a)\n"
		local document = open(client, "main.nlua", text)
		local edits, err = client:Request(
			"textDocument/formatting",
			{textDocument = {uri = document.uri}, options = {tabSize = 4, insertSpaces = true}}
		)
		assert(not err, json_of(err))
		assert(A.ApplyEdits(text, edits or {}) == text, "text with a syntax error was changed to:\n" .. A.ApplyEdits(text, edits))
	end)
end)

test("text with syntax errors that is saved is not formatted and is not an error of the server", function()
	session(function(client)
		local text = "local a = = 1\nlocal funcextra."
		local document = open(client, "main.nlua", "local a = 1\nlocal function f() end\n")
		client:Change(document, text)
		document.text = text
		-- the editor writes the file and tells the server that it did
		client.workspace:Write("main.nlua", text)
		client:Notify("textDocument/didSave", {textDocument = {uri = document.uri}})
		client:Settle()
		local edits, err = client:Request(
			"textDocument/formatting",
			{textDocument = {uri = document.uri}, options = {tabSize = 4, insertSpaces = true}}
		)
		assert(not err, "formatting text with syntax errors is an error: " .. json_of(err))
		assert(A.ApplyEdits(text, edits or {}) == text, "text with syntax errors was changed")
	end)
end)

local RENAME_TEXT = "local M = {}\nfunction M:go() return self end\nlocal count = 1 + 2\nlocal s = \"text\"\nprint(count, table.insert, M.go, undefined_thing)\nlocal t = {[\"k\"] = 1}\nreturn t.k\n\n\nlocal x = 1\nlocal u = {[\"written\"] = 1}\n"

test("the blocks, tables and comments that are over more than one line can be folded", function()
	session(function(client)
		local text = "-- a\n-- b\nlocal function f(a)\n\tif a then\n\t\treturn {\n\t\t\tx = 1,\n\t\t}\n\tend\nend\nlocal one = function() return 1 end\n"
		local document = open(client, "main.nlua", text)
		assert(client.initialize_result.capabilities.foldingRangeProvider == true)
		local ranges, err = client:Request("textDocument/foldingRange", {textDocument = {uri = document.uri}})
		assert(not err, json_of(err))
		local list = {}

		for _, range in ipairs(ranges) do
			assert(type(range.startLine) == "number" and type(range.endLine) == "number", json_of(range))
			assert(range.startLine < range.endLine, "a range that is not over more than one line: " .. json_of(range))
			assert(range.kind == nil or range.kind == "comment", json_of(range))
			list[#list + 1] = range.startLine .. "-" .. range.endLine .. (range.kind and (" " .. range.kind) or "")
		end

		-- the lines are 0 based: the comment, the function, the if and the table, and not the one that is on a line
		assert(table.concat(list, ", ") == "0-1 comment, 2-7, 3-6, 4-5", table.concat(list, ", "))
		-- the text of the document that is changed is what is folded
		local changed = client:Type(document, text .. "do\n\tlocal a = 1\n\tlocal b = 2\nend\n")
		ranges = client:Request("textDocument/foldingRange", {textDocument = {uri = document.uri}})
		assert(ranges[#ranges].startLine == 10 and ranges[#ranges].endLine == 12, json_of(ranges))
	end)
end)

test("the editor is asked what can be renamed, and told what the name is", function()
	session(function(client)
		local document = open(client, "main.nlua", RENAME_TEXT)
		assert(client.initialize_result.capabilities.renameProvider.prepareProvider == true)

		local function prepare(pattern)
			return client:Request(
				"textDocument/prepareRename",
				{textDocument = {uri = document.uri}, position = A.PositionOf(RENAME_TEXT, pattern)}
			)
		end

		-- a variable, with the caret in the name and at the end of it
		for _, pattern in ipairs{"print(co|unt,", "print(|count,", "print(count|,"} do
			local result, err = prepare(pattern)
			assert(not err, pattern .. ": " .. json_of(err))
			assert(result.placeholder == "count", json_of(result))
			assert(A.TextOfRange(RENAME_TEXT, result.range) == "count", json_of(result))
		end

		-- a field, and a string that is the key of one is the text inside the quotes
		local field = assert(prepare("M.|go,"))
		assert(field.placeholder == "go" and A.TextOfRange(RENAME_TEXT, field.range) == "go", json_of(field))
		local key = assert(prepare("{[\"|k\"]"))
		assert(key.placeholder == "k" and A.TextOfRange(RENAME_TEXT, key.range) == "k", json_of(key))

		-- what is not a name that can be renamed is told why
		for _, refused in ipairs{
			{"|local count", "keyword"},
			{"return |self end", "can't be renamed"},
			{"= |1 + 2", "no name"},
			{"= \"|text\"", "no name"},
			{"1 |+ 2", "no name"},
			{"|print(count", "defined by the language"},
			{"table.|insert", "defined by the language"},
			{"|undefined_thing", "not a variable or a field that is declared"},
			{"t.k\n|\n\nlocal x", "no name"},
		} do
			local result, err = prepare(refused[1])
			assert(result == nil and err and err.code == -32600, refused[1] .. ": " .. json_of(result) .. json_of(err))
			assert(err.message:find(refused[2], 1, true), refused[1] .. ": " .. err.message)
		end
	end)
end)

test("what can not be renamed is not renamed by an editor that does not ask, and a name is a name", function()
	session(function(client)
		local document = open(client, "main.nlua", RENAME_TEXT)

		local function rename(pattern, new_name)
			return client:Request(
				"textDocument/rename",
				{textDocument = {uri = document.uri}, position = A.PositionOf(RENAME_TEXT, pattern), newName = new_name}
			)
		end

		-- the changes that were made of a keyword, or of what the language declares, broke the code
		for _, pattern in ipairs{"|local count", "return |self end", "|print(count", "table.|insert", "|undefined_thing"} do
			local result, err = rename(pattern, "other")
			assert(result == nil and err and err.code == -32600, pattern .. ": " .. json_of(result) .. json_of(err))
		end

		-- what it is renamed to is a name
		for _, bad in ipairs{"", "1x", "has space", "a-b", "end", "local", "nil"} do
			local result, err = rename("print(|count,", bad)
			assert(result == nil and err and err.code == -32602, "'" .. bad .. "': " .. json_of(result) .. json_of(err))
		end

		-- a key that is only written as a string can be any text, as long as it can be written as one
		local ok, err = rename("{[\"|written\"]", "has space")
		assert(not err, json_of(err))
		assert(ok.changes[document.uri][1].newText == "has space")
		local result, bad = rename("{[\"|written\"]", "a\"b")
		assert(result == nil and bad and bad.code == -32602, json_of(bad))
		-- but a field that is written as a name somewhere is one
		result, bad = rename("return t.|k", "has space")
		assert(result == nil and bad and bad.code == -32602, json_of(bad))
		-- and what is a name is renamed
		local renamed = assert(rename("print(|count,", "total"))
		assert(#renamed.changes[document.uri] == 2, json_of(renamed))
	end)
end)

test("requests for text with nothing in it, and for places that are not in it, are answered", function()
	session(function(client)
		local document = open(client, "main.nlua", "local a = 1\nprint(a)\n")
		client:Type(document, "")

		for _, request in ipairs{
			{"textDocument/hover", {position = {line = 3, character = 4}}},
			{"textDocument/definition", {position = {line = 0, character = 0}}},
			{"textDocument/references", {position = {line = 2, character = 2}, context = {includeDeclaration = true}}},
			{"textDocument/documentHighlight", {position = {line = 1, character = 1}}},
			{"textDocument/completion", {position = {line = 0, character = 0}}},
			{"textDocument/signatureHelp", {position = {line = 0, character = 0}}},
			{"textDocument/documentSymbol", {}},
			{"textDocument/inlayHint", {range = {start = {line = 0, character = 0}, ["end"] = {line = 5, character = 0}}}},
		} do
			local params = request[2]
			params.textDocument = {uri = document.uri}
			local _, err = client:Request(request[1], params)
			assert(not err, request[1] .. " of text with nothing in it is an error: " .. json_of(err))
		end

		-- there is nothing to rename, which is what the answer says and not that the server failed
		for _, method in ipairs{"textDocument/rename", "textDocument/prepareRename"} do
			local _, err = client:Request(
				method,
				{textDocument = {uri = document.uri}, position = {line = 0, character = 0}, newName = "x"}
			)
			assert(err and err.code == -32600 and err.message:find("no name", 1, true), method .. ": " .. json_of(err))
		end
	end)
end)

test("the symbols of text with a type that is not written yet are the ones that can be read", function()
	session(function(client)
		local text = "local type Point = {x = number, y = number}\nlocal p:"
		local document = open(client, "main.nlua", text)
		local result, err = client:Request("textDocument/documentSymbol", {textDocument = {uri = document.uri}})
		assert(not err, "the symbols of text with a type that is not written yet is an error: " .. json_of(err))

		for _, symbol in ipairs(result) do
			A.DocumentSymbol(symbol)
		end
	end)
end)

test("references of what is built in are places that exist, or nothing", function()
	session(function(client)
		local text = "print(1)\nlocal s = tostring(2)\nprint(s)\n"
		local document = open(client, "main.nlua", text)

		for _, pattern in ipairs{"|print(1)", "= |tostring", "string.|format"} do
			local params = {
				textDocument = {uri = document.uri},
				position = A.PositionOf(text .. "string.format\n", pattern),
				context = {includeDeclaration = true},
			}
			local result, err = client:Request("textDocument/references", params)
			assert(not err, "references of " .. pattern .. " is an error: " .. json_of(err))

			for _, location in ipairs(result) do
				A.Location(location)
			end
		end
	end)
end)

test("the code action removes what is not used, from the diagnostics that say it is not", function()
	session(function(client)
		client:Notify("workspace/didChangeConfiguration", {settings = {nattlua = {removeUnusedOnSave = true}}})
		local text = "local function f()\n\tlocal unused = 1\n\treturn 2\nend\nprint(f())\n"
		local document = open(client, "main.nlua", text)
		local unused

		for _, diagnostic in ipairs(document.diagnostics) do
			if diagnostic.message:find("is never used", 1, true) then unused = diagnostic end
		end

		assert(unused, "no diagnostic for what is not used: " .. json_of(document.diagnostics))
		local actions, err = client:Request(
			"textDocument/codeAction",
			{
				textDocument = {uri = document.uri},
				range = unused.range,
				context = {diagnostics = {unused}},
			}
		)
		assert(not err, json_of(err))
		assert(#actions > 0, "no actions for a variable that is not used")
		local action = actions[1]
		assert(type(action.title) == "string" and type(action.kind) == "string", json_of(action))
		local edits = action.edit.changes[document.uri]

		for _, edit in ipairs(edits) do
			A.TextEdit(edit)
		end

		local result = A.ApplyEdits(text, edits)
		assert(not result:find("unused", 1, true), "what is not used is still in the text:\n" .. result)
		assert(result:find("return 2", 1, true), "what is used is not in the text:\n" .. result)
	end)
end)

test("untyped parameters get the types their body uses them as from a source action and from quick fixes", function()
	session(function(client)
		local text = "local function f(num, name)\n\treturn math.floor(num + 5), name:upper()\nend\n"
		local document = open(client, "main.lua", text)
		local actions, err = client:Request(
			"textDocument/codeAction",
			{
				textDocument = {uri = document.uri},
				range = {start = {line = 0, character = 0}, ["end"] = {line = 0, character = 0}},
				context = {diagnostics = {}, only = {"source.inferParameterTypes"}, triggerKind = 1},
			}
		)
		assert(not err, json_of(err))
		assert(#actions == 1, json_of(actions))
		local edits = actions[1].edit.changes[document.uri]

		for _, edit in ipairs(edits) do
			A.TextEdit(edit)
		end

		equal(
			A.ApplyEdits(text, edits),
			"local function f(num--[[#: number]], name--[[#: string]])\n\treturn math.floor(num + 5), name:upper()\nend\n"
		)
		local untyped

		for _, diagnostic in ipairs(document.diagnostics) do
			if diagnostic.message == "argument is untyped" and diagnostic.range.start.character == 17 then
				untyped = diagnostic
			end
		end

		assert(untyped, "no warning of the untyped parameter: " .. json_of(document.diagnostics))
		local actions, err = client:Request(
			"textDocument/codeAction",
			{
				textDocument = {uri = document.uri},
				range = untyped.range,
				context = {diagnostics = {untyped}, triggerKind = 2},
			}
		)
		assert(not err, json_of(err))
		assert(#actions == 1 and actions[1].kind == "quickfix", json_of(actions))
		equal(actions[1].title, "Annotate num as number")
		equal(
			A.ApplyEdits(text, actions[1].edit.changes[document.uri]),
			"local function f(num--[[#: number]], name)\n\treturn math.floor(num + 5), name:upper()\nend\n"
		)
	end)
end)

local function labels_of(result)
	local labels = {}

	for _, item in ipairs(result.items) do
		A.CompletionItem(item)
		labels[item.label] = item
	end

	return labels
end

test("completion after a . gives the keys of what is before it", function()
	session(function(client)
		local text = "local t = {name = \"x\", count = 1, run = function() end}\nlocal v = t.na\n"
		local document = open(client, "main.nlua", text)
		local result, err = client:Request("textDocument/completion", at(document, "t.na|"))
		assert(not err, json_of(err))
		assert(result.isIncomplete == false)
		local labels = labels_of(result)

		for _, key in ipairs{"name", "count", "run"} do
			assert(labels[key], "no " .. key .. " in the items: " .. json_of(result.items):sub(1, 400))
		end

		assert(not labels.print, "what is not a key of the table is in the items")
		assert(labels.run.kind == 3 or labels.run.kind == 2, "the function is not a function: " .. json_of(labels.run))
		-- right after the dot, before anything is written
		local result = client:Request("textDocument/completion", at(document, "t.|na"))
		local labels = labels_of(result)
		assert(labels.name and labels.count, "no keys right after the dot: " .. json_of(result.items):sub(1, 300))
	end)
end)

test("completion after a . works in text that can not be read, from what was read before", function()
	session(function(client)
		local before = "local t = {name = \"x\", count = 1}\nprint(t)\n"
		local document = open(client, "main.nlua", before)
		-- the person types t. on a new line, which is not a statement
		local after = "local t = {name = \"x\", count = 1}\nprint(t)\nt."
		client:Change(document, after)
		local result, err = client:Request("textDocument/completion", {
			textDocument = {uri = document.uri},
			position = {line = 2, character = 2},
			context = {triggerKind = 2, triggerCharacter = "."},
		})
		assert(not err, json_of(err))
		local labels = labels_of(result)
		assert(labels.name and labels.count, "no keys of t while it is being written: " .. json_of(result.items):sub(1, 300))
	end)
end)

test("completion after a : gives the methods of a string, and after a . the functions of the library", function()
	session(function(client)
		local document = open(client, "main.nlua", "local s = \"abc\"\nprint(s)\n")
		-- the person writes on the lines after, which is text that can not be read
		local text = "local s = \"abc\"\nprint(s)\nlocal a = s:\nlocal b = string.\n"
		client:Change(document, text)
		document.text = text
		local result = client:Request("textDocument/completion", at(document, "s:|"))
		local labels = labels_of(result)
		assert(labels.format and labels.rep and labels.sub, "no methods of a string: " .. json_of(result.items):sub(1, 300))
		local result = client:Request("textDocument/completion", at(document, "string.|"))
		local labels = labels_of(result)
		assert(labels.format and labels.rep and labels.sub, "no functions of the string library: " .. json_of(result.items):sub(1, 300))
	end)
end)

test("completion of a name gives what is in the scope, the globals and the keywords", function()
	session(function(client)
		local text = "local alpha_value = 1\nlocal function beta_function() end\nlocal v = alph\n"
		local document = open(client, "main.nlua", text)
		local result, err = client:Request("textDocument/completion", at(document, "= alph|"))
		assert(not err, json_of(err))
		local labels = labels_of(result)

		for _, name in ipairs{"alpha_value", "beta_function", "print", "string", "local", "function"} do
			assert(labels[name], "no " .. name .. " in the items")
		end
	end)
end)

test("completion is where the cursor is when the line has characters of more than a byte", function()
	session(function(client)
		local text = "local t = {name = 1, count = 2}\nlocal s = \"日本😀\" .. t.na\n"
		local document = open(client, "main.nlua", text)
		local result, err = client:Request("textDocument/completion", at(document, "t.na|"))
		assert(not err, json_of(err))
		local labels = labels_of(result)
		assert(labels.name and labels.count, "no keys after characters that are more than a byte: " .. json_of(result.items):sub(1, 300))
	end)
end)

test("the server does not keep the semantic tokens of every change of a document that is typed in", function()
	session(function(client)
		local function text_of(count)
			local lines = {}

			for i = 1, count do
				lines[i] = "local value_" .. i .. " = " .. i
			end

			return table.concat(lines, "\n") .. "\n"
		end

		local document = open(client, "main.nlua", text_of(1))
		local first = client:Request("textDocument/semanticTokens/full", {textDocument = {uri = document.uri}})
		assert(first and first.resultId, "no tokens")
		local previous = first

		-- a person types a line at a time, and the editor asks for the tokens after each
		for count = 2, 8 do
			previous = client:Type(document, text_of(count))
			assert(previous and previous.resultId, "no tokens for the change " .. count)
			assert(previous.resultId ~= first.resultId, "the tokens did not change with the text")
		end

		-- the tokens that the editor has are the last ones, so the change from them is edits
		local from_last = client:Request(
			"textDocument/semanticTokens/full/delta",
			{textDocument = {uri = document.uri}, previousResultId = previous.resultId}
		)
		assert(from_last.edits and #from_last.edits == 0, "no edits from the last tokens: " .. json_of(from_last):sub(1, 200))
		-- the first tokens are not kept, so there is not a change from them, and the tokens are given whole
		local from_first = client:Request(
			"textDocument/semanticTokens/full/delta",
			{textDocument = {uri = document.uri}, previousResultId = first.resultId}
		)
		assert(
			from_first.data and not from_first.edits,
			"the first tokens of a document that was changed 7 times are kept: " .. json_of(from_first):sub(1, 200)
		)
	end)
end)

test("a hover of a cdata says what it is of, which a type function of the cdata says", function()
	session(function(client)
		local document = open(client, "main.nlua", "local ffi = require(\"ffi\")\nlocal buf = ffi.new(\"uint8_t[4]\")\nlocal x = buf\n")
		local hover = client:Request("textDocument/hover", at(document, "local |x = buf"))
		assert(hover and hover.contents, "no hover")
		assert(hover.contents.value:find("cdata<", nil, true), hover.contents.value)
	end)
end)

test("completion of a cdata gives the fields of its struct and what its metatype has", function()
	session(function(client)
		local text = table.concat({
			"local ffi = require(\"ffi\")",
			"local META = {}",
			"META.__index = META",
			"function META.Length(v: any) return 1 end",
			"local Point = ffi.metatype(\"struct { double x, y; }\", META)",
			"local p = Point(1, 2)",
			"local n = p.x",
			"",
		}, "\n")
		local document = open(client, "main.nlua", text)
		local result = client:Request("textDocument/completion", at(document, "p.|x"))
		local labels = labels_of(result)

		for _, key in ipairs{"x", "y", "Length"} do
			assert(labels[key], "no " .. key .. " in the items: " .. json_of(result.items):sub(1, 400))
		end

		assert(not labels.T and not labels.__is_cdata_number, "the keys of how a cdata is modelled are in the items")
	end)
end)
