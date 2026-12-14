--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
local Error = require("nattlua.analyzer.base.error_handling").Error
local GetFirstValue = require("nattlua.analyzer.base.error_handling").GetFirstValue
local GetScope = require("nattlua.analyzer.base.scopes").GetScope
local Any = require("nattlua.types.any").Any
local Nil = require("nattlua.types.symbol").Nil
local Table = require("nattlua.types.table").Table
local Tuple = require("nattlua.types.tuple").Tuple
local LString = require("nattlua.types.string").LString
local ConstString = require("nattlua.types.string").ConstString
return {
	AnalyzeLSX = function(self--[[#: Analyzer]], node--[[#: Nodes["expression_lsx"] ]])
		self:PushAnalyzerEnvironment("runtime")
		local func = self:AnalyzeExpression(node.tag)

		if node.tokens["type2"] then node.tokens["type2"]:AssociateType(func) end

		local tbl = Table()

		do
			self:PushCurrentTypeTable(tbl)
			tbl:SetCreationScope(GetScope(self))

			for _, node in ipairs(node.props) do
				if node.Type == "sub_statement_table_key_value" then
					local key = LString(node.tokens["identifier"].value)
					local val = GetFirstValue(self, self:AnalyzeExpression(node.value_expression)) or Nil()
					self:NewIndexOperator(tbl, key, val)
				end
			end

			local children = Table()

			for _, node in ipairs(node.children) do
				children:Insert(self:AnalyzeExpression(node))
			end

			self:NewIndexOperator(tbl, ConstString("children"), children)
			self:PopCurrentTypeTable()
		end

		self:PushCurrentExpression(node)
		local ret, err = self:Call(func, Tuple({tbl}), node)
		self:PopCurrentExpression()
		self:PopAnalyzerEnvironment()

		if not ret then
			Error(self, err)
			return Any()
		end

		return ret
	end,
}
