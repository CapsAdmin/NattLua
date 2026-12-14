--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
local current_environment = require("nattlua.analyzer.base.current_environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local error_handling = require("nattlua.analyzer.base.error_handling")
local scopes = require("nattlua.analyzer.base.scopes")
local Any = require("nattlua.types.any").Any
local Nil = require("nattlua.types.symbol").Nil
local Table = require("nattlua.types.table").Table
local Tuple = require("nattlua.types.tuple").Tuple
local LString = require("nattlua.types.string").LString
local ConstString = require("nattlua.types.string").ConstString
return {
	AnalyzeLSX = function(self--[[#: Analyzer]], node--[[#: Nodes["expression_lsx"] ]])
		current_environment.PushAnalyzerEnvironment(self, "runtime")
		local func = self:AnalyzeExpression(node.tag)

		if node.tokens["type2"] then node.tokens["type2"]:AssociateType(func) end

		local tbl = Table()

		do
			analyzer_state.PushCurrentType(self, "table", tbl)
			tbl:SetCreationScope(scopes.GetScope(self))

			for _, node in ipairs(node.props) do
				if node.Type == "sub_statement_table_key_value" then
					local key = LString(node.tokens["identifier"].value)
					local val = error_handling.GetFirstValue(self, self:AnalyzeExpression(node.value_expression)) or Nil()
					self:NewIndexOperator(tbl, key, val)
				end
			end

			local children = Table()

			for _, node in ipairs(node.children) do
				children:Insert(self:AnalyzeExpression(node))
			end

			self:NewIndexOperator(tbl, ConstString("children"), children)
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
