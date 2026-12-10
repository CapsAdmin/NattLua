-- a language server that is a process of its own, which is spoken to the way an editor speaks to it: json
-- with a Content-Length header over its stdin, and what it says is read from its stderr (stdout is for
-- what it prints). Nothing here calls the server in the process of the test
local json = require("language_server.json")
local process = require("test.helpers.process")
local META = {}
META.__index = META
local DEFAULT_TIMEOUT = 15
-- how long after the last change the server looks at a document, shorter than in an editor (0.25) so that
-- the tests do not wait long for it
local DEFAULT_REFRESH_DELAY = 0.05
-- the time the server has after the refresh delay to look at the small documents of the tests and to say
-- what it has to say about them
local SETTLE_MARGIN = 0.15

-- a directory to have the files of a workspace in, which is removed when the tests are done
local function make_workspace()
	local handle = assert(io.popen("mktemp -d /tmp/nattlua_lsp_e2e_XXXXXX"))
	local dir = handle:read("*l")
	handle:close()
	assert(dir and dir:find("^/tmp/nattlua_lsp_e2e_"), "could not make a directory")
	local workspace = {path = dir}

	function workspace:Write(name, text)
		local path = self.path .. "/" .. name
		local parent = path:match("^(.*)/[^/]*$")
		os.execute("mkdir -p '" .. parent .. "'")
		local f = assert(io.open(path, "wb"))
		f:write(text)
		f:close()
		return path
	end

	function workspace:Read(name)
		local f = io.open(self.path .. "/" .. name, "rb")

		if not f then return nil end

		local text = f:read("*a")
		f:close()
		return text
	end

	function workspace:Uri(name)
		return "file://" .. self.path .. "/" .. name
	end

	function workspace:Cleanup()
		-- never anything but what this made
		if self.path:find("^/tmp/nattlua_lsp_e2e_[%w]+$") then
			os.execute("rm -rf '" .. self.path .. "'")
		end
	end

	return workspace
end

function META.New(options)
	options = options or {}
	local self = setmetatable({}, META)
	self.workspace = options.workspace or make_workspace()
	self.owns_workspace = not options.workspace
	self.timeout = options.timeout or DEFAULT_TIMEOUT
	self.refresh_delay = options.refresh_delay or DEFAULT_REFRESH_DELAY
	self.env = options.env or {}
	self.next_id = 0
	-- everything that was said by the server, in order
	self.inbox = {}
	-- what was said that is not json in a frame
	self.protocol_errors = {}
	self.buffer = ""
	self.requests_sent = {}
	return self
end

function META:Start()
	local env = {NATTLUA_LSP_NO_SESSION_LOG = "1", NATTLUA_LSP_REFRESH_DELAY = tostring(self.refresh_delay)}

	for k, v in pairs(self.env) do
		env[k] = v
	end

	local interpreter = arg and arg[-1] or "luajit"
	self.process = process.Spawn({interpreter, "nattlua.lua", "lsp"}, env)
	return self
end

function META:Frame(message)
	local body = json.encode(message)
	return "Content-Length: " .. #body .. "\r\n\r\n" .. body
end

function META:SendRaw(data)
	return self.process:Write(data)
end

function META:Send(message)
	return self:SendRaw(self:Frame(message))
end

local function protocol_error(self, what)
	table.insert(self.protocol_errors, what)
end

-- takes the messages that are complete out of what was read
function META:Parse()
	self.buffer = self.buffer .. self.process.stderr
	self.process.stderr = ""

	while true do
		if self.buffer == "" then return end

		local header_end = self.buffer:find("\r\n\r\n", 1, true)

		if not header_end then return end

		local header = self.buffer:sub(1, header_end - 1)
		local length

		for line in (header .. "\r\n"):gmatch("(.-)\r\n") do
			local name, value = line:match("^([%w%-]+): (.*)$")

			if not name then
				protocol_error(self, "header line is not a header: " .. line)
			elseif name:lower() == "content-length" then
				length = tonumber(value)
			elseif name:lower() ~= "content-type" then
				protocol_error(self, "header that is not known: " .. name)
			end
		end

		if not length then
			protocol_error(self, "no Content-Length in: " .. header)
			-- there is no way of knowing where the message ends
			self.buffer = ""

			return
		end

		local body_start = header_end + 4

		if #self.buffer < body_start + length - 1 then return end

		local body = self.buffer:sub(body_start, body_start + length - 1)
		self.buffer = self.buffer:sub(body_start + length)
		local ok, message = pcall(json.decode, body)

		if not ok or type(message) ~= "table" then
			protocol_error(self, "body is not json: " .. body:sub(1, 200))
		else
			if message.jsonrpc ~= "2.0" then
				protocol_error(self, "no jsonrpc 2.0 in: " .. body:sub(1, 200))
			end

			message.received_at = process.Now()
			table.insert(self.inbox, message)
		end
	end
end

-- reads for at most the time, returns true if there are new messages
function META:Pump(timeout)
	local before = #self.inbox
	self.process:Pump(timeout)
	self:Parse()
	return #self.inbox > before
end

-- lets the time go by for the time, reading what the server says
function META:Wait(seconds)
	local deadline = process.Now() + seconds

	while true do
		local left = deadline - process.Now()

		if left <= 0 then break end

		self:Pump(left)
	end
end

-- lets the server look at what was changed and say what it has to say about it, which is what a test waits
-- for when it looks at everything that was said, or for something that is not said
function META:Settle()
	self:Wait(self.refresh_delay + SETTLE_MARGIN)
end

-- a place in what was said by the server, to look from there
function META:Mark()
	self:Pump(0)
	return #self.inbox
end

