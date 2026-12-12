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
local LString = require("nattlua.types.string").LString
local ConstString = require("nattlua.types.string").ConstString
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
local math_max = math.max
local math_min = math.min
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
		local key = ConstString(meta_method)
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

		return self:Assert(tup, err)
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

local function merge_ranges(
	min1--[[#: number]],
	max1--[[#: number]],
	min2--[[#: number]],
	max2--[[#: number]]
)--[[#: number | nil, number | nil]]
	if max1 < min1 and max2 < min2 then return nil, nil end

	if max1 < min1 then return min2, max2 end

	if max2 < min2 then return min1, max1 end

	return math_min(min1, min2), math_max(max1, max2)
end

local function build_number_type(min--[[#: number | nil]], max--[[#: number | nil]])--[[#: TypeObject | nil]]
	if not min or not max then return nil end

	return min == max and LNumber(min) or LNumberRange(min, max)
end

local function extract_bounds(t--[[#: TNumber | TRange]])--[[#: number, number]]
	if t.Type == "range" then return t:GetMin(), t:GetMax() end

	local data = t:GetData()

	if data then return data, data end

	return -math_huge, math_huge
end

local function intersect_comparison(l--[[#: TNumber | TRange]], r--[[#: TNumber | TRange]], op--[[#: string]])--[[#: TypeObject | nil, TypeObject | nil, TypeObject | nil, TypeObject | nil]]
	if l:IsNan() or r:IsNan() then return l, r end

	local a_min, a_max = extract_bounds(l)
	local b_min, b_max = extract_bounds(r)
	local at, am, af, afm, bf, bfm

	if a_max < b_min or b_max < a_min then
		-- A == B is impossible (non-overlapping ranges)
		at, am, af, afm, bf, bfm = nil, nil, a_min, a_max, b_min, b_max
	elseif a_min == a_max and b_min == b_max and a_min == b_min then
		-- A == B is always true (both are the same single value)
		at, am, af, afm, bf, bfm = a_min, a_max, nil, nil, nil, nil
	else
		-- TRUE branch (A == B): intersection of the two ranges
		at, am = math_max(a_min, b_min), math_min(a_max, b_max)
		-- FALSE branch (A != B): values outside the overlap, merged via helper
		af, afm = merge_ranges(a_min, math_min(a_max, b_min - 1), math_max(a_min, b_max + 1), a_max)
		bf, bfm = merge_ranges(b_min, math_min(b_max, a_min - 1), math_max(b_min, a_max + 1), b_max)
	end

	local a_true = build_number_type(at, am)
	local a_false = build_number_type(af, afm)
	local b_true = build_number_type(bf, bfm)
	local b_false = build_number_type(bf, bfm)

	if op == "~=" then
		-- ~= is the inverse of ==: swap true/false branches
		return a_false, a_true, b_false, b_true
	end

	return a_true, a_false, b_true, b_false
end

local function number_comparison(self--[[#: Analyzer]], l--[[#: TNumber | TRange]], r--[[#: TNumber | TRange]], op--[[#: string]])--[[#: (TypeObject, nil) | (false, Reason)]]
	if REL_CMP[op] then
		self.constraint_store:TrackRelationalCorrelation(op, l, r)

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
	self.constraint_store:TrackEqualityCorrelation(op, l, r)

	local nl, nr, nl2, nr2 = intersect_comparison(l, r, op)

	if nl and nr then
		self.narrowing_store:TrackUpvalueUnion(l, nl, nr, nil, self)
	end

	if nl2 and nr2 then
		self.narrowing_store:TrackUpvalueUnion(r, nl2, nr2, nil, self)
	end

	-- NaN handling: NaN == NaN is false, NaN ~= NaN is true
	if nl and nr and (nl:IsNan() or nr:IsNan()) then
		return logical_cmp_cast(op == "~=")
	end

	if nl and nr then return logical_cmp_cast(nil) end

	if nl then return logical_cmp_cast(true) end

	return logical_cmp_cast(false)
end

local Binary

-- what is a number to arithmetic and comparisons: a number, or a range of numbers (a range can be of cdata)
local function as_numeric(obj--[[#: TypeObject]])--[[#: TNumber | TRange | false]]
	if obj.Type == "number" then return obj end

	if obj.Type == "range" and obj:IsNumeric() then return obj end

	return false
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

-- what type(x) == "number" says x is when x is any
local function value_of_lua_type(name--[[#: TypeObject]])--[[#: TypeObject | false]]
	if name.Type ~= "string" or not name:IsLiteral() then return false end

	local str = name:GetData()

	if str == "number" then return Number() end

	if str == "string" then return String() end

	if str == "boolean" then return Boolean() end

	if str == "nil" then return Nil() end

	return false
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

local function map_cdata_nullability(t--[[#: TypeObject]], null_value--[[#: boolean | nil]])--[[#: TypeObject]]
	-- Map cdata members with new nullability value
	if t.Type == "union" then
		local new_members = {}

		for _, member in ipairs(t:GetData()) do
			local cdata = as_cdata(member)

			if cdata then
				local copy = cdata:Copy()
				copy:SetNullPointer(null_value)
				table.insert(new_members, copy)
			else
				table.insert(new_members, member)
			end
		end

		local result = Union(new_members)
		local parent = t:GetParentTable()

		if parent then result:SetParentTable(parent.table, parent.key) end

		return result
	end

	local cdata = as_cdata(t)

	if not cdata then return t end

	local copy = cdata:Copy()
	copy:SetNullPointer(null_value)
	return copy
end

local function track_cdata_narrowing(
	analyzer--[[#: Analyzer]],
	cdata_type--[[#: TypeObject]],
	non_null--[[#: TypeObject]],
	nullable--[[#: TypeObject]],
	is_not_equal--[[#: boolean]]
)--[[#: nil]]
	-- Swap truthy/falsy based on operator (~= nil vs == nil)
	local truthy, falsy = is_not_equal and non_null or nullable, is_not_equal and nullable or non_null

	if cdata_type:GetParentTable() then
		analyzer.narrowing_store:TrackTableIndexUnion(cdata_type, truthy, falsy, nil, analyzer)
	elseif cdata_type:GetUpvalue() then
		analyzer.narrowing_store:TrackUpvalueUnion(cdata_type, truthy, falsy, nil, analyzer)
	end
end

-- what an and, or or ?? gives is one of its sides, a table is the same table and not a copy of it, which would also
-- copy every table it refers to
local function operand(obj--[[#: TypeObject]])--[[#: TypeObject]]
	if obj.Type == "table" then return obj end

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

		return Union({l, r}):Simplify()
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
			-- Track narrowing for direct (non-union) cdata comparisons
			-- For union comparisons, the outer loop handles nullability via copies
			local cdata_type = is_cdata_or_cdata_union(l) and l or r

			if cdata_type and cdata_type.Type ~= "union" then
				-- Direct cdata comparison (not from union iteration)
				-- a cdata that == nil is NULL
				local non_null = map_cdata_nullability(cdata_type, false)
				local null = map_cdata_nullability(cdata_type, true)
				track_cdata_narrowing(self, cdata_type, non_null, null, is_not_equal)
			end

			return Boolean()
		end

		if l.Type ~= r.Type then return is_not_equal and True() or False() end

		if is_not_equal then
			local val, err = shared.LogicalComparison(l, r, "==", self:GetCurrentAnalyzerEnvironment())

			if val ~= nil then val = not val end

			return logical_cmp_cast(val, err)
		end

		return logical_cmp_cast(shared.LogicalComparison(l, r, op, self:GetCurrentAnalyzerEnvironment()))
	elseif op == "." or op == ":" then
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

			if lv and rv then return LString(lv .. rv) end

			return String()
		end

		local res = metatable_function(self, node, "__concat", l, r)

		if res then return res end
	elseif ARITHMETIC_OPS[op] then
		do -- arithmetic can be coerced to a number
			local cl, cr = coerce_number(l, r)
			local nl, nr = as_numeric(cl), as_numeric(cr)

			if nl and nr then return nl:BinaryOperator(nr, op) end
		end

		local res = metatable_function(self, node, ARITHMETIC_OPS[op], l, r)

		if res then return res end
	elseif COMPARISON_OPS[op] then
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

local function add_from(union--[[#: TUnion]], obj--[[#: TypeObject]], member--[[#: TypeObject]], seen--[[#: Map<|TypeObject, true|>]], others--[[#: List<|TypeObject|>]])
	if obj == member and obj.Type == "table" then return add_member(union, obj, seen, others) end

	add_other(union, obj, others)
	return false
end

local function BinaryWithUnion(
	self--[[#: Analyzer]],
	node--[[#: Node]],
	l--[[#: TypeObject]],
	r--[[#: TypeObject]],
	op--[[#: string]]
)--[[#: (TypeObject, nil) | (false, Reason | string)]]
	if l.Type == "any" or r.Type == "any" then
		if self:IsRuntime() then
			if op == "==" or op == "~=" or op == "!=" then return Boolean() end

			if op == "and" and r.Type ~= "any" then return Union({Nil(), False(), r}) end
		end

		return Any()
	end

	if l.Type == "deferred" then l = l:Unwrap() end

	if r.Type == "deferred" then r = r:Unwrap() end

	if self:IsTypesystem() then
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

				if lv and rv then return LString(lv .. rv) end

				return false, error_messages.binary(op, l, r)
			elseif l.Type == "number" and r.Type == "number" then
				local lv, rv = l:GetData(), r:GetData()

				if lv and rv then
					if lv == rv then return LNumber(lv) end

					return LNumberRange(lv, rv)
				end

				return l:Copy()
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
			local new_union = Union()
			new_union:SetLeftRightSource(l, r, op)
			local truthy_union = Union():SetUpvalue(upvalue)
			local falsy_union = Union():SetUpvalue(upvalue)
			-- the right side is not narrowed to what the left side can be, it can be something else
			local right_upvalue = original_r:GetUpvalue()
			local right_truthy_union = Union():SetUpvalue(right_upvalue)
			local right_falsy_union = Union():SetUpvalue(right_upvalue)
			local checked_type = false--[[# as boolean]]

			-- what a comparison of the variable says of it, for a value that is made of the comparison (local ok = x == y)
			if
				upvalue and
				(
					op == "==" or
					op == "~=" or
					op == "!=" or
					op == "<" or
					op == ">" or
					op == "<=" or
					op == ">="
				)
			then
				upvalue:SetTruthyFalsyUnion(truthy_union, falsy_union)
			end

			-- Store truthy/falsy on the left value for table field narrowing
			-- through stored checks (e.g., local check = t.x ~= nil; if check then)
			if l:GetParentTable() then
				;(l--[[# as TUnion]]):SetStoredTruthyFalsy(truthy_union, falsy_union)
			end

			-- special case for type(x) ==/~=
			if self.type_checked and (op == "==" or op == "!=" or op == "~=") then
				local type_checked = self.type_checked
				local checked = type_checked.Type == "union" and type_checked:GetData() or {type_checked}
				checked_type = true
				self.type_checked = false
				-- any compared to a type that is not one of them says nothing of it
				local says_something = type_checked.Type ~= "any"

				for _, l_elem in ipairs(l:GetData()) do
					for _, r_elem in ipairs(r:GetData()) do
						local res, err = Binary(self, node, l_elem, r_elem, op)

						if not res then
							self:Error(err)
						else
							-- the type of any is not one, it is what it is compared to when it is that
							local any_type = not l_elem:IsLiteral() and value_of_lua_type(r_elem)

							if any_type then says_something = true end

							if res:IsTruthy() then
								for _, t in ipairs(checked) do
									if t.Type == "any" then
										if not l_elem:IsLiteral() then truthy_union:AddType(any_type or t) end
									elseif t:GetLuaType() == l_elem:GetData() then
										truthy_union:AddType(t)
									end
								end
							end

							if res:IsFalsy() then
								for _, t in ipairs(checked) do
									if t.Type == "any" then
										if not l_elem:IsLiteral() then falsy_union:AddType(t) end
									elseif t:GetLuaType() == l_elem:GetData() then
										falsy_union:AddType(t)
									end
								end
							end

							new_union:AddType(res)
						end
					end
				end

				if says_something then
					self.narrowing_store:TrackTableIndexUnion(type_checked, truthy_union, falsy_union, nil, self)

					if type_checked:GetUpvalue() then
						self.narrowing_store:TrackUpvalueUnion(type_checked, truthy_union, falsy_union, nil, self)
					end
				end
			else
				self.type_checked = false -- this could happen with something like print(type("foo")) so clear it in case
				local seen_truthy, others_truthy = {}, {}
				local seen_falsy, others_falsy = {}, {}
				local seen_right_truthy, others_right_truthy = {}, {}
				local seen_right_falsy, others_right_falsy = {}, {}
				-- a table of the result that is from one side is compared to those from the other
				local seen_l, seen_r, others_l, others_r = {}, {}, {}, {}

				for _, l_elem in ipairs(l:GetData()) do
					for _, r_elem in ipairs(r:GetData()) do
						local res, err = Binary(self, node, l_elem, r_elem, op)

						if not res then
							self:Error(err)
						else
							-- For cdata-nil comparisons, create copies with modified nullability
							local elem_for_tracking = l_elem

							if as_cdata(l_elem) and r_elem:IsNil() then
								if res:IsTruthy() then
									elem_for_tracking = map_cdata_nullability(l_elem, false)
								elseif res:IsFalsy() then
									elem_for_tracking = map_cdata_nullability(l_elem, nil)
								end
							end

							if res:IsTruthy() then
								add_from(truthy_union, elem_for_tracking, l_elem, seen_truthy, others_truthy)
								add_from(right_truthy_union, r_elem, r_elem, seen_right_truthy, others_right_truthy)
							end

							if res:IsFalsy() then
								add_from(falsy_union, elem_for_tracking, l_elem, seen_falsy, others_falsy)
								add_from(right_falsy_union, r_elem, r_elem, seen_right_falsy, others_right_falsy)
							end

							if res == l_elem and res.Type == "table" then
								if add_member(new_union, res, seen_l, others_l) then
									table.insert(others_r, res)
								end
							elseif res == r_elem and res.Type == "table" then
								if add_member(new_union, res, seen_r, others_r) then
									table.insert(others_l, res)
								end
							else
								add_other(new_union, res, others_l, others_r)
							end
						end
					end
				end
			end

			if op == "and" or op == "or" or op == "??" then
				return new_union
			elseif op == "==" or op == "!=" or op == "~=" then
				if node.parent and node.parent.Type == "statement_if" then
					self.narrowing_store:NoteComparison(node, original_l, original_r, op)
				end

				self.narrowing_store:TrackTableIndexUnion(l, truthy_union, falsy_union, nil, self)
				local left_right = l:GetLeftRightSource()

				if left_right then
					local key = left_right.right
					key = key.Type == "union" and key:Simplify() or key
					local union = left_right.left
					local expected = original_r
					local truthy_union_lr = Union():SetUpvalue(upvalue)
					local falsy_union_lr = Union():SetUpvalue(upvalue)

					for _, v in ipairs(union:GetResolvedData()) do
						-- the value is looked up to be compared, whatever the condition it is in says is known
						local saved = self.narrowing_store:SuspendExpressionContext()
						local val, err = self:IndexOperator(v, key)
						self.narrowing_store:ResumeExpressionContext(saved)

						if val then
							local l = val
							local r = expected
							local res = self:Assert(BinaryWithUnion(self, node, l, r, op))

							if res:IsTruthy() then truthy_union_lr:AddType(v) end

							if res:IsFalsy() then falsy_union_lr:AddType(v) end
						end
					end

					self.narrowing_store:TrackUpvalueUnion(union, truthy_union_lr, falsy_union_lr, nil, self)

					-- t.x.Type == "a" narrows the field it is of
					if union:GetParentTable() then
						self.narrowing_store:TrackTableIndexUnion(union, truthy_union_lr, falsy_union_lr, nil, self)
					else
						self.narrowing_store:TrackFieldOfUnionIndex(union, truthy_union_lr, falsy_union_lr, self)
					end

					return new_union
				end

				-- what type(x) is compared to was tracked for x above, and l has the upvalue of x, which it would be tracked for
				-- again as the other way around for ~=
				if not checked_type then
					self.narrowing_store:TrackUpvalueUnion(l, truthy_union, falsy_union, op ~= "==", self)
				end

				if checked_type then
					self.narrowing_store:TrackUpvalueUnion(r, truthy_union, falsy_union, op ~= "==", self)
				else
					self.narrowing_store:TrackUpvalueUnion(r, right_truthy_union, right_falsy_union, op ~= "==", self)
				end

				-- Track correlation between upvalues when comparing with == or ~=
				self.constraint_store:TrackEqualityCorrelation(op, l, r)
				return new_union
			elseif op == "<" or op == ">" or op == "<=" or op == ">=" then
				-- Relational narrowing is fully handled by the constraint store
				-- (both discrete unions and ranges). Skip TrackUpvalueUnion to avoid conflicts.
				self.constraint_store:TrackRelationalCorrelation(op, l, r)
				return new_union
			else
				-- General handling for other operators with unions
				-- x + y where what is known of x and y together says which of them are together
				local paired, fact = self.refinement_shadow:CorrelatedPairs(self, l, r)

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
						else
							self:Error(err)
						end
					end

					local result = new_union:Simplify()

					for i, world in pairs(by_world) do
						by_world[i] = world:Simplify()
					end

					self.refinement_shadow:TagWorldValues(result, fact, by_world)
					return result
				end

				-- whether a + b is truthy says nothing about a or b, only a lookup tells which of them have the key.
				-- Tracked anyway they would be narrowed by a condition that a + b is only part of, f(a + 1) or ...
				if op ~= "." and op ~= ":" then return new_union end

				local parent = node.parent
				-- a method is called or x.a is indexed again (x.a.b), the ones that do not have it are not what it is whatever
				-- the call or the condition gives, and not the condition says it is not one of them
				local indexed_further = parent and
					parent.Type == "expression_binary_operator" and
					parent.left == node and
					(
						parent.value.sub_type == "." or
						parent.value.sub_type == ":"
					)
				local when_false = (op == ":" or indexed_further) and truthy_union or falsy_union
				-- which of them have the key is less than what a comparison of the value says, which replaces it
				self.narrowing_store:TrackTableIndexUnion(l, truthy_union, when_false, true, self)

				-- The method of a union is looked up on each of the types of it. Those that do not have it are not what it is when it
				-- is called, but when all of them have it nothing is known from it, and the nothing that is left for when it does not
				-- have it must not be what the value is after k:lower() == "a" or k
				local all_have_it = (op == ":" or indexed_further) and falsy_union:IsEmpty() and truthy_union:GetCardinality() == l:GetCardinality()

				if not all_have_it then
					if
						not parent or
						parent.Type ~= "expression_binary_operator" or
						(
							parent.value.sub_type ~= (
								"=="
							)
							and
							parent.value.sub_type ~= (
								"~="
							)
						)
					then
						self.narrowing_store:TrackUpvalueUnion(l, truthy_union, when_false, nil, self)
					end
				end

				self.narrowing_store:TrackUpvalueUnion(r, truthy_union, falsy_union, nil, self)
				return new_union
			end
		end
	end

	-- No unions detected, use regular binary operation
	return Binary(self, node, l, r, op)
end

local function is_condition_expression(node--[[#: Node]])--[[#: boolean]]
	-- walk up through nested binary operators to find if we're
	-- inside a conditional statement's expression (if/while/repeat)
	local n = node

	while n do
		local parent = n.parent

		if not parent then break end

		local pt = parent.Type

		if pt == "statement_if" or pt == "statement_while" or pt == "statement_repeat" then
			return true
		end

		-- keep walking up through nested binary/prefix operators
		if pt == "expression_binary_operator" or pt == "expression_prefix_operator" then
			n = parent
		else
			break
		end
	end

	return false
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

	if op == "|" and self:IsTypesystem() then
		local cur_union = Union()
		self:PushCurrentTypeUnion(cur_union)
		local l = self:AnalyzeExpression(node.left)
		local r = self:AnalyzeExpression(node.right)
		self:PopCurrentTypeUnion()
		cur_union:AddType(l)
		cur_union:AddType(r)
		return cur_union
	end

	if op == "and" then
		local track_count = self.narrowing_store.track_count
		local heights_before = self.narrowing_store:GetStackHeights()
		local refined = self.refinement_shadow:BeginExpression(self, node.left)
		l = self:AnalyzeExpression(node.left)

		if l.Type == "union" then
			self.narrowing_store:TrackUpvalueUnion(l, l:GetTruthy(), l:GetFalsy(), nil, self)
		end

		local heights_middle = self.narrowing_store:GetStackHeights()

		local left_tracked = self.narrowing_store.track_count ~= track_count

		-- attest.equal(nil and 1, nil)
		if l:IsCertainlyFalse() then
			r = Nil()
		else
			-- right hand side of and is the "true" part
			-- create a conditional scope so narrowing is visible inside function calls
			-- but only when not already inside a conditional statement (if/while/repeat handle their own scopes)
			local tracked, scope

			if not is_condition_expression(node) then
				tracked = self.narrowing_store:GetTrackedObjects(nil, nil, self)
				scope = self:PushConditionalScope(node, l:IsTruthy(), l:IsFalsy())
				scope:SetTrackedNarrowings(tracked)
				self.narrowing_store:ApplyMutationsInIf(tracked, self)
			end

			-- Fork constraint store for disjunction handling
			-- Left branch (falsy): left was false, result is false
			-- Right branch (truthy): left was true, right side evaluates here
			-- Skip fork when left side is pure boolean (no mixed upvalue types to preserve)
			local forked_store
			local skip_fork = (l.Type == "union") and (l.GetData ~= nil) and (#l:GetData() <= 2)

			-- narrowing the right side sees must not outlive the and-expression, in a condition
			-- there is no scope for it yet and it would narrow what comes after the if
			local relational_scope

			if not skip_fork then forked_store = self.constraint_store:Fork() end

			if not scope then
				relational_scope = self:PushConditionalScope(node, l:IsTruthy(), l:IsFalsy())
			end

			-- Apply relational narrowing so the right side sees narrowed values
			self.constraint_store:ApplyRelationalNarrowing(self:GetScope())

			local written = refined and self.refinement_shadow:ApplyExpression(self, refined, true)
			track_count = self.narrowing_store.track_count
			self.narrowing_store:PushTruthyExpressionContext()
			r = self:AnalyzeExpression(node.right)
			self.narrowing_store:PopTruthyExpressionContext()

			if written then self.refinement_shadow:EndExpression(self, written) end

			-- if the right side can be false, so can the and with the left side true
			if r:IsFalsy() then self.narrowing_store:MarkNotNegatable() end

			if r.Type == "union" then
				self.narrowing_store:TrackUpvalueUnion(r, r:GetTruthy(), r:GetFalsy(), nil, self)
			end

			if
				not left_tracked and
				l:IsFalsy()
				or
				self.narrowing_store.track_count == track_count and
				r:IsFalsy()
			then
				self.narrowing_store:MarkPartlyUnknown()
			end

			self.narrowing_store:JoinConjunction(heights_before, heights_middle)

			-- Merge: union domains from both branches of the and-expression
			if forked_store then
				self.constraint_store:Merge(forked_store)
				-- Re-apply relational narrowing after merge (merge may have widened domains)
				self.constraint_store:ApplyRelationalNarrowing(self:GetScope())
			end

			if relational_scope then self:PopConditionalScope() end

			if scope then
				self.narrowing_store:ClearScopedTrackedObjects(scope)
				self:PopConditionalScope()
			end
		end
	elseif op == "??" then
		l = self:GetFirstValue(self:AnalyzeExpression(node.left))

		if l.Type == "union" then
			self.narrowing_store:TrackUpvalueUnion(l, l:GetTruthy(), l:GetFalsy(), nil, self)
		end

		if l:IsCertainlyNil() then
			r = self:GetFirstValue(self:AnalyzeExpression(node.right))
			return r
		elseif l:IsCertainlyNotNil() then
			return l
		else
			local tracked, scope

			if not is_condition_expression(node) then
				tracked = self.narrowing_store:GetTrackedObjects(nil, nil, self)
				scope = self:PushConditionalScope(node, l:CanBeNil(), not l:CanBeNil())
				scope:SetTrackedNarrowings(tracked)
				self.narrowing_store:ApplyMutationsInIf(tracked, self)
			end

			self.narrowing_store:PushTruthyExpressionContext()
			r = self:GetFirstValue(self:AnalyzeExpression(node.right))
			self.narrowing_store:PopTruthyExpressionContext()

			if scope then
				self.narrowing_store:ClearScopedTrackedObjects(scope)
				self:PopConditionalScope()
			end

			if r.Type == "union" then
				self.narrowing_store:TrackUpvalueUnion(r, r:GetTruthy(), r:GetFalsy(), nil, self)
			end

			return Union({l, r}):Simplify()
		end
	elseif op == "or" then
		local heights_before = self.narrowing_store:GetStackHeights()
		local refined = self.refinement_shadow:BeginExpression(self, node.left)
		self.narrowing_store:PushFalsyExpressionContext()
		l = self:AnalyzeExpression(node.left)
		self.narrowing_store:PopFalsyExpressionContext()

		if l.Type == "union" then
			self.narrowing_store:TrackUpvalueUnion(l, l:GetTruthy(), l:GetFalsy(), nil, self)
		end

		local heights_middle = self.narrowing_store:GetStackHeights()

		if l:IsCertainlyFalse() then
			self.narrowing_store:PushFalsyExpressionContext()
			r = self:AnalyzeExpression(node.right)
			self.narrowing_store:PopFalsyExpressionContext()
		elseif l:IsCertainlyTrue() then
			r = Nil()
		else
			-- right hand side of or is the "false" part
			-- create a conditional scope so narrowing is visible inside function calls
			-- but only when not already inside a conditional statement (if/while/repeat handle their own scopes)
			local tracked, scope

			if not is_condition_expression(node) then
				tracked = self.narrowing_store:GetTrackedObjects(nil, nil, self)
				scope = self:PushConditionalScope(node, l:IsTruthy(), l:IsFalsy())
				scope:SetTrackedNarrowings(tracked)
				scope:SetElseConditionalScope(true)
			-- NOTE: We intentionally skip ApplyMutationsInIfElse here.
			-- The constraint store handles narrowing via fork/merge semantics
			-- for or-conditions. Applying mutations here would narrow upvalues
			-- before the fork, corrupting the disjunction handling.
			end

			-- Fork constraint store for disjunction handling
			-- The forked store represents the right branch (left side was falsy)
			-- The main store represents the left branch (left side was truthy)
			local forked_store = self.constraint_store:Fork()
			-- Clear equality constraints from the forked store.
			-- Equality constraints from the left side (e.g., x == 1) should
			-- only apply in the left branch. The right branch may have its own
			-- equality constraints (e.g., y == 2) that get added during analysis.
			forked_store:ClearEqualityConstraints()

			-- Mark arithmetic constraints dirty and propagate on forked store
			for _, c in pairs(forked_store.constraints) do
				if c.type == "arithmetic" then c.dirty = true end
			end

			forked_store:PropagateUntilFixedPoint(self:GetScope())

			-- what the left side says when it is false is written in the scope of the right side, which is only run when
			-- it is false. In a condition it is a scope of its own
			local refined_scope = refined and not scope and self:PushConditionalScope(node, l:IsTruthy(), l:IsFalsy())
			local written = refined and self.refinement_shadow:ApplyExpression(self, refined, false)
			self.LEFT_SIDE_OR = l
			self.narrowing_store:PushFalsyExpressionContext()
			r = self:AnalyzeExpression(node.right)
			self.narrowing_store:PopFalsyExpressionContext()
			self.LEFT_SIDE_OR = false

			if written then self.refinement_shadow:EndExpression(self, written) end

			if refined_scope then self:PopConditionalScope() end

			if r.Type == "union" then
				self.narrowing_store:TrackUpvalueUnion(r, r:GetTruthy(), r:GetFalsy(), nil, self)
			end

			self.narrowing_store:JoinDisjunction(heights_before, heights_middle, r:IsCertainlyFalse())

			-- Merge: union domains from both branches of the or-expression
			-- Main store has left-branch state; forked store has right-branch state
			self.constraint_store:Merge(forked_store)

			if scope then
				self.narrowing_store:ClearScopedTrackedObjects(scope)
				self:PopConditionalScope()
			end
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

	if self:IsRuntime() then
		if l.Type == "tuple" then l = self:GetFirstValue(l) or Nil() end

		if r.Type == "tuple" then r = self:GetFirstValue(r) or Nil() end

		-- a call of a union of functions gives what each of them returns, which can be a tuple, like (any,)*inf
		-- or nothing. An expression is the first value of each of them
		if l.Type == "union" and l:HasTuples() then l = first_values(l) end

		if r.Type == "union" and r:HasTuples() then r = first_values(r) end
	end

	local ok, err = BinaryWithUnion(self, node, l, r, op)

	if not ok and not err then
		print("Binary operator failed without error message", node, op, l, r)
	end

	return ok, err
end

return {
	AsNumeric = as_numeric,
	BinaryCustom = BinaryWithUnion,
	BinaryInner = Binary,
	Binary = function(self--[[#: Analyzer]], node--[[#: Nodes["expression_binary_operator"] ]])--[[#: (TypeObject, nil) | (false, Reason | string)]]
		local op = node.value:GetValueString()

		if op == "and" or op == "or" then
			local depth, count, list = self.narrowing_store:ResetInversion()
			local ok, err = binary_node(self, node)
			self.narrowing_store:RestoreInversion(depth, count, list)
			return ok, err
		end

		return binary_node(self, node)
	end,
}
