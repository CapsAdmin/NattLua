--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

local ipairs = ipairs
local type = _G.type
local table = _G.table
local Tuple = require("nattlua.types.tuple").Tuple
local Table = require("nattlua.types.table").Table
local Union = require("nattlua.types.union").Union
local META = require("nattlua.analyzer.meta")
local analyzer_state = {}

do
	local push, get, pop = META:SetupContextRef("global_access_allowed")

	function analyzer_state.PushNilAccessAllowed(self--[[#: Analyzer]])
		push(self)
	end

	function analyzer_state.PopNilAccessAllowed(self--[[#: Analyzer]])
		pop(self)
	end

	function analyzer_state.IsNilAccessAllowed(self--[[#: Analyzer]])
		return get(self)
	end
end

do
	local push, get, get_offset, pop = META:SetupContextValue("in_loop")

	function analyzer_state.IsInUncertainLoop(self--[[#: Analyzer]], scope)
		local b = get(self)

		if b == false or b == nil then return false end

		return b == scope:GetNearestLoopScope()
	end

	function analyzer_state.PushUncertainLoop(self--[[#: Analyzer]], scope)
		push(self, scope or false)
	end

	function analyzer_state.PopUncertainLoop(self--[[#: Analyzer]])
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

	function analyzer_state.PushCurrentStatement(self--[[#: Analyzer]], node)
		push(self, node)
	end

	function analyzer_state.PopCurrentStatement(self--[[#: Analyzer]])
		pop(self)
	end

	function analyzer_state.GetCurrentStatement(self--[[#: Analyzer]])
		return get(self)
	end
end

do
	local push, get, get_offset, pop = META:SetupContextValue("current_expression")

	function analyzer_state.PushCurrentExpression(self--[[#: Analyzer]], node)
		push(self, node)
	end

	function analyzer_state.PopCurrentExpression(self--[[#: Analyzer]])
		pop(self)
	end

	function analyzer_state.GetCurrentExpression(self--[[#: Analyzer]])
		return get(self)
	end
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
