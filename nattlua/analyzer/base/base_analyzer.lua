--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
local tonumber = tonumber
local ipairs = ipairs
local os = os
local print = print
local setmetatable = setmetatable
local pcall = pcall
local tostring = tostring
local debug = debug
local type = _G.type
local io = io
local xpcall = _G.xpcall
local load = loadstring or load
local AnalyzeStatementsAndCollectOutputSignatures = require("nattlua.analyzer.control_flow").AnalyzeStatementsAndCollectOutputSignatures
local GetCallStack = require("nattlua.analyzer.call_stack").GetCallStack
local Error = require("nattlua.analyzer.base.error_handling").Error
local ErrorIfFalse = require("nattlua.analyzer.base.error_handling").ErrorIfFalse
local ReportConstantIfExpressions = require("nattlua.analyzer.base.error_handling").ReportConstantIfExpressions
local CreateAndPushFunctionScope = require("nattlua.analyzer.base.scopes").CreateAndPushFunctionScope
local CreateAndPushModuleScope = require("nattlua.analyzer.base.scopes").CreateAndPushModuleScope
local CreateLocalValue = require("nattlua.analyzer.base.variables").CreateLocalValue
local GetDefaultEnvironment = require("nattlua.analyzer.base.environment").GetDefaultEnvironment
local GetGlobalEnvironment = require("nattlua.analyzer.base.environment").GetGlobalEnvironment
local GetLocalOrGlobalValue = require("nattlua.analyzer.base.variables").GetLocalOrGlobalValue
local PopGlobalEnvironment = require("nattlua.analyzer.base.environment").PopGlobalEnvironment
local PopScope = require("nattlua.analyzer.base.scopes").PopScope
local PushGlobalEnvironment = require("nattlua.analyzer.base.environment").PushGlobalEnvironment
local SetLocalOrGlobalValue = require("nattlua.analyzer.base.variables").SetLocalOrGlobalValue
local LString = require("nattlua.types.string").LString
local ConstString = require("nattlua.types.string").ConstString
local Tuple = require("nattlua.types.tuple").Tuple
local Nil = require("nattlua.types.symbol").Nil
local Table = require("nattlua.types.table").Table
local Union = require("nattlua.types.union").Union
local Any = require("nattlua.types.any").Any
local context = require("nattlua.analyzer.context")
local path_util = require("nattlua.other.path")
local error_messages = require("nattlua.error_messages")
local formating = require("nattlua.other.formating")
local callstack = require("nattlua.other.callstack")
local table = _G.table
local table_insert = table.insert
local table_remove = table.remove
local math = _G.math
return function(META--[[#: ref any]])

	function META:AnalyzeRootStatement(statement, a--[[#: TypeObject | nil]], b--[[#: TypeObject | nil]], c, d, e, f)
		--if not a and self.analyzed_root_statements[statement] then
		--return self.analyzed_root_statements[statement]:Copy({}, true)
		--end
		self:PushCurrentStatement(statement)
		context:PushCurrentAnalyzer(self)
		local argument_tuple = a and
			Tuple{a, b, c, d, e, f} or
			Tuple{a, b, c, d, e, f}:AddRemainder(Tuple({Any()}):SetRepeat(math.huge))
		CreateAndPushModuleScope(self)
		PushGlobalEnvironment(self, statement, GetDefaultEnvironment(self, "runtime"), "runtime")
		PushGlobalEnvironment(self, statement, GetDefaultEnvironment(self, "typesystem"), "typesystem")
		local g = GetGlobalEnvironment(self, "typesystem")
		g:Set(ConstString("_G"), g)
		self:PushAnalyzerEnvironment("runtime")
		CreateLocalValue(self, "...", argument_tuple)
		local ret = AnalyzeStatementsAndCollectOutputSignatures(self, statement)
		local union = Union()

		for _, ret in ipairs(ret) do
			if #ret.types == 1 then
				union:AddType(ret.types[1])
			elseif #ret.types == 0 then
				local tup = Tuple({Nil()})
				union:AddType(tup)
			else
				local tup = Tuple(ret.types)
				union:AddType(tup)
			end
		end

		local analyzed_return = union:Simplify()
		self:PopAnalyzerEnvironment()
		PopGlobalEnvironment(self, "runtime")
		PopGlobalEnvironment(self, "typesystem")
		PopScope(self)
		context:PopCurrentAnalyzer()
		self.analyzed_root_statements[statement] = analyzed_return
		self:PopCurrentStatement()
		return analyzed_return
	end

	function META:AnalyzeExpressions(expressions--[[#: List<|Node|> | nil]], out--[[#: List<|TypeObject|> | nil]])--[[#: List<|TypeObject|>]]
		if not expressions then return out or {} end

		out = out or {}
		local i = #out + 1

		for _, expression in ipairs(expressions) do
			local obj = self:AnalyzeExpression(expression)

			if obj.Type == "tuple" and obj:HasOneValue() then
				obj = assert(obj:GetWithNumber(1))
			end

			out[i] = obj
			i = i + 1
		end

		return out
	end

	do
		function META:CrawlFunctionWithoutOrigin(obj)
			-- use function's arguments in case they have been maniupulated (ie string.gsub)
			local arguments = obj:GetInputSignature():Copy()

			-- a copy of a union has the tables of it, which are copied as a table argument is, what the function
			-- writes to them is not written to the types
			for i, arg in ipairs(arguments:GetData()) do
				if arg.Type == "union" and arg:HasType("table") then
					local union = Union()

					for _, member in ipairs(arg:GetData()) do
						union:AddType(member.Type == "table" and member:Copy() or member)
					end

					arguments:Set(i, union)
				end
			end
			-- it is not called from anywhere, what it does is not done where it is analyzed
			local scope = CreateAndPushFunctionScope(self, obj)
			scope.CallerScope = false
			scope.UncalledFunctionScope = true
			self:PushCurrentStatement(obj:GetFunctionBodyNode())
			table_insert(self.uncalled_functions, obj:GetFunctionBodyNode())
			ErrorIfFalse(self, self:Call(obj, arguments, obj:GetFunctionBodyNode()))
			table.remove(self.uncalled_functions)
			self:PopCurrentStatement()
			PopScope(self)
		end

		function META:AddToUnreachableCodeAnalysis(obj)
			self.deferred_calls = self.deferred_calls or {}
			table_insert(self.deferred_calls, obj)
		end

		function META:AnalyzeUnreachableCode()
			if not self.deferred_calls then
				ReportConstantIfExpressions(self)
				return
			end

			context:PushCurrentAnalyzer(self)
			self.processing_deferred_calls = true
			local called_count = 0
			local done = {}
			-- the code that is analyzed when the config says the functions of what it imports are only analyzed when called
			local only_code = self.config.crawl_imported_functions == false and
				self.compiler.SyntaxTree.code

			while true do
				-- the functions that are found while these are analyzed are added to a list of their own, as
				-- taking away the ones that are done from a list that is still added to makes a list with holes
				local batch = self.deferred_calls

				if not batch or #batch == 0 then break end

				self.deferred_calls = {}

				for i = #batch, 1, -1 do
					local func = batch[i]

					if
						func:IsExplicitInputSignature() and
						not func:IsCalled()
						and
						not done[func]
						and
						(
							not only_code or
							func:GetFunctionBodyNode().Code == only_code
						)
					then
						self:CrawlFunctionWithoutOrigin(func)
						called_count = called_count + 1
						done[func] = true
						func:SetCalled(false)
					end
				end

				for i = #batch, 1, -1 do
					local func = batch[i]

					if
						not func:IsExplicitInputSignature() and
						not func:IsCalled()
						and
						not done[func]
						and
						(
							not only_code or
							func:GetFunctionBodyNode().Code == only_code
						)
					then
						self:CrawlFunctionWithoutOrigin(func)
						called_count = called_count + 1
						done[func] = true
						func:SetCalled(false)
					end
				end
			end

			self.processing_deferred_calls = false
			self.deferred_calls = false
			ReportConstantIfExpressions(self)
			context:PopCurrentAnalyzer()
		end
	end

	local function read_file(self, path--[[#: string]])
		path = path_util.Resolve(
			path,
			self.config.root_directory,
			self.config.working_directory,
			self.config.file_path
		)

		if self.config.pre_read_file then
			local code = self.config.pre_read_file(self, path)

			if code then return code end
		end

		local f = assert(io.open(path, "rb"))
		local code = f:read("*a")
		f:close()

		if not code then
			debug.trace()
			error(path .. " is empty", 2)
		end

		if self.config.on_read_file then self.config.on_read_file(self, path, code) end

		return code
	end

	function META:ParseFile(path)
		self.parsed_paths[path] = true
		local imported = self.compiler and self.compiler.SyntaxTree and self.compiler.SyntaxTree.imported

		if imported then
			local path = path

			if path:sub(1, 2) == "./" then path = path:sub(3) end

			if imported[path] then return imported[path] end
		end

		local code = read_file(self, path)
		local compiler = require("nattlua.compiler").New(
			code,
			"@" .. path,
			{
				parser = {root_statement_override = self.compiler and self.compiler.SyntaxTree},
				file_path = path,
				file_name = "@" .. path,
			}
		)
		assert(compiler:Lex())
		assert(compiler:Parse())
		return compiler.SyntaxTree
	end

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
				path == "./nattlua/analyzer/base/base_analyzer.lua" and
				(
					current_func--[[# as Function | nil]]
				)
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

		function META:ProtectedCall(func, ...--[[#: ...any]])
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

		function META:CallLuaTypeFunction(func, scope--[[#: LexicalScope]], args)
			self.function_scope = scope
			current_func = func
			local ok, a, b, c, d, e, f, g = self:ProtectedCall(func, table.unpack(args))
			current_func = nil

			if not ok then
				local err = assert(a)
				local stack = GetCallStack(self)

				if stack[1] then self:PushCurrentExpression(stack[#stack].call_node) end

				Error(self, error_messages.analyzer_error(err, traceback))

				if stack[1] then self:PopCurrentExpression() end

				return Nil()
			end

			if a == nil then a = Nil() end

			return a, b, c, d, e, f, g
		end

		do
			local scope_meta = {}

			function scope_meta.__index(self--[[#: any]], key--[[#: string]])
				self.analyzer:PushAnalyzerEnvironment(self.env)
				local val = GetLocalOrGlobalValue(self.analyzer, LString(key), self.scope)
				self.analyzer:PopAnalyzerEnvironment()
				return val
			end

			function scope_meta.__newindex(self--[[#: any]], key--[[#: string]], val--[[#: TypeObject]])
				self.analyzer:PushAnalyzerEnvironment(self.env)
				SetLocalOrGlobalValue(self.analyzer, LString(key), val, self.scope)
				self.analyzer:PopAnalyzerEnvironment()
			end

			function META:GetScopeHelper(scope)
				scope.scope_helper = scope.scope_helper or
					{
						typesystem = setmetatable(
							{
								analyzer = self,
								scope = scope,
								env = "typesystem",
							},
							scope_meta
						),
						runtime = setmetatable({analyzer = self, scope = scope, env = "runtime"}, scope_meta),
					}
				return scope.scope_helper
			end

			function META:CallTypesystemUpvalue(name, a--[[#: TypeObject]], b--[[#: TypeObject]], c, d, e, f)
				-- TODO
				-- this is very internal-ish code
				-- not sure what a nice interface for this really should be yet
				self:PushAnalyzerEnvironment("typesystem")
				local generics_func = GetLocalOrGlobalValue(self, name)

				if not generics_func then
					self:PopAnalyzerEnvironment()
					error("cannot find typesystem function " .. name:GetData())
				end

				if generics_func.Type ~= "function" then
					self:PopAnalyzerEnvironment()
					error("cannot find typesystem function " .. name:GetData())
				end

				local argument_tuple = Tuple{a, b, c, d, e, f}
				local returned_tuple, err = self:Call(generics_func, argument_tuple)
				self:PopAnalyzerEnvironment()

				if not returned_tuple then error(err) end

				return returned_tuple:Unpack()
			end
		end

		function META:GetCallInfo(level)
			level = level or 1
			local stack = GetCallStack(self)

			if not stack[level] then return end

			local call_info = stack[level]
			local node = call_info.call_node

			if not node then return end

			local start, stop = node:GetStartStop()
			local info = self.compiler:GetCode():SubPosToLineChar(start, stop)
			return {
				source = self.compiler:GetCode():GetName(),
				line = info.line_start,
				col = info.character_start,
				start = start,
				stop = stop,
				obj = call_info.obj,
				scope = call_info.scope,
			}
		end

		function META:TypeTraceback(from)
			from = from or 1
			local out = {}

			for i, v in ipairs(GetCallStack(self)) do
				if v.call_node and i >= from then
					local start, stop = v.call_node:GetStartStop()

					if start and stop then
						local part = self.compiler:GetCode():BuildSourceCodePointMessage("", start, stop, 1)
						table.insert(out, part .. "#" .. tostring(i) .. ": " .. self.compiler:GetCode():GetName())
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

		function META:DebugStateToString()
			local s = ""

			do
				local node = self:GetCurrentStatement()

				if node and node.Render then
					s = s .. "======== statement =======\n"
					s = s .. attempt_render(node)
					s = s .. "==========================\n"
				end
			end

			do
				local node = self:GetCurrentExpression()

				if node and node.Render then
					s = s .. "======== expression =======\n"
					s = s .. attempt_render(node)
					s = s .. "===========================\n"
				end
			end

			pcall(function()
				s = s .. table.concat(self:TypeTraceback(), "\n")
			end)

			return s
		end

		do
			local push, get, get_offset, pop = META:SetupContextValue("analyzer_environment")

			function META:GetCurrentAnalyzerEnvironment()--[[#: "runtime" | "typesystem"]]
				return get(self) or "runtime"
			end

			function META:PushAnalyzerEnvironment(env--[[#: "typesystem" | "runtime"]])
				push(self, env)
			end

			function META:PopAnalyzerEnvironment()
				pop(self)
			end

			function META:IsTypesystem()
				return self:GetCurrentAnalyzerEnvironment() == "typesystem"
			end

			function META:IsRuntime()
				return self:GetCurrentAnalyzerEnvironment() == "runtime"
			end
		end

		do
			local push, get, pop = META:SetupContextRef("global_access_allowed")

			function META:PushNilAccessAllowed()
				push(self)
			end

			function META:PopNilAccessAllowed()
				pop(self)
			end

			function META:IsNilAccessAllowed()
				return get(self)
			end
		end

		do
			local push, get, get_offset, pop = META:SetupContextValue("in_loop")

			function META:IsInUncertainLoop(scope)
				local b = get(self)

				if b == false or b == nil then return false end

				return b == scope:GetNearestLoopScope()
			end

			function META:PushUncertainLoop(scope)
				push(self, scope or false)
			end

			function META:PopUncertainLoop()
				pop(self)
			end
		end

		do
			for _, type in ipairs{"Function", "Table", "Tuple", "Union"} do
				local push, get, get_offset, pop = META:SetupContextValue("current_type_" .. type)
				-- nil is that there is none, as in what __index is called for while a table is made
				META["PushCurrentType" .. type] = function(self, obj--[[#: TypeObject | nil]])
					push(self, obj)
				end
				META["PopCurrentType" .. type] = function(self--[[#: Analyzer]])
					pop(self)
				end
				META["GetCurrentType" .. type] = function(self, offset--[[#: number | nil]])
					return get_offset(self, offset or 1)
				end
				META["GetCurrentType_" .. type:lower()] = META["GetCurrentType" .. type]
			end
		end

		do
			local push, get, get_offset, pop = META:SetupContextValue("current_statement")

			function META:PushCurrentStatement(node)
				push(self, node)
			end

			function META:PopCurrentStatement()
				pop(self)
			end

			function META:GetCurrentStatement()
				return get(self)
			end
		end

		do
			local push, get, get_offset, pop = META:SetupContextValue("current_expression")

			function META:PushCurrentExpression(node)
				push(self, node)
			end

			function META:PopCurrentExpression()
				pop(self)
			end

			function META:GetCurrentExpression()
				return get(self)
			end
		end

		do
			local cast_lua_types_to_types = require("nattlua.analyzer.cast")

			function META:LuaTypesToTuple(tps)
				local tbl = cast_lua_types_to_types(tps)

				local first = tbl[1]

				if first and first.Type == "tuple" and #tbl == 1 then return first end

				return Tuple(tbl)
			end
		end
	end
end
