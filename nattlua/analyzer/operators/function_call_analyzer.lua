--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
--[[#local type { TFunction, TRange } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TTuple } = import("~/nattlua/types/kinds.lua")]]
local ipairs = _G.ipairs
local math = _G.math
local ipairs = _G.ipairs
local type = _G.type
local math = _G.math
local table = _G.table
local debug = _G.debug
local assert = _G.assert
local current_environment = require("nattlua.analyzer.base.current_environment")
local lua_functions = require("nattlua.analyzer.base.lua_functions")
local error_handling = require("nattlua.analyzer.base.error_handling")
local scopes = require("nattlua.analyzer.base.scopes")
local Tuple = require("nattlua.types.tuple").Tuple
local Table = require("nattlua.types.table").Table
local Union = require("nattlua.types.union").Union
local Any = require("nattlua.types.any").Any
local Function = require("nattlua.types.function").Function
local LString = require("nattlua.types.string").LString
local LNumber = require("nattlua.types.number").LNumber
local Number = require("nattlua.types.number").Number
local LNumberRange = require("nattlua.types.range").LNumberRange
local Symbol = require("nattlua.types.symbol").Symbol
local Nil = require("nattlua.types.symbol").Nil
local shared = require("nattlua.types.shared")
local error_messages = require("nattlua.error_messages")

local function should_expand(arg--[[#: TypeObject]], contract--[[#: TypeObject]])
	-- ranges are expanded into their min/max values
	if arg.Type == "range" then return true end

	if arg.Type == "union" then
		-- a function with several signatures is called as one, like the f of pcall(f)
		if contract.Type == "function" and arg:IsOverloads() then return false end

		if contract.Type == "union" and contract:IsNil() then return true end

		return contract.Type ~= "any"
	end

	return false
end

local function get_all_values(val--[[#: TypeObject]])--[[#: List<|TypeObject|>]]
	if val.Type == "range" then
		-- extract min and max as separate values like a union, not as a range
		-- TODO: also include Number, because we have no idea what's between the range
		return {val:GetMinNumber(), val:GetMaxNumber(), Number()}
	elseif val.Type ~= "union" then
		return {val}
	else
		local out = {}

		for i, v in ipairs(val:GetData()) do
			if v.Type == "range" then
				table.insert(out, v:GetMinNumber())
				table.insert(out, v:GetMaxNumber())
				-- this is important. we cannot assume the output of the funciton given a numeric range corresponds linearly to that range
				table.insert(out, Number())
			else
				table.insert(out, v)
			end
		end

		return out
	end
end

local function generate_combinations_iterative(argument_options--[[#: List<|List<|TypeObject|>|>]])
	local result = {{}}

	for arg_index = 1, #argument_options do
		local new_result = {}
		local new_index = 1

		for _, combination in ipairs(result) do
			for _, value in ipairs(argument_options[arg_index]) do
				local new_combination = {}

				for i, v in ipairs(combination) do
					new_combination[i] = v
				end

				new_combination[#combination + 1] = value
				new_result[new_index] = new_combination
				new_index = new_index + 1
			end
		end

		result = new_result
	end

	return result
end

local max_combinations = 2000

local function is_above_limit(argument_options--[[#: List<|List<|TypeObject|>|>]])
	local total = 1

	for i = 1, #argument_options do
		total = total * #argument_options[i]

		if total > max_combinations then return total, true end
	end

	return total, false
end

local function unpack_union_tuples(obj--[[#: TypeObject]], input--[[#: TTuple]])
	local input_signature = (obj--[[# as TFunction]]):GetInputSignature()
	local len = input_signature:GetSafeLength(input)
	local packed_args = input:ToTable(len)

	if #packed_args == 0 and len == 1 then
		local first = assert(input_signature:GetFirstValue())

		if first and first.Type == "any" or first.Type == "nil" then
			packed_args = {first:Copy()}
		end
	end

	if (obj--[[# as TFunction]]):GetPreventInputArgumentExpansion() then return {packed_args} end

	-- Build a list of all possible values for each argument
	local argument_options = {}
	local has_expandable_args = false

	for i, val in ipairs(packed_args) do
		-- the arguments are as many as the signature has, see GetSafeLength
		if should_expand(val, assert(input_signature:GetWithNumber(i))) then
			argument_options[i] = get_all_values(val)
			has_expandable_args = true
		else
			argument_options[i] = {val} -- Single option for non-expandable args
		end
	end

	-- If nothing needs expansion, return original arguments
	if not has_expandable_args then return {packed_args} end

	local total_combinations, is_above_limit = is_above_limit(argument_options)

	if is_above_limit then
		return nil,
		error_messages.too_many_combinations(total_combinations, max_combinations)
	end

	return generate_combinations_iterative(argument_options)
end

-- one of several functions, like the iterators that ipairs gives for a union of lists, gives what any of them gives
local function call_any_of(a--[[#: Function]], b--[[#: Function]])--[[#: Function]]
	return function(...--[[#: ...TypeObject]])
		local results_a, results_b = {a(...)}, {b(...)}
		local out = {}

		for i = 1, math.max(#results_a, #results_b) do
			local union = Union({results_a[i] or Nil()})
			union:AddType(results_b[i] or Nil())
			out[i] = union:Simplify()
		end

		return table.unpack(out)
	end
end

local function call_and_collect(analyzer--[[#: Analyzer]], obj--[[#: TypeObject]], arguments--[[#: List<|TypeObject|>]], ret--[[#: TTuple]])--[[#: TTuple | nil]]
	local tuple = lua_functions.LuaTypesToTuple{
		lua_functions.CallLuaTypeFunction(analyzer, assert((obj--[[# as TFunction]]):GetAnalyzerFunction()), (obj--[[# as TFunction]]):GetScope() or scopes.GetScope(analyzer), arguments),
	}

	if tuple:IsTooLongForSet() then return tuple end

	for i = 1, tuple:GetElementCount() do
		local v = assert(tuple:GetWithNumber(i))
		local existing = ret:GetWithNumber(i)

		if existing then
			local func = v.Type == "function" and v:GetAnalyzerFunction()
			local existing_func = existing.Type == "function" and existing:GetAnalyzerFunction()

			-- a union would only keep one of them
			if
				func and
				existing_func and
				func ~= existing_func and
				shared.Equal(existing--[[# as TypeObject]], v)
			then
				local either = existing:Copy()
				either:SetAnalyzerFunction(call_any_of(existing_func, func))
				ret:Set(i, either)
			elseif existing.Type == "union" then
				existing:AddType(v)
			else
				ret:Set(i, Union({v, existing}))
			end
		else
			ret:Set(i, v)
		end
	end
end

return function(analyzer--[[#: Analyzer]], obj--[[#: TypeObject]], input--[[#: TTuple]])--[[#: (TTuple, nil) | (false, Reason)]]
	local input_signature = (obj--[[# as TFunction]]):GetInputSignature()
	local output_signature = (obj--[[# as TFunction]]):GetOutputSignature()

	do
		local new_tup, errors

		if (obj--[[# as TFunction]]):GetPreventInputArgumentExpansion() then
			new_tup, errors = input:SubsetWithoutExpansionOrFallbackWithTuple(input_signature, true)
		elseif current_environment.IsTypesystem(analyzer) then
			new_tup, errors = input:SubsetOrFallbackWithTuple(input_signature)
		else
			new_tup, errors = input:SubsetWithoutExpansionOrFallbackWithTuple(input_signature)
		end

		for _, error in ipairs(errors) do
			local reason, a, b, i = table.unpack(error)
			error_handling.Error(analyzer, error_messages.argument(i, error_messages.because(error_messages.subset(a, b), reason)), error_handling.GetArgumentNode(analyzer, i))
		end

		input = new_tup
	end

	-- an analyzer function is given what its arguments are, which is what of them is not nil where it does not take nil
	-- and nil is unchecked, as a function body sees the type of its argument
	if shared.IsNilUnchecked() and current_environment.IsRuntime(analyzer) then
		local copied = false

		for i, v in ipairs(input:GetData()) do
			local contract = input_signature:GetWithNumber(i)

			if contract and v.Type ~= "tuple" and v:CanBeNil() and not contract:CanBeNil() then
				local without = v.Type == "union" and v:Copy():RemoveType(Nil()) or contract

				if without.Type == "union" and without:IsEmpty() then without = contract end

				if not copied then
					input = input:Copy()
					copied = true
				end

				input:Set(i, without)
			end
		end
	end

	if (obj--[[# as TFunction]]):IsLiteralFunction() then
		for _, v in ipairs(input:GetData()) do
			if v.Type ~= "function" and not v:IsLiteral() then
				return output_signature:CopyForReturn()
			end
		end
	end

	if current_environment.IsTypesystem(analyzer) then
		return lua_functions.LuaTypesToTuple{
			lua_functions.CallLuaTypeFunction(analyzer, 
				assert((obj--[[# as TFunction]]):GetAnalyzerFunction()),
				(obj--[[# as TFunction]]):GetScope() or scopes.GetScope(analyzer),
				input:ToTableWithoutExpansion()
			),
		}
	end

	-- Handle infinite tuples
	if
		input:GetElementCount() == math.huge and
		input_signature:GetElementCount() == math.huge
	then
		input = Tuple({assert(input:GetWithNumber(1))})
	end

	local ret = Tuple()
	local combinations, error_msg = unpack_union_tuples(obj, input)

	if not combinations then
		error_handling.Error(analyzer, error_msg)
		return output_signature:CopyForReturn()
	end

	for _, arguments in ipairs(combinations) do
		local t = call_and_collect(analyzer, obj, arguments, ret)

		if t then return t end
	end

	-- Check against output signature
	if not output_signature:IsEmpty() then
		local new_tup, err = ret:SubsetOrFallbackWithTuple(output_signature)

		for i, v in ipairs(err) do
			local reason, a, b, i = table.unpack(v)
			error_handling.Error(analyzer, error_messages.return_(i, error_messages.because(error_messages.subset(a, b), reason)))
		end

		ret = new_tup
	end

	return ret
end
