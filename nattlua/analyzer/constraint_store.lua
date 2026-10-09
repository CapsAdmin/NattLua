--[[#local type { TRange } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
local Union = require("nattlua.types.union").Union
local shared = require("nattlua.types.shared")
local LNumberRange = require("nattlua.types.range").LNumberRange
local math_huge = math.huge
--[[
    Constraint Store for NattLua analyzer
    
    Tracks relationships between upvalues and propagates narrowing:
    - Equality(a, b): when a narrows, b narrows to intersection
    - Inequality(a, b): tracked but not actively propagated (used for query)
    - Arithmetic(result, op, left, right): recomputes when operands narrow
]]
local META = {}
META.__index = META
--[[#type META.@Name = "ConstraintStore"]]
-- what is known about the variables in the code that is analyzed. A constraint is a table with the
-- fields that its type (equality, relational, arithmetic...) has, so there is nothing else to say
-- about all of them. The operands are variables, or types for the constants they are compared with
--[[#local type Constraint = any]]
-- the tables are filled and read by the id of a constraint or the variable they are about, and what is
-- read is what was put there for it
--[[#type META.@SelfArgument = {
	domains = any,
	table_field_domains = any,
	constraints = any,
	dependents = any,
	scope_stack = any,
	constraint_id = number,
	equivalence = any,
	equiv_groups = any,
	source_values = any,
	next_equiv_id = number,
	@MetaTable = META,
}]]

function META.new()
	local store = {
		domains = {}, -- upvalue -> current Union
		table_field_domains = {}, -- array of {table, field, domain} entries
		constraints = {}, -- list of all constraints
		dependents = {}, -- upvalue -> list of constraints involving it
		scope_stack = {}, -- snapshots for push/pop
		constraint_id = 0,
		equivalence = {}, -- upvalue -> set of equivalent upvalues (transitive closure)
		equiv_groups = {}, -- Union -> equiv group id (for intermediate results)
		source_values = {}, -- Union -> {result_value = original_value, ...}
		next_equiv_id = 0,
	}
	return setmetatable(store, META)
end

-- Register a domain for an upvalue
function META:RegisterDomain(upvalue--[[#: TUpvalue]], domain--[[#: TypeObject]])
	self.domains[upvalue] = assert(domain)
end

function META:RemoveDomain(upvalue--[[#: TUpvalue]])
	self.domains[upvalue] = nil
end

-- Get current domain for an upvalue
function META:GetDomain(upvalue--[[#: TUpvalue]])--[[#: TypeObject]]
	return self.domains[upvalue]
end

-- Apply pending equality narrowing for all equivalence classes
-- Called when entering a truthy branch after equality comparisons
-- scope: optional, current lexical scope for mutation tracking.
--        When nil, only computes internal domain intersections (no upvalue mutation).
function META:ApplyEqualityNarrowing(scope--[[#: LexicalScope | nil]])
	local narrowed = {}
	-- For each equivalence class with > 1 member, narrow all to intersection
	local processed = {}

	for upvalue, class in pairs(self.equivalence) do
		if processed[class] then goto continue end

		processed[class] = true
		-- Collect all upvalue members in this class (skip literals)
		local members = {}
		local domains = {}

		for member in pairs(class) do
			-- Read current domain from upvalue, not constraint store
			if member.Type ~= "upvalue" then goto continue end

			local domain = member:GetValue() or self:GetDomain(member)

			if domain then
				table.insert(members, member)
				table.insert(domains, domain)
			end
		end

		if #members <= 1 then goto continue end

		-- Compute intersection of all domains
		local intersection = nil

		for _, d in ipairs(domains) do
			-- Get iterable elements: unions have GetData() returning a table,
			-- non-unions (ranges, generic number) are treated as single elements
			local d_elems = d.Type == "union" and d:GetData() or {d}

			if not intersection then
				intersection = Union()

				for _, elem in ipairs(d_elems) do
					intersection:AddType(elem)
				end
			else
				local new_intersection = Union()
				local int_data = intersection:GetData()

				for _, elem in ipairs(int_data) do
					for _, elem2 in ipairs(d_elems) do
						if shared.Equal(elem, elem2) then
							new_intersection:AddType(elem)

							break
						end
					end
				end

				intersection = new_intersection
			end
		end

		-- Narrow all members to intersection
		if intersection then
			for _, member in ipairs(members) do
				self:RegisterDomain(member, intersection)
				narrowed[member] = intersection
			end
		end

		::continue::
	end

	-- Also check equality constraints where one side is a literal
	for _, c in pairs(self.constraints) do
		if c.type ~= "equality" then goto continue end

		local a_is_upvalue = c.a and c.a.Type == "upvalue"
		local b_is_upvalue = c.b and c.b.Type == "upvalue"

		if a_is_upvalue and not b_is_upvalue then
			if c.op == "==" then
				-- Narrow a to match b (literal)
				narrowed[c.a] = c.b
				self:RegisterDomain(c.a, c.b)
			else
				-- ~= : remove literal from a's domain
				local current = self:GetEffectiveDomain(c.a)

				if current then
					local complement = self:RemoveTypesFromDomain(current, {c.b})

					if complement then
						narrowed[c.a] = complement
						self:RegisterDomain(c.a, complement)
					end
				end
			end
		elseif b_is_upvalue and not a_is_upvalue then
			if c.op == "==" then
				-- Narrow b to match a (literal)
				narrowed[c.b] = c.a
				self:RegisterDomain(c.b, c.a)
			else
				-- ~= : remove literal from b's domain
				local current = self:GetEffectiveDomain(c.b)

				if current then
					local complement = self:RemoveTypesFromDomain(current, {c.a})

					if complement then
						narrowed[c.b] = complement
						self:RegisterDomain(c.b, complement)
					end
				end
			end
		end

		::continue::
	end

	-- Mutate upvalues with narrowed domains so the changes are visible
	-- (only when scope is provided; otherwise narrowing_store handles mutation)
	if scope then
		for upvalue, new_domain in pairs(narrowed) do
			if new_domain and new_domain.SetUpvalue then new_domain:SetUpvalue(upvalue) end

			;(upvalue--[[# as TUpvalue]]):Mutate(new_domain, scope)
		end
	end

	return narrowed
end

-- Apply pending relational narrowing for all relational constraints
-- Called when entering a truthy branch after relational comparisons
-- scope: current lexical scope for mutation tracking
function META:ApplyRelationalNarrowing(scope--[[#: LexicalScope]])
	local narrowed = {}

	-- For each relational constraint, narrow both domains
	for _, c in pairs(self.constraints) do
		if c.type ~= "relational" then goto continue end

		local domain_a = self:GetEffectiveDomain(c.a)
		-- For literals (not upvalues), use the value directly
		local domain_b = c.b.Type == "upvalue" and self:GetEffectiveDomain(c.b) or c.b
		-- Handle case where one side is a literal (not an upvalue with a domain)
		-- e.g., x < 4: c.a is upvalue, c.b is LNumber(4)
		local a_is_upvalue = c.a and c.a.Type == "upvalue"
		local b_is_upvalue = c.b and c.b.Type == "upvalue"

		-- If one side is a literal, narrow the other side directly
		if a_is_upvalue and not b_is_upvalue and domain_a then
			-- Narrow domain_a based on literal c.b
			local new_a, empty_a = self:NarrowDomainByLiteral(domain_a, c.b, c.op)

			if new_a then
				self:RegisterDomain(c.a, new_a)
				narrowed[c.a] = new_a
				new_a:SetUpvalue(c.a)
				;(c.a--[[# as TUpvalue]]):Mutate(new_a, scope)
			elseif empty_a then
				-- Domain became empty
				self:RemoveDomain(c.a)
				narrowed[c.a] = nil
			end

			goto continue
		end

		if b_is_upvalue and not a_is_upvalue and domain_b then
			-- Narrow domain_b based on literal c.a (invert operator)
			local inv_op = self:InvertRelationalOp(c.op)
			local new_b, empty_b = self:NarrowDomainByLiteral(domain_b, c.a, inv_op)

			if new_b then
				self:RegisterDomain(c.b, new_b)
				narrowed[c.b] = new_b
				new_b:SetUpvalue(c.b)
				;(c.b--[[# as TUpvalue]]):Mutate(new_b, scope)
			elseif empty_b then
				-- Domain became empty
				self:RemoveDomain(c.b)
				narrowed[c.b] = nil
			end

			goto continue
		end

		-- Both sides are upvalues with domains
		if not domain_a or not domain_b then goto continue end

		local new_a, new_b = self:NarrowByRelational(domain_a, domain_b, c.op)

		if new_a then
			self:RegisterDomain(c.a, new_a)
			narrowed[c.a] = new_a
			-- Also mutate the actual upvalue so the narrowed value is visible
			new_a:SetUpvalue(c.a)
			;(c.a--[[# as TUpvalue]]):Mutate(new_a, scope)
		end

		if new_b then
			self:RegisterDomain(c.b, new_b)
			narrowed[c.b] = new_b
			-- Also mutate the actual upvalue
			new_b:SetUpvalue(c.b)
			;(c.b--[[# as TUpvalue]]):Mutate(new_b, scope)
		end

		::continue::
	end

	return narrowed
end

-- Apply relational narrowing for the else/falsy branch
-- Negates the relational constraints to compute the complement domain
-- scope: current lexical scope for mutation tracking
function META:ApplyRelationalNarrowingElse(scope--[[#: LexicalScope]])
	local narrowed = {}
	-- Collect all relational constraints per upvalue
	local upvalue_constraints = {}--[[# as {[any] = List<|{op = string, literal = TypeObject}|>}]]

	for _, c in pairs(self.constraints) do
		if c.type ~= "relational" then goto continue end

		local a_is_upvalue = c.a and c.a.Type == "upvalue"
		local b_is_upvalue = c.b and c.b.Type == "upvalue"

		if a_is_upvalue and not b_is_upvalue then
			local list = upvalue_constraints[c.a] or {}
			upvalue_constraints[c.a] = list
			table.insert(list, {op = self:NegateRelationalOp(c.op), literal = c.b})
		elseif b_is_upvalue and not a_is_upvalue then
			local list = upvalue_constraints[c.b] or {}
			upvalue_constraints[c.b] = list
			table.insert(list, {op = self:NegateRelationalOp(c.op), literal = c.a})
		end

		::continue::
	end

	-- For each upvalue with relational constraints, narrow using negated constraints
	for upvalue, constraints in pairs(upvalue_constraints) do
		local current_domain = self:GetEffectiveDomain(upvalue)

		if not current_domain then goto continue end

		-- Narrow the current domain using each negated constraint
		local narrowed_domain = current_domain

		for _, conc in ipairs(constraints) do
			local new_domain, empty = self:NarrowDomainByLiteral(narrowed_domain, conc.literal, conc.op)

			if empty then
				-- Domain became empty: negated constraints are contradictory.
				-- This means the original domain was fully contained in the truthy branch.
				-- Compute the complement: narrow with original (truthy) constraints, then take complement.
				narrowed_domain = nil

				break
			elseif new_domain then
				narrowed_domain = new_domain
			end

			::continue::
		end

		if narrowed_domain then
			self:RegisterDomain(upvalue, narrowed_domain)
			narrowed[upvalue] = narrowed_domain
			narrowed_domain:SetUpvalue(upvalue)
			;(upvalue--[[# as TUpvalue]]):Mutate(narrowed_domain, scope)
		else
			-- Negated constraints produced empty domain.
			-- Compute complement of the truthy-narrowed domain.
			-- First, narrow current_domain with original (non-negated) constraints
			local truthy_domain = current_domain

			for _, c in pairs(self.constraints) do
				if c.type ~= "relational" then goto continue end

				local a_is_uv = c.a and c.a == upvalue
				local b_is_uv = c.b and c.b == upvalue

				if a_is_uv then
					local nd, em = self:NarrowDomainByLiteral(truthy_domain, c.b, c.op)

					if em then
						truthy_domain = nil

						break
					end

					if nd then truthy_domain = nd end
				elseif b_is_uv then
					local inv_op = self:InvertRelationalOp(c.op)
					local nd, em = self:NarrowDomainByLiteral(truthy_domain, c.a, inv_op)

					if em then
						truthy_domain = nil

						break
					end

					if nd then truthy_domain = nd end
				end

				::continue::
			end

			if truthy_domain then
				-- Compute complement of truthy_domain within current_domain
				local complement = Union()
				-- Handle number type as infinite range
				local c_min, c_max

				if current_domain.Type == "range" then
					c_min, c_max = current_domain:GetMin(), current_domain:GetMax()
				elseif current_domain.Type == "number" then
					c_min, c_max = -math_huge, math_huge
				else
					c_min, c_max = -math_huge, math_huge
				end

				if truthy_domain.Type == "range" then
					local t_min, t_max = truthy_domain:GetMin(), truthy_domain:GetMax()

					-- Left part: c_min .. (t_min - 1)
					if c_min <= t_min - 1 then
						complement:AddType(LNumberRange(c_min, t_min - 1))
					end

					-- Right part: (t_max + 1) .. c_max
					if t_max + 1 <= c_max then
						complement:AddType(LNumberRange(t_max + 1, c_max))
					end
				end

				if complement:GetCardinality() > 0 then
					self:RegisterDomain(upvalue, complement)
					narrowed[upvalue] = complement
					complement:SetUpvalue(upvalue)
					;(upvalue--[[# as TUpvalue]]):Mutate(complement, scope)
				end
			end
		end

		::continue::
	end

	return narrowed
end

-- Add an equality constraint between two upvalues
-- op: optional operator string ("==" or "~=", "!=") to track original comparison
function META:AddEquality(a--[[#: TypeObject]], b--[[#: TypeObject]], op--[[#: string | nil]])
	local id = self:next_id()
	local constraint = {
		id = id,
		type = "equality",
		a = a,
		b = b,
		op = op or "==",
	}
	self.constraints[id] = constraint
	self:add_dependent(a, id)
	self:add_dependent(b, id)

	-- Auto-register domains from upvalue values
	if a.Type == "upvalue" and not self:GetDomain(a) then
		self:RegisterDomain(a, a:GetValue())
	end

	if b.Type == "upvalue" and not self:GetDomain(b) then
		self:RegisterDomain(b, a:GetValue())
	end

	-- Update equivalence classes (transitive closure)
	self:union_equivalence(a, b)
	return id
end

-- Union two equivalence classes
function META:union_equivalence(a--[[#: TypeObject]], b--[[#: TypeObject]])
	local class_a = self:equiv_class(a)
	local class_b = self:equiv_class(b)

	-- Merge smaller into larger
	if class_a ~= class_b then
		for upvalue in pairs(class_b) do
			class_a[upvalue] = true
			self.equivalence[upvalue] = class_a
		end
	end
end

-- Get equivalence class for an upvalue
function META:equiv_class(upvalue--[[#: TUpvalue]])
	if not self.equivalence[upvalue] then
		self.equivalence[upvalue] = {[upvalue] = true}
	end

	return self.equivalence[upvalue]
end

-- Tag a Union with an equivalence group id
function META:TagEquivalence(union--[[#: TypeObject]], upvalue--[[#: TUpvalue]])
	local group_id = self:GetEquivalenceGroupId(upvalue)

	if group_id then self.equiv_groups[union] = group_id end
end

-- Get equivalence group id for an upvalue
function META:GetEquivalenceGroupId(upvalue--[[#: TUpvalue]])
	local class = self:equiv_class(upvalue)
	-- Use the class table itself as the id
	return class
end

-- Get equivalence group id from a tagged Union
function META:GetEquivalenceGroupIdFromUnion(union--[[#: TypeObject]])
	return self.equiv_groups[union]
end

-- Tag a result union with source value mapping
-- result_union: the Union containing computed results
-- source_map: {result_value = original_value, ...}
function META:TagSourceValues(result_union--[[#: TypeObject]], source_map--[[#: Map<|TypeObject, TypeObject|>]])
	self.source_values[result_union] = source_map
end

-- Get source value mapping for a union
function META:GetSourceValues(union--[[#: TypeObject]])
	return self.source_values[union]
end

-- Get the original value that produced a specific result value
function META:GetOriginalValue(union--[[#: TypeObject]], result_value--[[#: TypeObject]])--[[#: TypeObject]]
	local source_map = self.source_values[union]

	if not source_map then return nil end

	-- Look up by result value
	for res, orig in pairs(source_map) do
		if shared.Equal(res, result_value) then return orig end
	end

	-- Fallback: try numeric comparison
	for res, orig in pairs(source_map) do
		if res == result_value then return orig end
	end

	return nil
end

-- Add an inequality constraint between two upvalues
function META:AddInequality(a--[[#: TypeObject]], b--[[#: TypeObject]])
	local id = self:next_id()
	local constraint = {
		id = id,
		type = "inequality",
		a = a,
		b = b,
	}
	self.constraints[id] = constraint
	self:add_dependent(a, id)
	self:add_dependent(b, id)
	return id
end

-- Add a relational constraint between two upvalues
-- op: "<", ">", "<=", ">="
function META:AddRelational(a--[[#: TypeObject]], b--[[#: TypeObject]], op--[[#: string]])
	local id = self:next_id()
	local constraint = {
		id = id,
		type = "relational",
		op = op,
		a = a,
		b = b,
	}
	self.constraints[id] = constraint
	self:add_dependent(a, id)
	self:add_dependent(b, id)

	-- Auto-register domains from upvalue values
	if a and a.Type == "upvalue" and not self:GetDomain(a) then
		self:RegisterDomain(a, a:GetValue())
	end

	if b and b.Type == "upvalue" and not self:GetDomain(b) then
		self:RegisterDomain(b, b:GetValue())
	end

	return id
end

-- Narrow a domain based on a relational constraint
-- Given: domain_a, domain_b, op (e.g., "<")
-- Returns: narrowed domain_a, narrowed domain_b (or nil if no change)
-- Handles: union-vs-union, range-vs-range, union-vs-range, range-vs-union, number-vs-anything
-- Note: "number" type is treated like an infinite range (-inf..inf)
-- Note: LNumber literals (Type=="number" but IsLiteral) are NOT treated as ranges
function META:NarrowByRelational(domain_a--[[#: TypeObject]], domain_b--[[#: TypeObject]], op--[[#: string]])--[[#: TypeObject, TypeObject]]
	if not domain_a or not domain_b then return nil, nil end

	-- Treat "number" type like range (infinite bounds), but not LNumber literals
	local a_is_literal = domain_a.IsLiteral and domain_a:IsLiteral()
	local b_is_literal = domain_b.IsLiteral and domain_b:IsLiteral()
	local a_is_union = domain_a.Type == "union"
	local b_is_union = domain_b.Type == "union"
	local a_is_range = domain_a:IsNumeric() and not a_is_literal and not a_is_union
	local b_is_range = domain_b:IsNumeric() and not b_is_literal and not b_is_union

	if a_is_range and b_is_range then
		return self:NarrowRangeByRelational(domain_a, domain_b, op)
	elseif a_is_union and b_is_union then
		return self:NarrowUnionByRelational(domain_a, domain_b, op)
	elseif a_is_union and b_is_range then
		return self:NarrowUnionRangeByRelational(domain_a, domain_b, op)
	elseif a_is_range and b_is_union then
		-- Swap and invert operator for range-vs-union
		local inv_op = self:InvertRelationalOp(op)
		local new_b, new_a = self:NarrowUnionRangeByRelational(domain_b, domain_a, inv_op)
		return new_a, new_b
	end

	return nil, nil
end

-- Invert a relational operator (swap sides)
function META:InvertRelationalOp(op--[[#: string]])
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
function META:NegateRelationalOp(op--[[#: string]])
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
local function extract_numeric(val--[[#: TypeObject]])
	if not val then return nil end

	if val.Type == "number" and val.GetData then
		local d = val:GetData()
		return type(d) == "number" and d or nil
	end

	if val.Type == "union" then
		-- If it's a union with a single numeric element, extract it
		local data = val:GetData()

		if #data == 1 then
			local elem = data[1]

			if elem.Type == "number" and elem.GetData then
				local d = elem:GetData()
				return type(d) == "number" and d or nil
			end
		end

		return nil
	end

	return nil
end

-- Check if a < b relation holds
local function rel_holds(a_val--[[#: TypeObject]], b_val--[[#: TypeObject]], op--[[#: string]])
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
function META:NarrowDomainByLiteral(domain--[[#: TypeObject]], literal_val--[[#: TypeObject]], op--[[#: string]])--[[#: TypeObject, boolean | nil]]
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
				local narrowed, empty = self:NarrowDomainByLiteral(elem, literal_val, op)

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
			new_max = math.min(max, lit_num - 1)
		elseif op == ">" then
			new_min = math.max(min, lit_num + 1)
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
			new_min, new_max = -math_huge, lit_num - 1
		elseif op == ">" then
			new_min, new_max = lit_num + 1, math_huge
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
function META:NarrowRangeByRelational(range_a--[[#: TypeObject]], range_b--[[#: TypeObject]], op--[[#: string]])--[[#: TypeObject, TypeObject]]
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

	-- Handle infinity: use per-bound checks to avoid narrowing with infinite bounds
	local a_min_finite = a_min ~= -math_huge
	local a_max_finite = a_max ~= math_huge
	local b_min_finite = b_min ~= -math_huge
	local b_max_finite = b_max ~= math_huge
	local new_a_min, new_a_max, new_b_min, new_b_max

	if op == "<" then
		-- a < b: a's max can't exceed b's min - 1, b's min can't go below a's min + 1
		new_a_min = a_min
		new_a_max = b_min_finite and math.min(a_max, b_min - 1) or a_max
		new_b_min = a_min_finite and math.max(b_min, a_min + 1) or b_min
		new_b_max = b_max
	elseif op == ">" then
		-- a > b: a's min must be at least b's max + 1, b's max can't exceed a's max - 1
		new_a_min = b_max_finite and math.max(a_min, b_max + 1) or a_min
		new_a_max = a_max
		new_b_min = b_min
		new_b_max = a_max_finite and math.min(b_max, a_max - 1) or b_max
	elseif op == "<=" then
		-- a <= b: a's max can't exceed b's max, b's min can't go below a's min
		new_a_min = a_min
		new_a_max = b_max_finite and math.min(a_max, b_max) or a_max
		new_b_min = a_min_finite and math.max(b_min, a_min) or b_min
		new_b_max = b_max
	elseif op == ">=" then
		-- a >= b: a's min must be at least b's min, b's max can't exceed a's max
		new_a_min = b_min_finite and math.max(a_min, b_min) or a_min
		new_a_max = a_max
		new_b_min = b_min
		new_b_max = a_max_finite and math.min(b_max, a_max) or b_max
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
local function get_num(val--[[#: TypeObject]])
	if val.Type == "number" and val:IsLiteral() then return val:GetData() end

	return nil
end

-- Narrow two unions based on a relational constraint (extracted from original NarrowByRelational)
function META:NarrowUnionByRelational(domain_a--[[#: TypeObject]], domain_b--[[#: TypeObject]], op--[[#: string]])--[[#: TypeObject, TypeObject]]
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
function META:NarrowUnionRangeByRelational(union_a--[[#: TypeObject]], range_b--[[#: TypeObject]], op--[[#: string]])--[[#: TypeObject, TypeObject]]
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
			new_b_min = math.max(b_min, min_matching + 1)
		elseif op == ">" then
			new_b_max = math.min(b_max, max_matching - 1)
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

-- Add an arithmetic dependency: result = left op right
-- left and right are upvalues, result is an upvalue
function META:AddArithmetic(result--[[#: TUpvalue]], op--[[#: string]], left--[[#: TypeObject]], right--[[#: TypeObject]])
	local id = self:next_id()
	local constraint = {
		id = id,
		type = "arithmetic",
		op = op,
		result = result,
		left = left,
		right = right,
	}
	self.constraints[id] = constraint
	self:add_dependent(left, id)

	if right then self:add_dependent(right, id) end

	-- Also add result as dependent so HasArithmeticDependencies works
	self:add_dependent(result, id)

	-- Auto-register domains from upvalue values
	if left and left.Type == "upvalue" and not self:GetDomain(left) then
		self:RegisterDomain(left, left:GetValue())
	end

	if right and right.Type == "upvalue" and not self:GetDomain(right) then
		self:RegisterDomain(right, right:GetValue())
	end

	if result and result.Type == "upvalue" and not self:GetDomain(result) then
		self:RegisterDomain(result, result:GetValue())
	end

	return id
end

-- Add a table field dependency: tbl[field] depends on source_upvalue
-- When source_upvalue narrows, the table field should narrow too
function META:AddTableFieldDependency(tbl--[[#: TypeObject]], field--[[#: TypeObject]], source_upvalue--[[#: TUpvalue]])
	-- narrowing is applied by mutating the table, which only makes sense for actual tables
	-- (the object may be any, nil, a union, etc. if it was not typed or the assignment was invalid)
	if tbl.Type ~= "table" then return nil end

	local id = self:next_id()
	local constraint = {
		id = id,
		type = "table_field",
		table = tbl,
		field = field,
		source = source_upvalue,
	}
	self.constraints[id] = constraint
	self:add_dependent(source_upvalue, id)
	return id
end

-- Get all table field constraints for a source upvalue
function META:GetTableFieldDependencies(source--[[#: TUpvalue]])
	local deps = {}
	local t = self:get_dependents(source)

	if not t then return deps end

	for _, cid in ipairs(t) do
		local c = self.constraints[cid]

		if c and c.type == "table_field" and c.source == source then
			table.insert(deps, c)
		end
	end

	return deps
end

-- Propagate narrowing to table fields when a source upvalue narrows
-- Called during RecomputeArithmeticFor / Narrow propagation
function META:PropagateTableFieldNarrowing(source_upvalue--[[#: TUpvalue]])
	local new_domain = self:GetDomain(source_upvalue)

	if not new_domain then return end

	local deps = self:GetTableFieldDependencies(source_upvalue)

	for _, c in ipairs(deps) do
		local tbl = c.table
		local field = c.field

		if tbl and field then
			-- Store the narrowed domain for this table field
			-- The key is a compound: tbl + field
			table.insert(self.table_field_domains, {table = tbl, field = field, domain = new_domain})
		end
	end
end

-- Apply table field narrowing to actual table objects
-- Called after arithmetic dependencies are recomputed in if-block handler
-- analyzer: required, used for MutateTable
function META:ApplyTableFieldNarrowing(analyzer--[[#: Analyzer]])
	for _, entry in ipairs(self.table_field_domains) do
		entry.domain:SetUpvalue(nil)
		analyzer:MutateTable(entry.table, entry.field, entry.domain, true)
	end
end

-- Get all arithmetic constraints for a result upvalue
function META:GetArithmeticConstraints(result--[[#: TUpvalue]])
	local constraints = {}
	local t = self:get_dependents(result)

	if not t then return constraints end

	for _, cid in ipairs(t) do
		local c = self.constraints[cid]

		if c and c.type == "arithmetic" and c.result == result then
			table.insert(constraints, c)
		end
	end

	return constraints
end

-- Check if an upvalue has arithmetic dependencies
function META:HasArithmeticDependencies(upvalue--[[#: TUpvalue]])
	return #self:GetArithmeticConstraints(upvalue) > 0
end

-- Narrow an upvalue's domain and propagate to dependents (single step)
-- Returns true if the domain actually changed
function META:Narrow(upvalue--[[#: TUpvalue]], new_domain--[[#: TypeObject]], visited--[[#: Map<|TUpvalue, true|> | nil]])
	visited = visited or {}

	if visited[upvalue] then return false end

	visited[upvalue] = true
	local current = self:GetDomain(upvalue)

	if not current then
		self:RegisterDomain(upvalue, new_domain)
		return true
	end

	-- Intersect current domain with new domain
	local changed = false

	if current.Type == "union" and new_domain.Type == "union" then
		local intersection = Union()

		for _, elem in ipairs(current:GetData()) do
			for _, nelem in ipairs(new_domain:GetData()) do
				if shared.Equal(elem, nelem) then
					intersection:AddType(elem)

					break
				end
			end
		end

		if intersection:GetCardinality() > 0 then
			self:RegisterDomain(upvalue, intersection)
			changed = true
		end
	elseif current.Type == "union" then
		self:RegisterDomain(upvalue, new_domain)
		changed = true
	end

	-- Propagate to dependent constraints
	local deps = self:get_dependents(upvalue)

	if not deps then return changed end

	for _, cid in ipairs(deps) do
		local c = self.constraints[cid]

		if not c then goto continue end

		if c.type == "equality" then
			local other = (c.a == upvalue) and c.b or c.a
			local narrowed = self:GetDomain(upvalue)

			if narrowed then
				if self:Narrow(other, narrowed, visited) then changed = true end
			end
		elseif c.type == "arithmetic" then
			if self:RecomputeArithmetic(c, visited) then changed = true end
		elseif c.type == "table_field" then
			-- Propagate narrowing to table fields
			self:PropagateTableFieldNarrowing(upvalue)
			changed = true
		elseif c.type == "relational" then
			-- Propagate narrowing through relational constraints
			local other = (c.a == upvalue) and c.b or c.a
			local domain_a = self:GetDomain(c.a)
			local domain_b = self:GetDomain(c.b)

			if domain_a and domain_b then
				local new_a, new_b = self:NarrowByRelational(domain_a, domain_b, c.op)

				if new_a and c.a ~= upvalue then
					self:RegisterDomain(c.a, new_a)

					if self:Narrow(c.a, new_a, visited) then changed = true end
				end

				if new_b and c.b ~= upvalue then
					self:RegisterDomain(c.b, new_b)

					if self:Narrow(c.b, new_b, visited) then changed = true end
				end

				-- If the other side didn't change recursively but we have a new domain, mark changed
				if new_a or new_b then changed = true end
			end
		end

		::continue::
	end

	return changed
end

-- Propagate all domains until fixed point
-- scope: current lexical scope for mutation tracking
function META:PropagateUntilFixedPoint(scope--[[#: LexicalScope]])
	local max_iterations = 50

	for _ = 1, max_iterations do
		local any_changed = false

		-- Check all arithmetic constraints
		for _, c in pairs(self.constraints) do
			if c.type ~= "arithmetic" then goto continue end

			-- Use GetEffectiveDomain to fall back to upvalue:GetValue() when domain is nil
			local left_domain = self:GetEffectiveDomain(c.left)
			local right_domain = nil

			if c.right then
				if c.right.Type == "upvalue" then
					right_domain = self:GetEffectiveDomain(c.right)
				else
					-- It's a literal value (e.g., LNumber(1))
					right_domain = c.right
				end
			end

			if not left_domain or not right_domain then goto continue end

			-- Skip if inputs haven't changed since last computation
			if c.left_domain == left_domain and c.right_domain == right_domain then
				goto continue
			end

			-- Check if any operand changed since last computation
			if not c.dirty then goto continue end

			-- Recompute
			local new_result = self:ComputeArithmetic(c)

			if not new_result then goto continue end

			local current_result = self:GetDomain(c.result)

			if current_result and current_result.Type == "union" and new_result.Type == "union" then
				-- Check if domains are the same
				local same = true
				local cur_data = current_result:GetData()
				local new_data = new_result:GetData()

				if #cur_data ~= #new_data then
					same = false
				else
					for _, cd in ipairs(cur_data) do
						local found = false

						for _, nd in ipairs(new_data) do
							if shared.Equal(cd, nd) then
								found = true

								break
							end
						end

						if not found then
							same = false

							break
						end
					end
				end

				if same then goto continue end
			end

			-- Update result domain in constraint store
			local changed = current_result ~= nil
			self:RegisterDomain(c.result, new_result)

			if changed then any_changed = true end

			-- Also update the actual upvalue (so GetMutatedUpvalue returns narrowed value)
			new_result:SetUpvalue(c.result)
			;(c.result--[[# as TUpvalue]]):Mutate(new_result, scope)
			-- Mark as clean and cache input domains to detect actual changes
			c.dirty = false
			c.left_domain = left_domain
			c.right_domain = right_domain
			-- Propagate to equality partners of the result
			local result_deps = self:get_dependents(c.result)

			if result_deps then
				for _, rid in ipairs(result_deps) do
					local rc = self.constraints[rid]

					if rc and rc.type == "equality" then
						local other = (rc.result == c.result) and ((rc.a == c.result) and rc.b or rc.a) or nil

						if other then self:Narrow(other, new_result, {}) end
					elseif rc and rc.type == "arithmetic" then
						-- Mark dependent arithmetic constraints as dirty for chained propagation
						rc.dirty = true
					elseif rc and rc.type == "table_field" then
						-- Propagate narrowing to table fields
						self:PropagateTableFieldNarrowing(c.result)
					end
				end
			end

			::continue::
		end

		if not any_changed then break end
	end
end

-- Check if two upvalues are equality-correlated
function META:AreEqualityCorrelated(a--[[#: TypeObject]], b--[[#: TypeObject]])
	if not a or not b then return false end

	local class_a = self:equiv_class(a)
	local class_b = self:equiv_class(b)
	return class_a == class_b
end

-- Check if two upvalues have an inequality constraint between them
function META:AreInequalityCorrelated(a--[[#: TypeObject]], b--[[#: TypeObject]])
	if not a or not b then return false end

	local deps_a = self:get_dependents(a)

	if not deps_a then return false end

	for _, cid in ipairs(deps_a) do
		local c = self.constraints[cid]

		if not c then goto continue end

		if (c.a == a and c.b == b) or (c.a == b and c.b == a) then
			if c.type == "inequality" then return true end
		end

		::continue::
	end

	return false
end

-- Compute the result of an arithmetic constraint
-- Handles equality correlation: if left==right, only compute matching pairs
function META:ComputeArithmetic(constraint--[[#: Constraint]])--[[#: TypeObject]]
	-- Use GetEffectiveDomain to fall back to upvalue's own value when domain is nil/empty
	local left_domain = constraint.left and self:GetEffectiveDomain(constraint.left)
	-- For right operand: use domain if it's an upvalue, otherwise use the literal value directly
	local right_domain = nil

	if constraint.right then
		if constraint.right.Type == "upvalue" then
			-- It's an upvalue, use effective domain
			right_domain = self:GetEffectiveDomain(constraint.right)
		else
			-- It's a literal value (e.g., LNumber(1))
			right_domain = constraint.right
		end
	end

	if not left_domain or not right_domain then return nil end

	-- Check if operands are equality-correlated or inequality-correlated
	local eq_correlated = self:AreEqualityCorrelated(constraint.left, constraint.right)
	local neq_correlated = self:AreInequalityCorrelated(constraint.left, constraint.right)
	local new_result = Union()
	local left_data = left_domain.Type == "union" and left_domain:GetData() or {left_domain}
	local right_data = right_domain.Type == "union" and right_domain:GetData() or {right_domain}

	for _, l_elem in ipairs(left_data) do
		for _, r_elem in ipairs(right_data) do
			-- Handle range operands via interval arithmetic
			if l_elem.Type == "range" or r_elem.Type == "range" then
				local l_min, l_max, r_min, r_max

				if l_elem.Type == "range" then
					l_min, l_max = l_elem:GetMin(), l_elem:GetMax()
				elseif l_elem.Type == "number" and l_elem:IsLiteral() then
					l_min, l_max = l_elem:GetData(), l_elem:GetData()
				end

				if r_elem.Type == "range" then
					r_min, r_max = r_elem:GetMin(), r_elem:GetMax()
				elseif r_elem.Type == "number" and r_elem:IsLiteral() then
					r_min, r_max = r_elem:GetData(), r_elem:GetData()
				end

				if l_min ~= nil and l_max ~= nil and r_min ~= nil and r_max ~= nil then
					local res_min, res_max

					if constraint.op == "+" then
						res_min, res_max = l_min + r_min, l_max + r_max
					elseif constraint.op == "-" then
						res_min, res_max = l_min - r_max, l_max - r_min
					elseif constraint.op == "*" then
						-- Full interval multiplication: check all 4 corners
						local candidates = {l_min * r_min, l_min * r_max, l_max * r_min, l_max * r_max}
						res_min, res_max = math.min(unpack(candidates)), math.max(unpack(candidates))
					elseif constraint.op == "/" then
						if r_min >= 0 then
							-- Positive denominator: avoid division by zero
							if r_min == 0 then r_min = 1e-10 end

							res_min, res_max = l_min / r_max, l_max / r_min
						elseif r_max <= 0 then
							-- Negative denominator
							if r_max == 0 then r_max = -1e-10 end

							res_min, res_max = l_max / r_min, l_min / r_max
						else
							-- Denominator spans zero: result is unbounded, skip
							res_min, res_max = nil, nil
						end
					end

					if res_min ~= nil and res_max ~= nil and res_min <= res_max then
						new_result:AddType(LNumberRange(res_min, res_max))
					end
				end
			end

			-- Handle literal number operands
			if l_elem:IsNumeric() and r_elem:IsNumeric() then
				local l_val = l_elem:GetData()
				local r_val = r_elem:GetData()

				if
					l_val ~= nil and
					r_val ~= nil and
					type(l_val) == "number" and
					type(r_val) == "number"
				then
					-- For equality-correlated operands, only compute matching pairs.
					-- For inequality-correlated operands, only compute non-matching pairs.
					if
						not (
							(
								eq_correlated and
								not shared.Equal(l_elem, r_elem)
							)
							or
							(
								neq_correlated and
								shared.Equal(l_elem, r_elem)
							)
						)
					then
						local res_val

						if constraint.op == "+" then
							res_val = l_val + r_val
						elseif constraint.op == "-" then
							res_val = l_val - r_val
						elseif constraint.op == "*" then
							res_val = l_val * r_val
						elseif constraint.op == "/" then
							res_val = r_val ~= 0 and l_val / r_val or nil
						end

						if res_val ~= nil then
							local LNumber = require("nattlua.types.number").LNumber
							new_result:AddType(LNumber(res_val))
						end
					end
				end
			end
		end
	end

	return new_result:GetCardinality() > 0 and new_result:Simplify() or nil
end

-- Recompute an arithmetic constraint if operands are available
-- Returns the new result domain or nil if not available
function META:RecomputeArithmetic(constraint--[[#: Constraint]], visited--[[#: Map<|Constraint, true|> | nil]])
	local left_domain = self:GetDomain(constraint.left)
	local right_domain = constraint.right and self:GetDomain(constraint.right)

	if not left_domain then return nil end

	if constraint.right and not right_domain then return nil end

	-- Mark as dirty (caller will handle actual computation)
	constraint.dirty = true
	-- Return the domains for the caller to use
	return {left = left_domain, right = right_domain, op = constraint.op}
end

-- Get all dirty arithmetic constraints
function META:GetDirtyArithmeticConstraints()
	local dirty = {}

	for _, c in pairs(self.constraints) do
		if c.type == "arithmetic" and c.dirty then table.insert(dirty, c) end
	end

	return dirty
end

-- Clear dirty flag for a constraint
function META:ClearDirty(cid--[[#: number]])
	local c = self.constraints[cid]

	if c then c.dirty = false end
end

-- Query relationship between two upvalues
-- Returns: true (equal), false (inequal), or nil (unknown)
function META:QueryRelationship(a--[[#: TypeObject]], b--[[#: TypeObject]])
	local deps_a = self:get_dependents(a)

	if not deps_a then return nil end

	for _, cid in ipairs(deps_a) do
		local c = self.constraints[cid]

		if not c then goto continue end

		if (c.a == a and c.b == b) or (c.a == b and c.b == a) then
			if c.type == "equality" then
				return true
			elseif c.type == "inequality" then
				return false
			end
		end

		::continue::
	end

	return nil
end

-- Scope management
function META:PushScope()
	local snapshot--[[#: any]] = {
		domains = {},
		constraints = {},
		dependents = {},
		constraint_id = self.constraint_id,
		table_field_domains = {},
	}

	-- Snapshot domains
	for upvalue, domain in pairs(self.domains) do
		snapshot.domains[upvalue] = domain
	end

	-- Snapshot table field domains
	for _, entry in ipairs(self.table_field_domains) do
		table.insert(snapshot.table_field_domains, entry--[[# as any]])
	end

	-- Snapshot constraints
	for id, constraint in pairs(self.constraints) do
		snapshot.constraints[id] = constraint
	end

	-- Snapshot dependents
	for upvalue, deps in pairs(self.dependents) do
		snapshot.dependents[upvalue] = {}

		for i, cid in ipairs(deps) do
			snapshot.dependents[upvalue][i] = cid
		end
	end

	table.insert(self.scope_stack, snapshot)
end

function META:PopScope()
	local snapshot = table.remove(self.scope_stack)--[[# as any]]

	if not snapshot then return end

	-- Restore state
	self.domains = snapshot.domains
	self.constraints = snapshot.constraints
	self.dependents = snapshot.dependents
	self.constraint_id = snapshot.constraint_id
	self.table_field_domains = snapshot.table_field_domains
end

-- Fork: create a clone for disjunction handling
function META:Fork()
	local clone = META.new()

	-- Clone domains
	for upvalue, domain in pairs(self.domains) do
		clone:RegisterDomain(upvalue, domain)
	end

	-- Clone table field domains
	for _, entry in ipairs(self.table_field_domains) do
		table.insert(clone.table_field_domains, entry--[[# as any]])
	end

	-- Clone constraints
	for id, constraint in pairs(self.constraints) do
		clone.constraints[id] = constraint

		if constraint.a then clone:add_dependent(constraint.a, id) end

		if constraint.b then clone:add_dependent(constraint.b, id) end

		if constraint.left then clone:add_dependent(constraint.left, id) end

		if constraint.right then clone:add_dependent(constraint.right, id) end
	end

	-- Clone equivalence tracking (needed for chained arithmetic transitivity)
	for upvalue, class in pairs(self.equivalence) do
		clone.equivalence[upvalue] = class
	end

	for union, gid in pairs(self.equiv_groups) do
		clone.equiv_groups[union] = gid
	end

	for union, smap in pairs(self.source_values) do
		clone.source_values[union] = smap
	end

	return clone
end

-- Merge: union domains from two stores (for disjunction branches)
function META:Merge(other--[[#: META.@SelfArgument]])
	local Union = require("nattlua.types.union").Union

	for upvalue, domain in pairs(other.domains) do
		local current = self:GetDomain(upvalue)

		if not current then
			-- No current domain, just copy
			self:RegisterDomain(upvalue, domain)
		elseif current.Type == "union" and domain.Type == "union" then
			-- Both are unions, union them
			for _, elem in ipairs(domain:GetData()) do
				current:AddType(elem)
			end
		elseif current.Type ~= "union" and domain.Type == "union" then
			-- Current is single value, domain is union - create a new union
			local new_union = Union()
			new_union:AddType(current)

			for _, elem in ipairs(domain:GetData()) do
				new_union:AddType(elem)
			end

			self:RegisterDomain(upvalue, new_union)
		elseif current.Type == "union" and domain.Type ~= "union" then
			-- Current is union, domain is single value - add to existing union
			current:AddType(domain)
		else
			-- Both are single values - create a union
			local new_union = Union()
			new_union:AddType(current)
			new_union:AddType(domain)
			self:RegisterDomain(upvalue, new_union)
		end
	end
end

-- Clear equality constraints (keep inequalities and arithmetic deps)
function META:ClearEqualityConstraints()
	local new_constraints = {}
	local new_dependents = {}

	for id, c in pairs(self.constraints) do
		if c.type == "inequality" or c.type == "arithmetic" or c.type == "table_field" then
			new_constraints[id] = c

			if c.a then
				if not new_dependents[c.a] then new_dependents[c.a] = {} end

				table.insert(new_dependents[c.a], id)
			end

			if c.b then
				if not new_dependents[c.b] then new_dependents[c.b] = {} end

				table.insert(new_dependents[c.b], id)
			end

			if c.left then
				if not new_dependents[c.left] then new_dependents[c.left] = {} end

				table.insert(new_dependents[c.left], id)
			end

			if c.right then
				if not new_dependents[c.right] then new_dependents[c.right] = {} end

				table.insert(new_dependents[c.right], id)
			end

			if c.source then
				if not new_dependents[c.source] then new_dependents[c.source] = {} end

				table.insert(new_dependents[c.source], id)
			end

			if c.result then
				if not new_dependents[c.result] then new_dependents[c.result] = {} end

				table.insert(new_dependents[c.result], id)
			end
		end
	end

	self.constraints = new_constraints
	self.dependents = new_dependents
	self.equivalence = {} -- Clear equivalence classes
end

-- Get effective domain for an upvalue (narrowed if available, otherwise from upvalue)
function META:GetEffectiveDomain(upvalue--[[#: TUpvalue]])--[[#: TypeObject]]
	if self:GetDomain(upvalue) then return self:GetDomain(upvalue) end

	return upvalue.Type == "upvalue" and upvalue:GetValue()
end

-- Recompute all arithmetic dependencies (uses ComputeArithmetic which handles correlation)
-- scope: current lexical scope for mutation tracking
function META:RecomputeAllArithmetic(scope--[[#: LexicalScope]])
	for _, c in pairs(self.constraints) do
		if c.type ~= "arithmetic" then goto continue end

		if not c.left or not c.right or not c.result then goto continue end

		-- Use effective domain (narrowed by constraint store if available)
		local left_domain = self:GetEffectiveDomain(c.left)
		local right_domain = self:GetEffectiveDomain(c.right)

		if not left_domain or not right_domain then goto continue end

		-- Use ComputeArithmetic which handles equality correlation
		local new_result = self:ComputeArithmetic(c)

		if not new_result or type(new_result) ~= "table" or new_result.Type ~= "union" then
			goto continue
		end

		if new_result:GetCardinality() > 0 then
			;(c.result--[[# as TUpvalue]]):Mutate(new_result, scope)
		end

		::continue::
	end
end

-- Private helpers
function META:next_id()
	self.constraint_id = self.constraint_id + 1
	return self.constraint_id
end

function META:add_dependent(upvalue--[[#: TUpvalue]], cid--[[#: number]])
	self.dependents[upvalue] = self.dependents[upvalue] or {}
	table.insert(self.dependents[upvalue], cid)
end

function META:get_dependents(upvalue--[[#: TUpvalue]])
	return self.dependents[upvalue]
end

-- these have been moved from the analyzer to the constraint store in order to reduce change complexity
-- they might move back once the solution is more final
do
	do
		local LString = require("nattlua.types.string").LString

		function META:TrackTableFieldDependency(analyzer--[[#: Analyzer]], node--[[#: Node]], tbl--[[#: TypeObject]], key--[[#: TypeObject]])
			local rhs = node.value_expression

			if rhs.Type == "expression_value" and rhs.value then
				local name = rhs.value:GetValueString()

				if name then
					local source_upvalue = analyzer:FindLocalUpvalue(LString(name))

					if source_upvalue and self:HasArithmeticDependencies(source_upvalue) then
						self:AddTableFieldDependency(tbl, key, source_upvalue)
					end
				end
			end
		end
	end

	-- ----------------------------------------------------------------
	-- Correlated / equivalence operand computation.
	--
	-- The constraint store owns two concerns:
	--   1. Query: are the operands correlated? return a predicate + tag info.
	--   2. Tag:  after the caller computes, tag the result union.
	--
	-- The caller (binary.lua) owns the computation loop (BinaryInner calls).
	-- ----------------------------------------------------------------
	local AnalyzeAtomicValue = require("nattlua.analyzer.expressions.atomic_value").AnalyzeAtomicValue

	function META:QueryCorrelatedComputation(op--[[#: string]], l--[[#: TypeObject]], r--[[#: TypeObject]])
		local l_upvalue = l:GetUpvalue()
		local r_upvalue = r:GetUpvalue()
		local has_l_upvalue = l_upvalue ~= nil and l_upvalue ~= false
		local has_r_upvalue = r_upvalue ~= nil and r_upvalue ~= false
		local correlation

		if has_l_upvalue and has_r_upvalue then
			correlation = self:QueryRelationship(l_upvalue, r_upvalue)
		end

		if correlation ~= nil then
			local pairs = {}

			for _, l_elem in ipairs(l:GetData()) do
				for _, r_elem in ipairs(r:GetData()) do
					local eq = shared.Equal(l_elem, r_elem)

					if (correlation == true and eq) or (correlation == false and not eq) then
						table.insert(pairs, {l_elem, r_elem})
					end
				end
			end

			return {
				pairs = pairs,
				tag_key = correlation and l_upvalue,
				track_sources = correlation ~= false,
			}
		end

		-- --- Equivalence branch ---
		local l_equiv = has_l_upvalue and self:GetEquivalenceGroupId(l_upvalue)
		local r_equiv = has_r_upvalue and self:GetEquivalenceGroupId(r_upvalue)
		local l_union_equiv = self:GetEquivalenceGroupIdFromUnion(l)
		local r_union_equiv = self:GetEquivalenceGroupIdFromUnion(r)
		local same_equiv = (
				l_equiv and
				l_equiv == r_equiv
			)
			or
			(
				l_union_equiv and
				l_union_equiv == r_union_equiv
			)
			or
			(
				l_union_equiv and
				l_union_equiv == r_equiv
			)
			or
			(
				r_union_equiv and
				r_union_equiv == l_equiv
			)

		if same_equiv then
			local l_sources = self:GetSourceValues(l)
			local tag_key = l_upvalue or l
			-- Enumerate valid pairs using source tracking or direct equality
			local pairs = {}

			for _, l_elem in ipairs(l:GetData()) do
				for _, r_elem in ipairs(r:GetData()) do
					local match = false

					if l_sources then
						local orig = self:GetOriginalValue(l, l_elem)
						match = orig and shared.Equal(orig, r_elem)
					else
						match = shared.Equal(l_elem, r_elem)
					end

					if match then table.insert(pairs, {l_elem, r_elem}) end
				end
			end

			return {
				pairs = pairs,
				tag_key = tag_key,
				track_sources = true,
			}
		end

		return nil
	end

	-- Tag the result union after the caller has computed it.
	-- new_union   : the computed result
	-- tag_info    : the table returned by QueryCorrelatedComputation
	-- source_map  : { [result_type] = source_type, ... } built by caller
	function META:TagCorrelatedResult(new_union--[[#: TypeObject]], tag_info--[[#: {pairs = List<|{TypeObject, TypeObject}|>, track_sources = boolean | nil, [string] = any}]], source_map--[[#: Map<|TypeObject, TypeObject|>]])
		if tag_info.tag_key then
			self:TagEquivalence(new_union, tag_info.tag_key)

			if tag_info.track_sources and source_map then
				self:TagSourceValues(new_union, source_map)
			end
		end
	end

	-- Track equality/inequality correlation from a binary comparison
	-- op: "==", "!=", "~="
	-- original_l: left operand node
	-- original_r: right operand node
	-- l: left atomic value (for literal tracking)
	-- r: right atomic value (for literal tracking)
	function META:TrackEqualityCorrelation(op--[[#: string]], l--[[#: TypeObject]], r--[[#: TypeObject]])
		if op ~= "==" and op ~= "~=" and op ~= "!=" then return end

		local l_upvalue, r_upvalue = l:GetUpvalue(), r:GetUpvalue()

		-- Track correlation between upvalues when comparing with == or ~=
		if l_upvalue and r_upvalue and l_upvalue ~= r_upvalue then
			if op == "==" then
				self:AddEquality(l_upvalue, r_upvalue)
			else
				self:AddInequality(l_upvalue, r_upvalue)
			end
		end

		-- Also track literal equality: x == 1 means narrow x to 1
		-- Track the operator so early return narrowing can distinguish == from ~=
		if op == "==" or op == "~=" then
			if l_upvalue and not r_upvalue then
				self:AddEquality(l_upvalue, r, op)
			elseif r_upvalue and not l_upvalue then
				self:AddEquality(r_upvalue, l, op)
			end
		end
	end

	-- Track relational correlation from a binary comparison
	-- op: "<", ">", "<=", ">="
	-- l_upvalue: left operand upvalue (or nil if literal)
	-- r_upvalue: right operand upvalue (or nil if literal)
	-- l: left atomic value (for literal tracking)
	-- r: right atomic value (for literal tracking)
	function META:TrackRelationalCorrelation(op--[[#: string]], l--[[#: TypeObject]], r--[[#: TypeObject]])
		if op ~= "<" and op ~= ">" and op ~= "<=" and op ~= ">=" then return end

		local l_upvalue, r_upvalue = l:GetUpvalue(), r:GetUpvalue()

		-- Track relational constraint between upvalues
		-- Skip if either side's current value is a single literal number (can't be narrowed)
		local function is_single_literal(domain--[[#: TypeObject]])
			return domain and domain.Type == "number" and domain.IsLiteral and domain:IsLiteral()
		end

		if l_upvalue and r_upvalue and l_upvalue ~= r_upvalue then
			local l_domain = self:GetDomain(l_upvalue) or l_upvalue:GetValue()
			local r_domain = self:GetDomain(r_upvalue) or r_upvalue:GetValue()

			if not is_single_literal(l_domain) and not is_single_literal(r_domain) then
				self:AddRelational(l_upvalue, r_upvalue, op)
			end
		end

		-- Track relational constraint with literal: x < 5 means narrow x
		-- Only if the upvalue side is not itself a single literal
		if l_upvalue and not r_upvalue then
			local l_domain = self:GetDomain(l_upvalue) or l_upvalue:GetValue()

			if not is_single_literal(l_domain) then
				self:AddRelational(l_upvalue, r, op)
			end
		elseif r_upvalue and not l_upvalue then
			-- For right-side upvalue, invert the operator
			local r_domain = self:GetDomain(r_upvalue) or r_upvalue:GetValue()

			if not is_single_literal(r_domain) then
				local inv_op

				if op == "<" then
					inv_op = ">"
				elseif op == ">" then
					inv_op = "<"
				elseif op == "<=" then
					inv_op = ">="
				elseif op == ">=" then
					inv_op = "<="
				end

				self:AddRelational(r_upvalue, l, inv_op)
			end
		end
	end

	do
		local LString = require("nattlua.types.string").LString

		-- Extract upvalues from an expression
		local function ExtractExpressionUpvalues(analyzer--[[#: Analyzer]], expr--[[#: Node | nil]])--[[#: List<|TUpvalue|>]]
			if not expr then return {} end

			local upvalues = {}

			if expr.Type == "expression_value" then
				-- Skip literals (numbers, strings, etc.) - only extract variable references
				if
					expr.value.type == "letter" or
					expr.value.type == "identifier" or
					expr.value.type == "symbol"
				then
					local name = expr.value:GetValueString()
					local val = analyzer:GetLocalOrGlobalValue(LString(name))

					if val then
						local uv = val:GetUpvalue()

						if uv then table.insert(upvalues, uv) end
					end
				end
			elseif expr.Type == "expression_binary_operator" then
				-- Recursively extract from both sides
				for _, uv in ipairs(ExtractExpressionUpvalues(expr.left)) do
					table.insert(upvalues, uv)
				end

				for _, uv in ipairs(ExtractExpressionUpvalues(expr.right)) do
					table.insert(upvalues, uv)
				end
			end

			return upvalues
		end

		-- Track arithmetic dependencies from a binary expression (left op right -> result_upvalue)
		-- analyzer: the analyzer context with ExtractExpressionUpvalues method
		-- statement: the local assignment statement (contains .right)
		function META:TrackArithmeticDependencies(analyzer--[[#: Analyzer]], result_upvalue--[[#: TUpvalue | nil]], exp_val--[[#: TypeObject]])
			if not result_upvalue then return end

			local op = exp_val.value.sub_type or exp_val.value:GetValueString()

			if op ~= "+" and op ~= "-" and op ~= "*" and op ~= "/" then return end

			local left_uvs = ExtractExpressionUpvalues(analyzer, exp_val.left)
			local right_uvs = ExtractExpressionUpvalues(analyzer, exp_val.right)

			-- Track if at least one operand is a variable (literals can still be part of deps)
			if (#left_uvs > 0 or #right_uvs > 0) then
				for _, lu in ipairs(left_uvs) do
					for _, ru in ipairs(right_uvs) do
						self:AddArithmetic(result_upvalue, op, lu, ru)
					end
				end

				-- If one operand is a literal, evaluate it and track with the type value
				if #left_uvs > 0 and #right_uvs == 0 then
					local right_val = exp_val.right.Type == "expression_value" and
						AnalyzeAtomicValue(analyzer, exp_val.right)

					if right_val then
						for _, lu in ipairs(left_uvs) do
							self:AddArithmetic(result_upvalue, op, lu, right_val)
						end
					end
				elseif #left_uvs == 0 and #right_uvs > 0 then
					local left_val = exp_val.left.Type == "expression_value" and
						AnalyzeAtomicValue(analyzer, exp_val.left)

					if left_val then
						for _, ru in ipairs(right_uvs) do
							self:AddArithmetic(result_upvalue, op, left_val, ru)
						end
					end
				end
			end
		end
	end

	-- Recompute arithmetic dependencies for an upvalue when it narrows
	-- Uses the constraint store's effective domain (includes narrowed values)
	function META:RecomputeArithmeticFor(upvalue--[[#: TUpvalue]])
		-- Check arithmetic constraints where this upvalue is an operand
		local deps = self:get_dependents(upvalue)

		if not deps then return end

		for _, cid in ipairs(deps) do
			local c = self.constraints[cid]

			if not c or c.type ~= "arithmetic" then goto continue end

			-- Use effective domain (includes narrowed domains from constraint store)
			local left_domain = self:GetEffectiveDomain(c.left)
			local right_domain = c.right and self:GetEffectiveDomain(c.right)

			if not left_domain or (c.right and not right_domain) then goto continue end

			-- Compute new result domain using direct arithmetic
			local new_result = self:ComputeArithmetic(c)

			if not new_result then goto continue end

			-- Update the constraint store's domain for the result
			self:RegisterDomain(c.result, new_result)
			-- Also propagate to table fields that depend on the result
			self:PropagateTableFieldNarrowing(c.result)

			::continue::
		end

		-- Also propagate to table fields that depend on this upvalue
		self:PropagateTableFieldNarrowing(upvalue)
	end
end

-- Apply narrowing for code after an early return.
-- When a branch like "if x == 1 then return end" exits, the remaining code
-- should see x narrowed to exclude the value that triggered the return.
--
-- scope: current lexical scope for mutation tracking
-- original_values: table mapping upvalue -> original domain (saved before if)
function META:ApplyEarlyReturnNarrowing(scope--[[#: LexicalScope]], original_values--[[#: Map<|TUpvalue, TypeObject|> | nil]])
	-- Collect equality constraints with literals (only "==", not "~=")
	local narrowed_upvalues = {} -- upvalue -> new domain
	-- Process equality constraints with literals (only "==", not "~=")
	for _, c in pairs(self.constraints) do
		if c.type ~= "equality" then goto continue end

		if (c.op or "==") ~= "==" then goto continue end

		local a_is_upvalue = c.a and c.a.Type == "upvalue"
		local b_is_upvalue = c.b and c.b.Type == "upvalue"
		local upvalue, literal = nil--[[# as any]], nil--[[# as any]]

		if a_is_upvalue and not b_is_upvalue then
			upvalue, literal = c.a, c.b
		elseif b_is_upvalue and not a_is_upvalue then
			upvalue, literal = c.b, c.a
		else
			goto continue
		end

		-- x == y being true only means x is y when y is one value, if it is 0 | 0..inf then x being
		-- one of those is all that is known and nothing is left to exclude after the return
		if literal.Type == "union" and literal:GetCardinality() == 1 then
			literal = literal:GetData()[1]
		end

		if literal.Type == "union" or literal.Type == "range" or not literal:IsLiteral() then
			goto continue
		end

		local current_domain = self:GetEffectiveDomain(upvalue)

		if not current_domain then current_domain = original_values[upvalue] end

		if not current_domain then goto continue end

		-- Truthy branch: x == literal was true → x IS literal
		-- After return: exclude literal from domain
		local complement = self:RemoveTypesFromDomain(current_domain, {literal})

		if complement then narrowed_upvalues[upvalue] = complement end

		::continue::
	end

	-- Process relational constraints: apply negated operator for complement narrowing
	for _, c in pairs(self.constraints) do
		if c.type ~= "relational" then goto continue end

		local a_is_upvalue = c.a and c.a.Type == "upvalue"
		local b_is_upvalue = c.b and c.b.Type == "upvalue"

		if a_is_upvalue and not b_is_upvalue then
			local current_domain = self:GetEffectiveDomain(c.a)

			if not current_domain then current_domain = original_values[c.a] end

			if not current_domain then goto continue end

			-- Negate the operator: truthy was x >= 5, complement is x < 5
			local neg_op = self:NegateRelationalOp(c.op)
			local narrowed, empty = self:NarrowDomainByLiteral(current_domain, c.b, neg_op)

			if empty then
				-- Complement is empty (unreachable code)
				narrowed_upvalues[c.a] = nil
			elseif narrowed then
				narrowed_upvalues[c.a] = narrowed
			end
		elseif b_is_upvalue and not a_is_upvalue then
			local current_domain = self:GetEffectiveDomain(c.b)

			if not current_domain then current_domain = original_values[c.b] end

			if not current_domain then goto continue end

			-- Invert then negate: for "x >= 5" where x is on right side
			local inv_op = self:InvertRelationalOp(c.op)
			local neg_op = self:NegateRelationalOp(inv_op)
			local narrowed, empty = self:NarrowDomainByLiteral(current_domain, c.a, neg_op)

			if empty then
				narrowed_upvalues[c.b] = nil
			elseif narrowed then
				narrowed_upvalues[c.b] = narrowed
			end
		end

		::continue::
	end

	-- Apply narrowed domains
	for upvalue, new_domain in pairs(narrowed_upvalues) do
		self:RegisterDomain(upvalue, new_domain)

		if new_domain and new_domain.SetUpvalue then new_domain:SetUpvalue(upvalue) end

		if new_domain then (upvalue--[[# as TUpvalue]]):Mutate(new_domain, scope) end
	end

	-- Propagate narrowing through arithmetic dependencies
	if next(narrowed_upvalues) then self:PropagateUntilFixedPoint(scope) end
end

-- Remove specific types from a domain (union or range)
-- Returns a new domain with the specified types removed, or nil if no change
function META:RemoveTypesFromDomain(domain--[[#: TypeObject]], types_to_remove--[[#: List<|TypeObject|>]])--[[#: TypeObject]]
	if not domain then return nil end

	if domain.Type == "union" then
		local data = domain:GetData()
		local new_union = Union()
		local changed = false

		for _, elem in ipairs(data) do
			local should_remove = false

			for _, remove_type in ipairs(types_to_remove) do
				if shared.Equal(elem, remove_type) then
					should_remove = true

					break
				end
			end

			if not should_remove then
				new_union:AddType(elem)
			else
				changed = true
			end
		end

		return changed and new_union or nil
	elseif domain.Type == "range" or domain.Type == "number" then
		-- For ranges, we can only remove if types_to_remove contains a range
		-- that overlaps with the original
		for _, remove_type in ipairs(types_to_remove) do
			if remove_type.Type == "range" then
				local min, max

				if domain.Type == "range" then
					min, max = (domain--[[# as TRange]]):GetMin(), (domain--[[# as TRange]]):GetMax()
				elseif domain:IsLiteral() then
					-- a single value has no complement we can represent as a range
					return nil
				else
					min, max = -math_huge, math_huge
				end

				local r_min, r_max = remove_type:GetMin(), remove_type:GetMax()
				-- Compute complement: parts of [min, max] not in [r_min, r_max]
				local complement = Union()

				if min < r_min then complement:AddType(LNumberRange(min, r_min - 1)) end

				if max > r_max then complement:AddType(LNumberRange(r_max + 1, max)) end

				return complement:GetCardinality() > 0 and complement or nil
			end
		end
	end

	return nil
end

-- Get all unique upvalues tracked by the constraint store (from domains + constraints)
function META:GetAllTrackedUpvalues()
	local upvalues = {}

	for upvalue in pairs(self.domains) do
		if upvalue.Type == "upvalue" then upvalues[upvalue] = true end
	end

	for _, c in pairs(self.constraints) do
		if c.a and c.a.Type == "upvalue" then upvalues[c.a] = true end

		if c.b and c.b.Type == "upvalue" then upvalues[c.b] = true end

		if c.left and c.left.Type == "upvalue" then upvalues[c.left] = true end

		if c.right and c.right.Type == "upvalue" then upvalues[c.right] = true end

		if c.result and c.result.Type == "upvalue" then upvalues[c.result] = true end
	end

	return upvalues
end

-- Clear domains for a set of upvalues
function META:ClearDomainsFor(upvalues--[[#: Map<|TUpvalue, true|>]])
	for upvalue in pairs(upvalues) do
		self:RemoveDomain(upvalue)
	end
end

-- Mark all arithmetic constraints as dirty
function META:MarkConstraintsDirty(what--[[#: string]])
	for _, c in pairs(self.constraints) do
		if c.type == what then c.dirty = true end
	end
end

-- Reset constraint store state for a new loop iteration.
-- Clears narrowed domains and relational/equality constraints so narrowing
-- doesn't compound across iterations. Keeps arithmetic and table_field
-- dependencies intact (they are structural, not narrowing-specific).
function META:ResetForLoopIteration()
	-- Clear all narrowed domains so they fall back to upvalue:GetValue()
	self.domains = {}
	self.table_field_domains = {}
	-- Keep only arithmetic and table_field constraints
	local new_constraints = {}
	local new_dependents = {}

	for id, c in pairs(self.constraints) do
		if c.type == "arithmetic" or c.type == "table_field" then
			new_constraints[id] = c

			-- Rebuild dependents for kept constraints
			if c.left and c.left.Type == "upvalue" then
				if not new_dependents[c.left] then
					new_dependents[c.left] = {}
					table.insert(new_dependents[c.left], id)
				end
			end

			if c.right and c.right.Type == "upvalue" then
				if not new_dependents[c.right] then
					new_dependents[c.right] = {}
					table.insert(new_dependents[c.right], id)
				end
			end

			if c.result and c.result.Type == "upvalue" then
				if not new_dependents[c.result] then
					new_dependents[c.result] = {}
					table.insert(new_dependents[c.result], id)
				end
			end

			if c.source and c.source.Type == "upvalue" then
				if not new_dependents[c.source] then
					new_dependents[c.source] = {}
					table.insert(new_dependents[c.source], id)
				end
			end

			if c.table and c.table.Type == "upvalue" then
				if not new_dependents[c.table] then
					new_dependents[c.table] = {}
					table.insert(new_dependents[c.table], id)
				end
			end
		end
	end

	self.constraints = new_constraints
	self.dependents = new_dependents
	-- Clear equivalence classes and source tracking
	self.equivalence = {}
	self.equiv_groups = {}
	self.source_values = {}

	-- Mark arithmetic constraints dirty so they recompute with fresh domains
	for _, c in pairs(self.constraints) do
		if c.type == "arithmetic" then c.dirty = true end
	end
end

-- ----------------------------------------------------------------
-- High-level orchestration methods for if-branch narrowing.
-- These encapsulate the full narrowing pipeline so callers (if.lua,
-- binary.lua, etc.) don't need to know the internal step ordering.
-- ----------------------------------------------------------------
-- Check if a condition expression has "or" as its top-level operator.
-- Used to skip equality narrowing for or-conditions, since the constraint
-- store handles fork/merge semantics separately.
function META:IsOrCondition(expr--[[#: Node | nil]])--[[#: boolean]]
	if not expr then return false end

	local n = expr

	while n do
		local parent = n.parent

		if not parent or parent.Type ~= "expression_binary_operator" then break end

		n = parent
	end

	if n.Type == "expression_binary_operator" and n.value then
		local op = n.value:GetValueString()

		if op == "or" then return true end
	end

	return false
end

-- The number of different upvalues the relational and equality constraints are about.
function META:CountConstrainedUpvalues()
	local seen = {}
	local count = 0

	for _, c in pairs(self.constraints) do
		if c.type == "relational" or c.type == "equality" then
			for _, side in ipairs({c.a, c.b}) do
				if side and side.Type == "upvalue" and not seen[side] then
					seen[side] = true
					count = count + 1
				end
			end
		end
	end

	return count
end

-- Check if a condition expression has an "and" in it. What is known when such a condition is false
-- is that one of its parts is false, not that all of them are, so the complement can't be narrowed
-- from the constraints of its parts. x > 0 and y > 0 being false does not mean y <= 0.
function META:ContainsAndCondition(expr--[[#: Node | nil]])--[[#: boolean]]
	if not expr then return false end

	if expr.Type == "expression_binary_operator" and expr.value then
		local op = expr.value:GetValueString()

		if op == "and" then return true end

		if op == "or" then
			return self:ContainsAndCondition(expr.left) or self:ContainsAndCondition(expr.right)
		end

		return false
	end

	if expr.Type == "expression_prefix_operator" then
		return self:ContainsAndCondition(expr.right)
	end

	if expr.Type == "expression_parenthesis" then
		return self:ContainsAndCondition(expr.expression)
	end

	return false
end

-- Snapshot original upvalue values (used for else-branch complement & early return).
-- Returns a table mapping upvalue -> original domain.
function META:SnapshotOriginalValues()
	local values = {}

	for upvalue in pairs(self:GetAllTrackedUpvalues()) do
		values[upvalue] = upvalue:GetValue()
	end

	return values
end

-- Restore upvalue values to a previous snapshot.
function META:RestoreOriginalValues(original_values--[[#: Map<|TUpvalue, TypeObject|>]])
	for upvalue, orig_value in pairs(original_values) do
		upvalue:SetValue(orig_value)
	end
end

-- Apply initial narrowing for a truthy branch (equality + relational + propagation).
-- NOTE: Does NOT include RecomputeAllArithmetic or ApplyTableFieldNarrowing.
-- Those are called separately after narrowing_store mutations are applied,
-- so mutations take effect before arithmetic recomputation.
-- Apply initial narrowing for a truthy branch (equality + relational + propagation).
-- scope: current lexical scope for mutation tracking
function META:ApplyBranchNarrowing(scope--[[#: LexicalScope]])
	-- Equality narrowing without scope: only computes internal domain intersections.
	-- Actual upvalue mutation is done by the narrowing_store.
	self:ApplyEqualityNarrowing()
	self:ApplyRelationalNarrowing(scope)
	self:MarkConstraintsDirty("arithmetic")
	self:PropagateUntilFixedPoint(scope)
end

-- Recompute arithmetic and table field narrowing after mutations are applied.
-- scope: current lexical scope for mutation tracking
-- analyzer: required, used for MutateTable
function META:RecomputeAfterMutations(scope--[[#: LexicalScope]], analyzer--[[#: Analyzer]])
	self:RecomputeAllArithmetic(scope)
	self:ApplyTableFieldNarrowing(analyzer)
end

-- Apply initial narrowing for an else (falsy) branch.
-- scope: current lexical scope for mutation tracking
-- original_values: snapshot from SnapshotOriginalValues (taken before any branch).
function META:ApplyElseBranchNarrowing(scope--[[#: LexicalScope]], original_values--[[#: Map<|TUpvalue, TypeObject|>]], has_and_condition--[[#: boolean | nil]])
	self:RestoreOriginalValues(original_values)
	self:ClearDomainsFor(original_values)

	if has_and_condition and self:CountConstrainedUpvalues() > 1 then return end

	self:ApplyRelationalNarrowingElse(scope)
end

-- Apply narrowing after an if-statement where a branch returned early.
-- scope: current lexical scope for mutation tracking
-- analyzer: required, used for MutateTable
-- original_values: snapshot from SnapshotOriginalValues (taken before any branch).
function META:ApplyPostIfNarrowing(scope--[[#: LexicalScope]], analyzer--[[#: Analyzer]], original_values--[[#: Map<|TUpvalue, TypeObject|>]], has_and_condition--[[#: boolean | nil]])
	if not (scope:DidCertainReturn() or scope:DidUncertainReturn()) then return end

	if not has_and_condition then
		self:ApplyEarlyReturnNarrowing(scope, original_values)
	elseif self:CountConstrainedUpvalues() <= 1 then
		-- x > 1 and x < 15 returning means x <= 1 or x >= 15, which is what the else branch of it is
		self:ApplyElseBranchNarrowing(scope, original_values, true)
	end

	self:MarkConstraintsDirty("arithmetic")
	self:PropagateUntilFixedPoint(scope)
	self:RecomputeAllArithmetic(scope)
	self:ApplyTableFieldNarrowing(analyzer)
end

return META
