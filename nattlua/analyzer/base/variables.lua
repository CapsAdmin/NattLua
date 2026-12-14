--[[#local type { TupleSource } = require("nattlua.analyzer.mutator")]]

--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]

--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]

--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]

--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]

local Error = require("nattlua.analyzer.base.error_handling").Error
local FatalError = require("nattlua.analyzer.base.error_handling").FatalError
local Warning = require("nattlua.analyzer.base.error_handling").Warning
local GetMutatedUpvalue = require("nattlua.analyzer.mutator_helpers").GetMutatedUpvalue
local MutateUpvalue = require("nattlua.analyzer.mutator_helpers").MutateUpvalue
local LexicalScope = require("nattlua.analyzer.base.lexical_scope").New
local table = _G.table
local error_messages = require("nattlua.error_messages")
local GetGlobalEnvironment = require("nattlua.analyzer.base.environment").GetGlobalEnvironment
local GetScope = require("nattlua.analyzer.base.scopes").GetScope
local IncrementUpvaluePosition = require("nattlua.analyzer.base.scopes").IncrementUpvaluePosition
local variables = {}

function variables.CreateLocalValue(
	self--[[#: Analyzer]],
	key--[[#: TypeObject | string]],
	obj--[[#: TypeObject]],
	const--[[#: boolean | nil]],
	node--[[#: Node | nil]],
	tuple_source--[[#: TupleSource | nil]]
)--[[#: TUpvalue]]
	-- check for re-declaration of const variable (const keyword cannot be re-declared)
	local existing = variables.FindLocalUpvalue(self, key)

	if
		existing and
		existing:IsImmutable() and
		existing.statement and
		existing.statement.tokens["const"]
	then
		Error(self, error_messages.const_redeclaration(key))
	end

	local upvalue = GetScope(self):CreateUpvalue(key, obj, self:GetCurrentAnalyzerEnvironment())
	upvalue.statement = self:GetCurrentStatement()
	upvalue:SetPosition(IncrementUpvaluePosition(self))
	upvalue:SetIdentifier(node)
	MutateUpvalue(self, upvalue, obj, nil, nil, tuple_source)
	upvalue:SetImmutable(const or false)

	if node then self:MapTypeToNode(upvalue, node) end

	return upvalue
end

function variables.FindLocalUpvalue(
	self--[[#: Analyzer]],
	key--[[#: TypeObject | string]],
	scope--[[#: LexicalScope | nil]]
)--[[#: TUpvalue | nil]]
	scope = scope or GetScope(self)
	return scope:FindUpvalue(key, self:GetCurrentAnalyzerEnvironment())
end

function variables.GetLocalOrGlobalValue(self--[[#: Analyzer]], key--[[#: TypeObject]], scope--[[#: LexicalScope | nil]])--[[#: (TypeObject, nil) | (false, Reason)]]
	local upvalue = variables.FindLocalUpvalue(self, key, scope)

	if upvalue then
		if self:IsRuntime() then
			return GetMutatedUpvalue(self, upvalue) or upvalue:GetValue()
		end

		return upvalue:GetValue()
	end

	-- look up in parent if not found
	if self:IsRuntime() then
		local g = GetGlobalEnvironment(self, self:GetCurrentAnalyzerEnvironment())
		local val, err = g:Get(key)

		if not val then
			self:PushAnalyzerEnvironment("typesystem")
			local val, err = variables.GetLocalOrGlobalValue(self, key)
			self:PopAnalyzerEnvironment()
			return val, err
		end

		return self:IndexOperator(g, key)
	end

	return self:IndexOperator(GetGlobalEnvironment(self, self:GetCurrentAnalyzerEnvironment()), key)
end

-- a table the tests set to see which globals the analyzed code makes, there is none outside of the tests
local TEST_GARBAGE = _G.TEST_GARBAGE--[[# as any]]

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
			return Error(self, error_messages.const_assignment(key))
		end

		MutateUpvalue(self, upvalue, val, nil, nil, tuple_source)
		upvalue:SetValue(val)
		return upvalue
	end

	local g = GetGlobalEnvironment(self, self:GetCurrentAnalyzerEnvironment())

	if not g then
		FatalError(self, "tried to set environment value outside of Push/Pop/Environment")
	end

	if self:IsRuntime() then
		Warning(self, error_messages.global_assignment(key, val), node or self:GetCurrentStatement())
	elseif TEST_GARBAGE then
		TEST_GARBAGE[key] = val
	end

	self:NewIndexOperator(g, key, val)
	return val
end

return variables
