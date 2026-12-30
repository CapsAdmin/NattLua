-- a session like the one of an editor: a project of files that are opened and changed, with requests for
-- all of the features at places that are anywhere in the text, and cancels of requests, in an order that
-- is not planned. Whatever is asked, a request is answered once and never with an error of the server itself
local LSP = require("test.helpers.lsp_process")
local json = require("language_server.json")
local process_now = require("test.helpers.process").Now
local FILES = {
	["lib.nlua"] = "local lib = {}\nfunction lib.double(n: number): number\n\treturn n * 2\nend\nlib.value = 21\nreturn lib\n",
	["shapes.nlua"] = "local shapes = {}\nlocal Rect = {}\nRect.__index = Rect\nfunction Rect.New(w: number, h: number)\n\treturn setmetatable({w = w, h = h}, Rect)\nend\nfunction Rect:Area()\n\treturn self.w * self.h\nend\nshapes.Rect = Rect\nreturn shapes\n",
	["main.nlua"] = "local lib = import(\"./lib.nlua\")\nlocal shapes = import(\"./shapes.nlua\")\nlocal r = shapes.Rect.New(2, 3)\nlocal area = r:Area()\nlocal d = lib.double(area)\nlocal s = \"日本😀 ünï\" .. d\nprint(s, lib.value)\n",
	["broken.nlua"] = "local a = = 1\nlocal function f(\nprint(a\n",
	["types.nlua"] = "local type Point = {x = number, y = number}\nlocal p: Point = {x = 1, y = \"a\"}\nlocal function len(pt: Point): number\n\treturn pt.x + pt.y\nend\nreturn len(p)\n",
}
local NAMES = {"lib.nlua", "shapes.nlua", "main.nlua", "broken.nlua", "types.nlua"}
-- the same numbers for every run of a seed
local state = 0

local function random(n)
	state = (state * 1103515245 + 12345) % 2147483648
	return state % n + 1
end

