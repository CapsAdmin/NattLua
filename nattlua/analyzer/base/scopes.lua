--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]

--[[#local type { TFunction, TTable } = import("~/nattlua/types/kinds.lua")]]

local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local node_results = require("nattlua.analyzer.base.node_results")
local LexicalScope = require("nattlua.analyzer.base.lexical_scope").New
local table = _G.table
local table_remove = _G.table.remove
local table_insert = _G.table.insert
local META = require("nattlua.analyzer.meta")
local scopes = {}


function scopes.PushScope(self--[[#: Analyzer]], scope--[[#: LexicalScope]])--[[#: LexicalScope]]
	table_insert(self.scope_stack, self.scope)
	self.scope = scope
	return scope
end

local function store_scope(self--[[#: Analyzer]], scope--[[#: LexicalScope]])--[[#: nil]]
	local node = analyzer_state.GetCurrentStatement(self)

	if node then
		node_results.AddStatementScope(self, node, scope)
	end
end

function scopes.CreateAndPushFunctionScope(self--[[#: Analyzer]], obj--[[#: TFunction]])--[[#: LexicalScope]]
	local scope = LexicalScope(obj:GetScope() or scopes.GetScope(self), nil, obj)
	scope.CallerScope = scopes.GetScope(self)

	if self.left_behind then table_insert(self.left_behind.calls, scope) end

	store_scope(self, scope)
	scopes.PushScope(self, scope)
	scope.upvalue_position = obj:GetUpvaluePosition() or scopes.IncrementUpvaluePosition(self) or 0
	return scope
end

function scopes.CreateAndPushModuleScope(self--[[#: Analyzer]])--[[#: LexicalScope]]
	local scope = LexicalScope()
	store_scope(self, scope)
	scopes.PushScope(self, scope)
	scope.upvalue_position = scopes.IncrementUpvaluePosition(self) or 0
	return scope
end

function scopes.CreateAndPushScope(self--[[#: Analyzer]])--[[#: LexicalScope]]
	local scope = LexicalScope(scopes.GetScope(self))
	store_scope(self, scope)
	scopes.PushScope(self, scope)
	scope.upvalue_position = scopes.IncrementUpvaluePosition(self)
	return scope
end

function scopes.PopScope(self--[[#: Analyzer]])--[[#: LexicalScope]]
	local new = table_remove(self.scope_stack)--[[# as LexicalScope | nil]]
	local old = self.scope

	if new then self.scope = new end

	return old--[[# as LexicalScope]]
end

function scopes.GetScope(self--[[#: Analyzer]])--[[#: LexicalScope]]
	return self.scope--[[# as LexicalScope]]
end

-- the body of a loop is analyzed several times in one scope, and a time around it does not have the locals that the ones
-- before it made: local a = a.b is the a outside of the loop each time
function scopes.StartNextPass(self--[[#: Analyzer]], scope--[[#: LexicalScope]])--[[#: nil]]
	scope.pass_position = scopes.IncrementUpvaluePosition(self)
	scope.pass = scope.pass + 1
end

function scopes.IncrementUpvaluePosition(self--[[#: Analyzer]])--[[#: number]]
	self.upvalue_position = self.upvalue_position + 1
	return self.upvalue_position
end

return scopes
