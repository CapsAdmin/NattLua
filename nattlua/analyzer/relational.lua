--[[#local type { TRange, TNumber, TUnion } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
-- what x < y, x > 5 and the others say of numbers, ranges and unions of them when they are true
local ipairs = _G.ipairs
local Union = require("nattlua.types.union").Union
local shared = require("nattlua.types.shared")
local LNumberRange = require("nattlua.types.range").LNumberRange
local math_huge = math.huge
-- a comparison like x < 5 is x <= the double below 5
local NextAbove = require("nattlua.types.number").NextAbove
local NextBelow = require("nattlua.types.number").NextBelow
local M = {}

-- Narrow a domain based on a relational constraint
-- Given: domain_a, domain_b, op (e.g., "<")
-- Returns: narrowed domain_a, narrowed domain_b (or nil if no change)
-- Handles: union-vs-union, range-vs-range, union-vs-range, range-vs-union, number-vs-anything
-- Note: "number" type is treated like an infinite range (-inf..inf)
-- Note: LNumber literals (Type=="number" but IsLiteral) are NOT treated as ranges
do
	local function as_range(domain--[[#: TypeObject]])--[[#: TRange | TNumber | false]]
		if domain.Type == "range" then return domain:IsNumeric() and domain end

		if domain.Type == "number" and not domain:IsLiteral() then return domain end

		return false
	end

	function M.NarrowByRelational(domain_a--[[#: TypeObject | nil]], domain_b--[[#: TypeObject | nil]], op--[[#: string]])--[[#: TypeObject | nil, TypeObject | nil]]
		if not domain_a or not domain_b then return nil, nil end

		local a_union = domain_a.Type == "union" and domain_a
		local b_union = domain_b.Type == "union" and domain_b
		local a_range = as_range(domain_a)
		local b_range = as_range(domain_b)

		if a_range and b_range then
			return M.NarrowRangeByRelational(a_range, b_range, op)
		elseif a_union and b_union then
			return M.NarrowUnionByRelational(a_union, b_union, op)
		elseif a_union and b_range then
			return M.NarrowUnionRangeByRelational(a_union, b_range, op)
		elseif a_range and b_union then
			-- Swap and invert operator for range-vs-union
			local new_b, new_a = M.NarrowUnionRangeByRelational(b_union, a_range, M.InvertRelationalOp(op))
			return new_a, new_b
		end

		return nil, nil
	end
end

-- Invert a relational operator (swap sides)
function M.InvertRelationalOp(op--[[#: string]])
	if op == "<" then
		return ">"
	elseif op == ">" then
		return "<"
	elseif op == "<=" then
		return ">="
	elseif op == ">=" then
		return "<="
	end

	return op
end

-- Negate a relational operator (for else-branch narrowing)
-- not (a > b) => a <= b, not (a < b) => a >= b, etc.
function M.NegateRelationalOp(op--[[#: string]])
	if op == "<" then
		return ">="
	elseif op == ">" then
		return "<="
	elseif op == "<=" then
		return ">"
	elseif op == ">=" then
		return "<"
	end

	return op
end

-- Extract numeric value from a type (LNumber or Union wrapping a single literal)
-- Ranges return nil as they can't represent a single number.
-- Callers always pass NattLua type objects, never raw Lua numbers.
local function extract_numeric(val--[[#: TypeObject]])--[[#: number | nil]]
	local num = val

	if val.Type == "union" then
		-- If it's a union with a single numeric element, extract it
		if val:GetCardinality() ~= 1 then return nil end

		num = val:GetData()[1]
	end

	if num and num.Type == "number" then
		local d = num:GetData()
		return type(d) == "number" and d or nil
	end

	return nil
end

-- Check if a < b relation holds
local function rel_holds(a_val--[[#: number]], b_val--[[#: number]], op--[[#: string]])
	if op == "<" then
		return a_val < b_val
	elseif op == ">" then
		return a_val > b_val
	elseif op == "<=" then
		return a_val <= b_val
	elseif op == ">=" then
		return a_val >= b_val
	end

	return false
end

-- Narrow a domain (union or range) against a literal numeric value
-- Returns narrowed domain or nil if no change
local narrow_domain_by_literal

-- what is narrowed is still the length of the table it was the length of (#t), which bounds an index of it
function M.NarrowDomainByLiteral(domain--[[#: TypeObject]], literal_val--[[#: TypeObject]], op--[[#: string]])--[[#: TypeObject | nil, boolean | nil]]
	local narrowed, empty = narrow_domain_by_literal(domain, literal_val, op)

	if
		narrowed and
		narrowed.Type == "range" and
		(
			domain.Type == "number" or
			domain.Type == "range"
		)
	then
		narrowed.LengthSourceTable = domain.LengthSourceTable
	end

	return narrowed, empty
end

narrow_domain_by_literal = function(domain--[[#: TypeObject]], literal_val--[[#: TypeObject]], op--[[#: string]])--[[#: TypeObject | nil, boolean | nil]]
	local lit_num = extract_numeric(literal_val)

	if not lit_num then return nil end

	if domain.Type == "union" then
		local data = domain:GetData()
		local new_union = Union()
		local changed = false

		for _, elem in ipairs(data) do
			local elem_num = extract_numeric(elem)

			if not elem_num then
				-- elem is a range, generic number, or other non-literal
				-- try to narrow it recursively
				local narrowed, empty = M.NarrowDomainByLiteral(elem, literal_val, op)

				if empty then
					-- Empty result, drop the element
					changed = true
				elseif narrowed then
					new_union:AddType(narrowed)
					changed = true
				else
					-- No change, keep original
					new_union:AddType(elem)
				end

				goto continue
			end

			if rel_holds(elem_num, lit_num, op) then new_union:AddType(elem) end

			::continue::
		end

		if changed or new_union:GetCardinality() < (#data) then return new_union end
	elseif domain.Type == "range" then
		local min, max = (domain--[[# as TRange]]):GetMin(), (domain--[[# as TRange]]):GetMax()
		local new_min, new_max = min, max

		if op == "<" then
			if lit_num == -math_huge then return nil, true end

			new_max = math.min(max, NextBelow(lit_num))
		elseif op == ">" then
			if lit_num == math_huge then return nil, true end

			new_min = math.max(min, NextAbove(lit_num))
		elseif op == "<=" then
			new_max = math.min(max, lit_num)
		elseif op == ">=" then
			new_min = math.max(min, lit_num)
		end

		if new_min ~= min or new_max ~= max then
			if new_min <= new_max then return LNumberRange(new_min, new_max), false end

			-- Empty range
			return nil, true
		-- return nil, false would mean no change
		end

		-- No change
		return nil, false
	elseif domain.Type == "number" then
		-- "number" type represents all numbers; narrow to a range
		local new_min, new_max

		if op == "<" then
			if lit_num == -math_huge then return nil, true end

			new_min, new_max = -math_huge, NextBelow(lit_num)
		elseif op == ">" then
			if lit_num == math_huge then return nil, true end

			new_min, new_max = NextAbove(lit_num), math_huge
		elseif op == "<=" then
			new_min, new_max = -math_huge, lit_num
		elseif op == ">=" then
			new_min, new_max = lit_num, math_huge
		end

		if new_min and new_max and new_min <= new_max then
			return LNumberRange(new_min, new_max), false
		end

		-- Should not reach here for valid ops, but just in case
		return nil, false
	end

	return nil
end

-- Narrow two ranges based on a relational constraint
-- Also handles "number" type (treated as -inf..inf)
function M.NarrowRangeByRelational(range_a--[[#: TRange | TNumber]], range_b--[[#: TRange | TNumber]], op--[[#: string]])--[[#: TypeObject | nil, TypeObject | nil]]
	-- Handle "number" type as infinite range
	local a_min, a_max

	if range_a.Type == "number" then
		a_min, a_max = -math_huge, math_huge
	else
		a_min, a_max = range_a:GetMin(), range_a:GetMax()
	end

	local b_min, b_max

	if range_b.Type == "number" then
		b_min, b_max = -math_huge, math_huge
	else
		b_min, b_max = range_b:GetMin(), range_b:GetMax()
	end

	-- a side with an infinite end does not narrow the other, x < y of two numbers that are not known only says that x
	-- is not inf, which would make a number a range and an index of a table that is not there
	local new_a_min, new_a_max, new_b_min, new_b_max

	if op == "<" then
		-- a < b: a is below the largest b can be, b is above the smallest a can be
		new_a_min = a_min
		new_a_max = b_max ~= math_huge and math.min(a_max, NextBelow(b_max)) or a_max
		new_b_min = a_min ~= -math_huge and math.max(b_min, NextAbove(a_min)) or b_min
		new_b_max = b_max
	elseif op == ">" then
		-- a > b: a is above the smallest b can be, b is below the largest a can be
		new_a_min = b_min ~= -math_huge and math.max(a_min, NextAbove(b_min)) or a_min
		new_a_max = a_max
		new_b_min = b_min
		new_b_max = a_max ~= math_huge and math.min(b_max, NextBelow(a_max)) or b_max
	elseif op == "<=" then
		-- a <= b: a's max can't exceed b's max, b's min can't go below a's min
		new_a_min = a_min
		new_a_max = math.min(a_max, b_max)
		new_b_min = math.max(b_min, a_min)
		new_b_max = b_max
	elseif op == ">=" then
		-- a >= b: a's min must be at least b's min, b's max can't exceed a's max
		new_a_min = math.max(a_min, b_min)
		new_a_max = a_max
		new_b_min = b_min
		new_b_max = math.min(b_max, a_max)
	else
		return nil, nil
	end

	-- Validate ranges (min <= max)
	local a_changed = (new_a_min ~= a_min or new_a_max ~= a_max) and new_a_min <= new_a_max
	local b_changed = (new_b_min ~= b_min or new_b_max ~= b_max) and new_b_min <= new_b_max

	if not a_changed and not b_changed then return nil, nil end

	local new_a = a_changed and LNumberRange(new_a_min, new_a_max) or nil
	local new_b = b_changed and LNumberRange(new_b_min, new_b_max) or nil
	return new_a, new_b
end

-- Helper to extract numeric value from a type element
local function get_num(val--[[#: TypeObject]])--[[#: number | nil]]
	if val.Type == "number" then return val:GetData() or nil end

	return nil
end

-- Narrow two unions based on a relational constraint (extracted from original NarrowByRelational)
function M.NarrowUnionByRelational(domain_a--[[#: TUnion]], domain_b--[[#: TUnion]], op--[[#: string]])--[[#: TypeObject | nil, TypeObject | nil]]
	local a_data = domain_a:GetData()
	local b_data = domain_b:GetData()
	-- Filter domain_a: keep only values where a op b holds for at least one b
	local new_a = Union()

	for _, a_elem in ipairs(a_data) do
		local a_val = get_num(a_elem)

		if not a_val then
			new_a:AddType(a_elem)

			goto continue
		end

		for _, b_elem in ipairs(b_data) do
			local b_val = get_num(b_elem)

			if not b_val then goto continue end

			if rel_holds(a_val, b_val, op) then
				new_a:AddType(a_elem)

				goto continue
			end
		end

		::continue::
	end

	-- Filter domain_b: keep only values where a op b holds for at least one a
	local new_b = Union()

	for _, b_elem in ipairs(b_data) do
		local b_val = get_num(b_elem)

		if not b_val then
			new_b:AddType(b_elem)

			goto continue
		end

		for _, a_elem in ipairs(a_data) do
			local a_val = get_num(a_elem)

			if not a_val then goto continue end

			if rel_holds(a_val, b_val, op) then
				new_b:AddType(b_elem)

				goto continue
			end
		end

		::continue::
	end

	local a_changed = new_a:GetCardinality() < (#a_data)
	local b_changed = new_b:GetCardinality() < (#b_data)

	if not a_changed and not b_changed then return nil, nil end

	return (a_changed and new_a or nil), (b_changed and new_b or nil)
end

-- Narrow union_a vs range_b based on relational constraint
function M.NarrowUnionRangeByRelational(union_a--[[#: TUnion]], range_b--[[#: TRange | TNumber]], op--[[#: string]])--[[#: TypeObject | nil, TypeObject | nil]]
	local a_data = union_a:GetData()
	local b_min--[[#: number]], b_max--[[#: number]]

	if range_b.Type == "number" then
		b_min, b_max = -math_huge, math_huge
	else
		b_min, b_max = range_b:GetMin(), range_b:GetMax()
	end

	-- Filter union_a: keep elements where elem op some_value_in_range holds
	local new_a = Union()
	local min_matching, max_matching = nil, nil

	for _, a_elem in ipairs(a_data) do
		local a_val = get_num(a_elem)

		if not a_val then
			new_a:AddType(a_elem)

			goto continue
		end

		-- Check if a_val op [b_min..b_max] can hold
		local can_hold = false

		if op == "<" then
			can_hold = (a_val--[[# as number]]) < b_max
		elseif op == ">" then
			can_hold = (a_val--[[# as number]]) > b_min
		elseif op == "<=" then
			can_hold = (a_val--[[# as number]]) <= b_max
		elseif op == ">=" then
			can_hold = (a_val--[[# as number]]) >= b_min
		end

		if can_hold then
			new_a:AddType(a_elem)

			-- Track matching extremes for range narrowing
			if min_matching == nil or a_val < min_matching then min_matching = a_val end

			if max_matching == nil or a_val > max_matching then max_matching = a_val end
		end

		::continue::
	end

	-- Narrow range_b based on matching union values
	local new_b_min, new_b_max = b_min, b_max

	if min_matching and max_matching then
		if op == "<" then
			new_b_min = math.max(b_min, NextAbove(min_matching))
		elseif op == ">" then
			new_b_max = math.min(b_max, NextBelow(max_matching))
		elseif op == "<=" then
			new_b_min = math.max(b_min, min_matching)
		elseif op == ">=" then
			new_b_max = math.min(b_max, max_matching)
		end
	end

	local a_changed = new_a:GetCardinality() < (#a_data)
	local b_changed = (new_b_min ~= b_min or new_b_max ~= b_max) and new_b_min <= new_b_max

	if not a_changed and not b_changed then return nil, nil end

	local new_b = b_changed and LNumberRange(new_b_min, new_b_max) or nil
	return (a_changed and new_a or nil), new_b
end

return M
