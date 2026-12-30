--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]

--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]

--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TString } = import("~/nattlua/types/kinds.lua")]]

--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]

--[[#local type { Analyzer, ScopeHelper } = import("~/nattlua/analyzer/meta.lua")]]

local tonumber = tonumber
local ipairs = ipairs
local print = print
local setmetatable = setmetatable
local pcall = pcall
local tostring = tostring
local debug = debug
local type = _G.type
local io = io
local xpcall = _G.xpcall
local call_stack = require("nattlua.analyzer.call_stack")
local error_handling = require("nattlua.analyzer.base.error_handling")
local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString
local Tuple = require("nattlua.types.tuple").Tuple
local Nil = require("nattlua.types.symbol").Nil
local context = require("nattlua.analyzer.context")
local error_messages = require("nattlua.error_messages")
local formating = require("nattlua.other.formating")
local callstack = require("nattlua.other.callstack")
local table = _G.table
local current_environment = require("nattlua.analyzer.base.current_environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local lua_functions = {}

do
	local current_func = nil--[[# as Function | nil]]
	local analyzer_context = require("nattlua.analyzer.context")

	local function on_error(error_value--[[#: Reason | string]])
		-- anything can be thrown
		local msg = type(error_value) == "string" and
			error_value or
			error_messages.ErrorMessageToString(error_value)
		local path, line = callstack.get_path_line(3)

		if
			path == "./nattlua/analyzer/base/lua_functions.lua" and
			(
				current_func
			--[[# as Function | nil]])
		then
			path, line = callstack.get_func_path_line(current_func--[[# as Function]])

			-- the name of the function might be path:line
			if path then
				local line = tostring(line)

				if path:sub(-#line) == line then path = path:sub(1, -(#line + 2)) end
			end
		end

		local line_number = line and tonumber(line)

		if path and line_number then
			if path:sub(1, 1) == "@" then path = path:sub(2) end

			local f, err = io.open(path, "r")
			local code = f and f:read("*all")

			if f then f:close() end

			if code then
				local start = formating.LineCharToSubPos(code, line_number, 0)
				local stop = start + #(code:sub(start):match("(.-)\n") or "") - 1

				if msg:sub(1, #path) == path then
					msg = msg:sub(#path)
					msg = msg:match("^:%d+:%d+:%s*(.+)") or msg:match("^:%d+%s*(.+)") or msg
				elseif msg:sub(1, #"[string \"") == "[string \"" then
					msg = msg:match("^%b[].-: (.+)") or msg
				end

				return formating.BuildSourceCodePointMessage(code, path, msg, start, stop)
			end
		end

		return tostring(msg)
	end

	local traceback = nil

	local function on_error_safe(msg--[[#: Reason | string]])
		local ok, ret = pcall(on_error, msg)

		if not ok then
			print("fatal error in error handling:")
			print("=============================")
			print(ret)
			print("=============================")
			ret = "error in nattlua error handling"
		end

		traceback = callstack.traceback()
		return ret
	end

	function lua_functions.ProtectedCall(self--[[#: Analyzer]], func--[[#: Function]], ...--[[#: ...any]])
		local old_scope = self.scope
		local old_scope_stack_len = #self.scope_stack
		local ok, a, b, c, d, e, f, g = xpcall(func, on_error_safe, ...)

		if not ok then
			self.scope = old_scope

			while #self.scope_stack > (old_scope_stack_len--[[# as number]]) do
				table.remove(self.scope_stack)
			end
		end

		return ok, a, b, c, d, e, f, g
	end

	function lua_functions.CallLuaTypeFunction(self--[[#: Analyzer]], func--[[#: Function]], scope--[[#: LexicalScope]], args--[[#: List<|TypeObject|>]])
		self.function_scope = scope
		current_func = func
		local ok, a, b, c, d, e, f, g = lua_functions.ProtectedCall(self, func, table.unpack(args))
		current_func = nil

		if not ok then
			local err = assert(a)
			local stack = call_stack.GetCallStack(self)

			if stack[1] then
				analyzer_state.PushCurrentExpression(self, stack[#stack].call_node)
			end

			error_handling.Error(self, error_messages.analyzer_error(err, traceback))

			if stack[1] then analyzer_state.PopCurrentExpression(self) end

			return Nil()
		end

		if a == nil then a = Nil() end

		return a, b, c, d, e, f, g
	end

	do
		-- the variable that a scope sees by the name
		function lua_functions.GetScopeValue(
			self--[[#: Analyzer]],
			scope--[[#: LexicalScope]],
			env--[[#: "runtime" | "typesystem"]],
			name--[[#: string]]
		)--[[#: (TypeObject, nil) | (false, Reason)]]
			current_environment.PushAnalyzerEnvironment(self, env)
			local val, err = variables.GetLocalOrGlobalValue(self, LString(name), scope)
			current_environment.PopAnalyzerEnvironment(self)

			if val then return val, nil end

			return false, assert(err)
		end

		local scope_meta = {}

		function scope_meta.__index(self--[[#: ScopeHelper]], key--[[#: string]])
			return (lua_functions.GetScopeValue(self.analyzer, self.scope, self.env, key))
		end

		function scope_meta.__newindex(self--[[#: ScopeHelper]], key--[[#: string]], val--[[#: TypeObject]])
			current_environment.PushAnalyzerEnvironment(self.analyzer, self.env)
			variables.SetLocalOrGlobalValue(self.analyzer, LString(key), val, self.scope)
			current_environment.PopAnalyzerEnvironment(self.analyzer)
		end

		function lua_functions.GetScopeHelper(self--[[#: Analyzer]], scope--[[#: LexicalScope]])
			-- kept by the analyzer and not by the scope, the scopes of the definitions are of every analyzer
			local helper = self.scope_helpers[scope]

			if not helper then
				helper = {
					typesystem = setmetatable({analyzer = self, scope = scope, env = "typesystem"}, scope_meta),
					runtime = setmetatable({analyzer = self, scope = scope, env = "runtime"}, scope_meta),
				}
				self.scope_helpers[scope] = helper
			end

			return helper
		end

		function lua_functions.CallTypesystemUpvalue(
			self--[[#: Analyzer]],
			name--[[#: TString]],
			a--[[#: TypeObject]],
			b--[[#: TypeObject]],
			c--[[#: TypeObject | nil]],
			d--[[#: TypeObject | nil]],
			e--[[#: TypeObject | nil]],
			f--[[#: TypeObject | nil]]
		)
			-- TODO
			-- this is very internal-ish code
			-- not sure what a nice interface for this really should be yet
			current_environment.PushAnalyzerEnvironment(self, "typesystem")
			local generics_func = variables.GetLocalOrGlobalValue(self, name)

			if not generics_func then
				current_environment.PopAnalyzerEnvironment(self)
				error("cannot find typesystem function " .. tostring(name))
			end

			if generics_func.Type ~= "function" then
				current_environment.PopAnalyzerEnvironment(self)
				error("cannot find typesystem function " .. tostring(name))
			end

			local argument_tuple = Tuple{a, b, c, d, e, f}
			local returned_tuple, err = self:Call(generics_func, argument_tuple)
			current_environment.PopAnalyzerEnvironment(self)

			if not returned_tuple then error(err) end

			return returned_tuple:Unpack()
		end
	end

	function lua_functions.GetCallInfo(self--[[#: Analyzer]], level--[[#: number | nil]])
		level = level or 1
		local stack = call_stack.GetCallStack(self)

		if not stack[level] then return end

		local call_info = stack[level]
		local node = call_info.call_node

		if not node then return end

		local start, stop = node:GetStartStop()
		local code = assert(self.compiler):GetCode()
		local info = code:SubPosToLineChar(start, stop)
		return {
			source = code:GetName(),
			line = info.line_start,
			col = info.character_start,
			start = start,
			stop = stop,
			obj = call_info.obj,
			scope = call_info.scope,
		}
	end

	function lua_functions.TypeTraceback(self--[[#: Analyzer]], from--[[#: number | nil]])
		from = from or 1
		local out = {}

		for i, v in ipairs(call_stack.GetCallStack(self)) do
			if v.call_node and i >= from then
				local start, stop = v.call_node:GetStartStop()

				if start and stop then
					local code = assert(self.compiler):GetCode()
					local part = code:BuildSourceCodePointMessage("", start, stop, 1)
					table.insert(out, part .. "#" .. tostring(i) .. ": " .. code:GetName())
				end
			end
		end

		return out
	end

	local function attempt_render(node--[[#: Node]])
		local s = ""
		local ok, err = xpcall(function()
			s = s .. node:Render()
		end, function(err--[[#: any]])
			print(debug.traceback(err))
		end)

		if not ok then
			s = "* error in rendering statement * "
			print("error in rendering statement:")
			print(err)
			print(debug.traceback())
		end

		return s
	end

	function lua_functions.DebugStateToString(self--[[#: Analyzer]])
		local s = ""

		do
			local node = analyzer_state.GetCurrentStatement(self)

			if node and node.Render then
				s = s .. "======== statement =======\n"
				s = s .. attempt_render(node)
				s = s .. "==========================\n"
			end
		end

		do
			local node = analyzer_state.GetCurrentExpression(self)

			if node and node.Render then
				s = s .. "======== expression =======\n"
				s = s .. attempt_render(node)
				s = s .. "===========================\n"
			end
		end

		pcall(function()
			s = s .. table.concat(lua_functions.TypeTraceback(self), "\n")
		end)

		return s
	end

	do
		local cast_lua_types_to_types = require("nattlua.analyzer.cast")

		function lua_functions.LuaTypesToTuple(tps--[[#: List<|any|>]])
			local tbl = cast_lua_types_to_types(tps)
			local first = tbl[1]

			if first and first.Type == "tuple" and #tbl == 1 then return first end

			return Tuple(tbl)
		end
	end
end

return lua_functions
