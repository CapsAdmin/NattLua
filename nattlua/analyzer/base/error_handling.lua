--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
--[[#local type { Code } = import("~/nattlua/code.lua")]]
--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
local table = _G.table
local table_insert = table.insert
local type = type
local ipairs = ipairs
local tostring = tostring
local io = io
local debug = debug
local error = error
local GetScope = require("nattlua.analyzer.base.scopes").GetScope
local Any = require("nattlua.types.any").Any
local error_messages = require("nattlua.error_messages")
local callstack = require("nattlua.other.callstack")
local math_abs = math.abs
local assert = _G.assert
local function_kinds = {
	expression_function = true,
	expression_short_function = true,
	expression_analyzer_function = true,
	expression_type_function = true,
	statement_function = true,
	statement_local_function = true,
	statement_analyzer_function = true,
	statement_local_analyzer_function = true,
	statement_type_function = true,
	statement_local_type_function = true,
}

local function enclosing_function(node--[[#: Node]])--[[#: Node | nil]]
	local parent = node.parent

	while parent do
		if function_kinds[parent.Type] then return parent end

		parent = parent.parent
	end

	return nil
end

return function(META--[[#: ref any]])
	--[[#type META.diagnostics = {
		[1 .. inf] = {
			node = any,
			start = number,
			stop = number,
			msg = string,
			severity = "warning" | "error",
			traceback = string,
		},
	}]]

	META:AddInitializer(function(self)
		self.diagnostics = {}
		self.constant_expression_warnings = {}
		self.constant_expression_warnings_ordered = {}
	end)

	function META:Assert(
		ok--[[#: TypeObject | false | nil]],
		err--[[#: Reason | string | nil]],
		...--[[#: ...any]]
	)--[[#: TypeObject, ...any]]
		return self:AssertFallback(Any(), ok, err, ...)
	end

	-- the helpers below take what a function returned, a value or nothing and why, which their parameters can't
	-- say is together, so the why is asserted where there is no value
	function META:GetFirstValue(obj--[[#: TypeObject | false | nil]], err--[[#: Reason | string | nil]])--[[#: TypeObject]]
		if not obj then
			self:Error(assert(err))
			return Any()
		end

		local val, err = obj:GetFirstValue()

		if not val then
			self:Error(err)
			return obj
		end

		return val
	end

	function META:ErrorIfFalse(
		ok--[[#: TypeObject | boolean | nil]],
		err--[[#: Reason | string | nil]],
		...--[[#: ...any]]
	)--[[#: TypeObject | boolean | nil, ...any]]
		if not ok then self:Error(assert(err)) end

		return ok, err, ...
	end

	function META:AssertFallback(
		obj--[[#: TypeObject]],
		ok--[[#: TypeObject | false | nil]],
		err--[[#: Reason | string | nil]],
		...--[[#: ...any]]
	)--[[#: TypeObject, ...any]]
		if not ok then
			self:Error(assert(err))
			return obj
		end

		return ok, err, ...
	end

	-- what a function that returns (true, nil) | (false, Reason) says went wrong is a warning
	function META:AssertWarning(ok--[[#: boolean]], err--[[#: Reason | string | nil]])--[[#: nil]]
		if not ok then self:Warning(assert(err)) end
	end

	function META:AssertWithNode(
		node--[[#: Node]],
		ok--[[#: TypeObject | false | nil]],
		err--[[#: Reason | string | nil]],
		...--[[#: ...any]]
	)--[[#: TypeObject, ...any]]
		if not ok then
			self:Error(assert(err), node)
			return Any()
		end

		return ok, err, ...
	end

	function META:AssertFatal(ok--[[#: any]], err--[[#: Reason | string | nil]])--[[#: nil]]
		if not ok then
			error(error_messages.ErrorMessageToString(err or "assertion failed!"), 2)
		end
	end

	function META:ReportDiagnostic(
		msg--[[#: Reason | string]],
		severity--[[#: "warning" | "error" | "fatal"]],
		level--[[#: number | nil]],
		node--[[#: Node | nil]],
		code--[[#: Code | nil]],
		start--[[#: number]],
		stop--[[#: number]]
	)--[[#: nil]]
		if self.SuppressDiagnostics then return end

		local msg_str = error_messages.ErrorMessageToString(msg)

		if
			not _G.TEST and
			severity == "error" and
			(
				msg_str:find(error_messages.phrases.does_not_exist, nil, true) or
				msg_str:find(error_messages.phrases.no_key, nil, true) or
				msg_str:find(error_messages.phrases.not_defined, nil, true)
			)
		then
			severity = "warning"
			level = 1
		end

		if
			self.expect_diagnostic and
			self.expect_diagnostic[1] and
			self.expect_diagnostic[1].severity == severity
		then
			if not msg_str:find(self.expect_diagnostic[1].msg) then
				error(
					"expected to find diagnostic: " .. self.expect_diagnostic[1].msg .. "\ngot: \n" .. msg_str
				)
			end

			table.remove(self.expect_diagnostic, 1)
			return
		end

		do
			local key = msg_str .. "-" .. (
					severity or
					"error"
				) .. "-" .. (
					start or
					0
				) .. "-" .. (
					stop or
					0
				)
			self.diagnostics_map = self.diagnostics_map or {}

			if self.diagnostics_map[key] then return end

			self.diagnostics_map[key] = true
		end

		-- the errors after the first in a function body are mostly caused by it, so they are counted and not reported
		if severity == "error" and node and self.config.first_error_per_function then
			local func = enclosing_function(node)

			if func then
				if self.functions_with_error[func] then
					self.suppressed_error_count = self.suppressed_error_count + 1
					return
				end

				self.functions_with_error[func] = true
			end
		end

		if self.OnDiagnostic and not self:IsTypeProtectedCall() then
			-- what is set to it by the compiler
			local on_diagnostic = self.OnDiagnostic--[[# as function=(any, Code | nil, string, string, number, number, Node | nil, number | nil)>(nil)]]
			on_diagnostic(self, code, msg_str, severity, start, stop, node, level)
		end

		table_insert(
			self.diagnostics--[[# as List<|any|>]],
			{
				node = node,
				code = code,
				start = start,
				stop = stop,
				msg = msg_str,
				severity = severity,
				level = level,
				traceback = callstack.traceback(),
				protected_call = self:IsTypeProtectedCall(),
			}
		)
	end

	do
		local push, get, pop = META:SetupContextRef("type_protected_call")

		function META:PushProtectedCall()--[[#: nil]]
			push(self)
		end

		function META:PopProtectedCall()--[[#: nil]]
			pop(self)
		end

		function META:IsTypeProtectedCall()--[[#: boolean]]
			return get(self)
		end
	end

	-- the expression that provided the i:th argument of the call being analyzed, so a mismatch
	-- can point at it. It is the call itself if no single expression provided the argument
	function META:GetArgumentNode(i--[[#: number]], call_node--[[#: Node | nil]])--[[#: Node | nil]]
		call_node = call_node or self:GetCurrentExpression()

		if
			not call_node or
			call_node.Type ~= "expression_postfix_call" or
			not call_node.expressions or
			not call_node.expressions[1]
		then
			return call_node
		end

		local expressions = call_node.expressions
		local left = call_node.left

		-- obj:method(a) passes obj as the first argument
		if
			left and
			left.Type == "expression_binary_operator" and
			left.value.sub_type == ":"
		then
			if i == 1 then return left.left end

			i = i - 1
		end

		if expressions[i] then return expressions[i] end

		-- the last expression provides all the remaining arguments if it can provide many
		local last = expressions[#expressions]

		if
			last.Type == "expression_postfix_call" or
			(
				last.Type == "expression_value" and
				last.value.sub_type == "..."
			)
		then
			return last
		end

		return call_node
	end

	function META:Error(
		msg--[[#: Reason | string]],
		level_or_node--[[#: number | Node | nil]],
		node--[[#: Node | nil]]
	)--[[#: nil]]
		local level

		if type(level_or_node) == "number" then
			level = level_or_node
		else
			node = level_or_node
		end

		node = node or self:GetCurrentExpression() or self:GetCurrentStatement()
		local start, stop = 0, 0

		if node then start, stop = (node--[[# as Node]]):GetStartStop() end

		self:ReportDiagnostic(msg, "error", level, node, node and node.Code, start, stop)
	end

	function META:Warning(
		msg--[[#: Reason | string]],
		level_or_node--[[#: number | Node | nil]],
		node--[[#: Node | nil]]
	)--[[#: nil]]
		local level

		if type(level_or_node) == "number" then
			level = level_or_node
		else
			node = level_or_node
		end

		node = node or self:GetCurrentExpression() or self:GetCurrentStatement()
		local start, stop = 0, 0

		if node then start, stop = (node--[[# as Node]]):GetStartStop() end

		self:ReportDiagnostic(msg, "warning", level, node, node and node.Code, start, stop)
	end

	function META:FatalError(
		msg--[[#: Reason | string]],
		level_or_node--[[#: number | Node | nil]],
		node--[[#: Node | nil]]
	)--[[#: nil]]
		local level

		if type(level_or_node) == "number" then
			level = level_or_node
		else
			node = level_or_node
		end

		local node = node or self:GetCurrentExpression() or self:GetCurrentStatement()
		local start, stop = 0, 0

		if node then start, stop = (node--[[# as Node]]):GetStartStop() end

		self:ReportDiagnostic(msg, "fatal", level, node, node and node.Code, start, stop)
		error(msg, 2)
	end

	function META:GetDiagnostics()--[[#: List<|any|>]]
		return self.diagnostics
	end

	function META:ConstantIfExpressionWarning(msg--[[#: Reason | string | nil]], extra_key--[[#: any]])--[[#: nil]]
		local node = self:GetCurrentExpression() or self:GetCurrentStatement()
		assert(node)

		-- a condition that was cast, if x as true then, is constant because it was said to be
		if node.type_expression then return end

		local key = extra_key or node

		local warnings = self.constant_expression_warnings--[[# as Map<|any, any|>]]
		local ordered = self.constant_expression_warnings_ordered--[[# as List<|any|>]]

		if warnings[key] then
			warnings[key] = false

			for i = #ordered, 1, -1 do
				if ordered[i].key == key then
					table.remove(ordered, i)

					break
				end
			end
		end

		if warnings[key] == false then return end

		local warning = {msg = msg, node = node, key = key}
		warnings[key] = warning
		table.insert(ordered, warning)
	end

	function META:ReportConstantIfExpressions()--[[#: nil]]
		for _, info in ipairs(self.constant_expression_warnings_ordered) do
			if info ~= false and info.msg then self:Warning(info.msg, info.node) end
		end
	end

	function META:ReportUnusedUpvalues(custom_scope--[[#: LexicalScope | nil]])--[[#: nil]]
		if not self.config.remove_unused then return end

		local scope = custom_scope or GetScope(self)
		local unused = scope:FindUnusedUpvalues()

		for _, upvalue in ipairs(unused) do
			local name = upvalue:GetKey()

			if name ~= "_" then
				local identifier = upvalue:GetIdentifier()

				if identifier and type(identifier) == "table" and identifier.GetStartStop then
					self:Warning(name .. " is never used", identifier)
				end
			end
		end
	end
end
