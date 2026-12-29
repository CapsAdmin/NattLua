--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
local current_environment = require("nattlua.analyzer.base.current_environment")
local node_results = require("nattlua.analyzer.base.node_results")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local error_handling = require("nattlua.analyzer.base.error_handling")
local scopes = require("nattlua.analyzer.base.scopes")
local Any = require("nattlua.types.any").Any
local Nil = require("nattlua.types.symbol").Nil
local Table = require("nattlua.types.table").Table
local Tuple = require("nattlua.types.tuple").Tuple
local LString = require("nattlua.types.string").LString
return {
	AnalyzeLSX = function(self--[[#: Analyzer]], node--[[#: Nodes["expression_lsx"] ]])
		current_environment.PushAnalyzerEnvironment(self, "runtime")
		local func = self:AnalyzeExpression(node.tag)

		local closing = node:GetToken("type2")

		if closing then node_results.AssociateType(self, closing, func) end

		local tbl = Table()

		do
			analyzer_state.PushCurrentType(self, "table", tbl)
			tbl:SetCreationScope(scopes.GetScope(self))

			for _, node in ipairs(node.props) do
				if node.Type == "sub_statement_table_key_value" then
					local key = LString(node:GetToken("identifier").value)
					local val = error_handling.GetFirstValue(self, self:AnalyzeExpression(assert(node.value_expression))) or Nil()
					self:NewIndexOperator(tbl, key, val)
				end
			end

			local children = Table()

			for _, node in ipairs(node.children) do
				children:Insert(self:AnalyzeExpression(node))
			end

			self:NewIndexOperator(tbl, LString("children"), children)
			analyzer_state.PopCurrentType(self, "table")
		end

		analyzer_state.PushCurrentExpression(self, node)
		local ret, err = self:Call(func, Tuple({tbl}), node)
		analyzer_state.PopCurrentExpression(self)
		current_environment.PopAnalyzerEnvironment(self)

		if not ret then
			error_handling.Error(self, err)
			return Any()
		end

		return ret
	end,
}
