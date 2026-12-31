--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]
--[[#local type { TTable } = import("~/nattlua/types/kinds.lua")]]

--[[#local type { MutationKey, RefinementPath } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
-- What a condition says of the variables and fields in it, as what each of them is when it is true and when it is
-- false. A variable or a field of one is a path, which is found from the code and the variable it names, so nothing is
-- recorded on the types themselves. A refinement is a map of paths to what they are, over an environment: what it does
-- not have a path for is what the environment says.
local ipairs = _G.ipairs
local pairs = _G.pairs
local tostring = _G.tostring
local lua_type = _G.type
local math_huge = math.huge
local current_environment = require("nattlua.analyzer.base.current_environment")
local node_results = require("nattlua.analyzer.base.node_results")
local variables = require("nattlua.analyzer.base.variables")
local environment = require("nattlua.analyzer.base.environment")
local Union = require("nattlua.types.union").Union
local Any = require("nattlua.types.any").Any
local relational_ops = require("nattlua.analyzer.relational")
local integer = require("nattlua.types.integer")
local Nil = require("nattlua.types.symbol").Nil
local LString = require("nattlua.types.string").LString
local LNumberFromString = require("nattlua.types.number").LNumberFromString
local True = require("nattlua.types.symbol").True
local False = require("nattlua.types.symbol").False
local shared = require("nattlua.types.shared")
local Number = require("nattlua.types.number").Number
local LNumber = require("nattlua.types.number").LNumber
local MAX_TABLE_LENGTH = require("nattlua.types.number").MAX_TABLE_LENGTH
local NextAbove = require("nattlua.types.number").NextAbove
local LNumberRange = require("nattlua.types.range").LNumberRange
local String = require("nattlua.types.string").String
local Boolean = require("nattlua.types.union").Boolean
-- a variable, or a field of what a path is with a constant key
-- the root of a path is a variable, or the table of the environment for a global (global)
--[[#type RefinementPath = {
	-- what tells it from a type
	Type = "path",
	upvalue = TUpvalue | TTable,
	parent = false | self,
	key = TypeObject | false,
	-- what GetHashForMutationTracking gives of the key
	hash = MutationKey | false,
	children = Map<|MutationKey, self|>,
	name = string,
	-- the name of the variable or the global that it is in
	variable = string,
	-- how many fields it is from the root
	depth = number,
	global = boolean,
}]]
--[[#local type Path = RefinementPath]]
-- what the paths are, over an environment
--[[#local type Refinement = {
	paths = Map<|Path, TypeObject|>,
	-- it can't be, like the true of a condition that is false
	unreachable = nil | true,
	-- the refinements that it is one of, when it is what they say together (a join): F of a and b is that a is false, or
	-- that a is true and b is false, which the join of them says nothing of
	worlds = nil | List<|self|>,
}]]
-- what a variable that was given a condition says when it is true and when it is false (local ok = x ~= nil), and the
-- path it was given the value of (local kind = node.Type)
--[[#local type Alias = {when_true = Refinement, when_false = Refinement, copy_of = Path | nil}]]
-- where a refinement gets what a variable is when it has no path for it, and what a field of a table is
--[[#local type Context = {
	variable = function=(self, TUpvalue | TTable)>(TypeObject),
	field = function=(self, TypeObject, TypeObject)>(TypeObject | nil),
	analyzer = Analyzer,
	scope = LexicalScope,
	-- what each variable and field was read as
	variables = Map<|TUpvalue, TypeObject|>,
	fields = Map<|TypeObject, Map<|MutationKey, TypeObject | false|>|>,
	-- what the analysis gave of an expression in the condition that is not a path or a constant
	value = function=(Analyzer, Node)>(TypeObject | nil),
	-- what the names in the body of a function a call is refined with are, see call
	bindings = false | Map<|string, Path | TypeObject|>,
	-- how many calls that is in
	depth = number,
	aliases = Map<|TUpvalue | TTable, Alias|>,
}]]
local M = {}
--[[#type M.Path = Path]]
--[[#type M.Refinement = Refinement]]
--[[#type M.Context = Context]]
--[[#type M.Alias = Alias]]
-- the most refinements that are kept as the ones a refinement is one of
local MAX_WORLDS = 16

M.MAX_WORLDS = MAX_WORLDS

-- one that says nothing yet
function M.New(worlds--[[#: nil | List<|Refinement|>]])--[[#: Refinement]]
	return {paths = {}, worlds = worlds}
end

-- the root path of a variable is kept by the variable, and not in a table that is weak by it, as the path refers to the
-- variable, which would then never be collected. A global is a field of the table that is the environment, which is the
-- root of its path
function M.RootPath(upvalue--[[#: TUpvalue | TTable]])--[[#: Path]]
	local path = upvalue.RefinementPath

	if not path then
		local name = upvalue.Type == "table" and "" or tostring(upvalue:GetKey())
		path = {
			Type = "path",
			upvalue = upvalue,
			parent = false,
			key = false,
			hash = false,
			children = {},
			name = name,
			variable = name,
			depth = 0,
			global = upvalue.Type == "table",
		}
		upvalue.RefinementPath = path
	end

	return path
end

-- key_name is the name of the path an unknown key is read through (t[s.i])
function M.FieldPath(parent--[[#: Path]], key--[[#: TypeObject]], key_name--[[#: nil | string]])--[[#: Path]]
	local hash = assert(key:GetHashForMutationTracking())
	local path = parent.children[hash]

	if not path then
		local data = key.Type ~= "union" and key:GetData()
		local name = parent.name .. (
				parent.global and
				tostring(data) or
				not data and
				"[" .. (key_name or tostring(assert(key:GetUpvalue()):GetKey())) .. "]" or
				key.Type == "string" and
				("." .. tostring(data)) or
				"[" .. tostring(data) .. "]"
			)
		path = {
			Type = "path",
			upvalue = parent.upvalue,
			parent = parent,
			key = key,
			hash = hash,
			children = {},
			name = name,
			variable = parent.global and name or parent.variable,
			depth = parent.depth + 1,
			global = false,
		}
		parent.children[hash] = path
	end

	return path
end

-- a key that is one of several numbers or strings, like a counter that is 0 the first time around a loop and any
-- number after it, is where it is kept like a key that is not known
local function is_key_union(obj--[[#: TypeObject]])--[[#: boolean]]
	if obj.Type ~= "union" or obj:IsEmpty() then return false end

	for _, member in ipairs(obj:GetData()) do
		if member.Type ~= "string" and member.Type ~= "number" and member.Type ~= "range" then
			return false
		end
	end

	return true
end

-- the path an expression is, when it is a variable or a constant field of one. In the body of a function that a call
-- is refined with, the names are its parameters, which are the paths of what the call gives them (bindings).
-- Without a context it is what is known before the condition is analyzed
function M.PathOf(
	analyzer--[[#: Analyzer]],
	node--[[#: Node]],
	ctx--[[#: nil | Context]]
)--[[#: Path | nil]]
	-- x as T is what the cast says, not what x is
	if node.type_expression then return nil end

	if node.Type == "expression_value" then
		local tk = node.value

		if tk.type ~= "letter" then return nil end

		if ctx and ctx.bindings then
			local bound = ctx.bindings[tk:GetValueString()]

			if bound and bound.Type == "path" then return bound end

			return nil
		end

		local key = LString(tk:GetValueString())
		local upvalue = variables.FindLocalUpvalue(analyzer, key)

		if upvalue then return M.RootPath(upvalue) end

		-- true, false and nil are what they are, and not globals
		if M.LiteralOf(node) then return nil end

		-- a global the program sets is a field of the environment, one that only the typesystem declares is not
		local env = environment.GetGlobalEnvironment(analyzer, current_environment.GetCurrentAnalyzerEnvironment(analyzer))

		local written = env and env.mutator:Get()

		if
			not env or
			current_environment.IsTypesystem(analyzer) or
			not (
				env:Get(key) or
				written and
				written[key:GetHashForMutationTracking()]
			)
		then
			return nil
		end

		return M.FieldPath(M.RootPath(env), key)
	elseif node.Type == "expression_binary_operator" then
		if node.value.sub_type ~= "." then return nil end

		local parent = M.PathOf(analyzer, node.left, ctx)

		if not parent or node.right.Type ~= "expression_value" then return nil end

		return M.FieldPath(parent, LString(node.right.value:GetValueString()))
	elseif node.Type == "expression_postfix_expression_index" then
		local parent = M.PathOf(analyzer, node.left, ctx)
		local key = parent and M.LiteralOf(node.expression)
		local key_path
		local derived_name = nil--[[# as nil | string]]

		-- t[i] where the analysis gave i one value, like the index of a loop that is unrolled, or t[k] where k is a
		-- path (k, s.i), whose value is the key of the field until the path is given another
		if parent and not key and ctx and not ctx.bindings then
			local obj = ctx.value(ctx.analyzer, node.expression)

			if obj and (obj.Type == "string" or obj.Type == "number") and obj:IsLiteral() then
				key = obj
			elseif
				obj and
				(
					obj.Type == "string" or
					obj.Type == "number" or
					obj.Type == "range" or
					obj.Type == "any" or
					is_key_union(obj)
				)
				and
				-- a key that is not known is where it is kept, see TNumber:GetHashForMutationTracking
				obj:GetHashForMutationTracking() ~= nil
			then
				key_path = M.PathOf(analyzer, node.expression, ctx)

				if key_path then
					key = obj
				elseif obj.DerivedKey then
					-- t[i - 1], a key that is the same field until i is given another value
					key = obj
					derived_name = obj.DerivedKey.name
				end
			elseif obj and obj.Type == "union" then
				-- one of several tables or functions has the variable that it is of as its key. One that is only a table can
				-- be what several variables have, so it does not say which variable it is
				local path = M.PathOf(analyzer, node.expression, ctx)

				if path and not path.parent and obj:GetHashForMutationTracking() == path.upvalue then
					key = obj
					key_path = path
				end
			end
		end

		if
			not key or
			key.Type ~= "string" and
			key.Type ~= "number" and
			key.Type ~= "range" and
			key.Type ~= "any" and
			not key_path and
			not is_key_union(key)
		then
			return nil
		end

		return M.FieldPath(parent--[[# as Path]], key, key_path and key_path.name or derived_name)
	end

	return nil
end

-- the path of the first entry of the list whose length the expression is, #t
local function length_path(
	analyzer--[[#: Analyzer]],
	node--[[#: Node]],
	ctx--[[#: nil | Context]]
)--[[#: Path | nil]]
	if node.Type ~= "expression_prefix_operator" or node.value.sub_type ~= "#" then
		return nil
	end

	local parent = M.PathOf(analyzer, node.right, ctx)
	return parent and M.FieldPath(parent, LNumber(1)) or nil
end

-- the same when the expression is the last entry, t[#t]
local function last_entry_path(
	analyzer--[[#: Analyzer]],
	node--[[#: Node]],
	ctx--[[#: nil | Context]]
)--[[#: Path | nil]]
	if node.Type ~= "expression_postfix_expression_index" then return nil end

	local first = length_path(analyzer, node.expression, ctx)

	if first and first.parent == M.PathOf(analyzer, node.left, ctx) then
		return first
	end

	return nil
end

-- the constant an expression is, nil when it is not one
function M.LiteralOf(node--[[#: Node]])--[[#: TypeObject | nil]]
	-- x as T is what the cast says
	if node.Type ~= "expression_value" or node.type_expression then return nil end

	local tk = node.value

	if tk.type == "string" then
		return LString(tk:GetStringValue())
	elseif tk.type == "number" then
		return LNumberFromString(tk:GetValueString())
	elseif tk.sub_type == "nil" then
		return Nil()
	elseif tk.sub_type == "true" then
		return True()
	elseif tk.sub_type == "false" then
		return False()
	end

	return nil
end

local function path_of(ctx--[[#: Context]], node--[[#: Node]])--[[#: Path | nil]]
	return M.PathOf(ctx.analyzer, node, ctx)
end

-- the constant an expression is, or the one the analysis gave of it
local function constant_of(ctx--[[#: Context]], node--[[#: Node]])--[[#: TypeObject | nil]]
	local literal = M.LiteralOf(node)

	if literal then return literal end

	local bindings = ctx.bindings

	if bindings then
		if node.Type ~= "expression_value" or node.value.type ~= "letter" then return nil end

		local bound = bindings[node.value:GetValueString()]

		if bound and bound.Type ~= "path" then return bound end

		return nil
	end

	local value = ctx.value(ctx.analyzer, node)

	if
		value and
		(
			value.Type == "string" or
			value.Type == "number" or
			value.Type == "integer" or
			value.Type == "symbol"
		)
		and
		value:IsLiteral()
	then
		return value
	end

	return nil
end

local function members(obj--[[#: TypeObject]])--[[#: List<|TypeObject|>]]
	if obj.Type == "deferred" then obj = obj:Unwrap() end

	if obj.Type ~= "union" then return {obj} end

	-- a type that is declared before what it is, like TypeObject, is the members of what it is
	for _, member in ipairs(obj:GetData()) do
		if member.Type == "deferred" or member.Type == "union" then
			local out = {}

			for _, member in ipairs(obj:GetData()) do
				for _, inner in ipairs(members(member)) do
					table.insert(out, inner)
				end
			end

			return out
		end
	end

	return obj:GetData()
end

M.Members = members

local function union_of(list--[[#: List<|TypeObject|>]])--[[#: TypeObject]]
	return Union(list):Simplify()
end

function M.HasType(obj--[[#: TypeObject]], type--[[#: string]])--[[#: boolean]]
	for _, member in ipairs(members(obj)) do
		if member.Type == type then return true end
	end

	return false
end

local has_type = M.HasType

local function is_cdata(obj--[[#: TypeObject]])--[[#: boolean]]
	return obj.Type == "table" and (obj:GetLuaType() == "cdata" or obj.TypeOverride == "cdata")
end

-- a number that is not known can be nan, and nan is not less, greater or equal to anything
local function can_be_nan(obj--[[#: TypeObject]])--[[#: boolean]]
	for _, member in ipairs(members(obj)) do
		if member.Type == "any" then return true end

		if member.Type == "number" and (not member:IsLiteral() or member:IsNan()) then return true end
	end

	return false
end

-- what is known of cdata, like whether a pointer is null, is not modeled yet
local function has_cdata(obj--[[#: TypeObject]])--[[#: boolean]]
	for _, member in ipairs(members(obj)) do
		if is_cdata(member) then return true end
	end

	return false
end

-- a field that is not declared by any of the types it is read from, which is reported. It is not known to be nil, the
-- program can have set it
local function is_undeclared(ctx--[[#: Context]], obj--[[#: TypeObject]], key--[[#: TypeObject]])--[[#: boolean]]
	for _, member in ipairs(members(obj)) do
		if
			member.Type == "any" or
			member.Type == "table" and
			(
				not member:GetContract() or
				ctx:field(member, key)
			)
		then
			return false
		end
	end

	return true
end

-- what a field of each of the values is. A value that is not a table has no fields, reading one of it is an error
-- and not a value the field can be
local function field_of(ctx--[[#: Context]], obj--[[#: TypeObject]], key--[[#: TypeObject]])--[[#: TypeObject]]
	local out = {}

	for _, member in ipairs(members(obj)) do
		if member.Type == "table" then
			table.insert(out, ctx:field(member, key) or Nil())
		elseif member.Type == "any" then
			table.insert(out, Any())
		end
	end

	return union_of(out)
end

-- what the path is in the refinement, or in the environment it is over
function M.TypeOf(ctx--[[#: Context]], refinement--[[#: Refinement]], path--[[#: Path]])--[[#: TypeObject]]
	if refinement.unreachable then return Union() end

	local obj = refinement.paths[path]

	if obj then return obj end

	if path.parent then
		return field_of(ctx, M.TypeOf(ctx, refinement, path.parent), path.key--[[# as TypeObject]])
	end

	return ctx:variable(path.upvalue)
end

local function overlaps(a--[[#: TypeObject]], b--[[#: TypeObject]], b_any_is_unknown--[[#: nil | boolean]])--[[#: boolean]]
	for _, x in ipairs(members(a)) do
		for _, y in ipairs(members(b)) do
			if x.Type == "any" then return true end

			if (x.Type == "integer" or y.Type == "integer") and y.Type ~= "any" then
				-- 5LL is 5 and 5.5, a string is never an integer
				if
					(
						x.Type == "integer" or
						x.Type == "number" or
						x.Type == "range"
					)
					and
					(
						y.Type == "integer" or
						y.Type == "number" or
						y.Type == "range"
					)
					and
					integer.Compare(x, y, "==") ~= false
				then
					return true
				end
			elseif y.Type ~= "any" or not b_any_is_unknown then
				if y.Type == "any" or shared.IsValueSubsetOf(x, y) or shared.IsValueSubsetOf(y, x) then
					return true
				end
			end
		end
	end

	return false
end

local function copy(refinement--[[#: Refinement]])--[[#: Refinement]]
	local paths = {}

	for path, obj in pairs(refinement.paths) do
		paths[path] = obj
	end

	return {paths = paths, worlds = refinement.worlds, unreachable = refinement.unreachable}
end

M.Copy = copy

-- the path is narrowed to what is given, and the values it is a field of to those whose field can be that
local function narrow(ctx--[[#: Context]], refinement--[[#: Refinement]], path--[[#: Path]], obj--[[#: TypeObject]])
	refinement.paths[path] = obj
	local parent = path.parent
	local alias = not parent and ctx.aliases[path.upvalue]

	-- a variable that was given the value of a path is the same value as it
	if alias and alias.copy_of then M.Narrow(ctx, refinement, alias.copy_of, obj) end

	while parent do
		local kept = {}
		-- the any of what a field is narrowed to comes from a value whose field is any, it does not make the fields of
		-- the others overlap it
		local only_any = true

		for _, member in ipairs(members(obj)) do
			if member.Type ~= "any" then only_any = false end
		end

		for _, member in ipairs(members(M.TypeOf(ctx, refinement, parent))) do
			if member.Type == "table" then
				if overlaps(ctx:field(member, path.key--[[# as TypeObject]]) or Nil(), obj, not only_any) then
					table.insert(kept, member)
				end
			elseif member.Type == "any" or member.Type == "string" or member.Type == "tuple" or member.Type == "deferred" then
				-- a string has the fields of its metatable, what the others have is not known. nil, booleans, numbers
				-- and functions have no fields, a value that has the field is not one of them
				table.insert(kept, member)
			end
		end

		obj = union_of(kept)
		refinement.paths[parent] = obj
		path = parent
		parent = parent.parent
	end
end

local function by_min(a--[[#: {[1] = number, [2] = number}]], b--[[#: {[1] = number, [2] = number}]])
	return a[1] < b[1]
end

-- ranges that are all numbers, like -inf..0 | 0<..inf after x > 0 is true or false, are number
local function whole_numbers(obj--[[#: TypeObject]])--[[#: TypeObject]]
	if obj.Type ~= "union" then return obj end

	local spans = {}

	for _, member in ipairs(obj:GetData()) do
		if member.Type == "range" then
			table.insert(spans, {member:GetMin(), member:GetMax()})
		elseif member.Type == "number" and member:IsLiteral() then
			-- nan is in number, and is not anywhere among the others
			if not member:IsNan() then table.insert(spans, {member:GetData(), member:GetData()}) end
		else
			return obj
		end
	end

	local first = spans[1]

	if not first then return obj end

	table.sort(spans, by_min)
	local reached = -math_huge

	for _, span in ipairs(spans) do
		if span[1] > NextAbove(reached) then return obj end

		if span[2] > reached then reached = span[2] end
	end

	if (spans[1] or first)[1] == -math_huge and reached == math_huge then return Number() end

	return obj
end

-- the values of current that can be one of the values of known, as the narrower of the two
local function intersect(current--[[#: TypeObject]], known--[[#: TypeObject]])--[[#: TypeObject]]
	local out = {}
	-- nil | any that is known to be any is the any, the nil is not
	local both_any = has_type(current, "any") and has_type(known, "any")

	for _, member in ipairs(members(current)) do
		-- the values that are narrower than the member, which it can be any of
		local narrower = {}

		for _, value in ipairs(members(known)) do
			-- any is what it is, the values it is said to be can't say which of them it is
			local any_value = value.Type == "any"

			if
				member == value or
				member.Type == "any" or
				any_value and
				not both_any or
				not any_value and
				shared.IsValueSubsetOf(member, value)
			then
				narrower = {member}

				break
			elseif not any_value and shared.IsValueSubsetOf(value, member) then
				table.insert(narrower, value)
			end
		end

		for _, value in ipairs(narrower) do
			table.insert(out, value)
		end
	end

	return union_of(out)
end

-- a union that has no values, also when its members are unions that have none
function M.IsEmpty(obj--[[#: TypeObject]])--[[#: boolean]]
	if obj.Type ~= "union" then return false end

	for _, member in ipairs(obj:GetData()) do
		if not M.IsEmpty(member) then return false end
	end

	return true
end

-- how many of the values are false or nil
local function falsy_members(obj--[[#: TypeObject]])--[[#: number]]
	local count = 0

	for _, member in ipairs(members(obj)) do
		if member.Type == "symbol" and member:IsFalsy() then count = count + 1 end
	end

	return count
end

-- tables that refer to themselves can be subsets of each other by their structure, and any is a subset of all of them,
-- which of them a value is is what tells them apart: the values of new are some of the members of old
local function fewer_tables(old--[[#: TypeObject]], new--[[#: TypeObject]])--[[#: boolean]]
	local old_tables = {}
	local old_count = 0

	local old_has_any = has_type(old, "any")

	for _, member in ipairs(members(old)) do
		old_tables[member] = true
		old_count = old_count + 1
	end

	local new_count = 0

	for _, member in ipairs(members(new)) do
		if not old_tables[member] and not (member.Type == "any" and old_has_any) then
			return false
		end

		new_count = new_count + 1
	end

	return new_count < old_count
end

-- the number of values that are known to be or not to be a NULL pointer
local function null_pointers(obj--[[#: TypeObject]])--[[#: number]]
	local count = 0

	for _, member in ipairs(members(obj)) do
		if member.Type == "table" and member:GetNullPointer() ~= nil then count = count + 1 end
	end

	return count
end

-- a table is a subset of one with more fields that can be nil and the other way around, the one that has fields the
-- other does not is what the other is known to be
local function table_more_fields(old--[[#: TypeObject]], new--[[#: TypeObject]])--[[#: boolean]]
	if old.Type ~= "table" or new.Type ~= "table" then return false end

	-- what a table of a declared type has is what the type says, a guard sees the same table as another type
	local old_contract, new_contract = old:GetContract(), new:GetContract()

	if old_contract and old_contract.Type == "table" then old = old_contract end

	if new_contract and new_contract.Type == "table" then new = new_contract end

	for _, keyval in ipairs(old:GetData()) do
		if not new:FindKeyValExact(keyval.key) then return false end
	end

	for _, keyval in ipairs(new:GetData()) do
		if not old:FindKeyValExact(keyval.key) then return true end
	end

	return false
end

function M.HasMember(list--[[#: List<|TypeObject|>]], obj--[[#: TypeObject]])--[[#: boolean]]
	for _, member in ipairs(list) do
		if member == obj then return true end
	end

	return false
end

-- of unions, a member of new with more fields than a member of old that it replaced
local function more_fields(old--[[#: TypeObject]], new--[[#: TypeObject]])--[[#: boolean]]
	if old.Type ~= "union" and new.Type ~= "union" then return table_more_fields(old, new) end

	local old_members, new_members = members(old), members(new)

	for _, n in ipairs(new_members) do
		if not M.HasMember(old_members, n) then
			for _, o in ipairs(old_members) do
				if not M.HasMember(new_members, o) and table_more_fields(o, n) then return true end
			end
		end
	end

	return false
end

-- how what a value is known to be compares with what it was
function M.Relation(old--[[#: TypeObject]], new--[[#: TypeObject]])--[[#: "same" | "new narrower" | "old narrower" | "different"]]
	if M.IsEmpty(old) and M.IsEmpty(new) then return "same" end

	local new_in_old = shared.IsValueSubsetOf(new, old)
	local old_in_new = shared.IsValueSubsetOf(old, new)

	if new_in_old and old_in_new then
		-- any is a subset of everything and everything of it, but false | any is not any when it is known not to be false,
		-- and any is not what it is known to be
		if falsy_members(old) > falsy_members(new) then return "new narrower" end

		if has_type(old, "any") and not has_type(new, "any") then return "new narrower" end

		-- some of the tables, which their structure can make look like all of them ({} and {a = nil | number})
		if fewer_tables(old, new) then return "new narrower" end

		-- a pointer that is known to be NULL or not to be is the pointer that could be either
		if null_pointers(old) < null_pointers(new) then return "new narrower" end

		if more_fields(old, new) then return "new narrower" end

		if more_fields(new, old) then return "old narrower" end

		return "same"
	end

	if new_in_old then return "new narrower" end

	if old_in_new then return "old narrower" end

	return "different"
end

-- the path is narrowed to what it is and what it is known to be
function M.Narrow(ctx--[[#: Context]], refinement--[[#: Refinement]], path--[[#: Path]], known--[[#: TypeObject]])
	narrow(ctx, refinement, path, intersect(M.TypeOf(ctx, refinement, path), known))
end

-- what is true in one or the other, for each path what it is in either
function M.Join(ctx--[[#: Context]], a--[[#: Refinement]], b--[[#: Refinement]])--[[#: Refinement]]
	if a.unreachable then return copy(b) end

	if b.unreachable then return copy(a) end

	local paths = {}

	for _, refinement in ipairs({a, b}) do
		for path in pairs(refinement.paths) do
			if not paths[path] then
				paths[path] = whole_numbers(union_of({M.TypeOf(ctx, a, path), M.TypeOf(ctx, b, path)}))
			end
		end
	end

	-- what the joined refinements say together is kept as the ones it is one of
	local worlds = {}

	for _, refinement in ipairs({a, b}) do
		for _, world in ipairs(refinement.worlds or {refinement}) do
			table.insert(worlds, world)
		end
	end

	return {paths = paths, worlds = #worlds <= MAX_WORLDS and worlds or nil}
end

-- the world as the refinement narrows the paths that both say something of, but of the variables that are skipped, nil
-- when it can't be with it
function M.Restrict(world--[[#: Refinement]], refinement--[[#: Refinement]], skip--[[#: Map<|TUpvalue | TTable, true|>]])--[[#: Refinement | nil]]
	local out = M.New()

	for path, value in pairs(world.paths) do
		local current = refinement.paths[path]

		if current and not skip[path.upvalue] then
			if not overlaps(current, value) then return nil end

			value = intersect(current, value)
		end

		out.paths[path] = value
	end

	return out
end

-- whether what the worlds say of the paths they both say something of can be so together
local function agree(a--[[#: Refinement]], b--[[#: Refinement]])--[[#: boolean]]
	for path, value in pairs(a.paths) do
		local other = b.paths[path]

		if other and not overlaps(other, value) then return false end
	end

	return true
end

-- whether what the refinement says of the paths can be so in the other one
function M.CanBeBoth(refinement--[[#: Refinement]], other--[[#: Refinement]])--[[#: boolean]]
	if other.unreachable then return false end

	for _, world in ipairs(other.worlds or {other}) do
		local fits = not world.unreachable

		for path, value in pairs(refinement.paths) do
			local current = world.paths[path]

			-- an any is any in both, that it is what the refinement asks for is not known and is taken to be told by it
			if current and (value.Type == "any" or not overlaps(current, value)) then
				fits = false

				break
			end
		end

		if fits then return true end
	end

	return false
end

-- the refinement is narrowed to the worlds that what it says of their paths can be, and that one of the worlds it is
-- one of can be, see Join
function M.Correlate(ctx--[[#: Context]], refinement--[[#: Refinement]], worlds--[[#: List<|Refinement|>]])
	local compatible = {}
	local own = refinement.worlds

	for _, world in ipairs(worlds) do
		if not world.unreachable then
			local fits = true

			for path, value in pairs(world.paths) do
				if not overlaps(M.TypeOf(ctx, refinement, path), value) then
					fits = false

					break
				end
			end

			if fits and own then
				fits = false

				for _, other in ipairs(own) do
					if not other.unreachable and agree(world, other) then
						fits = true

						break
					end
				end
			end

			if fits then table.insert(compatible, world) end
		end
	end

	if not compatible[1] then
		refinement.unreachable = true
		return
	end

	local seen = {}

	for _, world in ipairs(compatible) do
		for path in pairs(world.paths) do
			if not seen[path] then
				seen[path] = true
				local values = {}

				for _, other in ipairs(compatible) do
					-- one that does not say what the path is might not have a value that the path is a field of
					local parent = path.parent and not other.paths[path] and M.TypeOf(ctx, other, path.parent)

					if parent and parent:CanBeNil() then
						values = nil

						break
					end

					table.insert(values, M.TypeOf(ctx, other, path))
				end

				if values then M.Narrow(ctx, refinement, path, union_of(values)) end
			end
		end
	end
end

-- the path is one of the values in when_true when it is true, and one of those in when_false when it is false
local function split(
	ctx--[[#: Context]],
	env--[[#: Refinement]],
	path--[[#: Path]],
	when_true--[[#: TypeObject]],
	when_false--[[#: TypeObject]]
)--[[#: Refinement, Refinement]]
	local t, f = copy(env), copy(env)
	narrow(ctx, t, path, when_true)
	narrow(ctx, f, path, when_false)
	return t, f
end

-- path == literal: the values that can be it, the ones that are not a constant become it
local function equal_literal(ctx--[[#: Context]], env--[[#: Refinement]], path--[[#: Path]], literal--[[#: TypeObject]])--[[#: (Refinement, Refinement) | nil]]
	local obj = M.TypeOf(ctx, env, path)
	local cdata = has_cdata(obj)

	-- a pointer is == nil when it is NULL, which is a flag of the cdata and not a value it can be
	if cdata and not (literal.Type == "symbol" and literal:IsNil()) then return nil end

	local when_true, when_false = {}, {}

	for _, member in ipairs(members(obj)) do
		if cdata and is_cdata(member) then
			local null = member:Copy()
			null:SetNullPointer(true)
			table.insert(when_true, null)
			local not_null = member:Copy()
			not_null:SetNullPointer(false)
			table.insert(when_false, not_null)
		elseif member.Type == "any" then
			table.insert(when_true, member)
			table.insert(when_false, member)
		elseif member.Type == "integer" or literal.Type == "integer" then
			if member.Type == "integer" and (literal.Type == "integer" or literal.Type == "number") then
				local equal = integer.NarrowBy(member, literal, "==")
				local different = integer.NarrowBy(member, literal, "~=")

				if equal then table.insert(when_true, equal) end

				if different then table.insert(when_false, different) end
			elseif member.Type == "number" or member.Type == "range" then
				-- 5LL is 5 and 5.5, which is not narrowed
				table.insert(when_true, member)
				table.insert(when_false, member)
			else
				-- an integer is never a string, a boolean or nil
				table.insert(when_false, member)
			end
		elseif member:IsLiteral() then
			if shared.Equal(member, literal) then
				table.insert(when_true, member)
			else
				table.insert(when_false, member)
			end
		else
			if shared.IsValueSubsetOf(literal, member) then table.insert(when_true, literal) end

			if
				(
					member.Type == "number" or
					member.Type == "range"
				)
				and
				member.LengthSourceTable and
				literal.Type == "number" and
				literal:GetData() == 0
			then
				-- a length that is not 0 is at least 1
				local length = LNumberRange(1, member.Type == "range" and member:GetMax() or MAX_TABLE_LENGTH)
				length.LengthSourceTable = member.LengthSourceTable
				member = length
			end

			table.insert(when_false, member)
		end
	end

	return split(ctx, env, path, union_of(when_true), union_of(when_false))
end

-- the values of the path that can be one of the values of other
local function overlapping(ctx--[[#: Context]], env--[[#: Refinement]], path--[[#: Path]], other--[[#: TypeObject]])--[[#: TypeObject]]
	local out = {}

	for _, member in ipairs(members(M.TypeOf(ctx, env, path))) do
		-- an integer is narrowed to the part of it that other can be
		if member.Type == "integer" then member = integer.NarrowBy(member, other, "==") end

		if member and overlaps(member, other) then table.insert(out, member) end
	end

	return union_of(out)
end

-- the values when each of them is a constant
local function constants(obj--[[#: TypeObject]])--[[#: List<|TypeObject|> | nil]]
	local out = {}

	for _, member in ipairs(members(obj)) do
		if
			not (
				member.Type == "string" or
				member.Type == "number" or
				member.Type == "symbol"
			)
			or
			not member:IsLiteral()
		then
			return nil
		end

		table.insert(out, member)
	end

	return out
end

-- the worlds that are in both of the lists of worlds, each what the two say together, nil when there are too many
local function within(own--[[#: List<|Refinement|> | nil]], worlds--[[#: List<|Refinement|>]])--[[#: List<|Refinement|> | nil]]
	if not own then return #worlds <= MAX_WORLDS and worlds or nil end

	local out = {}

	for _, a in ipairs(own) do
		for _, b in ipairs(worlds) do
			if not a.unreachable and not b.unreachable and agree(a, b) then
				local world = M.New()

				for path, value in pairs(b.paths) do
					world.paths[path] = value
				end

				for path, value in pairs(a.paths) do
					local other = world.paths[path]
					world.paths[path] = other and intersect(other, value) or value
				end

				table.insert(out, world)

				if #out > MAX_WORLDS then return nil end
			end
		end
	end

	return out
end

-- the world of each of the pairs, a value of a and one of b. Without worlds that they are put within, more than are
-- kept are not made, as each of them narrows what the paths are fields of
local function worlds_of_pairs(
	ctx--[[#: Context]],
	env--[[#: Refinement]],
	a--[[#: Path]],
	b--[[#: Path]],
	value_pairs--[[#: List<|{a = TypeObject, b = TypeObject}|>]]
)--[[#: List<|Refinement|> | nil]]
	if not env.worlds and #value_pairs > MAX_WORLDS then return nil end

	local worlds = {}

	for _, pair in ipairs(value_pairs) do
		local world = copy(env)
		narrow(ctx, world, a, pair.a)
		narrow(ctx, world, b, pair.b)
		table.insert(worlds, world)
	end

	return within(env.worlds, worlds)
end

-- path == path: each is one of the values the other can be when it is true. When it is false something is only known
-- of constants
local function equal_paths(ctx--[[#: Context]], env--[[#: Refinement]], a--[[#: Path]], b--[[#: Path]])--[[#: (Refinement, Refinement) | nil]]
	local a_obj, b_obj = M.TypeOf(ctx, env, a), M.TypeOf(ctx, env, b)

	-- x == x is false only when x is nan
	if a == b then
		if not can_be_nan(a_obj) then return nil end

		local kept = {}

		for _, member in ipairs(members(a_obj)) do
			if member.Type == "number" and not member:IsLiteral() then
				table.insert(kept, LNumberRange(-math_huge, math_huge))
			elseif not (member.Type == "number" and member:IsNan()) then
				table.insert(kept, member)
			end
		end

		local t, f = copy(env), copy(env)

		if kept[1] then narrow(ctx, t, a, union_of(kept)) end

		narrow(ctx, f, a, LNumber(0 / 0))
		return t, f
	end

	local t, f = copy(env), copy(env)
	narrow(ctx, t, a, overlapping(ctx, env, a, b_obj))
	narrow(ctx, t, b, overlapping(ctx, env, b, a_obj))

	-- constants that are compared are the ones that are the same when it is true, and the ones that are not when it
	-- is false, as worlds of both of them
	local a_values, b_values = constants(a_obj), constants(b_obj)

	if a_values and b_values then
		local same, different = {}, {}

		for _, x in ipairs(a_values) do
			for _, y in ipairs(b_values) do
				table.insert(shared.Equal(x, y) and same or different, {a = x, b = y})
			end
		end

		if same[1] then t.worlds = worlds_of_pairs(ctx, env, a, b, same) end

		if different[1] then f.worlds = worlds_of_pairs(ctx, env, a, b, different) end
	end

	return t, f
end

-- what any is when type(x) says it is a value of that lua type
local any_of_lua_type = {
	number = Number,
	string = String,
	boolean = Boolean,
	["nil"] = Nil,
}

-- type(path) == "name"
local function lua_type_is(ctx--[[#: Context]], env--[[#: Refinement]], path--[[#: Path]], name--[[#: string]])--[[#: (Refinement, Refinement) | nil]]
	local obj = M.TypeOf(ctx, env, path)
	local when_true, when_false = {}, {}

	for _, member in ipairs(members(obj)) do
		if member.Type == "any" then
			local make = any_of_lua_type[name]
			table.insert(when_true, make and make() or member)
			table.insert(when_false, member)
		elseif member:GetLuaType() == name then
			table.insert(when_true, member)
		else
			table.insert(when_false, member)
		end
	end

	return split(ctx, env, path, union_of(when_true), union_of(when_false))
end

local function type_call_path(ctx--[[#: Context]], node--[[#: Node]])--[[#: Path | nil]]
	if node.Type ~= "expression_postfix_call" then return nil end

	local callee = node.left
	local argument = node.expressions[1]

	if
		not argument or
		node.expressions[2] or
		callee.Type ~= "expression_value" or
		callee.value:GetValueString() ~= "type"
	then
		return nil
	end

	return path_of(ctx, argument)
end

-- the argument that a call gives, like attest.equal(x, T) gives x, when the analysis gave it as the value of the call
local function given_argument(ctx--[[#: Context]], node--[[#: Node]])--[[#: Node | nil]]
	if node.Type ~= "expression_postfix_call" or ctx.bindings then return nil end

	local value = ctx.value(ctx.analyzer, node)

	if value and value.Type == "tuple" then value = value:GetWithNumber(1) end

	if not value then return nil end

	for _, arg in ipairs(node.expressions) do
		if ctx.value(ctx.analyzer, arg) == value and path_of(ctx, arg) then return arg end
	end

	return nil
end

local function comparison(ctx--[[#: Context]], node--[[#: Nodes["expression_binary_operator"] ]], env--[[#: Refinement]])--[[#: (Refinement, Refinement) | nil]]
	local left, right = node.left, node.right
	left = given_argument(ctx, left) or left
	right = given_argument(ctx, right) or right
	local type_path = type_call_path(ctx, left)
	local other = right

	if not type_path then
		type_path = type_call_path(ctx, right)
		other = left
	end

	if type_path then
		-- the name can be a variable that is a constant (local t = "number")
		local name = constant_of(ctx, other)
		local name_path = not name and path_of(ctx, other)

		if name_path then name = M.TypeOf(ctx, env, name_path) end

		if name and name.Type == "string" and name:IsLiteral() then
			return lua_type_is(ctx, env, type_path, name:GetData()--[[# as string]])
		end
	end

	local left_path, right_path = path_of(ctx, left), path_of(ctx, right)

	if left_path and right_path then return equal_paths(ctx, env, left_path, right_path) end

	local path, other = left_path, right

	if not left_path then path, other = right_path, left end

	if not path then return nil end

	local literal = constant_of(ctx, other)

	if literal then return equal_literal(ctx, env, path, literal) end

	-- the path is one of the values that the other side can be, which can be several
	local value = ctx.value(ctx.analyzer, other)

	if not value then return nil end

	local t = copy(env)
	narrow(ctx, t, path, overlapping(ctx, env, path, value))
	return t, copy(env)
end

-- the integers of obj narrowed by obj op other, what is not an integer stays
local function narrow_integers(obj--[[#: TypeObject]], other--[[#: TypeObject]], op--[[#: string]])--[[#: TypeObject]]
	local out = {}

	for _, member in ipairs(members(obj)) do
		if member.Type == "integer" then
			local narrowed = integer.NarrowBy(member, other, op)

			if narrowed then table.insert(out, narrowed) end
		else
			table.insert(out, member)
		end
	end

	return union_of(out)
end

local function compare(a--[[#: number]], b--[[#: number]], op--[[#: string]])--[[#: boolean]]
	if op == "<" then return a < b end

	if op == ">" then return a > b end

	if op == "<=" then return a <= b end

	return a >= b
end

-- the values without nil, and nil, of the first entry of a list. Nil when it is not told by them if there is one
local function split_first(first--[[#: TypeObject]])--[[#: (TypeObject, TypeObject) | (nil, nil)]]
	local has_first, has_none = {}, {}

	for _, member in ipairs(members(first)) do
		if member.Type == "any" then
			table.insert(has_first, member)
			table.insert(has_none, member)
		elseif member.Type == "symbol" and member:IsNil() then
			table.insert(has_none, member)
		else
			table.insert(has_first, member)
		end
	end

	-- a list of values that can't be nil can't be told to be empty by them
	if not has_first[1] or not has_none[1] then return nil, nil end

	return union_of(has_first), union_of(has_none)
end

-- t[#t] as a condition, or compared with nil, says whether the list has a first entry
local function last_entry(ctx--[[#: Context]], node--[[#: Node]], env--[[#: Refinement]], is_nil--[[#: boolean]])--[[#: (Refinement, Refinement) | nil]]
	local path = last_entry_path(ctx.analyzer, node, ctx)

	if not path then return nil end

	local has_first, has_none = split_first(M.TypeOf(ctx, env, path))

	if not has_first or not has_none then return nil end

	local t, f = copy(env), copy(env)
	narrow(ctx, t, path, has_first)

	-- the last entry can be false when there is one
	if is_nil or Union(members(has_first)):GetFalsy():IsEmpty() then narrow(ctx, f, path, has_none) end

	return t, f
end

-- #t > 0 and the like say whether the list has a first entry
local function length_relational(ctx--[[#: Context]], node--[[#: Nodes["expression_binary_operator"] ]], env--[[#: Refinement]], op--[[#: string]])--[[#: (Refinement, Refinement) | nil]]
	local path = length_path(ctx.analyzer, node.left, ctx)
	local literal = path and constant_of(ctx, node.right)

	if not path then
		path = length_path(ctx.analyzer, node.right, ctx)
		literal = path and constant_of(ctx, node.left)

		if op ~= "==" then op = relational_ops.InvertRelationalOp(op) end
	end

	local bound = literal and literal.Type == "number" and literal:GetData()

	if not path or not bound or bound ~= bound then return nil end

	for _, member in ipairs(members(M.TypeOf(ctx, env, path.parent--[[# as Path]]))) do
		-- the length of one with __len is not how many entries it has
		if member.Type ~= "table" or member:GetMetaTable() then return nil end
	end

	local when_empty, when_one
	if op == "==" then
		when_empty, when_one = bound == 0, bound >= 1
	else
		when_empty = compare(0, bound, op)
		-- whether it is so for any length that is not 0
		when_one = compare(1, bound, op) or compare(math_huge, bound, op)
	end

	-- the same for when the comparison is false
	local not_when_one = op == "==" or not compare(1, bound, op) or not compare(math_huge, bound, op)
	local has_first, has_none = split_first(M.TypeOf(ctx, env, path))

	if not has_first or not has_none then return nil end

	local t, f = copy(env), copy(env)

	if not when_empty then
		narrow(ctx, t, path, has_first)
	elseif not when_one then
		narrow(ctx, t, path, has_none)
	end

	if when_empty then
		narrow(ctx, f, path, has_first)
	elseif not not_when_one then
		narrow(ctx, f, path, has_none)
	end

	return t, f
end

-- x < 5, 5 < x and x < y narrow numbers and ranges, see relational.lua. A comparison with nan is false, so nan is
-- in what the false branch is, and when the other side can be nan the false branch says nothing of this one
local function relational(ctx--[[#: Context]], node--[[#: Nodes["expression_binary_operator"] ]], env--[[#: Refinement]], op--[[#: string]])--[[#: (Refinement, Refinement) | nil]]
	local left_path, right_path = path_of(ctx, node.left), path_of(ctx, node.right)
	local t, f = copy(env), copy(env)
	local negated = relational_ops.NegateRelationalOp(op)

	do
		-- an integer is narrowed by what it is compared with, by a step of one, see TInteger.NarrowBy. An integer is
		-- never nan, so the false branch is the negated comparison
		local a = left_path and M.TypeOf(ctx, env, left_path) or constant_of(ctx, node.left)
		local b = right_path and M.TypeOf(ctx, env, right_path) or constant_of(ctx, node.right)

		if a and b and (has_type(a, "integer") or has_type(b, "integer")) then
			if left_path and has_type(a, "integer") then
				narrow(ctx, t, left_path, narrow_integers(a, b, op))
				narrow(ctx, f, left_path, narrow_integers(a, b, negated))
			end

			if right_path and has_type(b, "integer") then
				narrow(ctx, t, right_path, narrow_integers(b, a, relational_ops.InvertRelationalOp(op)))
				narrow(ctx, f, right_path, narrow_integers(b, a, relational_ops.InvertRelationalOp(negated)))
			end

			return t, f
		end
	end

	local path, literal

	if left_path and right_path then
		local a, b = M.TypeOf(ctx, env, left_path), M.TypeOf(ctx, env, right_path)

		if has_cdata(a) or has_cdata(b) then return nil end

		local a_literal = a.Type == "number" and a:IsLiteral()
		local b_literal = b.Type == "number" and b:IsLiteral()

		-- a variable that is one number narrows the other side like that number written there does
		if b_literal and not a_literal then
			path, literal = left_path, b
		elseif a_literal and not b_literal then
			path, literal = right_path, a
			op, negated = relational_ops.InvertRelationalOp(op), relational_ops.InvertRelationalOp(negated)
		else
			local ta, tb = relational_ops.NarrowByRelational(a, b, op)
			local fa, fb = relational_ops.NarrowByRelational(a, b, negated)
			local a_nan, b_nan = can_be_nan(a), can_be_nan(b)

			if b_nan then fa = nil end

			if a_nan then fb = nil end

			if fa and a_nan then fa = union_of({fa, LNumber(0 / 0)}) end

			if fb and b_nan then fb = union_of({fb, LNumber(0 / 0)}) end

			if ta then narrow(ctx, t, left_path, ta) end

			if tb then narrow(ctx, t, right_path, tb) end

			if fa then narrow(ctx, f, left_path, fa) end

			if fb then narrow(ctx, f, right_path, fb) end

			return t, f
		end
	else
		path, literal = left_path, constant_of(ctx, node.right)

		if not path then
			path, literal = right_path, constant_of(ctx, node.left)
			op, negated = relational_ops.InvertRelationalOp(op), relational_ops.InvertRelationalOp(negated)
		end
	end

	if not path or not literal then return nil end

	local obj = M.TypeOf(ctx, env, path)

	if has_cdata(obj) then return nil end

	local bound = literal.Type == "number" and literal:GetData()

	-- x < nan is never true, and its false branch is anything
	if not bound or bound ~= bound then return nil end

	for _, entry in ipairs({{t, op, false}, {f, negated, true}}) do
		local out = {}

		for _, member in ipairs(members(obj)) do
			local value = member.Type == "number" and member:IsLiteral() and member:GetData()

			if value then
				-- a constant is or is not what the comparison says
				if compare(value, bound, entry[2]) or (entry[3] and value ~= value) then
					table.insert(out, member)
				end
			else
				local narrowed, empty = relational_ops.NarrowDomainByLiteral(member, literal, entry[2])

				if narrowed then
					table.insert(out, narrowed)
				elseif not empty then
					table.insert(out, member)
				end

				if entry[3] and member.Type == "number" then table.insert(out, LNumber(0 / 0)) end
			end
		end

		narrow(ctx, entry[1], path, union_of(out))
	end

	return t, f
end

-- the x is T of a condition cast to it, or of the return type of a function
local function guard_of(node--[[#: Node | false | nil]])--[[#: Nodes["expression_binary_operator"] | nil]]
	if node and node.Type == "expression_binary_operator" and node.value.sub_type == "is" then return node end

	return nil
end

-- whether a field that tells types apart, like kind = "a", is something else in all of what a value can be than in all
-- of what it would have to be
local function is_never(ctx--[[#: Context]], obj--[[#: TypeObject]], guarded--[[#: TypeObject]])--[[#: boolean]]
	for _, member in ipairs(members(obj)) do
		for _, wanted in ipairs(members(guarded)) do
			local differs = false

			if member.Type == "table" and wanted.Type == "table" then
				for _, keyval in ipairs(wanted:GetData()) do
					if keyval.key:IsLiteral() and keyval.val:IsLiteral() then
						local val = ctx:field(member, keyval.key)

						if val and val:IsLiteral() and not overlaps(val, keyval.val) then
							differs = true

							break
						end
					end
				end
			end

			if not differs then return false end
		end
	end

	return true
end

-- x is T: when it is true x is what of it is a T, or a T when none of it is, and when it is false what of it is not.
-- When none of it can ever be a T it stays what it is.
-- A T that is a subset of a member is what the member is when it is true, and the member is still what it can be when
-- it is false
local function apply_guard(
	ctx--[[#: Context]],
	guard--[[#: Nodes["expression_binary_operator"] ]],
	t--[[#: Refinement]],
	f--[[#: Refinement]]
)
	local guarded = node_results.GetLastAssociatedType(ctx.analyzer, guard.right)

	if not guarded then return end

	local path = path_of(ctx, guard.left)

	if not path then return end

	local can_be_nil = guarded:CanBeNil()
	local current = M.TypeOf(ctx, t, path)

	do
		local kept = {}

		for _, member in ipairs(members(current)) do
			if member.Type == "symbol" and member:IsNil() then
				if can_be_nil then table.insert(kept, member) end
			elseif member ~= guarded and shared.IsValueSubsetOf(guarded, member) then
				-- a value of the guarded type, what is written to it is not written to the type
				table.insert(kept, guarded.Type == "table" and guarded:NewInstance() or guarded)
			elseif shared.IsValueSubsetOf(member, guarded) then
				local contract = member.Type == "table" and guarded.Type == "table" and member:GetContract()

				-- a value of another type is the same table seen as the guarded type, which is what can be written to it
				if contract and contract ~= guarded and contract ~= member then
					table.insert(kept, member:NewLens(guarded))
				else
					table.insert(kept, member)
				end
			end
		end

		if kept[1] or not is_never(ctx, current, guarded) then
			narrow(ctx, t, path, kept[1] and union_of(kept) or guarded)
		end
	end

	do
		local kept = {}

		for _, member in ipairs(members(M.TypeOf(ctx, f, path))) do
			if member.Type == "symbol" and member:IsNil() then
				if not can_be_nil then table.insert(kept, member) end
			else
				-- a member the guarded type is narrower than can still be something else, one that is the same is not
				local relation = M.Relation(member, guarded)

				if relation == "different" or relation == "new narrower" then table.insert(kept, member) end
			end
		end

		narrow(ctx, f, path, union_of(kept))
	end
end

-- a call of a function whose body is return <condition> says what the condition says of what the call gives it
local function call(ctx--[[#: Context]], node--[[#: Nodes["expression_postfix_call"] ]], env--[[#: Refinement]])--[[#: (Refinement, Refinement) | nil]]
	if ctx.depth > 8 then return nil end

	local callee = node.left
	local func = ctx.value(ctx.analyzer, callee)

	-- the method that all types of a union have is one function
	if func and func.Type == "union" then func = func:Simplify() end

	if not func or func.Type ~= "function" then return nil end

	local body = func:GetFunctionBodyNode()

	if
		not body or
		(
			body.Type ~= "expression_function" and
			body.Type ~= "statement_function" and
			body.Type ~= "statement_local_function"
		)
	then
		return nil
	end

	local guard = body.return_types and not body.return_types[2] and guard_of(body.return_types[1])
	local statement = body.statements[1]
	local returned = statement and
		not body.statements[2] and
		statement.Type == "statement_return" and
		not statement.expressions[2] and
		statement.expressions[1]

	if not returned and not guard then return nil end

	local arguments = {}

	-- what a method is called on is its first argument, also of one that is written as META.f(self)
	if callee.Type == "expression_binary_operator" and callee.value.sub_type == ":" then
		table.insert(arguments, callee.left)
	end

	for _, argument in ipairs(node.expressions) do
		table.insert(arguments, argument)
	end

	local bindings = {}
	local names = {}

	if body.self_call then table.insert(names, "self") end

	for _, identifier in ipairs(body.identifiers) do
		table.insert(names, identifier.value:GetValueString())
	end

	for i, name in ipairs(names) do
		local argument = arguments[i]

		if argument then
			local bound = path_of(ctx, argument) or constant_of(ctx, argument)

			if bound then bindings[name] = bound end
		end
	end

	local saved_bindings, saved_depth = ctx.bindings, ctx.depth
	ctx.bindings, ctx.depth = bindings, ctx.depth + 1
	local t, f

	if returned then
		t, f = M.Refine(ctx, returned, env)
	else
		t, f = copy(env), copy(env)
	end

	if guard then apply_guard(ctx, guard, t, f) end

	ctx.bindings, ctx.depth = saved_bindings, saved_depth
	return t, f
end

-- what a condition that a variable was given says is added to what the variable says, the paths in it narrowed to it
local function with_alias(ctx--[[#: Context]], refinement--[[#: Refinement]], alias--[[#: Refinement]])
	if alias.unreachable then
		refinement.unreachable = true
		return
	end

	for path, known in pairs(alias.paths) do
		M.Narrow(ctx, refinement, path, known)
	end

	-- what the condition says of the variables together, x == y of constants
	local worlds = alias.worlds

	if worlds then refinement.worlds = within(refinement.worlds, worlds) end
end

-- what the value the analysis gave of an expression says of when it is true (t) and false (f), a number is never false
local function apply_value(ctx--[[#: Context]], node--[[#: Node]], t--[[#: Refinement]], f--[[#: Refinement]])
	local value = not ctx.bindings and ctx.value(ctx.analyzer, node)

	if value and value.Type == "tuple" then value = value:GetWithNumber(1) end

	if not value then return end

	if value:IsCertainlyTrue() then
		f.unreachable = true
	elseif value:IsCertainlyFalse() then
		t.unreachable = true
	end
end

-- what the condition says when it is true and when it is false, as refinements over env. What is not known of a part
-- of it says nothing
local function refine_condition(ctx--[[#: Context]], node--[[#: Node]], env--[[#: Refinement]])--[[#: Refinement, Refinement]]
	if node.Type == "expression_prefix_operator" and node.value.sub_type == "not" then
		local t, f = M.Refine(ctx, node.right, env)
		return f, t
	end

	if node.Type == "expression_binary_operator" then
		local op = node.value.sub_type

		if op == "and" then
			local a_true, a_false = M.Refine(ctx, node.left, env)
			local b_true, b_false = M.Refine(ctx, node.right, a_true)
			return b_true, M.Join(ctx, a_false, b_false)
		elseif op == "or" then
			local a_true, a_false = M.Refine(ctx, node.left, env)
			local b_true, b_false = M.Refine(ctx, node.right, a_false)
			return M.Join(ctx, a_true, b_true), b_false
		elseif op == "==" or op == "~=" or op == "!=" then
			local t, f = comparison(ctx, node, env)

			if not t then t, f = length_relational(ctx, node, env, "==") end

			if not t then
				local literal = M.LiteralOf(node.right)

				if literal and literal.Type == "symbol" and literal:IsNil() then
					f, t = last_entry(ctx, node.left, env, true)
				end
			end

			if t and f then
				if op == "==" then return t, f end

				return f, t
			end
		elseif op == "<" or op == ">" or op == "<=" or op == ">=" then
			local t, f = relational(ctx, node, env, op)

			if t and f then return t, f end

			t, f = length_relational(ctx, node, env, op)

			if t and f then
				-- the length can be known
				apply_value(ctx, node, t, f)
				return t, f
			end
		end
	end

	local literal = M.LiteralOf(node)

	if literal or node.Type == "expression_table" or node.Type == "expression_function" then
		local unreachable = copy(env)
		unreachable.unreachable = true

		if literal and literal:IsFalsy() then return unreachable, copy(env) end

		return copy(env), unreachable
	end

	if node.Type == "expression_postfix_call" then
		local t, f = call(ctx, node, env)

		if t and f then
			-- what the body returns can be a value that is always true, like {...}
			apply_value(ctx, node, t, f)
			return t, f
		end

		-- a call that gives what it is given (attest.equal(x, T)) is true when what it is given is
		local given = given_argument(ctx, node)

		if given then return M.Refine(ctx, given, env) end
	end

	local path = path_of(ctx, node)

	if path then
		-- cdata is true, also when it is a NULL pointer
		local union = Union(members(M.TypeOf(ctx, env, path)))
		local truthy, falsy = union:GetTruthy(), union:GetFalsy()

		if
			truthy:IsEmpty() and
			path.parent and
			is_undeclared(ctx, M.TypeOf(ctx, env, path.parent), path.key--[[# as TypeObject]])
		then
			return copy(env), copy(env)
		end

		local t, f = split(ctx, env, path, truthy:Simplify(), falsy:Simplify())

		if truthy:IsEmpty() then t.unreachable = true end

		if falsy:IsEmpty() then f.unreachable = true end

		local alias = not path.parent and not ctx.bindings and ctx.aliases[path.upvalue]

		if alias then
			with_alias(ctx, t, alias.when_true)
			with_alias(ctx, f, alias.when_false)
		end

		return t, f
	end

	local t, f = last_entry(ctx, node, env, false)

	if not t or not f then t, f = copy(env), copy(env) end

	apply_value(ctx, node, t, f)
	return t, f
end

-- the condition, with what the x is T that it is cast to says
function M.Refine(ctx--[[#: Context]], node--[[#: Node]], env--[[#: Refinement]])--[[#: Refinement, Refinement]]
	local guard = guard_of(node.type_expression)

	if guard then
		local t, f = refine_condition(ctx, node, env)
		apply_guard(ctx, guard, t, f)
		return t, f
	end

	return refine_condition(ctx, node, env)
end

-- the sides of comparisons in the expression that are not paths or constants, whose values the analysis gives
function M.CollectValueNodes(analyzer--[[#: Analyzer]], node--[[#: Node]], out--[[#: Map<|Node, TypeObject | false|>]])
	if node.Type == "expression_binary_operator" then
		local op = node.value.sub_type

		if
			op == "==" or
			op == "~=" or
			op == "!=" or
			op == "<" or
			op == ">" or
			op == "<=" or
			op == ">="
		then
			for _, side in ipairs({node.left, node.right}) do
				if not M.PathOf(analyzer, side) and not M.LiteralOf(side) then out[side] = false end
			end
		end

		-- what is not known of it is what its value says, see apply_value
		if op ~= "and" and op ~= "or" then out[node] = false end

		M.CollectValueNodes(analyzer, node.left, out)
		M.CollectValueNodes(analyzer, node.right, out)
	elseif node.Type == "expression_prefix_operator" then
		if node.value.sub_type ~= "not" then out[node] = false end

		M.CollectValueNodes(analyzer, node.right, out)
	elseif node.Type == "expression_postfix_call" then
		out[node.left] = false
		-- what it gives, which can be what it is given, see Refine
		out[node] = false

		for _, arg in ipairs(node.expressions) do
			out[arg] = false
			M.CollectValueNodes(analyzer, arg, out)
		end
	end

	-- the key of t[k], which is a path when the analysis gives it one value
	if node.Type == "expression_postfix_expression_index" then
		if not M.LiteralOf(node.expression) then out[node.expression] = false end

		M.CollectValueNodes(analyzer, node.left, out)
	end
end

-- the paths in the expression, which are what a refinement of it can be about
function M.CollectPaths(analyzer--[[#: Analyzer]], node--[[#: Node]], out--[[#: List<|Path|>]], seen--[[#: Map<|Path, true|>]])
	local path = M.PathOf(analyzer, node) or length_path(analyzer, node)

	if path then
		while path and not seen[path] do
			seen[path] = true
			table.insert(out, path)
			path = path.parent
		end
	end

	if node.Type == "expression_function" or node.Type == "expression_short_function" then
		return
	end

	local guard = guard_of(node.type_expression)

	if guard then M.CollectPaths(analyzer, guard.left, out, seen) end

	for _, key in ipairs({"left", "right", "expression"}) do
		-- which kinds of nodes have it is not told apart
		local child = (node--[[# as any]])[key]

		if lua_type(child) == "table" and child.Type then M.CollectPaths(analyzer, child, out, seen) end
	end

	local expressions = (node--[[# as any]]).expressions

	if lua_type(expressions) == "table" then
		for _, child in ipairs(expressions) do
			M.CollectPaths(analyzer, child, out, seen)
		end
	end
end

return M
