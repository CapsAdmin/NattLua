--[[#local type { CurrentTypeKind } = import("~/nattlua/analyzer/meta.lua")]]

--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]

--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]

--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]

--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]

--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

local type = _G.type
local table_insert = _G.table.insert
local table_remove = _G.table.remove
local node_results = require("nattlua.analyzer.base.node_results")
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

-- whether what is made in creation_scope is written any number of times in the scope: the scope is in a loop that is run
-- any number of times, or in a loop with a known count in such a loop, and is made outside of that loop
function analyzer_state.IsWrittenAnyNumberOfTimes(
	self--[[#: Analyzer]],
	scope--[[#: LexicalScope]],
	creation_scope--[[#: LexicalScope]]
)--[[#: boolean]]
	local loops = self.uncertain_loops

	if #loops == 0 then return false end

	local function_scope = scope:GetNearestFunctionScope()
	local loop_scope = scope:GetNearestLoopScope()

	while loop_scope:IsLoopScope() and not loop_scope:Contains(creation_scope) do
		for i = #loops, 1, -1 do
			if loops[i] == loop_scope then return true end
		end

		local parent = loop_scope:GetParent()

		if not parent or not function_scope:Contains(parent) then break end

		loop_scope = parent:GetNearestLoopScope()
	end

	return false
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

function analyzer_state.MapTypeToNode(self--[[#: Analyzer]], typ--[[#: TypeObject | TUpvalue | nil]], node--[[#: Node | Token]])
	if not typ or not node then return end

	self.type_to_node[typ] = node

	node_results.AssociateType(self, node, typ)
end

do
	-- a global has no variable and its values are not its own, it is mapped by a key of its name. The keys are the same
	-- for every analyzer, the base environment and the documents of the language server map to the same ones
	local keys = {runtime = {}, typesystem = {}}

	function analyzer_state.GetGlobalKey(env--[[#: "runtime" | "typesystem"]], name--[[#: string]])--[[#: {name = string}]]
		local key = keys[env][name]

		if not key then
			key = {name = name}
			keys[env][name] = key
		end

		return key
	end

	-- where a global is first given a value, which is where it is declared
	function analyzer_state.MapGlobalToNode(self--[[#: Analyzer]], env--[[#: "runtime" | "typesystem"]], name--[[#: string]], node--[[#: Node | Token]])
		local key = analyzer_state.GetGlobalKey(env, name)

		if not self.type_to_node[key] then self.type_to_node[key] = node end
	end
end

function analyzer_state.GetTypeToNodeMap(self--[[#: Analyzer]])
	return self.type_to_node
end

function analyzer_state.MarkEmbeddedCode(self--[[#: Analyzer]], text--[[#: string]], language--[[#: "c" | "lua"]])
	self.embedded_code[text] = language
end

function analyzer_state.GetEmbeddedCodeMap(self--[[#: Analyzer]])
	return self.embedded_code
end

return analyzer_state
