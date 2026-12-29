--[[#local type { Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
local tostring = tostring
local ipairs = ipairs
local math_max = _G.math.max
local math_huge = _G.math.huge
local current_environment = require("nattlua.analyzer.base.current_environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local error_handling = require("nattlua.analyzer.base.error_handling")
local scopes = require("nattlua.analyzer.base.scopes")
local LNumber = require("nattlua.types.number").LNumber
local LNumberRange = require("nattlua.types.range").LNumberRange
local LString = require("nattlua.types.string").LString
local Table = require("nattlua.types.table").Table
local Nil = require("nattlua.types.symbol").Nil
local table = _G.table
local shared = require("nattlua.types.shared")

local function check_type_against_contract(val--[[#: TypeObject]], contract--[[#: TypeObject]])
	-- if the contract is unique / nominal, ie
	-- local a: Person = {name = "harald"}
	-- Person is not a subset of {name = "harald"} because
	-- Person is only equal to Person
	-- so we need to disable this check during assignment
	if contract.Type == "table" and val.Type == "table" then
		if contract:IsUnique() and not val:IsUnique() then
			contract:DisableUniqueness()
			contract:EnableUniqueness()
			val:SetUniqueID(contract:GetUniqueID())
		end
	end

	local ok, reason = shared.IsSubsetOf(val, contract)

	if not ok then return ok, reason end

	-- make sure the table contains all the keys in the contract as well
	-- since {foo = true, bar = "harald"} 
	-- is technically a subset of 
	-- {foo = true, bar = "harald", baz = "jane"}
	if contract.Type == "table" and val.Type == "table" then
		return val:ContainsAllKeysIn(contract)
	end

	return true
end

return {
	AnalyzeTable = function(self--[[#: Analyzer]], tree--[[#: Nodes["expression_table"] | Nodes["expression_type_table"] ]])
		local tbl = Table()

		if current_environment.IsRuntime(self) then tbl:SetReferenceId(tostring(tbl:GetData())) end

		analyzer_state.PushCurrentType(self, "table", tbl)
		tbl:SetCreationScope(scopes.GetScope(self))
		-- where the table is made is what it is known by in other analyses of the same file
		analyzer_state.MapTypeToNode(self, tbl, tree)
		local numerical_index = 0

		for _, node in ipairs(tree.children) do
			if node.Type == "sub_statement_table_key_value" then
				local key = LString(node:GetToken("identifier"):GetValueString())

				if node:GetToken("readonly") then
					tbl:AddReadOnlyKey(node:GetToken("identifier"):GetValueString())
				end

				if node.type_expression then
					current_environment.PushAnalyzerEnvironment(self, "typesystem")
					local contract = error_handling.GetFirstValue(self, self:AnalyzeExpression(node.type_expression)) or Nil()
					current_environment.PopAnalyzerEnvironment(self)

					if node.value_expression then
						local val = node.value_expression and
							error_handling.GetFirstValue(self, self:AnalyzeExpression(node.value_expression)) or
							Nil()
						error_handling.ErrorIfFalse(self, check_type_against_contract(val, contract))
					end

					self:NewIndexOperator(tbl, key, contract)
				else
					local val = error_handling.GetFirstValue(self, self:AnalyzeExpression(node.value_expression)) or Nil()

					-- only a table or a function is one value that is made here, an any or a number can be of many
					if val.Type == "table" or val.Type == "function" then
						analyzer_state.MapTypeToNode(self, val, node.value_expression)
					end
					self:NewIndexOperator(tbl, key, val)
				end
			elseif node.Type == "sub_statement_table_expression_value" then
				local key = error_handling.GetFirstValue(self, self:AnalyzeExpression(node.key_expression))

				if node.type_expression then
					current_environment.PushAnalyzerEnvironment(self, "typesystem")
					local contract = error_handling.GetFirstValue(self, self:AnalyzeExpression(node.type_expression)) or Nil()
					current_environment.PopAnalyzerEnvironment(self)

					if node.value_expression then
						local val = node.value_expression and
							error_handling.GetFirstValue(self, self:AnalyzeExpression(node.value_expression)) or
							Nil()
						error_handling.ErrorIfFalse(self, check_type_against_contract(val, contract))
					end

					self:NewIndexOperator(tbl, key, contract)
				else
					local val = error_handling.Assert(self, error_handling.GetFirstValue(self, self:AnalyzeExpression(node.value_expression)))
					self:NewIndexOperator(tbl, key, val)
				end
			elseif node.Type == "sub_statement_table_index_value" then
				if node.spread then
					local val = error_handling.GetFirstValue(self, self:AnalyzeExpression(node.spread.expression))

					if val.Type == "table" then
						for _, kv in ipairs(val:GetData()) do
							local val = kv.val

							if val.Type == "union" and val:IsNil() then
								val = val:Copy():RemoveType(Nil())
							end

							if kv.key.Type == "number" then
								self:NewIndexOperator(tbl, LNumber(numerical_index + 1), val)
							else
								self:NewIndexOperator(tbl, kv.key, val)
							end

							numerical_index = numerical_index + 1
						end
					end
				else
					local value_expression = assert(node.value_expression)
					local obj = self:AnalyzeExpression(value_expression)

					if
						(
							value_expression.Type ~= "expression_value" or
							(
								value_expression.value.type == "symbol" and
								value_expression.value.sub_type ~= "..."
							)
						)
						and
						value_expression.Type ~= "expression_postfix_call"
					then
						obj = error_handling.GetFirstValue(self, obj)
					end

					if obj.Type == "tuple" then
						if tree.children[numerical_index + 1 + 1] then
							-- {f(), x} with f returning nothing is {nil, x}
							self:NewIndexOperator(tbl, LNumber(numerical_index + 1), obj:GetAtTupleIndex(1) or Nil())
							numerical_index = numerical_index + 1
						else
							-- one of several tuples has the values of the longest of them, unless that has no end
							local length = obj:GetSafeLength()
							local longest = obj:GetTupleLength()

							if longest ~= math_huge then length = math_max(length, longest) end

							for i = 1, length do
								self:NewIndexOperator(tbl, LNumber(numerical_index + 1), obj:GetAtTupleIndex(i) or Nil())
								numerical_index = numerical_index + 1
							end

							if obj.Remainder then
								local max = obj.Remainder:GetElementCount()
								self:NewIndexOperator(tbl, LNumberRange(numerical_index + 1, max), obj.Remainder:GetWithNumber(1) or Nil())
								numerical_index = max + 1
							end
						end
					elseif obj then
						self:NewIndexOperator(tbl, LNumber(numerical_index + 1), obj, nil, true)
						numerical_index = numerical_index + 1
					end
				end
			end

		end

		if current_environment.IsRuntime(self) then tbl:RemoveRedundantNilValues() end

		analyzer_state.PopCurrentType(self, "table")
		return tbl
	end,
}