local function pick(list)
	return list[random(#list)]
end

local function position_in(text)
	local lines = {}

	for line in (text .. "\n"):gmatch("(.-)\n") do
		table.insert(lines, line)
	end

	local line = random(#lines) - 1
	-- also a place that is after the end of the line, and a line that is after the end of the text
	local character = random(#(lines[line + 1] or "") + 4) - 1

	if random(25) == 1 then line = line + random(5) end

	return {line = line, character = character}
end

local function run_session(seed, steps)
	state = seed
	-- the seeds and the waits of a session are of a server that looks at changes when an editor would have it
	local client = LSP.New({env = {NATTLUA_LSP_TRACE_JOBS = "1"}, refresh_delay = 0.25}):Start()
	local ok, err = xpcall(function()
		for name, text in pairs(FILES) do
			client.workspace:Write(name, text)
		end

		client:Initialize({
			capabilities = {
				workspace = {semanticTokens = {refreshSupport = true}, inlayHint = {refreshSupport = true}},
			},
		})

		local documents = {}
		local texts = {}
		local start = process_now()
		local trace = os.getenv("SESSION_TRACE")

		local function log(...)
			if trace then io.stderr:write(string.format("%8.2f ", process_now() - start), table.concat({...}, " "), "\n") end
		end


		for _, name in ipairs(NAMES) do
			documents[name] = client:Open(name, FILES[name])
			texts[name] = FILES[name]
		end

		local shown = {}

		local function show_some()
			shown = {}

			for _, name in ipairs(NAMES) do
				if random(3) > 1 then table.insert(shown, documents[name]) end
			end

			local names = {}

			for _, document in ipairs(shown) do
				table.insert(names, document.name)
			end

			log("show", table.concat(names, ","))
			client:Show(table.unpack(shown))
		end

		show_some()
		local pending = {}
		local request_texts = {}
		local history = {}
		local sent = 0

		local function request(method, params)
			local id = client:RequestAsync(method, params)
			pending[id] = method
			request_texts[id] = texts[(params.textDocument.uri:match("[^/]+$"))]
			sent = sent + 1
			log("request", id, method, params.position and (params.position.line .. ":" .. params.position.character) or "", (params.textDocument.uri:match("[^/]+$")))
			return id
		end

		local text_edits = {
			function(text) return text .. "\nlocal extra = 1\n" end,
			function(text) return text:gsub("local", "local ", 1) end,
			function(text) return text:sub(1, math.max(#text - random(10), 0)) end,
			function(text) return "-- header\n" .. text end,
			function(text) return text .. "extra." end,
			function(text) return (text:gsub("number", "string", 1)) end,
			function(text) return text:sub(1, math.floor(#text / 2)) end,
			function(text) return text .. "\nlocal 日本 = \"😀\"\nreturn 日本." end,
			function(text) return (text:gsub("%)", "", 1)) end,
			function(text) return (text:gsub("end", "", 1)) end,
		}

		local request_kinds = {
			function(name, text)
				return request("textDocument/hover", {textDocument = {uri = documents[name].uri}, position = position_in(text)})
			end,
			function(name, text)
				return request("textDocument/definition", {textDocument = {uri = documents[name].uri}, position = position_in(text)})
			end,
			function(name, text)
				return request(
					"textDocument/references",
					{textDocument = {uri = documents[name].uri}, position = position_in(text), context = {includeDeclaration = random(2) == 1}}
				)
			end,
			function(name, text)
				return request("textDocument/completion", {textDocument = {uri = documents[name].uri}, position = position_in(text)})
			end,
			function(name, text)
				return request("textDocument/documentHighlight", {textDocument = {uri = documents[name].uri}, position = position_in(text)})
			end,
			function(name, text)
				return request("textDocument/signatureHelp", {textDocument = {uri = documents[name].uri}, position = position_in(text)})
			end,
			function(name, text)
				return request(
					"textDocument/rename",
					{textDocument = {uri = documents[name].uri}, position = position_in(text), newName = "renamed" .. random(9)}
				)
			end,
			function(name, text)
				return request("textDocument/documentSymbol", {textDocument = {uri = documents[name].uri}})
			end,
			function(name, text)
				return request("textDocument/semanticTokens/full", {textDocument = {uri = documents[name].uri}})
			end,
			function(name, text)
				return request(
					"textDocument/semanticTokens/full/delta",
					{textDocument = {uri = documents[name].uri}, previousResultId = tostring(random(6))}
				)
			end,
			function(name, text)
				local a, b = position_in(text), position_in(text)

				if a.line > b.line or (a.line == b.line and a.character > b.character) then a, b = b, a end

				return request("textDocument/inlayHint", {textDocument = {uri = documents[name].uri}, range = {start = a, ["end"] = b}})
			end,
			function(name, text)
				return request(
					"textDocument/codeAction",
					{
						textDocument = {uri = documents[name].uri},
						range = {start = position_in(text), ["end"] = position_in(text)},
						context = {diagnostics = {}},
					}
				)
			end,
			function(name, text)
				return request(
					"textDocument/formatting",
					{textDocument = {uri = documents[name].uri}, options = {tabSize = 4, insertSpaces = true}}
				)
			end,
		}

		for step = 1, steps do
			local name = pick(NAMES)
			local roll = random(100)

			if roll <= 55 then
				pick(request_kinds)(name, texts[name])
			elseif roll <= 70 then
				-- the person types
				local text = pick(text_edits)(texts[name])
				texts[name] = text
				log("change", name, #text)
				history[name] = history[name] or {}
				table.insert(history[name], text)
				log("text", name, (text:gsub("\n", "\\n")))
				client:Change(documents[name], text)
			elseif roll <= 78 then
				-- an editor cancels what it asked for and does not need any more
				local ids = {}

				for id in pairs(pending) do
					table.insert(ids, id)
				end

				if ids[1] then client:Notify("$/cancelRequest", {id = pick(ids)}) end
			elseif roll <= 86 then
				show_some()
			elseif roll <= 90 then
				log("save", name)
				-- the editor writes the file before it says that it did
				client.workspace:Write(name, texts[name])
				client:Notify("textDocument/didSave", {textDocument = {uri = documents[name].uri}})
			elseif roll <= 94 then
				-- closed and opened again, as a tab is
				log("reopen", name)
				client:Close(documents[name])
				texts[name] = FILES[name]
				documents[name] = client:Open(name, FILES[name])
			elseif roll <= 97 then
				log("pump")
				client:Pump(0.02)
			else
				log("wait 0.3")
				client:Wait(0.3)
			end
		end

		-- everything that was asked is answered, once
		local answered = {}
		local waited = 0

		while next(pending) and waited < (tonumber(os.getenv("SESSION_WAIT")) or 120) do
			client:Pump(0.1)
			waited = waited + 0.1

			for id in pairs(pending) do
				local response = client:WaitForResponse(id, 0)

				if response then
					answered[id] = response
					pending[id] = nil
				end
			end
		end

		if next(pending) then
			client.process:Pump(0.5)
			local tail = client.process.stdout:sub(-1500)
			io.stderr:write("what the server worked on last:\n", tail, "\n")
		end

		assert(not next(pending), "requests were never answered: " .. (function()
			local list = {}

			for id, method in pairs(pending) do
				table.insert(list, id .. " " .. method)
			end

			return table.concat(list, ", ")
		end)())
		local counts = {}

		for _, message in ipairs(client.inbox) do
			if message.id ~= nil and message.method == nil then
				counts[message.id] = (counts[message.id] or 0) + 1
			end
		end

		for id, count in pairs(counts) do
			assert(count == 1, "the request " .. tostring(id) .. " was answered " .. count .. " times")
		end

		-- the errors that a request is answered with when the server itself fails, and not when it is cancelled, when
		-- the text was changed since, or when
		-- what is asked can not be done and the answer says why (a rename of what is not a name)
		local failures = {}

		for id, response in pairs(answered) do
			local method = client.requests_sent[id]
			local refused = (response.error and (response.error.code == -32600 or response.error.code == -32602)) and
				(
					method == "textDocument/rename" or
					method == "textDocument/prepareRename"
				)

			if
				response.error and
				response.error.code ~= -32800 and
				response.error.code ~= -32801 and
				not refused
			then
				local summary = client.requests_sent[id] .. ": " .. (response.error.message:match("^[^\n]*"))
				failures[summary] = response.error.message:sub(1, 900) .. "\nthe text it was asked for:\n" .. (request_texts[id] or "?")
			end
		end

		if next(failures) then
			local list = {}

			for summary, detail in pairs(failures) do
				table.insert(list, summary .. "\n" .. detail)
			end

			table.sort(list)
			if os.getenv("SESSION_HISTORY") then
				for name, texts_of in pairs(history) do
					io.stderr:write("== ", name, "\n")

					for i, text in ipairs(texts_of) do
						io.stderr:write("-- change ", i, "\n", text, "\n")
					end
				end
			end

			error("errors of the server itself:\n" .. table.concat(list, "\n---\n"), 0)
		end

		if os.getenv("SESSION_DEBUG") then
			local handle = io.popen("ps -o rss= -p " .. client.process.pid)
			print("server memory MB", math.floor(tonumber(handle:read("*a")) / 1024))
			handle:close()

			local errors, methods = {}, {}

			for id, response in pairs(answered) do
				local method = client.requests_sent[id]
				methods[method] = (methods[method] or 0) + 1

				if response.error then errors[response.error.code] = (errors[response.error.code] or 0) + 1 end
			end

			print("sent", sent, "answered", (function() local n = 0 for _ in pairs(answered) do n = n + 1 end return n end)())

			for code, count in pairs(errors) do
				print("error", code, count)
			end

			for method, count in pairs(methods) do
				print("method", method, count)
			end
		end

		assert(#client.protocol_errors == 0, "the server broke the protocol: " .. table.concat(client.protocol_errors, "\n"))
		assert(client:Stop() == 0, "the server did not end well")
	end, debug.traceback)
	client:Kill()

	if not ok then error(err, 0) end
end

test("sessions of requests and changes at all kinds of places are answered, never with an error of the server", function()
	-- the seeds that found something are kept, the others are for the first one to find something new
	local seeds = {20240601, 2, 5, 9, 40, 51, 117, 152, 163}

	if os.getenv("SESSION_SEEDS") then
		seeds = {}

		for seed in os.getenv("SESSION_SEEDS"):gmatch("%d+") do
			table.insert(seeds, tonumber(seed))
		end
	end

	for _, seed in ipairs(seeds) do
		local ok, err = pcall(run_session, seed, tonumber(os.getenv("SESSION_STEPS")) or 260)

		if not ok then error("the session of the seed " .. seed .. " failed: " .. tostring(err), 0) end
	end
end)
