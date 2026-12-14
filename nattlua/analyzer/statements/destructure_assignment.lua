--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
local tostring = tostring
local ipairs = ipairs
local current_environment = require("nattlua.analyzer.base.current_environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local error_handling = require("nattlua.analyzer.base.error_handling")
local variables = require("nattlua.analyzer.base.variables")
local ConstString = require("nattlua.types.string").ConstString
local Nil = require("nattlua.types.symbol").Nil
local error_messages = require("nattlua.error_messages")
return {
	AnalyzeDestructureAssignment = function(self--[[#: Analyzer]], statement--[[#: Nodes["statement_destructure_assignment"] | Nodes["statement_local_destructure_assignment"] ]])
		local obj = self:AnalyzeExpression(statement.right)

		if obj.Type == "union" then obj = obj:GetData()[1] or obj end

		if obj.Type == "tuple" then obj = obj:GetWithNumber(1) or obj end

		if obj.Type ~= "table" then
			error_handling.Error(self, error_messages.destructure_assignment(obj.Type))
			return
		end

		if statement.default then
			if statement.Type == "statement_local_destructure_assignment" then
				analyzer_state.MapTypeToNode(self, 
					variables.CreateLocalValue(self, statement.default.value:GetValueString(), obj),
					statement.default
				)
			elseif statement.Type == "statement_destructure_assignment" then
				variables.SetLocalOrGlobalValue(self, 
					ConstString(statement.default.value:GetValueString()),
					obj,
					nil,
					statement.default
				)
			end
		end

		for _, node in ipairs(statement.left) do
			local obj = node.value and obj:Get(ConstString(node.value:GetValueString()))

			if not obj then
				if current_environment.IsRuntime(self) then
					obj = Nil()
				else
					error_handling.Error(self, error_messages.destructure_assignment_missing(node.value:GetValueString()))
				end
			end

			if obj then
				if statement.Type == "statement_local_destructure_assignment" then
					analyzer_state.MapTypeToNode(self, variables.CreateLocalValue(self, node.value:GetValueString(), obj), node.value)
				elseif statement.Type == "statement_destructure_assignment" then
					variables.SetLocalOrGlobalValue(self, ConstString(node.value:GetValueString()), obj, nil, node)
				end
			end
		end
	end,
}
