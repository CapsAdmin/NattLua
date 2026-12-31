--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TNumber, TRange, TString, TUnion, TTable } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
local tostring = tostring
local ipairs = ipairs
local tonumber = tonumber
local table = _G.table
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local node_results = require("nattlua.analyzer.base.node_results")
local current_environment = require("nattlua.analyzer.base.current_environment")
local control_flow = require("nattlua.analyzer.control_flow")
local error_handling = require("nattlua.analyzer.base.error_handling")
local LStringConcat = require("nattlua.types.string").LStringConcat
local LString = require("nattlua.types.string").LString
local String = require("nattlua.types.string").String
local Any = require("nattlua.types.any").Any
local Tuple = require("nattlua.types.tuple").Tuple
local Union = require("nattlua.types.union").Union
local True = require("nattlua.types.symbol").True
local Boolean = require("nattlua.types.union").Boolean
local Symbol = require("nattlua.types.symbol").Symbol
local False = require("nattlua.types.symbol").False
local Nil = require("nattlua.types.symbol").Nil
local LNumber = require("nattlua.types.number").LNumber
local Number = require("nattlua.types.number").Number
local LNumberRange = require("nattlua.types.range").LNumberRange
local integer = require("nattlua.types.integer")
local NextAbove = require("nattlua.types.number").NextAbove
local NextBelow = require("nattlua.types.number").NextBelow
local math_huge = math.huge
local shared = require("nattlua.types.shared")
local error_messages = require("nattlua.error_messages")
local ARITHMETIC_OPS = {
	["+"] = "__add",
	["-"] = "__sub",
	["*"] = "__mul",
	["/"] = "__div",
	["/idiv/"] = "__idiv",
	["%"] = "__mod",
	["^"] = "__pow",
	["&"] = "__band",
	["|"] = "__bor",
	["~"] = "__bxor",
	["<<"] = "__lshift",
	[">>"] = "__rshift",
}
local COMPARISON_OPS = {
	["<"] = "__lt",
	["<="] = "__le",
	[">"] = "__lt",
	[">="] = "__le",
}

