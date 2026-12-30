--[[HOTRELOAD
	run_test("test/tests/jsonrpc.lua")
]]
--ANALYZE
local type = _G.type
local ipairs = _G.ipairs
local table = _G.table
local xpcall = _G.xpcall
local debug = _G.debug
local pcall = _G.pcall
local tonumber = _G.tonumber
local json = require("language_server.json")
local rpc_util = {}
local VERSION = "2.0"
--[[#type Response = {
	jsonrpc = VERSION,
	id = nil | string,
	result = Table,
	error = nil | {
		code = number,
		message = string,
	},
}]]
--[[#type Methods = Map<|string, Function|>]]
local JSONRPC_ERRORS = {
	PARSE_ERROR = -32700, -- Invalid JSON was received by the server. An error occurred on the server while parsing the JSON text.
	INVALID_REQUEST = -32600, -- The JSON sent is not a valid Request object.
	METHOD_NOT_FOUND = -32601, -- The method does not exist / is not available.
	INVALID_PARAMS = -32602, -- Invalid method parameter(s).
	INTERNAL_ERROR = -32603, -- Internal JSON-RPC error.
-- SERVER_ERROR = -32000 to -32099, -- , reserved for implementation-defined server-errors.
}

-- the id of an error is null when it is not known which request it is the answer to
local function error_response(id--[[#: nil | string | number]], code--[[#: number]], message--[[#: string]])
	return {
		jsonrpc = VERSION,
		id = id == nil and json.null or id,
		error = {
			code = code,
			message = message,
		},
	}
end

-- what is decoded from json is any value, also the ones that are not objects
local function check_request(rpc--[[#: any]])
	if type(rpc) ~= "table" then
		return error_response(nil, JSONRPC_ERRORS.INVALID_REQUEST, "a request must be an object")
	end

	-- the answer is for the request when it has an id that can be told
	local id = (type(rpc.id) == "string" or type(rpc.id) == "number") and rpc.id or nil

	if rpc.jsonrpc ~= VERSION then
		return error_response(
			id,
			JSONRPC_ERRORS.INVALID_REQUEST,
			"this server only accepts jsonrpc version " .. VERSION
		)
	end

	if type(rpc.method) ~= "string" then
		return error_response(id, JSONRPC_ERRORS.INVALID_REQUEST, "method must be a string")
	end

	do
		local t = type(rpc.id)

		if t ~= "string" and t ~= "number" and t ~= "nil" then
			return error_response(
				nil,
				JSONRPC_ERRORS.INVALID_REQUEST,
				"id must be a string, number or undefined. got " .. t
			)
		end
	end
end

local function handle_rpc(
	rpc--[[#: Table]],
	is_array--[[#: nil | boolean]],
	methods--[[#: Methods]],
	...--[[#: ...any]]
)
	if is_array then
		if not rpc[1] then
			return error_response(nil, JSONRPC_ERRORS.INVALID_REQUEST, "empty batch array request")
		end

		local array--[[#: List<|Response|>]] = {}

		for i, v in ipairs(rpc--[[# as List<|Table|>]]) do
			local response = handle_rpc(v, nil, methods, ...)

			if response then table.insert(array, response) end
		end

		if not array[1] then return end

		return array
	end

	local err = check_request(rpc)

	if err then return err end

	local method = methods[rpc.method]

	if not method then
		-- a notification is not answered, even when it is not known
		if rpc.id == nil then return end

		return error_response(rpc.id, JSONRPC_ERRORS.METHOD_NOT_FOUND, "Method " .. rpc.method .. " not found.")
	end

	local ok, res, err = xpcall(
		function(...--[[#: ...any]])
			-- it was checked to be there before this function was made
			return (method--[[# as Function]])(rpc.params, ...)
		end,
		function(err--[[#: string]])
			return debug.traceback(err)
		end,
		...
	)

	if not ok then
		return error_response(rpc.id, JSONRPC_ERRORS.INTERNAL_ERROR, tostring(res))
	end

	-- notification has no response
	if not rpc.id then return end

	if not res and not err then
		return error_response(
			rpc.id,
			JSONRPC_ERRORS.INTERNAL_ERROR,
			"Method " .. rpc.method .. " does not return an error"
		)
	end

	if not res then
		if type(err) ~= "table" then
			return error_response(
				rpc.id,
				JSONRPC_ERRORS.INTERNAL_ERROR,
				"Method " .. rpc.method .. " returns nil, " .. type(err) .. " when we expect nil, {code = number, message = string}"
			)
		end

		if type(err.code) ~= "number" then
			return error_response(
				rpc.id,
				JSONRPC_ERRORS.INTERNAL_ERROR,
				"Method " .. rpc.method .. " returns nil, {code = " .. type(err.code) .. "} when we expect nil, {code = number}"
			)
		end

		if type(err.message) ~= "string" then
			return error_response(
				rpc.id,
				JSONRPC_ERRORS.INTERNAL_ERROR,
				"Method " .. rpc.method .. " returns nil, {message = " .. type(err.code) .. "} when we expect nil, {message = string}"
			)
		end

		return error_response(rpc.id, err.code, err.message)
	end

	return {
		jsonrpc = rpc.jsonrpc,
		id = rpc.id,
		result = res,
	}
end

function rpc_util.ReceiveJSON(data--[[#: string]], methods--[[#: Methods]], ...--[[#: ...any]])
	local ok, rpc = pcall(json.decode, data)

	if not ok then
		local err = rpc:match("^.+%.lua:%d+: (.+)")
		return error_response(nil, JSONRPC_ERRORS.PARSE_ERROR, err)
	end

	return handle_rpc(rpc--[[# as Table]], data:sub(1, 1) == "[", methods, ...)
end

function rpc_util.ReceiveHTTP(state--[[#: {buffer = string}]], data--[[#: string | nil]])
	state.buffer = state.buffer or ""

	if data then state.buffer = state.buffer .. data end

	local buffer = state.buffer
	local header, rest = buffer:match("^(.-)\r\n\r\n(.*)$")

	if header then
		local length = header:match("Content%-Length: (%d+)")

		if length then
			length = assert(tonumber(length))

			if rest and #rest >= length then
				local body = rest:sub(1, length)
				state.buffer = buffer:sub(#header + 4 + length + 1)
				return body
			end
		end
	end
end

return rpc_util
