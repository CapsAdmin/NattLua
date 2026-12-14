--[[#local type { CurrentTypeKind } = import("~/nattlua/analyzer/meta.lua")]]

--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]

--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]

--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

local type = _G.type
local table_insert = _G.table.insert
local table_remove = _G.table.remove
local analyzer_state = {}

function analyzer_state.PushNilAccessAllowed(self--[[#: Analyzer]])
	self.nil_access_allowed_depth = self.nil_access_allowed_depth + 1
end

function analyzer_state.PopNilAccessAllowed(self--[[#: Analyzer]])
	self.nil_access_allowed_depth = self.nil_access_allowed_depth - 1
end

function analyzer_state.IsNilAccessAllowed(self--[[#: Analyzer]])--[[#: boolean]]
	return self.nil_access_allowed_depth > 0
end

function analyzer_state.IsInUncertainLoop(self--[[#: Analyzer]], scope--[[#: LexicalScope]])--[[#: boolean]]
	local loop_scope = self.uncertain_loops[#self.uncertain_loops]

	if not loop_scope then return false end

	return loop_scope == scope:GetNearestLoopScope()
end

-- false is a loop that runs a known number of times
function analyzer_state.PushUncertainLoop(self--[[#: Analyzer]], scope--[[#: LexicalScope | false]])
	table_insert(self.uncertain_loops, scope)
end

function analyzer_state.PopUncertainLoop(self--[[#: Analyzer]])
	table_remove(self.uncertain_loops)
end

-- what is being made or called, nil is that there is none, as in what __index is called for while a table is made
function analyzer_state.PushCurrentType(
	self--[[#: Analyzer]],
	kind--[[#: CurrentTypeKind]],
	obj--[[#: TypeObject | nil]]
)
	table_insert(self.current_types[kind], obj or false)
end

function analyzer_state.PopCurrentType(self--[[#: Analyzer]], kind--[[#: CurrentTypeKind]])
	table_remove(self.current_types[kind])
end

-- offset 1 is the innermost one
function analyzer_state.GetCurrentType(self--[[#: Analyzer]], kind--[[#: CurrentTypeKind]], offset--[[#: number | nil]])--[[#: TypeObject | nil]]
	local stack = self.current_types[kind]
	return stack[#stack - (offset or 1) + 1] or nil
end

function analyzer_state.PushCurrentStatement(self--[[#: Analyzer]], node--[[#: Node]])
	table_insert(self.current_statements, node)
end

function analyzer_state.PopCurrentStatement(self--[[#: Analyzer]])
	table_remove(self.current_statements)
end

function analyzer_state.GetCurrentStatement(self--[[#: Analyzer]])--[[#: Node | nil]]
	return self.current_statements[#self.current_statements]
end

-- a call the analyzer makes has no node, which is pushed as false to be popped like the others
function analyzer_state.PushCurrentExpression(self--[[#: Analyzer]], node--[[#: Node | nil]])
	table_insert(self.current_expressions, node or false)
end

function analyzer_state.PopCurrentExpression(self--[[#: Analyzer]])
	table_remove(self.current_expressions)
end

function analyzer_state.GetCurrentExpression(self--[[#: Analyzer]])--[[#: Node | nil]]
	return self.current_expressions[#self.current_expressions] or nil
end

function analyzer_state.MapTypeToNode(self--[[#: Analyzer]], typ, node--[[#: Node]])
	if not typ or not node then return end

	self.type_to_node[typ] = node

	if node.AssociateType then node:AssociateType(typ) end
end

function analyzer_state.GetTypeToNodeMap(self--[[#: Analyzer]])
	return self.type_to_node
end

return analyzer_state
