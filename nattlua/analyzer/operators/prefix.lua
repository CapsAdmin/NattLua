--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TTuple, TTable } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
local ipairs = ipairs
local error = error
local tostring = tostring
local current_environment = require("nattlua.analyzer.base.current_environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local as_numeric = require("nattlua.analyzer.operators.binary").AsNumeric
local error_handling = require("nattlua.analyzer.base.error_handling")
local mutator_helpers = require("nattlua.analyzer.mutator_helpers")
local Union = require("nattlua.types.union").Union
local shared = require("nattlua.types.shared")
local integer = require("nattlua.types.integer")
local Nil = require("nattlua.types.symbol").Nil
local error_messages = require("nattlua.error_messages")
local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString
local StringPattern = require("nattlua.types.string").StringPattern
local Boolean = require("nattlua.types.union").Boolean
local False = require("nattlua.types.symbol").False
local True = require("nattlua.types.symbol").True
local Any = require("nattlua.types.any").Any
local Tuple = require("nattlua.types.tuple").Tuple
local LNumber = require("nattlua.types.number").LNumber
local Number = require("nattlua.types.number").Number
local LNumberRange = require("nattlua.types.range").LNumberRange
local MAX_STRING_LENGTH = require("nattlua.types.number").MAX_STRING_LENGTH
local MAX_TABLE_LENGTH = require("nattlua.types.number").MAX_TABLE_LENGTH


local function metatable_function(analyzer--[[#: Analyzer]], meta_method--[[#: string]], obj--[[#: TTable]], node--[[#: Node]])--[[#: TypeObject | nil]]
	local meta = obj:GetMetaTable()

	if meta then
		local func = meta:Get(LString(meta_method))

		if func then
			return error_handling.Assert(analyzer, ((analyzer:Call(func, Tuple({obj}), node))--[[# as TTuple]]):GetWithNumber(1))
		end
	end
end

local function Prefix(analyzer--[[#: Analyzer]], node--[[#: Nodes["expression_prefix_operator"] ]], r--[[#: TypeObject]])--[[#: (TypeObject, nil) | (false, Reason)]]
	local op = node.value:GetValueString()

	if r.Type == "tuple" then r = r:GetWithNumber(1) or Nil() end

	if current_environment.IsTypesystem(analyzer) then
		if op == "unique" then
			if r.Type ~= "table" then
				return false, error_messages.unique_must_be_table(r)
			end

			r:MakeUnique(true)
			return r
		elseif op == "$" then
			local pattern = r.Type == "string" and r:GetData()

			if not pattern then
				return false, error_messages.string_pattern_invalid_construction(r)
			end

			return StringPattern(pattern)
		elseif op == "|" then
			return r
		end
	end

	local num = as_numeric(r) or r.Type == "integer" and r

	if op == "not" or op == "!" then
		if r:IsTruthy() and r:IsFalsy() then
			return Boolean()
		elseif r:IsTruthy() then
			return False()
		elseif r:IsFalsy() then
			return True()
		end
	elseif op == "-" then
		if r.Type == "table" then
			local res = metatable_function(analyzer, "__unm", r, node)

			if res then return res end
		elseif num then
			if r.Type == "integer" and current_environment.IsRuntime(analyzer) then
				return integer.Fresh(num:PrefixOperator(op))
			end

			return num:PrefixOperator(op)
		elseif r.Type == "any" then
			return r
		end
	elseif op == "~" then
		if r.Type == "table" then
			local res = metatable_function(analyzer, "__bnot", r, node)

			if res then return res end
		elseif num then
			if r.Type == "integer" and current_environment.IsRuntime(analyzer) then
				return integer.Fresh(num:PrefixOperator(op))
			end

			return num:PrefixOperator(op)
		elseif r.Type == "any" then
			return r
		end
	elseif op == "+" then
		if num then
			return num:PrefixOperator(op)
		elseif r.Type == "any" then
			return r
		end
	elseif op == "#" then
		if r.Type == "table" then
			local res = metatable_function(analyzer, "__len", r, node)

			if res then return res end

			local len = mutator_helpers.GetArrayLengthFromTable(analyzer, r)

			-- the length of a table annotated as {[1 .. inf] = T} is still one that luajit can find
			if len.Type == "range" and len:GetMax() > MAX_TABLE_LENGTH then
				len = LNumberRange(math.max(0, math.min(len:GetMin(), MAX_TABLE_LENGTH)), MAX_TABLE_LENGTH)
			end

			if len.Type == "number" or len.Type == "range" then
				-- the length can be one that is not only of this table, like a number that is shared
				len = len:Copy()
				len.NextAfterTable = nil
				-- Tag with the contract table if it exists, since Get() is called on the contract
				local contract = r:GetContract()

				if contract and contract ~= r and contract.Type == "table" then
					len.LengthSourceTable = contract
				else
					len.LengthSourceTable = r
				end
			end

			return len
		elseif r.Type == "string" then
			local str = r:GetData()

			if str then return LNumber(#str) end

			return LNumberRange(0, MAX_STRING_LENGTH)
		elseif r.Type == "any" then
			return r
		end
	end

	return false, error_messages.no_operator(op, r)
end

return {
	Prefix = function(analyzer--[[#: Analyzer]], node--[[#: Nodes["expression_prefix_operator"] ]])
		if current_environment.IsTypesystem(analyzer) then
			if node.value.sub_type == "typeof" then
				current_environment.PushAnalyzerEnvironment(analyzer, "runtime")
				analyzer_state.PushNilAccessAllowed(analyzer)
				local obj = analyzer:AnalyzeExpression(node.right)
				local upvalue = node.right.Type == "expression_value" and
					variables.FindLocalUpvalue(analyzer, LString(node.right.value:GetValueString()))
				obj = variables.GetTypesystemView(analyzer, obj, upvalue or nil)
				analyzer_state.PopNilAccessAllowed(analyzer)
				current_environment.PopAnalyzerEnvironment(analyzer)
				return obj
			end
		end

		local r = analyzer:AnalyzeExpression(node.right)

		if node.value.sub_type == "ref" or node.value.sub_type == "|" then
			return r
		end

		-- a call expression evaluates to a tuple, we want to look at its first value
		if r.Type == "tuple" then r = r:GetWithNumber(1) or Nil() end

		if r.Type == "union" then
			local new_union = Union()

			for _, r in ipairs(r:GetData()) do
				local res, err = Prefix(analyzer, node, r)

				if not res then
					if not (r:IsNil() and shared.IsNilUnchecked()) then error_handling.Error(analyzer, err) end
				else
					new_union:AddType(res)
				end
			end

			return new_union:Simplify()
		end

		return Prefix(analyzer, node, r)
	end,
}
