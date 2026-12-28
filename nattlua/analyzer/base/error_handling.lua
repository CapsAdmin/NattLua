--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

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
local setmetatable = _G.setmetatable
local io = io
local debug = debug
local error = error
local current_environment = require("nattlua.analyzer.base.current_environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local scopes = require("nattlua.analyzer.base.scopes")
local ErrorAny = require("nattlua.types.any").ErrorAny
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

local error_handling = {}

function error_handling.Assert(
	self--[[#: Analyzer]],
	ok--[[#: TypeObject | false | nil]],
	err--[[#: Reason | string | nil]],
	...--[[#: ...any]]
)--[[#: TypeObject, ...any]]
	return error_handling.AssertFallback(self, ErrorAny(), ok, err, ...)
end

-- the helpers below take what a function returned, a value or nothing and why, which their parameters can't
-- say is together, so the why is asserted where there is no value
function error_handling.GetFirstValue(
	self--[[#: Analyzer]],
	obj--[[#: TypeObject | false | nil]],
	err--[[#: Reason | string | nil]]
)--[[#: TypeObject]]
	if not obj then
		error_handling.Error(self, assert(err))
		return ErrorAny()
	end

	local val, err = obj:GetFirstValue()

	if not val then
		error_handling.Error(self, err)
		return obj
	end

	return val
end

function error_handling.ErrorIfFalse(
	self--[[#: Analyzer]],
	ok--[[#: TypeObject | boolean | nil]],
	err--[[#: Reason | string | nil]],
	...--[[#: ...any]]
)--[[#: TypeObject | boolean | nil, ...any]]
	if not ok then error_handling.Error(self, assert(err)) end

	return ok, err, ...
end

function error_handling.AssertFallback(
	self--[[#: Analyzer]],
	obj--[[#: TypeObject]],
	ok--[[#: TypeObject | false | nil]],
	err--[[#: Reason | string | nil]],
	...--[[#: ...any]]
)--[[#: TypeObject, ...any]]
	if not ok then
		error_handling.Error(self, assert(err))
		return obj
	end

	return ok, err, ...
end

-- what a function that returns (true, nil) | (false, Reason) says went wrong is a warning
function error_handling.AssertWarning(self--[[#: Analyzer]], ok--[[#: boolean]], err--[[#: Reason | string | nil]])--[[#: nil]]
	if not ok then error_handling.Warning(self, assert(err)) end
end

function error_handling.AssertWithNode(
	self--[[#: Analyzer]],
	node--[[#: Node]],
	ok--[[#: TypeObject | false | nil]],
	err--[[#: Reason | string | nil]],
	...--[[#: ...any]]
)--[[#: TypeObject, ...any]]
	if not ok then
		error_handling.Error(self, assert(err), node)
		return ErrorAny()
	end

	return ok, err, ...
end

function error_handling.AssertFatal(self--[[#: Analyzer]], ok--[[#: any]], err--[[#: Reason | string | nil]])--[[#: nil]]
	if not ok then
		error(error_messages.ErrorMessageToString(err or "assertion failed!"), 2)
	end
end

do
	-- the text of a message is made of its strings and types, and the same ones give the same text. Code that is
	-- analyzed again, like the body of a function for each call, reports the same message about the same types over and
	-- over, and making the text of a large type to find that out is most of what that costs
	local ids = setmetatable({}, {__mode = "k"})--[[# as Map<|TypeObject, number|>]]
	local next_id = 0

	local function add_identity(out--[[#: List<|string|>]], msg--[[#: Reason | string | number | TypeObject]])
		if type(msg) ~= "table" then
			table_insert(out, tostring(msg))
			return
		end

		if msg.Type then
			local id = ids[msg]

			if not id then
				next_id = next_id + 1
				id = next_id
				ids[msg] = id
			end

			table_insert(out, "\0" .. id)
			return
		end

		table_insert(out, "\0{")

		for _, v in ipairs(msg) do
			add_identity(out, v)
		end

		table_insert(out, "\0}")
	end

	function error_handling.ReportDiagnostic(
		self--[[#: Analyzer]],
		msg--[[#: Reason | string]],
		severity--[[#: "warning" | "error" | "fatal"]],
		level--[[#: number | nil]],
		node--[[#: Node | nil]],
		code--[[#: Code | nil]],
		start--[[#: number]],
		stop--[[#: number]],
		thrown--[[#: boolean | nil]]
	)--[[#: nil]]
		if self.SuppressDiagnostics then return end

		-- only what the program throws is caught by its own pcall, a type error in it is still a mistake
		local caught = self.type_protected_call_depth > 0 or
			(
				thrown == true and
				self.protected_call_depth > 0
			)

		-- what a test expects is matched by the text of each report, also of one that is made again
		local identity_key

		if not (self.expect_diagnostic and self.expect_diagnostic[1]) then
			local out = {}
			add_identity(out, msg)
			identity_key = table.concat(out, " ") .. "-" .. severity .. "-" .. (start or 0) .. "-" .. (stop or 0) .. (caught and "-caught" or "")

			if self.diagnostic_identities[identity_key] then return end
		end

		local msg_str = error_messages.ErrorMessageToString(msg)

	-- at runtime what is not there can be made in a way that is not seen, a type that is not there is a mistake
	if
		not _G.TEST and
		severity == "error" and
		current_environment.IsRuntime(self) and
		(
			msg_str:find(error_messages.phrases.does_not_exist, nil, true) or
			msg_str:find(error_messages.phrases.no_key, nil, true) or
			msg_str:find(error_messages.phrases.not_defined, nil, true)
		)
	then
		severity = "warning"
		level = 1
	end

	local key = msg_str .. "-" .. (
			severity or
			"error"
		) .. "-" .. (
			start or
			0
		) .. "-" .. (
			stop or
			0
		) .. (
			caught and
			"-caught" or
			""
		)
	self.diagnostics_map = self.diagnostics_map or {}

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
		-- what was expected is not reported when the same code is analyzed again either
		self.diagnostics_map[key] = true
		return
	end

	if identity_key then self.diagnostic_identities[identity_key] = true end

	if self.diagnostics_map[key] then return end

	self.diagnostics_map[key] = true

	-- the errors after the first in a function body are mostly caused by it, so they are counted and not reported
	if
		severity == "error" and
		not caught and
		node and
		self.config.first_error_per_function
	then
		local func = enclosing_function(node)

		if func then
			if self.functions_with_error[func] then
				self.suppressed_error_count = self.suppressed_error_count + 1
				return
			end

			self.functions_with_error[func] = true
		end
	end

	if self.OnDiagnostic and not caught then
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
			protected_call = caught,
		}
	)
end

end

-- what is thrown until the pop is caught by the program
function error_handling.PushProtectedCall(self--[[#: Analyzer]])--[[#: nil]]
	self.protected_call_depth = self.protected_call_depth + 1
end

function error_handling.PopProtectedCall(self--[[#: Analyzer]])--[[#: nil]]
	self.protected_call_depth = self.protected_call_depth - 1
end

-- type errors are caught too, for attest.pcall
function error_handling.PushTypeProtectedCall(self--[[#: Analyzer]])--[[#: nil]]
	self.type_protected_call_depth = self.type_protected_call_depth + 1
end

function error_handling.PopTypeProtectedCall(self--[[#: Analyzer]])--[[#: nil]]
	self.type_protected_call_depth = self.type_protected_call_depth - 1
end

-- the expression that provided the i:th argument of the call being analyzed, so a mismatch
-- can point at it. It is the call itself if no single expression provided the argument
function error_handling.GetArgumentNode(self--[[#: Analyzer]], i--[[#: number]], call_node--[[#: Node | nil]])--[[#: Node | nil]]
	call_node = call_node or analyzer_state.GetCurrentExpression(self)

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

function error_handling.Error(
	self--[[#: Analyzer]],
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

	node = node or
		analyzer_state.GetCurrentExpression(self) or
		analyzer_state.GetCurrentStatement(self)
	local start, stop = 0, 0

	if node then start, stop = (node--[[# as Node]]):GetStartStop() end

	error_handling.ReportDiagnostic(self, msg, "error", level, node, node and node:GetCode(), start, stop)
end

-- an error that the program throws when it is run, which a pcall in it catches
function error_handling.ThrownError(self--[[#: Analyzer]], msg--[[#: Reason | string]])--[[#: nil]]
	local node = analyzer_state.GetCurrentExpression(self) or
		analyzer_state.GetCurrentStatement(self)
	local start, stop = 0, 0

	if node then start, stop = (node--[[# as Node]]):GetStartStop() end

	error_handling.ReportDiagnostic(self, msg, "error", nil, node, node and node:GetCode(), start, stop, true)
end

function error_handling.Warning(
	self--[[#: Analyzer]],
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

	node = node or
		analyzer_state.GetCurrentExpression(self) or
		analyzer_state.GetCurrentStatement(self)
	local start, stop = 0, 0

	if node then start, stop = (node--[[# as Node]]):GetStartStop() end

	error_handling.ReportDiagnostic(self, msg, "warning", level, node, node and node:GetCode(), start, stop)
end

function error_handling.FatalError(
	self--[[#: Analyzer]],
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

	local node = node or
		analyzer_state.GetCurrentExpression(self) or
		analyzer_state.GetCurrentStatement(self)
	local start, stop = 0, 0

	if node then start, stop = (node--[[# as Node]]):GetStartStop() end

	error_handling.ReportDiagnostic(self, msg, "fatal", level, node, node and node:GetCode(), start, stop)
	error(msg, 2)
end

function error_handling.GetDiagnostics(self--[[#: Analyzer]])--[[#: List<|any|>]]
	return self.diagnostics
end

function error_handling.ConstantIfExpressionWarning(self--[[#: Analyzer]], msg--[[#: Reason | string | nil]], extra_key--[[#: any]])--[[#: nil]]
	local node = analyzer_state.GetCurrentExpression(self) or
		analyzer_state.GetCurrentStatement(self)
	assert(node)

	-- a condition that was cast, if x as true then, is constant because it was said to be
	if node.type_expression then
		return
	end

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

function error_handling.ReportConstantIfExpressions(self--[[#: Analyzer]])--[[#: nil]]
	for _, info in ipairs(self.constant_expression_warnings_ordered) do
		if info ~= false and info.msg then
			error_handling.Warning(self, info.msg, info.node)
		end
	end
end

function error_handling.ReportUnusedUpvalues(self--[[#: Analyzer]], custom_scope--[[#: LexicalScope | nil]])--[[#: nil]]
	if not self.config.remove_unused then return end

	local scope = custom_scope or scopes.GetScope(self)
	local unused = scope:FindUnusedUpvalues()

	for _, upvalue in ipairs(unused) do
		local name = upvalue:GetKey()

		if name ~= "_" then
			local identifier = upvalue:GetIdentifier()

			if identifier and type(identifier) == "table" and identifier.GetStartStop then
				error_handling.Warning(self, name .. " is never used", identifier)
			end
		end
	end
end

return error_handling
