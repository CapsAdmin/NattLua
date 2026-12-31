-- Redirect print function to stderr for debug output
local ffi = require("ffi")
local lsp = require("language_server.lsp")
local json = require("language_server.json")
local rpc_util = require("language_server.jsonrpc")
local analyzer_context = require("nattlua.analyzer.context")
local OUTPUT = io.stderr -- using STDERR explcitly to have a clean channel
-- what is said in a session is written to files in the working directory, unless it is told not to
local record_session = not os.getenv("NATTLUA_LSP_NO_SESSION_LOG")
local session_output = record_session and io.open("lsp_session_out.rpc", "w")
local session_input = record_session and io.open("lsp_session_in.rpc", "w")
io.stdout:setvbuf("no")
ffi.cdef[[
typedef long ssize_t;
typedef unsigned long nfds_t;
struct pollfd {
	int fd;
	short events;
	short revents;
};
int poll(struct pollfd *fds, nfds_t nfds, int timeout);
ssize_t read(int fd, void *buf, size_t count);
struct nattlua_timespec {
	long tv_sec;
	long tv_nsec;
};
int clock_gettime(int clock_id, struct nattlua_timespec *tp);
]]
-- time that goes on while the server waits for the editor, as os.clock is the time that the process runs
-- and it does not go on while it waits. What is waited for in seconds is waited for in this
local CLOCK_MONOTONIC = ffi.os == "OSX" and 6 or 1
local timespec = ffi.new("struct nattlua_timespec[1]")

lsp.editor_helper.Now = function()
	ffi.C.clock_gettime(CLOCK_MONOTONIC, timespec)
	return tonumber(timespec[0].tv_sec) + tonumber(timespec[0].tv_nsec) / 1e9
end
local INPUT_FD = 0
local POLLIN = 0x001
local READ_CHUNK_SIZE = 65536
local JSONRPC_REQUEST_CANCELLED = -32800
local input_state = {buffer = ""}
-- the editor closed what it speaks to the server with
local input_closed = false