-- waits for a message after the mark that the function is true for
function META:WaitFor(predicate, timeout, since)
	timeout = timeout or self.timeout
	local deadline = process.Now() + timeout
	local i = (since or 0) + 1

	while true do
		self:Pump(0)

		while i <= #self.inbox do
			local message = self.inbox[i]

			if predicate(message) then return message, i end

			i = i + 1
		end

		local left = deadline - process.Now()

		if left <= 0 then return nil end

		self:Pump(math.min(left, 0.05))
	end
end

function META:WaitForNotification(method, predicate, timeout, since)
	return self:WaitFor(function(message)
		return message.method == method and
			message.id == nil and
			(
				not predicate or
				predicate(message.params, message)
			)
	end, timeout, since)
end

-- the messages after the mark
function META:Messages(since, predicate)
	self:Pump(0)
	local found = {}

	for i = (since or 0) + 1, #self.inbox do
		if not predicate or predicate(self.inbox[i]) then
			table.insert(found, self.inbox[i])
		end
	end

	return found
end

function META:Notifications(method, since)
	return self:Messages(since, function(message)
		return message.method == method and message.id == nil
	end)
end

-- sends a request, waits for the response, returns its result and its error
function META:Request(method, params, timeout)
	self.next_id = self.next_id + 1
	local id = self.next_id
	local since = #self.inbox
	local sent = self:Send({jsonrpc = "2.0", id = id, method = method, params = params})
	self.requests_sent[id] = method

	if not sent then return nil, {message = "could not write to the server"} end

	local response = self:WaitFor(function(message)
		return message.id == id and message.method == nil
	end, timeout, since)

	if not response then
		return nil, {message = "no response to " .. method .. " in " .. (timeout or self.timeout) .. "s", timed_out = true}
	end

	return response.result, response.error, response
end

-- sends a request without waiting, returns the id
function META:RequestAsync(method, params)
	self.next_id = self.next_id + 1
	local id = self.next_id
	self:Send({jsonrpc = "2.0", id = id, method = method, params = params})
	self.requests_sent[id] = method
	return id
end

function META:WaitForResponse(id, timeout, since)
	return self:WaitFor(function(message)
		return message.id == id and message.method == nil
	end, timeout, since or 0)
end

function META:Notify(method, params)
	return self:Send({jsonrpc = "2.0", method = method, params = params})
end

-- what an editor does when it starts the server
function META:Initialize(extra)
	local params = {
		processId = 1,
		rootUri = self.workspace:Uri(""):gsub("/$", ""),
		workspaceFolders = {{uri = "file://" .. self.workspace.path, name = "workspace"}},
		capabilities = {},
	}

	for k, v in pairs(extra or {}) do
		params[k] = v
	end

	local result, err = self:Request("initialize", params)

	if not result then
		error("initialize failed: " .. (err and err.message or "?"), 2)
	end

	self:Notify("initialized", {})
	self.initialize_result = result
	return result
end

function META:Uri(name)
	return self.workspace:Uri(name)
end

-- opens a document, which is written to the workspace too unless it is told not to be
function META:Open(name, text, options)
	options = options or {}

	if options.write ~= false then self.workspace:Write(name, text) end

	local uri = self:Uri(name)
	local since = #self.inbox
	self:Notify(
		"textDocument/didOpen",
		{
			textDocument = {
				uri = uri,
				languageId = options.language or "nattlua",
				version = options.version or 1,
				text = text,
			},
		}
	)
	return {uri = uri, name = name, version = options.version or 1, text = text, since = since}
end

function META:Change(document, text)
	document.version = document.version + 1
	document.text = text
	document.since = #self.inbox
	self:Notify(
		"textDocument/didChange",
		{
			textDocument = {uri = document.uri, version = document.version},
			contentChanges = {{text = text}},
		}
	)
end

-- what an editor does when the text of a document is typed: it sends the change, and some time after it
-- asks for the semantic tokens of the document, which is when the server looks at the new text (it does
-- not before, to be fast for a person who is typing). Returns the tokens
function META:Type(document, text)
	self:Change(document, text)
	-- longer than the server waits to refresh
	self:Settle()
	return self:Request("textDocument/semanticTokens/full", {textDocument = {uri = document.uri}})
end

function META:Close(document)
	self:Notify("textDocument/didClose", {textDocument = {uri = document.uri}})
end

-- the diagnostics that were published for a document after the mark. Returns the diagnostics of the
-- first publish that the function is true for, they are published more than once
function META:WaitForDiagnostics(document, predicate, timeout)
	local message = self:WaitForNotification("textDocument/publishDiagnostics", function(params)
		return params.uri == document.uri and (not predicate or predicate(params.diagnostics))
	end, timeout, document.since)

	return message and message.params.diagnostics
end

-- tells the server that the document is visible, which is what the extension does for the editors that are
function META:Show(...)
	local uris = {}

	for i, document in ipairs{...} do
		uris[i] = document.uri
	end

	self:Notify("nattlua/visibleEditors", {uris = uris})
end

-- ends the server the way the protocol says. Returns the exit code, nil if it did not end
function META:Stop()
	if not self.process then return end

	if self.process:IsRunning() then
		local _, _, response = self:Request("shutdown", nil, 5)
		self:Notify("exit")
		self:Pump(0.1)
		local code = self.process:Wait(5)

		if code == nil then self.process:Kill() end

		self.exit_code = code
	end

	self.stdout = self.process.stdout
	self.process:Kill()
	self.process = nil

	if self.owns_workspace then self.workspace:Cleanup() end

	return self.exit_code
end

-- ends the server at once, and not by the protocol
function META:Kill()
	if self.process then
		self.process:Kill()
		self.stdout = self.process.stdout
		self.process = nil
	end

	if self.owns_workspace then self.workspace:Cleanup() end
end

META.MakeWorkspace = make_workspace
return META