local function metatable_function(
	self--[[#: Analyzer]],
	node--[[#: Node]],
	meta_method--[[#: string]],
	l--[[#: TypeObject]],
	r--[[#: TypeObject]]
)--[[#: TypeObject | nil]]
	local r_metatable = (r.Type == "table" or r.Type == "string") and r:GetMetaTable()
	local l_metatable = (l.Type == "table" or l.Type == "string") and l:GetMetaTable()

	if r_metatable or l_metatable then
		local key = LString(meta_method)
		local func = (
				l_metatable and
				l_metatable:Get(key)
			) or
			(
				r_metatable and
				r_metatable:Get(key)
			)

		if not func then return end

		if func.Type ~= "function" then return func end

		local tup, err = self:Call(func, Tuple({l, r}), node)

		if tup then return tup:GetWithNumber(1) end

		return error_handling.Assert(self, tup, err)
	end
end

local function logical_cmp_cast(val--[[#: boolean | nil]], err--[[#: Reason | string | nil]])--[[#: (TypeObject, nil) | (false, Reason)]]
	if val == false and err then
		return false, type(err) == "string" and error_messages.plain_error(err) or err
	end

	if val == nil then
		return Boolean()
	elseif val == true then
		return True()
	else
		return False()
	end
end

local REL_CMP = {
	["<"] = {
		fn = function(a--[[#: number]], b--[[#: number]])--[[#: boolean]]
			return a < b
		end,
		always_true = function(lm--[[#: number]], lx--[[#: number]], rm--[[#: number]], rx--[[#: number]])--[[#: boolean]]
			return lx < rm
		end,
		always_false = function(lm--[[#: number]], lx--[[#: number]], rm--[[#: number]], rx--[[#: number]])--[[#: boolean]]
			return lm >= rx
		end,
	},
	[">"] = {
		fn = function(a--[[#: number]], b--[[#: number]])--[[#: boolean]]
			return a > b
		end,
		always_true = function(lm--[[#: number]], lx--[[#: number]], rm--[[#: number]], rx--[[#: number]])--[[#: boolean]]
			return lm > rx
		end,
		always_false = function(lm--[[#: number]], lx--[[#: number]], rm--[[#: number]], rx--[[#: number]])--[[#: boolean]]
			return lx <= rm
		end,
	},
	["<="] = {
		fn = function(a--[[#: number]], b--[[#: number]])--[[#: boolean]]
			return a <= b
		end,
		always_true = function(lm--[[#: number]], lx--[[#: number]], rm--[[#: number]], rx--[[#: number]])--[[#: boolean]]
			return lx <= rm
		end,
		always_false = function(lm--[[#: number]], lx--[[#: number]], rm--[[#: number]], rx--[[#: number]])--[[#: boolean]]
			return lm > rx
		end,
	},
	[">="] = {
		fn = function(a--[[#: number]], b--[[#: number]])--[[#: boolean]]
			return a >= b
		end,
		always_true = function(lm--[[#: number]], lx--[[#: number]], rm--[[#: number]], rx--[[#: number]])--[[#: boolean]]
			return lm >= rx
		end,
		always_false = function(lm--[[#: number]], lx--[[#: number]], rm--[[#: number]], rx--[[#: number]])--[[#: boolean]]
			return lx < rm
		end,
	},
}

-- a number that is not literal, or a range of numbers, see as_numeric
local function get_range_bounds(t--[[#: TNumber | TRange]])--[[#: number | false, number | false]]
	if t.Type == "range" then return t:GetMin(), t:GetMax() end

	return t:GetData(), t:GetData()
end

local function number_comparison(self--[[#: Analyzer]], l--[[#: TNumber | TRange]], r--[[#: TNumber | TRange]], op--[[#: string]])--[[#: (TypeObject, nil) | (false, Reason)]]
	if REL_CMP[op] then
		-- Literal constant folding
		local l_val = l.Type == "number" and l:GetData()
		local r_val = r.Type == "number" and r:GetData()

		if l_val and r_val then
			return REL_CMP[op].fn(l_val, r_val) and True() or False()
		end

		-- Range-based constant folding
		local l_min, l_max = get_range_bounds(l)
		local r_min, r_max = get_range_bounds(r)

		if l_min and l_max and r_min and r_max then
			local rel = REL_CMP[op]

			if rel.always_true(l_min, l_max, r_min, r_max) then return True() end

			if rel.always_false(l_min, l_max, r_min, r_max) then return False() end
		end

		return Boolean()
	end

	-- Equality operators: == and ~=
	-- NaN handling: NaN == NaN is false, NaN ~= NaN is true
	if l:IsNan() or r:IsNan() then
		return logical_cmp_cast(op == "~=")
	end

	local a_min, a_max = get_range_bounds(l)
	local b_min, b_max = get_range_bounds(r)
	a_min, a_max = a_min or -math_huge, a_max or math_huge
	b_min, b_max = b_min or -math_huge, b_max or math_huge
	local equal = nil--[[# as boolean | nil]]

	if a_max < b_min or b_max < a_min then
		equal = false
	elseif a_min == a_max and b_min == b_max and a_min == b_min then
		equal = true
	end

	if equal == nil then return logical_cmp_cast(nil) end

	if op ~= "==" then return logical_cmp_cast(not equal) end

	return logical_cmp_cast(equal)
end

local Binary

-- what is a number to arithmetic and comparisons: a number, or a range of numbers (a range can be of cdata)
local function as_numeric(obj--[[#: TypeObject]])--[[#: TNumber | TRange | false]]
	if obj.Type == "number" then return obj end

	if obj.Type == "range" and obj:IsNumeric() then return obj end

	return false
end

-- an integer with an integer or a number, which is converted to an integer, see TInteger.BinaryOperator
local function with_integer(l--[[#: TypeObject]], r--[[#: TypeObject]])--[[#: boolean]]
	return (
			l.Type == "integer" or
			r.Type == "integer"
		)
		and
		(
			l.Type == "integer" or
			as_numeric(l) ~= false
		)
		and
		(
			r.Type == "integer" or
			as_numeric(r) ~= false
		)
end

-- a literal string that is a number is that number to arithmetic with a literal number
local function coerce_number(l--[[#: TypeObject]], r--[[#: TypeObject]])--[[#: TypeObject, TypeObject]]
	if l.Type == "number" and r.Type == "string" then
		local data = r:GetData()
		local num = l:IsLiteral() and data and tonumber(data)

		if num then r = LNumber(num) end
	elseif l.Type == "string" and r.Type == "number" then
		local data = l:GetData()
		local num = r:IsLiteral() and data and tonumber(data)

		if num then l = LNumber(num) end
	elseif l.Type == "string" and r.Type == "string" then
		local ldata, rdata = l:GetData(), r:GetData()
		local lnum = ldata and tonumber(ldata)
		local rnum = rdata and tonumber(rdata)

		if lnum and rnum then
			l = LNumber(lnum)
			r = LNumber(rnum)
		end
	end

	return l, r
end

-- Helper to detect cdata types (checks both LuaType and TypeOverride), a pointer that can be null is a table
local function as_cdata(t--[[#: TypeObject]])--[[#: TTable | false]]
	if t.Type ~= "table" then return false end

	if t:GetLuaType() == "cdata" or t.TypeOverride == "cdata" then return t end

	return false
end

local function is_cdata_or_cdata_union(t--[[#: TypeObject]])--[[#: boolean]]
	if as_cdata(t) then return true end

	if t.Type == "union" then
		for _, member in ipairs(t:GetData()) do
			if as_cdata(member) then return true end
		end
	end

	return false
end


-- a ?? b is a when it is not nil, so the nil of a is not in it
local function coalesce(l--[[#: TypeObject]], r--[[#: TypeObject]])--[[#: TypeObject]]
	local out = Union()

	for _, member in ipairs(l.Type == "union" and l:GetData() or {l}) do
		if not member:IsNil() then out:AddType(member) end
	end

	out:AddType(r)
	return out:Simplify()
end

-- what an and, or or ?? gives is one of its sides, a table is the same table and not a copy of it, which would also
-- copy every table it refers to. What Any(), Nil(), LNumber(1) give is not of a variable, and is not written to
local function operand(obj--[[#: TypeObject]])--[[#: TypeObject]]
	if obj.Type == "table" or obj:IsShareable() then return obj end

	return obj:Copy()
end

function Binary(
	self--[[#: Analyzer]],
	node--[[#: Node]],
	l--[[#: TypeObject]],
	r--[[#: TypeObject]],
	op--[[#: string]]
)--[[#: (TypeObject, nil) | (false, Reason | string)]]
	if l.Type == "any" or r.Type == "any" then
		-- an equality is a boolean, also when __eq is called
		if op == "==" or op == "~=" or op == "!=" then return Boolean() end

		-- an and gives the left side only when it is nil or false
		if op == "and" and r.Type ~= "any" then return Union({Nil(), False(), r}) end

		return Any()
	end

	if op == "and" then
		-- boolean and boolean
		if l:IsUncertain() or r:IsUncertain() then return Union({l, r}) end

		-- true and false
		if l:IsTruthy() and r:IsFalsy() then return operand(r) end

		-- false and true
		if l:IsFalsy() and r:IsTruthy() then return operand(l) end

		-- true and true
		if l:IsTruthy() and r:IsTruthy() then return operand(r) end

		-- false and false
		return operand(l)
	elseif op == "or" then
		-- boolean or boolean
		if l:IsUncertain() or r:IsUncertain() then return Union({l, r}) end

		-- true or boolean
		if l:IsTruthy() then return operand(l) end

		-- false or true
		if r:IsTruthy() then return operand(r) end

		return operand(r)
	elseif op == "??" then
		if l.Type == "any" or r.Type == "any" then return Any() end

		if l:IsCertainlyNil() then return operand(r) end

		if l:IsCertainlyNotNil() then return operand(l) end

		return coalesce(l, r)
	elseif op == "==" or op == "!=" or op == "~=" then
		local is_not_equal = op == "~=" or op == "!="
		local meta_method = "__eq"
		local res = metatable_function(self, node, meta_method, l, r)

		if res then
			if is_not_equal and res:IsLiteral() then
				res = not res:GetData() and True() or False()
			end

			return res
		end

		if with_integer(l, r) then
			local equal = integer.Compare(l, r, "==")

			if equal == nil then return Boolean() end

			return logical_cmp_cast(equal ~= is_not_equal)
		end

		local nl, nr = as_numeric(l), as_numeric(r)

		if nl and nr then
			local res = number_comparison(self, nl, nr, op)

			if res then return res end
		end

		-- cdata pointers can be null, and null cdata == nil is true in LuaJIT
		if
			(
				is_cdata_or_cdata_union(l) and
				r:IsNil()
			) or
			(
				is_cdata_or_cdata_union(r) and
				l:IsNil()
			)
		then
			-- a pointer that == nil is NULL, which the refinements say of the condition it is in
			return Boolean()
		end

		if l.Type ~= r.Type then return is_not_equal and True() or False() end

		if is_not_equal then
			local val, err = shared.LogicalComparison(l, r, "==", current_environment.GetCurrentAnalyzerEnvironment(self))

			if val ~= nil then val = not val end

			return logical_cmp_cast(val, err)
		end

		return logical_cmp_cast(shared.LogicalComparison(l, r, op, current_environment.GetCurrentAnalyzerEnvironment(self)))
	elseif op == "." or op == ":" then
		-- x.@Name is what the analyzer knows of x, at runtime it would be a field that the emitted code can not read
		if
			op == "." and
			r.Type == "string" and
			r:IsLiteral() and
			r:GetData():sub(1, 1) == "@" and
			current_environment.IsRuntime(self)
		then
			return false, error_messages.special_field_at_runtime(r)
		end

		return self:IndexOperator(l, r)
	elseif op == "?." then
		-- Safe navigation: if l is nil, return nil; otherwise, index into l
		if l.Type == "any" then return Any() end

		if l:IsCertainlyNil() then return Nil() end

		local result = self:IndexOperator(l, r)

		if result then return result end

		return Nil()
	elseif op == ".." then
		if
			(
				l.Type == "string" and
				r.Type == "string"
			)
			or
			(
				(
					l.Type == "number" or
					l.Type == "range"
				)
				and
				r.Type == "string"
			)
			or
			(
				(
					l.Type == "number" or
					l.Type == "range"
				)
				and
				r.Type == "number"
			)
			or
			(
				l.Type == "string" and
				(
					r.Type == "number" or
					r.Type == "range"
				)
			)
		then
			-- a range is not literal, so it is only known to be a string
			local lv = l.Type ~= "range" and l:GetData()
			local rv = r.Type ~= "range" and r:GetData()

			if lv and rv then return LStringConcat(l, r, lv, rv) end

			return String()
		end

		local res = metatable_function(self, node, "__concat", l, r)

		if res then return res end
	elseif ARITHMETIC_OPS[op] then
		if with_integer(l, r) then
			local res, err = integer.BinaryOperator(l, r, op)

			if res and current_environment.IsRuntime(self) then return integer.Fresh(res) end

			return res, err
		end

		do -- arithmetic can be coerced to a number
			local cl, cr = coerce_number(l, r)
			local nl, nr = as_numeric(cl), as_numeric(cr)

			if nl and nr then
				local res, err = nl:BinaryOperator(nr, op)

				if not res then return false, assert(err) end

				if
					op == "+" and
					nl.LengthSourceTable and
					(res.Type == "number" or res.Type == "range") and
					not res:IsLiteral() and
					nr:IsLiteral() and
					nr:GetData() == 1
				then
					-- what the operator gives can be a number that is shared
					local index = res:Copy()
					index.DerivedKey = res.DerivedKey
					index.NextAfterTable = nl.LengthSourceTable
					return index
				end

				return res
			end
		end

		local res = metatable_function(self, node, ARITHMETIC_OPS[op], l, r)

		if res then return res end
	elseif COMPARISON_OPS[op] then
		if with_integer(l, r) then
			local res = integer.Compare(l, r, op)

			if res == nil then return Boolean() end

			return res and True() or False()
		end

		local nl, nr = as_numeric(l), as_numeric(r)

		if nl and nr then
			local res = number_comparison(self, nl, nr, op)

			if res then return res end
		end

		local res = metatable_function(self, node, COMPARISON_OPS[op], l, r)

		if res then return res end

		return logical_cmp_cast(shared.LogicalComparison(l, r, op))
	end

	return false, error_messages.binary(op, l, r)
end

-- the members of a union are not Equal to each other, so a union that is given the members of one is only compared
-- to the tables it got from elsewhere (others). Comparing every member to every other is what makes the result of
-- an operator on a big union of tables slow
local function add_member(union--[[#: TUnion]], obj--[[#: TypeObject]], seen--[[#: Map<|TypeObject, true|>]], others--[[#: List<|TypeObject|>]])
	if seen[obj] then return false end

	seen[obj] = true

	for i = 1, #others do
		if shared.Equal(others[i], obj) then return false end
	end

	union:AddDistinctType(obj)
	return true
end

-- what is not a member of the union it came from is compared to everything, and the members are compared to it
local function add_other(
	union--[[#: TUnion]],
	obj--[[#: TypeObject]],
	others--[[#: List<|TypeObject|>]],
	others2--[[#: List<|TypeObject|> | nil]]
)
	if obj.Type == "union" then
		for _, member in ipairs(obj:GetData()) do
			add_other(union, member, others, others2)
		end

		return
	end

	local len = #union:GetData()
	union:AddType(obj)

	if obj.Type == "table" and #union:GetData() > len then
		table.insert(others, obj)

		if others2 then table.insert(others2, obj) end
	end
end

-- the tables that == only compares by what they are, as they have no __eq
local function add_plain_tables(union--[[#: TUnion]], out--[[#: Map<|TypeObject, true|>]])
	local key = LString("__eq")

	for _, obj in ipairs(union:GetData()) do
		if obj.Type == "table" then
			local metatable = obj:GetMetaTable()

			if not metatable or not metatable:Get(key) then out[obj] = true end
		end
	end
end

-- how many pairs of values an operator of two unions is done for, before the literals of them are not told apart
local MAX_COMBINATIONS = 1024

local function widen_literals(union--[[#: TUnion]])--[[#: TUnion]]
	local out = Union()
	local has_string, has_number = false, false

	for _, obj in ipairs(union:GetData()) do
		if obj.Type == "string" then
			has_string = true
		elseif obj.Type == "number" or obj.Type == "range" then
			has_number = true
		else
			out:AddType(obj)
		end
	end

	if has_string then out:AddType(String()) end

	if has_number then out:AddType(Number()) end

	out:SetUpvalue(union:GetUpvalue())
	return out
end

local function BinaryWithUnion(
	self--[[#: Analyzer]],
	node--[[#: Node]],
	l--[[#: TypeObject]],
	r--[[#: TypeObject]],
	op--[[#: string]]
)--[[#: (TypeObject, nil) | (false, Reason | string)]]
	if l.Type == "any" or r.Type == "any" then
		if current_environment.IsRuntime(self) then
			if op == "==" or op == "~=" or op == "!=" then return Boolean() end

			if op == "and" and r.Type ~= "any" then return Union({Nil(), False(), r}) end
		end

		return Any()
	end

	if l.Type == "deferred" then l = l:Unwrap() end

	if r.Type == "deferred" then r = r:Unwrap() end

	if current_environment.IsTypesystem(self) then
		if op == "==" then
			return shared.Equal(l, r) and True() or False()
		elseif op == "~" then
			if l.Type == "union" then return l:Copy():RemoveType(r):Simplify() end

			return l
		elseif op == "&" or op == "extends" then
			if l.Type == "union" then l = l:Simplify() end

			if l.Type ~= "table" then
				return false, {"type " .. tostring(l) .. " cannot be extended"}
			end

			if r.Type ~= "table" then
				return false, {"type " .. tostring(l) .. " cannot be extended with " .. tostring(r)}
			end

			return l:Extend(r)
		elseif op == "supersetof" then
			return shared.IsSubsetOf(r, l) and True() or False()
		elseif op == "subsetof" then
			return shared.IsSubsetOf(l, r) and True() or False()
		elseif op == ".." then
			if l.Type == "tuple" and r.Type == "tuple" then
				return l:Copy():Concat(r)
			elseif l.Type == "string" and r.Type == "string" then
				local lv, rv = l:GetData(), r:GetData()

				if lv and rv then return LStringConcat(l, r, lv, rv) end

				return false, error_messages.binary(op, l, r)
			elseif l.Type == "number" and r.Type == "number" then
				local lv, rv = l:GetData(), r:GetData()

				if lv and rv then
					local dots = ".."

					-- 0<..1 and 0..<1 do not have the end the < is at
					if node.Type == "expression_binary_operator" then
						if node:GetToken("<..") then
							lv = NextAbove(lv)
							dots = "<" .. dots
						end

						if node:GetToken("..<") then
							rv = NextBelow(rv)
							dots = dots .. "<"
						end
					end

					if lv > rv then
						return false,
						{
							"the range " .. tostring(l) .. dots .. tostring(r) .. " has no numbers in it",
						}
					end

					if lv == rv then return LNumber(lv) end

					return LNumberRange(lv, rv)
				end

				return l:Copy()
			elseif l.Type == "integer" and r.Type == "integer" and l:IsLiteral() and r:IsLiteral() then
				local lv, rv = l:GetData(), r:GetData()

				if node.Type == "expression_binary_operator" then
					if node:GetToken("<..") then lv = lv + 1 end

					if node:GetToken("..<") then rv = rv - 1 end
				end

				if lv > rv then
					return false, {"the range " .. tostring(l) .. ".." .. tostring(r) .. " has no integers in it"}
				end

				return integer.LIntegerRange(lv, rv)
			end
		elseif op == "*" then
			local times = l.Type == "tuple" and r.Type == "number" and r:GetData()

			if times then return l:Copy():SetRepeat(times) end
		elseif op == "+" then
			if l.Type == "table" and r.Type == "table" then return l:Union(r) end
		end
	end

	if l.Type == "union" or r.Type == "union" then
		local upvalue = l:GetUpvalue()
		local original_l = l
		local original_r = r

		-- normalize l and r to be both unions to reduce complexity
		if l.Type ~= "union" and r.Type == "union" then
			l = Union({l})
			l:SetUpvalue(original_l:GetUpvalue())
		end

		if l.Type == "union" and r.Type ~= "union" then
			r = Union({r})
			r:SetUpvalue(original_r:GetUpvalue())
		end

		if l.Type == "union" and r.Type == "union" then
			-- what and/or give are the values of the operands, the others make a new one of each pair
			if
				op ~= "and" and
				op ~= "or" and
				op ~= "??" and
				#l:GetData() * #r:GetData() > MAX_COMBINATIONS and
				current_environment.IsRuntime(self)
			then
				l = widen_literals(l)
				r = widen_literals(r)
			end

			-- x + y where what is known of x and y together says which of them are together
			if
				op ~= "and" and
				op ~= "or" and
				op ~= "??" and
				op ~= "." and
				op ~= ":" and
				not REL_CMP[op] and
				op ~= "==" and
				op ~= "~=" and
				op ~= "!="
			then
				local paired, fact = self.narrowing:CorrelatedPairs(self, l, r)

				if paired then
					local new_union = Union()
					local by_world = {}

					for _, pair in ipairs(paired) do
						local res, err = Binary(self, node, pair[1], pair[2], op)

						if res then
							new_union:AddType(res)
							local world = by_world[pair[3]] or Union()
							world:AddType(res)
							by_world[pair[3]] = world
						elseif not ((pair[1]:IsNil() or pair[2]:IsNil()) and shared.IsNilUnchecked()) then
							error_handling.Error(self, err)
						end
					end

					local result = new_union:Simplify()

					for i, world in pairs(by_world) do
						by_world[i] = world:Simplify()
					end

					-- a result that can be shared, like the any of Any(), is not of this operation
					if not result:IsShareable() then self.narrowing:TagWorldValues(result, fact, by_world) end

					return result
				end
			end

			local new_union = Union()
			-- a table of the result that is from one side is compared to those from the other
			local seen_l, seen_r, others_l, others_r = {}, {}, {}, {}
			local is_missing = false
			-- why the lists do not have a field, see index_union in index.lua
			local list_errors = nil--[[# as nil | List<|Reason | string|>]]
			local plain_tables = {}--[[# as Map<|TypeObject, true|>]]
			local can_be_either = false--[[# as boolean]]

			if op == "==" or op == "~=" or op == "!=" then
				add_plain_tables(l, plain_tables)
				add_plain_tables(r, plain_tables)
			end

			for _, l_elem in ipairs(l:GetData()) do
				for _, r_elem in ipairs(r:GetData()) do
					local is_plain = plain_tables[l_elem] and plain_tables[r_elem]

					-- the other pairs of tables say nothing more once two of them can be the same or not
					if is_plain and can_be_either then goto continue end

					local res, err = Binary(self, node, l_elem, r_elem, op)

					if is_plain and res and res.Type == "union" then can_be_either = true end

					if not res then
						-- what is done to the nil of a value that can be nil is not reported when nil is unchecked
						if (l_elem:IsNil() or r_elem:IsNil()) and shared.IsNilUnchecked() then

						elseif
							op == "." and
							l_elem.Type == "table" and
							current_environment.IsRuntime(self) and
							l_elem:IsNameInList(r_elem)
						then
							list_errors = list_errors or {}
							table.insert(list_errors, err)
						else
							error_handling.Error(self, err)
						end

						-- a method that is missing stops the program when it is called
						if op == "." and (l_elem.Type == "table" or l_elem.Type == "string") then is_missing = true end
					elseif res == l_elem and res.Type == "table" then
						if add_member(new_union, res, seen_l, others_l) then table.insert(others_r, res) end
					elseif res == r_elem and res.Type == "table" then
						if add_member(new_union, res, seen_r, others_r) then table.insert(others_l, res) end
					else
						add_other(new_union, res, others_l, others_r)
					end

					::continue::
				end
			end

			if list_errors and new_union:IsEmpty() then
				for _, err in ipairs(list_errors) do
					error_handling.Error(self, err)
				end
			end

			-- a field that only some of them have is nil in the others, see index_union in index.lua
			if is_missing and not new_union:IsEmpty() and current_environment.IsRuntime(self) then
				new_union:AddType(Nil())
			end

			return new_union
		end
	end

	-- No unions detected, use regular binary operation
	return Binary(self, node, l, r, op)
end

-- the first value of a tuple, and of each tuple in a union, nil if there is none
local function first_values(obj--[[#: TypeObject]])--[[#: TypeObject]]
	if obj.Type == "tuple" then
		local val = obj:GetWithNumber(1)

		if not val then return Nil() end

		return first_values(val)
	end

	if obj.Type == "union" and obj:HasTuples() then
		local out = Union()

		for _, val in ipairs(obj:GetData()) do
			out:AddType(first_values(val))
		end

		return out
	end

	return obj
end

local function binary_node(self--[[#: Analyzer]], node--[[#: Nodes["expression_binary_operator"] ]])--[[#: (TypeObject, nil) | (false, Reason | string)]]
	local op = node.value:GetValueString()
	local l = nil--[[# as TypeObject | nil]]
	local r = nil--[[# as TypeObject | nil]]

	if op == "|" and current_environment.IsTypesystem(self) then
		local cur_union = Union()
		analyzer_state.PushCurrentType(self, "union", cur_union)
		local in_assigned_union = self.left_assigned_union
		self.left_assigned_union = in_assigned_union or #self.current_types.table == self.left_assigned_depth
		local l = self:AnalyzeExpression(node.left)
		local r = self:AnalyzeExpression(node.right)
		self.left_assigned_union = in_assigned_union
		analyzer_state.PopCurrentType(self, "union")
		cur_union:AddType(l)
		cur_union:AddType(r)
		return cur_union
	end

	-- the left side of x is T is a value of the code, which the refinements narrow (see refinement.lua)
	if op == "is" and current_environment.IsTypesystem(self) then
		node_results.AssociateType(self, node.right, self:AnalyzeExpression(node.right))
		return Boolean()
	end

	if op == "and" then
		local refined = self.narrowing:BeginExpression(self, node.left)
		l = self:AnalyzeExpression(node.left)

		-- attest.equal(nil and 1, nil)
		if l:IsCertainlyFalse() then
			r = Nil()
		else
			-- the right side is run when the left side is true, which is what it sees of it
			control_flow.PushConditionalScope(self, node, l:IsTruthy(), l:IsFalsy())
			if refined then self.narrowing:ApplyCondition(self, refined, true, "expression") end
			r = self:AnalyzeExpression(node.right)

			control_flow.PopConditionalScope(self)
		end
	elseif op == "??" then
		l = error_handling.GetFirstValue(self, self:AnalyzeExpression(node.left))

		if l:IsCertainlyNil() then
			r = error_handling.GetFirstValue(self, self:AnalyzeExpression(node.right))
			return r
		elseif l:IsCertainlyNotNil() then
			return l
		else
			control_flow.PushConditionalScope(self, node, l:CanBeNil(), not l:CanBeNil())
			r = error_handling.GetFirstValue(self, self:AnalyzeExpression(node.right))
			control_flow.PopConditionalScope(self)
			return coalesce(l, r)
		end
	elseif op == "or" then
		local refined = self.narrowing:BeginExpression(self, node.left)
		l = self:AnalyzeExpression(node.left)

		if l:IsCertainlyFalse() then
			r = self:AnalyzeExpression(node.right)
		elseif l:IsCertainlyTrue() then
			r = Nil()
		else
			-- the right side is run when the left side is false, which is what it sees of it
			local scope = control_flow.PushConditionalScope(self, node, l:IsTruthy(), l:IsFalsy())
			scope:SetElseConditionalScope(true)
			if refined then self.narrowing:ApplyCondition(self, refined, false, "expression") end
			local left_side_or = self.LEFT_SIDE_OR
			self.LEFT_SIDE_OR = l
			r = self:AnalyzeExpression(node.right)
			self.LEFT_SIDE_OR = left_side_or

			-- the right side always throws, so what is after this has the left side
			if scope.ended then
				local value = l:GetFirstValue()

				if value and value.Type == "union" then r = value:GetTruthy() end
			end

			control_flow.PopConditionalScope(self)
		end
	else
		l = self:AnalyzeExpression(node.left)
		r = self:AnalyzeExpression(node.right)

		-- TODO: more elegant way of dealing with self?
		if op == ":" then
			self.self_arg_stack = self.self_arg_stack or {}
			table.insert(self.self_arg_stack, l)
		end
	end

	if current_environment.IsRuntime(self) then
		if l.Type == "tuple" then l = error_handling.GetFirstValue(self, l) or Nil() end

		if r.Type == "tuple" then r = error_handling.GetFirstValue(self, r) or Nil() end

		-- a call of a union of functions gives what each of them returns, which can be a tuple, like (any,)*inf
		-- or nothing. An expression is the first value of each of them
		if l.Type == "union" and l:HasTuples() then l = first_values(l) end

		if r.Type == "union" and r:HasTuples() then r = first_values(r) end
	end

	local ok, err = BinaryWithUnion(self, node, l, r, op)

	if not ok then return false, err end

	-- i + 1 or i - 1 of a variable i that is not known is a key of its own, t[i - 1] is the same field each time
	if (op == "+" or op == "-") and current_environment.IsRuntime(self) and not ok:IsLiteral() then
		local upvalue, offset = false, false

		if r.Type == "number" and r:IsLiteral() and type(r:GetData()) == "number" and l:GetUpvalue() then
			upvalue = l:GetUpvalue()
			offset = op == "+" and r:GetData() or -r:GetData()
		elseif op == "+" and l.Type == "number" and l:IsLiteral() and type(l:GetData()) == "number" and r:GetUpvalue() then
			upvalue = r:GetUpvalue()
			offset = l:GetData()
		end

		if
			upvalue and
			(
				ok.Type == "number" or
				ok.Type == "range" or
				ok.Type == "union"
			)
		then
			if ok:IsShareable() then ok = ok:Copy() end

			ok:SetDerivedKey(upvalue:GetDerivedKey(offset))
		end
	end

	return ok
end

return {
	AsNumeric = as_numeric,
	BinaryCustom = BinaryWithUnion,
	BinaryInner = Binary,
	Binary = binary_node,
}
