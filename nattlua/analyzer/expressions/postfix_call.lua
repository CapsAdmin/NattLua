--[[#local type { TTuple } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
local table = _G.table
local math_huge = _G.math.huge
local ipairs = _G.ipairs
local analysis = require("nattlua.analyzer.base.analysis")
local current_environment = require("nattlua.analyzer.base.current_environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local AnalyzeImport = require("nattlua.analyzer.expressions.import").AnalyzeImport
local AnalyzeRequire = require("nattlua.analyzer.expressions.require").AnalyzeRequire
local error_handling = require("nattlua.analyzer.base.error_handling")
local Union = require("nattlua.types.union").Union
local Tuple = require("nattlua.types.tuple").Tuple
local Nil = require("nattlua.types.symbol").Nil
local Any = require("nattlua.types.any").Any

local function normalize_tuples(self--[[#: Analyzer]], callable--[[#: TypeObject]], types--[[#: List<|TypeObject|>]])
	local is_typesystem = current_environment.IsTypesystem(self)

	if
		#types == 1 and
		types[1].Type == "tuple" and
		(
			not is_typesystem or
			callable.Type == "function" and
			callable:GetInputSignature():GetTupleLength() == math_huge
		)
	then
		return types[1]
	end

	if is_typesystem then return Tuple(types) end

	local temp = {}--[[# as List<|TypeObject|>]]
	local temp_i = 1

	for i, v in ipairs(types) do
		if v.Type == "tuple" then
			if i == #types then
				temp[temp_i] = v
				temp_i = temp_i + 1
			else
				local obj = v:GetWithNumber(1)

				if obj then
					temp[temp_i] = obj
					temp_i = temp_i + 1
				end
			end
		elseif v.Type == "union" and i ~= #types and v:HasTuples() then
			-- a call that returns one of several tuples gives its first value when it is not the last argument
			temp[temp_i] = v:GetAtTupleIndexUnion(1) or Nil()
			temp_i = temp_i + 1
		else
			temp[temp_i] = v
			temp_i = temp_i + 1
		end
	end

	local first = temp[1]

	if first and not temp[2] and first.Type ~= "tuple" and first.Type ~= "union" then return Tuple({first}) end

	local arguments = Tuple(temp)
	-- the values of a call that returns one of several tuples know which of them they are from, like the values of
	-- local a, b = f() do
	local last_position = #temp
	local last = temp[last_position]
	local tuples = last and last.Type == "union" and last:HasTuples() and last
	temp = {}

	for i = 1, 128 do
		local v, is_inf = arguments:GetAtTupleIndex(i)

		if v and v.Type == "tuple" or is_inf then
			-- inf tuple
			temp[i] = v or Any()

			break
		end

		if not v then break end

		if tuples and i >= last_position and v.Type == "union" then
			v:SetTupleSourceUnion(tuples, i - last_position + 1)
		end

		temp[i] = v
	end

	return Tuple(temp)
end

local function postfix_call(
	self--[[#: Analyzer]],
	self_arg--[[#: TypeObject | nil]],
	node--[[#: Nodes["expression_postfix_call"] ]],
	callable--[[#: TypeObject]],
	args--[[#: List<|TypeObject|>]]
)
	local types = {self_arg}--[[# as List<|TypeObject|>]]

	for _, arg in ipairs(args) do
		types[#types + 1] = arg
	end

	local arguments = normalize_tuples(self, callable, types)
	analyzer_state.PushCurrentExpression(self, node)
	local ret, err = self:Call(callable, arguments, node)
	analyzer_state.PopCurrentExpression(self)

	if not ret then
		error_handling.Error(self, err)

		if callable.Type == "function" and callable:IsExplicitOutputSignature() then
			return callable:GetOutputSignature():CopyForReturn()
		end
	end

	return ret, err
end

return {
	AnalyzePostfixCall = function(self--[[#: Analyzer]], node--[[#: Nodes["expression_postfix_call"] ]])
		-- the require function gives the types of a module that has a definition, not the file the parser found
		if
			node.require_expression and
			not (self.config.module_definitions and self.config.module_definitions[node.key])
		then
			return AnalyzeRequire(self, node, node.key)
		end

		if
			node.import_expression and
			node.left.Type == "expression_value" and
			node.left.value.sub_type ~= "dofile" and
			node.left.value.sub_type ~= "loadfile"
		then
			return AnalyzeImport(self, node, node.path)
		end

		current_environment.PushAnalyzerEnvironment(self, node.type_call and "typesystem" or "runtime")
		local callable = self:AnalyzeExpression(node.left)

		-- Handle safe navigation: if callable is certainly nil, return nil immediately
		if node.safe_navigation and callable:IsCertainlyNil() then
			current_environment.PopAnalyzerEnvironment(self)
			return Nil()
		end

		local self_arg

		if
			self.self_arg_stack and
			node.left.Type == "expression_binary_operator" and
			node.left.value.sub_type == ":"
		then
			self_arg = table.remove(self.self_arg_stack)

			if current_environment.IsRuntime(self) then self_arg = error_handling.GetFirstValue(self, self_arg) end
		end

		local returned_tuple = nil--[[# as nil | TypeObject]]
		-- the arguments are the same whatever self is, so a:b(c:d()) with a union a does not analyze c:d() again
		-- for each of a's members
		local args = analysis.AnalyzeExpressions(self, node.expressions)

		-- a:b() with a union calls each of them with its own b, not with all the b's there are. When b is one method of
		-- them all whose self is typed by its class, what it does is the same for each of them and it is called once
		local method = callable.Type == "union" and #callable:GetData() == 1 and callable:GetData()[1] or callable

		if
			self_arg and
			self_arg.Type == "union" and
			node.left.Type == "expression_binary_operator" and
			not (method.Type == "function" and method:IsTypedSelf())
		then
			local key = self:AnalyzeExpression(assert(node.left.right))
			local results = Union()

			for _, self_arg in ipairs(self_arg:GetData()) do
				-- one that does not have b was reported when b was looked up
				local own = self:IndexOperator(self_arg, key)
				local tup = own and postfix_call(self, self_arg, node, own, args)

				if tup then
					-- all of what it returns, local val, err = x:b() is told by each of them together. What any returns
					-- is any number of anything, which is any to the others
					local val = self_arg.Type == "any" and Any() or
						tup.Type == "tuple" and
						tup:HasOneValue() and
						tup:GetWithNumber(1) or
						tup

					if not (val.Type == "union" and val:IsEmpty()) then results:AddType(val) end
				end
			end

			if not results:IsEmpty() then
				-- like a function that returns a union of tuples, it is in a tuple
				returned_tuple = results:HasTuples() and Tuple({results}) or results
			end
		end

		if not returned_tuple then
			local val, err = postfix_call(self, self_arg, node, callable, args)

			if not val then return val, err end

			returned_tuple = val
		end

		current_environment.PopAnalyzerEnvironment(self)

		-- TUPLE UNPACK MESS
		if node:GetToken("wrap(") and returned_tuple.Type == "tuple" then
			-- (f()) is the first value, or nil when there is none
			returned_tuple = (returned_tuple--[[# as TTuple]]):GetWithNumber(1) or Nil()
		end

		if current_environment.IsTypesystem(self) then
			if
				returned_tuple and
				returned_tuple.Type == "tuple" and
				returned_tuple:HasOneValue()
			then
				returned_tuple = assert((returned_tuple--[[# as TTuple]]):GetWithNumber(1))
			end
		end

		return returned_tuple
	end,
}
