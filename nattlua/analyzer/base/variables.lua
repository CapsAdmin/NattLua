--[[#local type { TupleSource } = require("nattlua.analyzer.mutator")]]

--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]

--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]

--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]

--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]

local current_environment = require("nattlua.analyzer.base.current_environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local LexicalScope = require("nattlua.analyzer.base.lexical_scope").New
local error_handling = require("nattlua.analyzer.base.error_handling")
local mutator_helpers = require("nattlua.analyzer.mutator_helpers")
local environment = require("nattlua.analyzer.base.environment")
local scopes = require("nattlua.analyzer.base.scopes")
local table = _G.table
local error_messages = require("nattlua.error_messages")
local shared = require("nattlua.types.shared")
local variables = {}

function variables.CreateLocalValue(
	self--[[#: Analyzer]],
	key--[[#: string]],
	obj--[[#: TypeObject]],
	const--[[#: boolean | nil]],
	node--[[#: Node | Token | nil]],
	tuple_source--[[#: TupleSource | nil]]
)--[[#: TUpvalue]]
	-- check for re-declaration of const variable (const keyword cannot be re-declared)
	local existing = variables.FindLocalUpvalue(self, key)

	if
		existing and
		existing:IsImmutable() and
		existing.statement and
		(
			existing.statement.Type == "statement_local_assignment" or
			existing.statement.Type == "statement_local_function"
		)
		and
		existing.statement:GetToken("const")
	then
		error_handling.Error(self, error_messages.const_redeclaration(key))
	end

	local upvalue = scopes.GetScope(self):CreateUpvalue(key, obj, current_environment.GetCurrentAnalyzerEnvironment(self))
	upvalue.statement = analyzer_state.GetCurrentStatement(self)
	upvalue:SetPosition(scopes.IncrementUpvaluePosition(self))
	upvalue:SetIdentifier(node)
	mutator_helpers.MutateUpvalue(self, upvalue, obj, nil, nil, tuple_source)
	upvalue:SetImmutable(const or false)

	if node then analyzer_state.MapTypeToNode(self, upvalue, node) end

	return upvalue
end

function variables.FindLocalUpvalue(
	self--[[#: Analyzer]],
	key--[[#: TypeObject | string]],
	scope--[[#: LexicalScope | nil]]
)--[[#: TUpvalue | nil]]
	scope = scope or scopes.GetScope(self)
	return scope:FindUpvalue(key, current_environment.GetCurrentAnalyzerEnvironment(self))
end

function variables.GetLocalOrGlobalValue(self--[[#: Analyzer]], key--[[#: TypeObject]], scope--[[#: LexicalScope | nil]])--[[#: (TypeObject, nil) | (false, Reason)]]
	local upvalue = variables.FindLocalUpvalue(self, key, scope)

	if upvalue then
		if current_environment.IsRuntime(self) then
			return mutator_helpers.GetMutatedUpvalue(self, upvalue) or upvalue:GetValue()
		end

		return upvalue:GetValue()
	end

	-- look up in parent if not found
	if current_environment.IsRuntime(self) then
		local g = environment.GetGlobalEnvironment(self, current_environment.GetCurrentAnalyzerEnvironment(self))
		local val, err = g:Get(key)

		if not val then
			current_environment.PushAnalyzerEnvironment(self, "typesystem")
			local val, err = variables.GetLocalOrGlobalValue(self, key)
			current_environment.PopAnalyzerEnvironment(self)
			return val, err
		end

		return self:IndexOperator(g, key)
	end

	return self:IndexOperator(environment.GetGlobalEnvironment(self, current_environment.GetCurrentAnalyzerEnvironment(self)), key)
end

-- what a runtime value is to the typesystem: a table is the type it was made as, a variable is what it is declared as,
-- unless a condition narrowed it where it is looked at
function variables.GetTypesystemView(self--[[#: Analyzer]], obj--[[#: TypeObject]], upvalue--[[#: TUpvalue | nil]])--[[#: TypeObject]]
	local contract = obj.Type == "table" and obj:GetContract()

	if contract then return contract end

	if upvalue then
		local declared = upvalue:GetDeclaredContract()

		if declared and not upvalue:IsNarrowedIn(scopes.GetScope(self)) then return declared end
	end

	return obj
end

-- a table the tests set to see which globals the analyzed code makes, there is none outside of the tests
local TEST_GARBAGE = _G.TEST_GARBAGE--[[# as nil | Map<|any, any|>]]

function variables.SetLocalOrGlobalValue(
	self--[[#: Analyzer]],
	key--[[#: TypeObject]],
	val--[[#: TypeObject]],
	scope--[[#: LexicalScope | nil]],
	node--[[#: Node | nil]],
	tuple_source--[[#: TupleSource | nil]]
)--[[#: TypeObject | TUpvalue | nil]]
	local upvalue = variables.FindLocalUpvalue(self, key, scope)

	if upvalue then
		if upvalue:IsImmutable() then
			return error_handling.Error(self, error_messages.const_assignment(key))
		end

		mutator_helpers.MutateUpvalue(self, upvalue, val, nil, nil, tuple_source)
		upvalue:SetValue(val)
		return upvalue
	end

	local g = environment.GetGlobalEnvironment(self, current_environment.GetCurrentAnalyzerEnvironment(self))

	if not g then
		error_handling.FatalError(self, "tried to set environment value outside of Push/Pop/Environment")
	end

	if current_environment.IsRuntime(self) then
		local declared = environment.GetGlobalEnvironment(self, "typesystem"):Get(key)

		if not declared then
			error_handling.Warning(self, error_messages.global_assignment(key, val), node or analyzer_state.GetCurrentStatement(self))
		elseif not g:Get(key) then
			-- a global the typesystem declares, like type _G.x = T, is what is first assigned to it, what is assigned later
			-- is checked against it when it is assigned
			local ok, reason = shared.IsSubsetOf(val, declared)

			if not ok then error_handling.Error(self, reason, node) end
		end
	elseif TEST_GARBAGE then
		TEST_GARBAGE[key] = val
	end

	self:NewIndexOperator(g, key, val)
	return val
end

return variables