local function record_input(str--[[#: string]])
	if session_input then
		session_input:write(str, "\n\n")
		session_input:flush()
	end
end

local function read_message_from_buffer()
	local str = rpc_util.ReceiveHTTP(input_state, nil)

	if str then record_input(str) end

	return str
end

local function read_message(timeout--[[#: number]])
	local str = read_message_from_buffer()

	if str then return str end

	local fds = ffi.new("struct pollfd[1]")
	fds[0].fd = INPUT_FD
	fds[0].events = POLLIN

	if ffi.C.poll(fds, 1, timeout) <= 0 then return nil end

	while true do
		local buffer = ffi.new("char[?]", READ_CHUNK_SIZE)
		local read = ffi.C.read(INPUT_FD, buffer, READ_CHUNK_SIZE)

		if read == 0 then input_closed = true end

		if read <= 0 then return nil end

		str = rpc_util.ReceiveHTTP(input_state, ffi.string(buffer, read))

		if str then
			record_input(str)
			return str
		end

		str = read_message_from_buffer()

		if str then return str end

		if ffi.C.poll(fds, 1, 0) <= 0 then return nil end
	end
end

-- anything that can be made into json
local function write_message(message--[[#: any]])
	local encoded = json.encode(message)

	local data = string.format("Content-Length: %d\r\n\r\n%s", #encoded, encoded)
	OUTPUT:write(data)
	OUTPUT:flush()

	if session_output then
		session_output:write(data)
		session_output:flush()
	end
end

OUTPUT:setvbuf("no")

function lsp.Call(params--[[#: any]])
	-- what is said to the editor is jsonrpc whatever it is
	params.jsonrpc = params.jsonrpc or "2.0"
	write_message(params)
end

-- the exit of the protocol ends the process, with what the protocol says it is ended with
function lsp.OnExit(code--[[#: number]])
	if session_output then session_output:close() end

	if session_input then session_input:close() end

	OUTPUT:flush()
	os.exit(code)
end

local function decode_message(body--[[#: string]])--[[#: any]]
	local ok, rpc = pcall(json.decode, body)

	if ok then return rpc end
end

local function cancellation_response(id--[[#: string | number]])
	return {
		jsonrpc = "2.0",
		id = id,
		error = {
			code = JSONRPC_REQUEST_CANCELLED,
			message = "Request cancelled",
		},
	}
end

-- a message that waits to be worked on, with what it says, or the work that is done when there is none (idle)
--[[#local type { CompilerState } = import("~/language_server/editor_helper.lua")]]
--[[#local type Entry = {body = string | nil, rpc = any, idle = nil | boolean}]]
local pending = {}--[[# as List<|Entry|>]]
--[[#local type Job = {
	id = string | number | nil,
	method = string,
	body = string | nil,
	started = number,
	co = thread,
	-- how many analyzers were at work when it was started
	depth = number,
	-- whether it is done in the middle of another one, see answer_now
	nested = boolean,
}]]
local active_job = nil--[[# as nil | Job]]
-- what the editor tells that is quick to take in, which is taken in at once so that what the server works on is known to
-- be outdated, and what is asked next is answered for the text that the editor has
local immediate_notifications = {
	["textDocument/didOpen"] = true,
	["textDocument/didChange"] = true,
	["textDocument/didClose"] = true,
	["nattlua/visibleEditors"] = true,
	["workspace/didChangeWatchedFiles"] = true,
	["workspace/didChangeConfiguration"] = true,
	["$/setTrace"] = true,
	["exit"] = true,
}--[[# as Map<|string, boolean|>]]

local function enqueue_message(body--[[#: string]])
	local rpc = decode_message(body)

	-- the answer of the editor to what the server asked it is not something to answer
	if
		type(rpc) == "table" and
		rpc.method == nil and
		rpc.id ~= nil and
		(
			rpc.result ~= nil or
			rpc.error ~= nil
		)
	then
		return
	end

	if type(rpc) == "table" and rpc.method == "$/cancelRequest" and rpc.id == nil then
		local id = rpc.params and rpc.params.id

		-- an editor cancels a request that it has the answer to too, and what is not cancelled by anything
		-- would be kept for as long as the server runs
		local in_flight = active_job ~= nil and active_job.id == id

		for _, entry in ipairs(pending) do
			if type(entry.rpc) == "table" and entry.rpc.id == id then in_flight = true end
		end

		if in_flight then lsp.CancelRequest(id) end

		return
	end

	pending[#pending + 1] = {body = body, rpc = rpc}
end

-- what the server works on is printed, to see what it is doing when it does not answer
local trace_jobs = os.getenv("NATTLUA_LSP_TRACE_JOBS") ~= nil
-- how much memory the lua heap is, after each job: the heap and the memory of the process are not the same
local trace_memory = os.getenv("NATTLUA_LSP_TRACE_MEMORY") ~= nil

local function start_job(entry--[[#: Entry]], nested--[[#: boolean]])
	local id = type(entry.rpc) == "table" and entry.rpc.id or nil

	if trace_jobs then
		print(
			"job",
			entry.idle and "idle" or (type(entry.rpc) == "table" and entry.rpc.method),
			id,
			type(entry.rpc) == "table" and entry.rpc.params and entry.rpc.params.textDocument and entry.rpc.params.textDocument.uri
		)
	end

	-- looking at what the person changed, when nothing else is asked
	if entry.idle then
		active_job = {
			method = "idle work",
			started = lsp.editor_helper:GetTime(),
			depth = analyzer_context:GetAnalyzerDepth(),
			nested = nested,
			co = coroutine.create(function()
				lsp.OnIdle()
			end),
		}

		return
	end

	active_job = {
		id = id,
		method = type(entry.rpc) == "table" and entry.rpc.method or "?",
		body = entry.body,
		started = lsp.editor_helper:GetTime(),
		depth = analyzer_context:GetAnalyzerDepth(),
		nested = nested,
		co = coroutine.create(function()
			local rpc = entry.rpc

			-- after shutdown the server only waits for exit
			if
				lsp.shutdown_requested and
				type(rpc) == "table" and
				rpc.method ~= "exit"
			then
				if rpc.id ~= nil then
					return {
						jsonrpc = "2.0",
						id = rpc.id,
						error = {code = -32600, message = "the server is shut down"},
					}
				end

				return nil
			end

			return rpc_util.ReceiveJSON(assert(entry.body), lsp.methods)
		end),
	}
end

local function finish_job(response--[[#: any]])
	if response then write_message(response) end

	if trace_memory then
		print("heap", math.floor(collectgarbage("count") / 1024) .. "MB")
	end

	if active_job and active_job.id ~= nil then
		lsp.ClearCancelledRequest(active_job.id)
	end

	-- a job that is cancelled, or that failed, was left in the middle of a compile
	if active_job and not active_job.nested then
		lsp.editor_helper:AbandonCompile()
		analyzer_context:PopToAnalyzerDepth(active_job.depth)
	end

	if active_job and lsp.trace ~= "off" then
		local error_code = type(response) == "table" and response.error and response.error.code

		lsp.Trace(
			string.format(
				"%s%s took %.1fms%s",
				active_job.method,
				active_job.id ~= nil and (" #" .. tostring(active_job.id)) or "",
				(lsp.editor_helper:GetTime() - active_job.started) * 1000,
				error_code and (" and ended with the error " .. tostring(error_code)) or ""
			),
			active_job.body and active_job.body:sub(1, 2000) or nil
		)
	end

	active_job = nil
end

local function step_job()
	local job = active_job

	if not job then return end

	if job.id ~= nil and lsp.IsRequestCancelled(job.id) then
		finish_job(cancellation_response(job.id))
		return
	end

	local ok, response = coroutine.resume(job.co)

	if not ok then
		print(response)

		if job.id ~= nil then
			finish_job{
				jsonrpc = "2.0",
				id = job.id,
				error = {
					code = -32603,
					message = tostring(response),
				},
			}
		else
			finish_job(nil)
		end

		return
	end

	if coroutine.status(job.co) == "dead" then finish_job(response) end
end

local function content_modified(id--[[#: string | number]])
	return {jsonrpc = "2.0", id = id, error = lsp.CONTENT_MODIFIED}
end

-- does what is quick to do while another job is worked on
local function answer_now(entry--[[#: Entry]])--[[#: nil]]
	local outer = active_job
	start_job(entry, true)

	while active_job do
		step_job()
	end

	active_job = outer
end

-- takes in what the editor says while a job is worked on
local function receive_while_working()
	local body = read_message(0)

	while body do
		enqueue_message(body)
		body = read_message(0)
	end

	local i = 1

	while pending[i] do
		local entry = pending[i]--[[# as Entry]]
		local rpc = entry.rpc

		if type(rpc) ~= "table" then
			i = i + 1
		elseif rpc.id == nil then
			-- what the editor tells is done in order
			if not immediate_notifications[rpc.method] then return end

			table.remove(pending, i)

			-- what was asked about the text before is not what the person sees anymore
			if rpc.method == "textDocument/didChange" then
				for j = i - 1, 1, -1 do
					local asked = pending[j] and pending[j].rpc

					if
						asked and
						asked.params and
						asked.params.textDocument and
						asked.params.textDocument.uri == rpc.params.textDocument.uri
					then
						table.remove(pending, j)
						i = i - 1
						lsp.ClearCancelledRequest(asked.id)
						write_message(content_modified(asked.id))
					end
				end
			end

			answer_now(entry)
		elseif
			not lsp.IsRequestCancelled(rpc.id) and
			(
				rpc.method == "shutdown" or
				lsp.CanAnswerNow(rpc.method, rpc.params)
			)
		then
			table.remove(pending, i)
			answer_now(entry)
		else
			i = i + 1
		end
	end
end

-- the analysis of the project goes on when there is nothing else to do
local project_job = nil--[[# as nil | {co = thread, state = CompilerState}]]

-- does some of it, false when there is none
local function step_project()--[[#: boolean]]
	local helper = lsp.editor_helper

	if lsp.shutdown_requested then return false end

	if helper.ProjectState == "wanted" then
		project_job = {
			co = coroutine.create(function()
				helper:AnalyzeProject()
			end),
			state = helper:TakeCompilerState(),
		}
	end

	local job = project_job

	if not job then return false end

	helper:GiveCompilerState(job.state)
	local ok, err = coroutine.resume(job.co)
	job.state = helper:TakeCompilerState()

	if not ok then
		print(err)
		helper.ProjectState = "failed"
		helper:OnProjectState("failed", 0)
	end

	if coroutine.status(job.co) == "dead" then project_job = nil end

	return true
end

-- the server runs until the process is stopped, analyzing it going around forever would never end
while true--[[# as boolean]] do
	local ok, err = pcall(function()
		if active_job then
			receive_while_working()

			-- nobody is there to be answered
			if input_closed then lsp.OnExit(lsp.shutdown_requested and 0 or 1) end

			-- what was received can have been done in the middle of it, which gives it back
			local id = (active_job--[[# as Job]]).id

			if lsp.editor_helper:IsCompileOutdated(id ~= nil) then
				finish_job(id ~= nil and content_modified(id) or nil)
			else
				step_job()
			end
		else
			if not pending[1] then
				-- it waits for the editor, or for the time when a document that was changed is looked at
				local delay = lsp.GetIdleDelay()
				local body = read_message(0)

				if not body and not input_closed and delay ~= 0 then
					if step_project() then return end

					body = read_message(delay and math.ceil(delay * 1000) or -1)
				end

				if not body then
					-- there is nothing more to wait for when what the editor says is over
					if input_closed then lsp.OnExit(lsp.shutdown_requested and 0 or 1) end

					if delay then pending[#pending + 1] = {idle = true} end

					if not pending[1] then return end
				else
					enqueue_message(body)
				end
			end

			-- a request can be cancelled by what comes after it
			local body = read_message(0)

			while body do
				enqueue_message(body)
				body = read_message(0)
			end

			if pending[1] then
				start_job(table.remove(pending, 1), false)
				-- what can be answered at once is, before the text is changed by what is read next
				step_job()
			end
		end
	end)

	if not (ok--[[# as boolean]]) then print(err) end
end
