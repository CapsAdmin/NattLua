--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--[[#local type { Refinement, Path, Context, Alias } = import("~/nattlua/analyzer/refinement.lua")]]
--[[#local type { TupleSource } = require("nattlua.analyzer.mutator")]]
--[[#local type { TTable } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { LexicalScope, BranchVariables, BranchFields } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
-- The narrowing of the analyzer: what the refinements of refinement.lua say of the paths in conditions is written as
-- mutations where it holds, see agent-docs/analyzer.md. When the config asks for it (compare_refinements) it is also
-- compared with what the paths are there, which shows where a write did not take.
local ipairs = _G.ipairs
local pairs = _G.pairs
local next = _G.next
local tostring = _G.tostring
local table_insert = _G.table.insert
local table_remove = _G.table.remove
local pcall = _G.pcall
local setmetatable = _G.setmetatable
local rawset = _G.rawset
local BinaryInner = require("nattlua.analyzer.operators.binary").BinaryInner
local variables = require("nattlua.analyzer.base.variables")
local node_results = require("nattlua.analyzer.base.node_results")
local scopes = require("nattlua.analyzer.base.scopes")
local mutator_helpers = require("nattlua.analyzer.mutator_helpers")
local refinement = require("nattlua.analyzer.refinement")
local shared = require("nattlua.types.shared")
local LString = require("nattlua.types.string").LString
local Union = require("nattlua.types.union").Union
local Nil = require("nattlua.types.symbol").Nil
local members = refinement.Members
-- what is read of a refinement that says nothing, which is not written to
local nothing = refinement.New()
local LNumber = require("nattlua.types.number").LNumber
local tablex = require("nattlua.other.tablex")
local META = {}
META.__index = META
--[[#type META.@Name = "Narrowing"]]
-- what the root of a path is, the table of the environment for a global
--[[#local type Root = TUpvalue | TTable]]
--[[#local type { MutationKey, Narrowing } = import("~/nattlua/analyzer/forward.lua")]]
-- a variable that is what the operator of the node gives of left and right
--[[#local type Derived = {
	node = Nodes["expression_binary_operator"],
	result = Path,
	left = Path | TypeObject,
	right = Path | TypeObject,
}]]
-- the refinements that variables are one of together, or what a variable is of others it was worked out of (derived)
--[[#local type Fact = {
	-- none when it is derived
	worlds = List<|Refinement|>,
	derived = nil | Derived,
	scope = LexicalScope,
	dead = boolean,
}]]
-- a branch of an if, and the else that is not written when it has none (implicit)
--[[#local type Branch = {
	env = Refinement,
	modeled = boolean,
	implicit = nil | true,
	analyzed = nil | true,
	returned = nil | boolean,
	assigned = nil | Map<|string, true|>,
	scope = nil | LexicalScope,
	facts = nil | List<|Fact|>,
}]]
-- an if that is being analyzed, what its conditions say is worked out when it starts
--[[#local type IfState = {
	statement = Nodes["statement_if"],
	paths = List<|Path|>,
	ctx = Context,
	branches = false | List<|Branch|>,
	assigned = false | Map<|string, {upvalue = TUpvalue, value = TypeObject | false, facts = false | List<|Fact|>}|>,
	-- the loop that a branch left with a break or a continue, what is known after the if is not known after it
	left_loop = nil | LexicalScope,
}]]
-- the left side of an and or an or, see BeginExpression
--[[#local type ExpressionState = {
	node = Node,
	paths = List<|Path|>,
	ctx = Context,
	left_loop = nil | LexicalScope,
}]]
-- a block of an if statement, or the else that is not written
--[[#local type Block = {statements = List<|Node|>}]]
-- how a path compares, see Compare
--[[#local type Diff = {
	kind = string,
	modeled = boolean,
	relation = string,
	path = string,
	old = string,
	new = string,
	node = Node,
}]]
--[[#local type Counts = Map<|string, Map<|string, number|>|>]]
--[[#type META.@SelfArgument = {
	compare = boolean,
	diffs = List<|Diff|>,
	reasons = Map<|string, number|>,
	values = Map<|Node, TypeObject | false|>,
	aliases = Map<|Root, Alias|>,
	alias_roots = Map<|Root, List<|TUpvalue|>|>,
	alias_keys = Map<|MutationKey, List<|TUpvalue|>|>,
	facts = Map<|Root, List<|Fact|>|>,
	scope_facts = Map<|LexicalScope, List<|Fact|>|>,
	fact_keys = Map<|MutationKey, List<|Fact|>|>,
	world_values = Map<|TypeObject, {fact = Fact, values = List<|TypeObject|>}|>,
	observed = Map<|TypeObject, Map<|MutationKey, TypeObject|>|>,
	all = false | List<|Diff|>,
	stack = List<|IfState|>,
	counts = {modeled = Counts, unmodeled = Counts},
	@MetaTable = META,
}]]
--[[#type Narrowing = META.@SelfArgument]]

-- what the variable is to the analyzer where it is read
local function read_variable(upvalue--[[#: TUpvalue]], scope--[[#: LexicalScope]])--[[#: TypeObject | nil]]
	return upvalue.mutator:Resolve(scope, upvalue) or upvalue:GetValue() or nil
end

local read_field
local arithmetic

-- the fields of the table are what an __index function of the typesystem gives (cdata), a field that is written is
-- what is written to it, see index_table
local function typed_index(tbl--[[#: TTable]])--[[#: boolean]]
	local meta = tbl:GetMetaTable()
	local index = meta and meta.Type == "table" and meta:Get(LString("__index"))
	local node = index and index.Type == "function" and index:GetFunctionBodyNode()
	return node and node.environment == "typesystem" or false
end

do
	-- what a field of a table is to the analyzer where it is read, as the index operator finds it, without what it
	-- records or reports. An __index function of the runtime is not called, that would analyze a call, one of the
	-- typesystem says what the field is, like the one of cdata
	function read_field(analyzer--[[#: Analyzer]], tbl--[[#: TypeObject]], key--[[#: TypeObject]])--[[#: TypeObject | nil]]
		local meta = tbl:GetMetaTable()
		local index = meta and meta:Get(LString("__index"))

		if index and index.Type == "function" and not tbl:Get(key) then
			if tbl.Type ~= "table" or not typed_index(tbl) then return nil end

			-- a key that was written to is what was written, the others are what __index gave where the field was read
			local hash = key:GetHashForMutationTracking()

			if hash == nil then return nil end

			local buckets = tbl.mutator:Get()

			if buckets and buckets[hash] then
				local mutated = tbl:GetMutatedValue(key, scopes.GetScope(analyzer))

				if mutated and mutated.Type ~= "symbol" then return mutated end
			end

			local observed = analyzer.narrowing.observed[tbl]
			return observed and observed[hash] or nil
		end

		local suppress = analyzer.SuppressDiagnostics
		analyzer.SuppressDiagnostics = true
		local ok, val = pcall(analyzer.IndexOperator, analyzer, tbl, key)
		analyzer.SuppressDiagnostics = suppress

		if ok and val then return val end

		return nil
	end
end

-- what the paths are at a scope, read once each; a table with methods so that making one does not make closures
local Context = {}
Context.__index = Context

function Context.variable(self--[[#: Context]], upvalue--[[#: Root]])--[[#: TypeObject | nil]]
	-- the root of the path of a global is the table of the environment
	if upvalue.Type == "table" then return upvalue end

	local val = self.variables[upvalue]

	if val == nil then
		val = read_variable(upvalue, self.scope) or false
		self.variables[upvalue] = val
	end

	return val or nil
end

function Context.field(self--[[#: Context]], tbl--[[#: TypeObject]], key--[[#: TypeObject]])--[[#: TypeObject | nil]]
	local by_key = self.fields[tbl]

	if not by_key then
		by_key = {}
		self.fields[tbl] = by_key
	end

	local hash = assert(key:GetHashForMutationTracking())
	local val = by_key[hash]

	if val == nil then
		-- the field is read where the context is of, which can be before the if when it is read in a branch
		scopes.PushScope(self.analyzer, self.scope)
		val = read_field(self.analyzer, tbl, key)
		scopes.PopScope(self.analyzer)
		-- a field that is not known yet can be when the condition has read it, see ObserveField
		by_key[hash] = val
	end

	return val or nil
end

local function context_at(analyzer--[[#: Analyzer]], scope--[[#: LexicalScope]])--[[#: Context]]
	return setmetatable(
		{analyzer = analyzer, scope = scope, variables = {}, fields = {}, modeled = true},
		Context
	)
end

-- a union that has no values, also when its members are unions that have none
local function is_empty(obj--[[#: TypeObject]])--[[#: boolean]]
	if obj.Type ~= "union" then return false end

	for _, member in ipairs(obj:GetData()) do
		if not is_empty(member) then return false end
	end

	return true
end

local function has_any(obj--[[#: TypeObject]])--[[#: boolean]]
	for _, member in ipairs(members(obj)) do
		if member.Type == "any" then return true end
	end

	return false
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

	local old_has_any = false

	for _, member in ipairs(members(old)) do
		old_tables[member] = true
		old_count = old_count + 1

		if member.Type == "any" then old_has_any = true end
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

local function has_member(list--[[#: List<|TypeObject|>]], obj--[[#: TypeObject]])--[[#: boolean]]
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
		if not has_member(old_members, n) then
			for _, o in ipairs(old_members) do
				if not has_member(new_members, o) and table_more_fields(o, n) then return true end
			end
		end
	end

	return false
end

local function relation(old--[[#: TypeObject | nil]], new--[[#: TypeObject | nil]])--[[#: string]]
	if not old or not new then return "unknown" end

	if is_empty(old) and is_empty(new) then return "same" end

	local new_in_old = shared.IsValueSubsetOf(new, old)
	local old_in_new = shared.IsValueSubsetOf(old, new)

	if new_in_old and old_in_new then
		-- any is a subset of everything and everything of it, but false | any is not any when it is known not to be false,
		-- and any is not what it is known to be
		if falsy_members(old) > falsy_members(new) then return "new narrower" end

		if has_any(old) and not has_any(new) then return "new narrower" end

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

-- how what the refinements say of a path compares with what the path is, see Compare
META.Relation = relation

function META.New(compare--[[#: boolean]])
	return setmetatable(
		{
			-- whether what the refinements say is compared with the narrowing, and not only applied
			compare = compare,
			diffs = {},
			-- why the parts of conditions that say nothing do not, by how many there are
			reasons = {},
			-- the expressions in conditions whose values the analysis gives, false until it has (see AnalyzeExpression)
			values = setmetatable({}, {__mode = "k"}),
			-- what the conditions that variables were given say, by the variable (see StoreAlias)
			aliases = setmetatable({}, {__mode = "k"}),
			-- the variables whose conditions are about a variable or a key of a field, which an assignment to it ends
			alias_roots = setmetatable({}, {__mode = "k"}),
			alias_keys = {},
			-- what is known of variables together after an if, as the refinements they are one of, see StoreFacts
			facts = setmetatable({}, {__mode = "k"}),
			-- the facts by the scope they are of, which the end of a branch joins after the if, see JoinFacts
			scope_facts = setmetatable({}, {__mode = "k"}),
			-- the facts of fields by the key, which a field with the key being given a value ends
			fact_keys = {},
			-- what the result of an operation of values that are known together is in each world, see CorrelatedPairs
			world_values = setmetatable({}, {__mode = "k"}),
			-- what __index functions of the typesystem gave of fields, by the table and the key, see ObserveField
			observed = setmetatable({}, {__mode = "k"}),
			-- every comparison, also the ones that are the same, when it is set (for tests)
			all = false--[[# as false | List<|Diff|>]],
			stack = {},
			-- kind -> relation -> count, for the conditions that are modeled and the ones that are not
			counts = {modeled = {}, unmodeled = {}},
		},
		META
	)
end

-- the names of the variables that are assigned in the statements, not in the functions in them
local function collect_assigned(statements--[[#: List<|Node|>]], out--[[#: Map<|string, true|>]])
	for _, statement in ipairs(statements) do
		if statement.Type == "statement_assignment" then
			for _, left in ipairs(statement.left) do
				local root = left

				while
					root.Type == "expression_binary_operator" or
					root.Type == "expression_postfix_expression_index" or
					root.Type == "expression_postfix_call" or
					root.Type == "expression_postfix_operator"
				do
					root = root.left
				end

				if root.Type == "expression_value" then out[root.value:GetValueString()] = true end
			end
		end

		if statement:HasNodes() then collect_assigned(statement:GetNodes(), out) end
	end
end

function META:BeginIf(analyzer--[[#: Analyzer]], statement--[[#: Nodes["statement_if"] ]])
	local scope = scopes.GetScope(analyzer)
	local paths, seen = {}, {}

	for _, exp in ipairs(statement.expressions) do
		refinement.CollectPaths(analyzer, exp, paths, seen)
	end

	local ctx = context_at(analyzer, scope)

	for _, path in ipairs(paths) do
		refinement.TypeOf(ctx, nothing, path)
	end

	if self.compare then ctx.reasons = self.reasons end

	ctx.aliases = self.aliases
	local values = self.values

	for _, exp in ipairs(statement.expressions) do
		refinement.CollectValueNodes(analyzer, exp, values)
	end

	ctx.value = function(_, node--[[#: Node]])
		return values[node] or nil
	end

	local assigned = false

	-- the variables the branches assign, and what was known of them together before the if, see JoinFacts
	if analyzer.apply_refinements then
		local names = {}

		for _, block in ipairs(statement.statements) do
			collect_assigned(block, names)
		end

		if next(names) then
			assigned = {}

			for name in pairs(names) do
				local upvalue = variables.FindLocalUpvalue(analyzer, LString(name), scope)

				if upvalue then
					local facts = self.facts[upvalue]
					assigned[name] = {
						upvalue = upvalue,
						value = read_variable(upvalue, scope) or false,
						facts = facts and tablex.copy(facts) or false,
					}
				end
			end
		end
	end

	table_insert(
		self.stack,
		{
			statement = statement,
			paths = paths,
			ctx = ctx,
			branches = false,
			assigned = assigned,
		}
	)
end

-- what the conditions say, worked out when the first branch is entered, as the values of what is compared in them are
-- known when they are analyzed
local function branches_of(self--[[#: META.@SelfArgument]], state--[[#: IfState]], analyzer--[[#: Analyzer]])--[[#: List<|Branch|>]]
	local branches = state.branches

	if branches then return branches end

	branches = {}--[[# as List<|Branch|>]]
	local ctx = state.ctx
	local statement = state.statement
	local env = refinement.New()
	local else_modeled = true

	for i, exp in ipairs(statement.expressions) do
		ctx.modeled = true
		local when_true, when_false = refinement.Refine(analyzer, ctx, exp, env)
		branches[i] = {env = when_true, modeled = ctx.modeled and else_modeled}
		else_modeled = else_modeled and ctx.modeled
		env = when_false
	end

	branches[#statement.expressions + 1] = {env = env, modeled = else_modeled, implicit = true}

	for _, branch in ipairs(branches) do
		self:Correlate(analyzer, ctx, branch.env)
	end

	state.branches = branches
	return branches
end

function META:GetState(statement--[[#: Nodes["statement_if"] ]])
	for i = #self.stack, 1, -1 do
		local state = self.stack[i]

		if state.statement == statement then return state, i end
	end
end

local function branch_index(statement--[[#: Nodes["statement_if"] ]], block--[[#: Block]])--[[#: number]]
	for i, statements in ipairs(statement.statements) do
		if statements == block.statements then return i end
	end

	return #statement.expressions + 1
end

function META:Compare(analyzer--[[#: Analyzer]], state--[[#: IfState | ExpressionState]], kind--[[#: string]], env--[[#: Refinement]], modeled--[[#: boolean]], node--[[#: Node]], skip--[[#: nil | Map<|string, true|>]])
	local old_ctx = context_at(analyzer, scopes.GetScope(analyzer))
	local counts = modeled and self.counts.modeled or self.counts.unmodeled
	counts[kind] = counts[kind] or {}

	-- the paths of the condition, and the ones that what is known of them together narrows
	local paths = {}
	local seen = {}

	for _, path in ipairs(state.paths) do
		seen[path] = true
		table_insert(paths, path)
	end

	for path in pairs(env.paths) do
		if not seen[path] then
			seen[path] = true
			table_insert(paths, path)
		end
	end

	for _, path in ipairs(paths) do
		local root = path

		while root.parent do
			root = root.parent
		end

		if not (skip and skip[root.name]) then
			local new = refinement.TypeOf(state.ctx, env, path)
			local old = refinement.TypeOf(old_ctx, nothing, path)
			local rel = relation(old, new)

			-- the refinements say the code can't be run, which the analyzer runs anyway
			if rel ~= "same" and new and is_empty(new) then rel = "new unreachable" end
			counts[kind][rel] = (counts[kind][rel] or 0) + 1

			if rel ~= "same" and rel ~= "new unreachable" or self.all then
				local entry = {
					kind = kind,
					modeled = modeled,
					relation = rel,
					path = path.name,
					old = old and tostring(old) or "?",
					new = new and tostring(new) or "?",
					node = node,
				}

				if rel ~= "same" and rel ~= "new unreachable" then table_insert(self.diffs, entry) end

				if self.all then table_insert(self.all, entry) end
			end
		end
	end
end

-- the branch is entered and the analyzer has applied what the conditions say in it
function META:CompareBranch(analyzer--[[#: Analyzer]], statement--[[#: Nodes["statement_if"] ]], block--[[#: Block]])
	local state = self:GetState(statement)

	if not state or not self.compare then return end

	local i = branch_index(statement, block)
	local branch = assert(branches_of(self, state, analyzer)[i])
	local kind = branch.implicit and "else" or i == 1 and "then" or "elseif"
	self:Compare(analyzer, state, kind, branch.env, branch.modeled, statement.expressions[i] or statement, nil)
end

function META:EndBranch(statement--[[#: Nodes["statement_if"] ]], block--[[#: Block]], scope--[[#: LexicalScope]])
	local state = self:GetState(statement)

	if not state then return end

	local branch = assert(state.branches and state.branches[branch_index(statement, block)])
	branch.analyzed = true
	branch.returned = scope.ended
	branch.scope = scope
	-- the facts of the branch as they are at its end, an assignment in the next branch ends them
	local facts = {}

	for _, fact in ipairs(self.scope_facts[scope] or {}) do
		if not fact.dead then table_insert(facts, fact) end
	end

	branch.facts = facts
	branch.assigned = {}
	collect_assigned(block.statements, branch.assigned)
end

-- what the paths are after the if when a branch returned: what the branches that do not return say, joined, without
-- the variables that they assign
function META:AfterEnv(analyzer--[[#: Analyzer]], state--[[#: IfState]])--[[#: Refinement | nil, Map<|string, true|>, boolean]]
	local returned = false
	local through = {}
	local skip = {}
	local modeled = true

	for _, branch in ipairs(state.branches or {}) do
		if branch.analyzed and branch.returned then
			returned = true
		elseif branch.analyzed or branch.implicit then
			table_insert(through, branch)
			modeled = modeled and branch.modeled

			for name in pairs(branch.assigned or {}) do
				skip[name] = true
			end
		end
	end

	if not returned or not through[1] then return nil, skip, modeled end

	local env = through[1].env

	for i = 2, #through do
		env = refinement.Join(state.ctx, env, through[i].env)
	end

	self:Correlate(analyzer, state.ctx, env)
	return env, skip, modeled
end

-- after the if, where what the branches that returned did not say holds
function META:AfterIf(analyzer--[[#: Analyzer]], statement--[[#: Nodes["statement_if"] ]])
	local state, index = self:GetState(statement)

	if not state then return end

	for i = #self.stack, index, -1 do
		table_remove(self.stack, i)
	end

	local env, skip, modeled = self:AfterEnv(analyzer, state)

	if analyzer.apply_refinements then
		self:JoinFacts(analyzer, state)

		if env then self:StoreFacts(analyzer, env) end
	end

	if env and self.compare then
		self:Compare(analyzer, state, "after", env, modeled, statement, skip)
	end
end

local function by_count(a--[[#: {reason = string, count = number}]], b--[[#: {reason = string, count = number}]])
	return a.count > b.count
end

-- what is written of a field is not written to a table that is a type, which other values of it share, but to a copy
-- that the variable is narrowed to. Also after an if, a table that is not a runtime value is narrowed like that
local function copy_member(member--[[#: TTable]], after--[[#: boolean]])--[[#: boolean]]
	return member:IsClassType() or after and member:GetAnalyzerEnvironment() ~= "runtime"
end

local function path_depth(path--[[#: Path]])--[[#: number]]
	local depth = 0

	while path.parent do
		depth = depth + 1
		path = path.parent
	end

	return depth
end

-- the deepest last, which is the one that is taken off the list
local function by_depth_of_path(a--[[#: Path]], b--[[#: Path]])
	return path_depth(a) < path_depth(b)
end

local function by_depth(a--[[#: {depth = number, path = Path, obj = TypeObject}]], b--[[#: {depth = number, path = Path, obj = TypeObject}]])
	return a.depth < b.depth
end

-- a value in values of the same type as own that own is a subset of or the other way around
local function like_value_of_type(own--[[#: TypeObject]], own_type--[[#: TypeObject]], values--[[#: List<|TypeObject|>]])--[[#: TypeObject | nil]]
	for _, value in ipairs(values) do
		if
			value.Type == "table" and
			value:GetContract() == own_type and
			(
				shared.IsValueSubsetOf(own, value) or
				shared.IsValueSubsetOf(value, own)
			)
		then
			return value
		end
	end

	return nil
end

-- what a variable is after an if that left the scope. One from outside of the function is only that until the function
-- is over, see RemovePersistentNarrowing. What is made in the function can still read its own variables after that
local function narrow_after(
	analyzer--[[#: Analyzer]],
	upvalue--[[#: TUpvalue]],
	obj--[[#: TypeObject]],
	left_loop--[[#: nil | LexicalScope]]
)
	local scope = scopes.GetScope(analyzer)
	local function_scope = scope:GetNearestFunctionScope()
	local from_outside = not function_scope:Contains(upvalue:GetScope())
	mutator_helpers.MutateUpvalue(analyzer, upvalue, obj, false, true, nil, from_outside, left_loop)

	if from_outside then
		function_scope.persistent_narrowing = function_scope.persistent_narrowing or {}
		table_insert(function_scope.persistent_narrowing, {obj = upvalue, scope = scope})
	end
end

-- what the refinement says of the paths it has is written over what they are. A field is written to each
-- of the tables that the path it is of can be, as the values of it that the field of that table can be
local function apply(
	analyzer--[[#: Analyzer]],
	state--[[#: {ctx = Context, left_loop = nil | LexicalScope}]],
	env--[[#: Refinement]],
	after--[[#: boolean]],
	skip--[[#: Map<|string, true|>]],
	expression--[[#: nil | boolean]]
)
	-- what can't be run is not given values, the analyzer decides on its own whether it runs it
	if env.unreachable then return end

	local paths = {}
	local old_ctx = context_at(analyzer, scopes.GetScope(analyzer))

	for path, obj in pairs(env.paths) do
		local depth = 0
		local root = path
		-- the field of the root that the path is in
		local first = path

		while root.parent do
			depth = depth + 1
			first = root
			root = root.parent
		end

		-- what the path already is is not written again
		-- a path that can't be anything is not written, the analyzer decides on its own whether the code is run. In an
		-- expression a wider type is not written over what the path is
		local old_obj = refinement.TypeOf(old_ctx, nothing, path)
		local rel = relation(old_obj, obj)

		-- a global that a branch assigns is what the path is from the environment
		local skip_name = root.global and first.name or root.name

		if
			not skip[skip_name] and
			not is_empty(obj) and
			rel ~= "same" and
			not (expression and rel == "old narrower")
		then
			table_insert(paths, {path = path, depth = depth, obj = obj})
		end
	end

	-- a table is narrowed before its fields, which are written to the tables it is narrowed to
	table.sort(paths, by_depth)
	-- after the if, a field of a table that is a type (a parameter of a declared type) is narrowed on a copy of it,
	-- which the variable is narrowed to: the type is what other values of it are too
	local copies = false--[[# as false | Map<|TypeObject, TTable|>]]
	local copied_roots = false--[[# as false | List<|Path|>]]

	for _, entry in ipairs(paths) do
		local path = entry.path
		local obj = entry.obj

		if not path.parent then
			-- the root of a global is not a path of its own in a refinement
			local upvalue = path.upvalue--[[# as TUpvalue]]

			if obj.Type == "union" then obj = obj:Copy() end

			if after then
				narrow_after(analyzer, upvalue, obj, state.left_loop)
			else
				mutator_helpers.MutateUpvalue(analyzer, upvalue, obj, true)
			end
		else
			local parent = refinement.TypeOf(state.ctx, env, path.parent)
			local key = path.key--[[# as TypeObject]]
			local scope = scopes.GetScope(analyzer)

			for _, member in ipairs(parent and (members(parent)) or {}) do
				-- a field that is found in the __index of the metatable, like a method, is not one of the table
				if
					member.Type == "table" and
					(
						member:GetMutatedValue(key, scope) or
						member:Get(key) or
						typed_index(member)
					)
				then
					local field = state.ctx:field(member, key)

					-- what is not known of this table or is any to it is not what the field is said to be of the others,
					-- like the Type of a class that is read in its own file
					if not field or field.Type == "any" then goto next_member end

					-- the values the field of this table has that are what the path is narrowed to, a value of another table
					-- that is like one of them is not one of its
					local kept = Union()

					-- a field that is any among others, like nil | any, is what it is narrowed to
					if has_any(field) then
						kept = obj
					else
						local values = members(obj)
						-- an any among them comes from another table whose field is any, and any value is like it. It says
						-- nothing of the values here, unless it is all there is
						local known = {}--[[# as List<|TypeObject|>]]

						for _, value in ipairs(values) do
							if value.Type ~= "any" then table_insert(known, value) end
						end

						if known[1] then values = known end

						for _, own in ipairs(members(field)) do
							local found = false

							-- the same table is often in both, and comparing it with the others before it is most of the work
							for _, value in ipairs(values) do
								if own == value then
									found = true

									break
								end
							end

							if found then
								kept:AddType(own)
							else
								-- a value of a type is like a value of the same type, and seldom like the others, which
								-- are many in a union of the kinds of a class
								local own_type = own.Type == "table" and own:GetContract()
								local value = own_type and like_value_of_type(own, own_type, values)

								if not value then
									for _, v in ipairs(values) do
										if shared.IsValueSubsetOf(own, v) or shared.IsValueSubsetOf(v, own) then
											value = v

											break
										end
									end
								end

								if value then
									-- string narrowed to "a" is "a"
									kept:AddType(shared.IsValueSubsetOf(own, value) and own or value)
								end
							end
						end

						kept = kept:Simplify()
					end

					if copy_member(member, after) and not path.parent.global then
						copies = copies or {}
						local copy = copies[member]

						if not copy then
							copy = member:ShallowCopy()
							copies[member] = copy
						end

						-- the field is what it is narrowed to from the start, what was written to it before is what it is
						-- narrowed from. Its type is still the one of the table, which what is written to it is checked with
						copy.mutator:Restart(
							assert(key:GetHashForMutationTracking()),
							{
								scope = assert(scopes.GetScope(analyzer):GetRoot()),
								value = kept,
								key = key,
								initial = true,
							}
						)
						copied_roots = copied_roots or {}
						table_insert(copied_roots, path.parent)
					else
						mutator_helpers.MutateTable(analyzer, member, key, kept, true)
					end

				end

				::next_member::
			end
		end
	end

	-- the paths that have copies among their tables are what the copies are, which is a field of the table above it
	-- when the path is not a variable, so the copies are copied up to the variable
	local done = {}

	while copied_roots and #copied_roots > 0 do
		table.sort(copied_roots, by_depth_of_path)
		local root = assert(table.remove(copied_roots))

		if not done[root] then
			done[root] = true
			local obj = refinement.TypeOf(state.ctx, env, root)

			if obj then
				local narrowed = Union()

				for _, member in ipairs(members(obj)) do
					narrowed:AddType(copies and copies[member] or member)
				end

				narrowed = narrowed:Simplify()

				if not root.parent then
					-- the root of a global is a table, which is not copied (see copy_member)
					local upvalue = root.upvalue--[[# as TUpvalue]]

					if after then
						narrow_after(analyzer, upvalue, narrowed, state.left_loop)
					else
						mutator_helpers.MutateUpvalue(analyzer, upvalue, narrowed, true)
					end
				else
					local above = refinement.TypeOf(state.ctx, env, root.parent)
					local key = root.key--[[# as TypeObject]]

					for _, member in ipairs(above and members(above) or {}) do
						if member.Type == "table" and (member:Get(key) or member:GetMutatedValue(key, scopes.GetScope(analyzer))) then
							if copy_member(member, after) and not root.parent.global then
								copies = copies or {}
								local copy = copies[member]

								if not copy then
									copy = member:ShallowCopy()
									copies[member] = copy
								end

								copy.mutator:Restart(
									assert(key:GetHashForMutationTracking()),
									{
										scope = assert(scopes.GetScope(analyzer):GetRoot()),
										value = narrowed,
										key = key,
										initial = true,
									}
								)
								table_insert(copied_roots, root.parent)
							else
								mutator_helpers.MutateTable(analyzer, member, key, narrowed, true)
							end
						end
					end
				end
			end
		end
	end
end

-- what a branch says the variables and fields are, which what it writes to them replaces after the if
local function refined_values(ctx--[[#: Context]], env--[[#: Refinement]])--[[#: (BranchVariables, BranchFields) | (false, false)]]
	if env.unreachable then return false, false end

	local refined_variables = {}--[[# as BranchVariables]]
	local refined_fields = {}--[[# as BranchFields]]

	for path, obj in pairs(env.paths) do
		if not path.parent then
			local upvalue = path.upvalue--[[# as TUpvalue]]
			refined_variables[upvalue] = {value = obj, write_count = upvalue.write_count}
		else
			local parent = refinement.TypeOf(ctx, env, path.parent)
			local hash = (path.key--[[# as TypeObject]]):GetHashForMutationTracking()

			for _, member in ipairs(parent and (members(parent)) or {}) do
				if member.Type == "table" and hash ~= nil then
					local fields = refined_fields[member] or {}
					refined_fields[member] = fields
					fields[hash] = {value = obj, write_count = member.mutator:GetWriteCount(hash)}
				end
			end
		end
	end

	return refined_variables, refined_fields
end

-- the branch is entered, what its condition and the ones before it say is what the paths are in it
function META:ApplyBranch(analyzer--[[#: Analyzer]], statement--[[#: Nodes["statement_if"] ]], block--[[#: Block]])
	local state = self:GetState(statement)

	if not state then return end

	local branches = branches_of(self, state, analyzer)
	local branch = assert(branches[branch_index(statement, block)])
	local scope = scopes.GetScope(analyzer)
	scope.RefinedVariables, scope.RefinedFields = refined_values(state.ctx, branch.env)
	local run_by_refined = next(branch.env.paths) ~= nil and not branch.env.unreachable

	for _, other in ipairs(branches) do
		if not run_by_refined then break end

		if other ~= branch and refinement.CanBeBoth(branch.env, other.env) then
			run_by_refined = false
		end
	end

	scope:SetRunByRefined(run_by_refined)
	local execution = scope.IfExecution

	if execution and #statement.statements == #statement.expressions and not execution.else_variables then
		execution.else_variables, execution.else_fields = refined_values(state.ctx, assert(branches[#branches]).env)
	end

	apply(analyzer, state, branch.env, false, {})
	-- what the condition says of variables together holds in the branch, which is the scope the fact is of
	self:StoreFacts(analyzer, branch.env)
end

-- the condition of an elseif is analyzed where the conditions before it are false
function META:ApplyElseCondition(analyzer--[[#: Analyzer]], statement--[[#: Nodes["statement_if"] ]], index--[[#: number]])
	local state = self:GetState(statement)

	if not state then return end

	local ctx = state.ctx
	local env = refinement.New()

	for i = 1, index - 1 do
		ctx.modeled = true
		local _, when_false = refinement.Refine(analyzer, ctx, assert(statement.expressions[i]), env)
		env = when_false
	end

	self:Correlate(analyzer, ctx, env)
	apply(analyzer, state, env, false, {})
end

-- after the if, when a branch returned, what the branches that did not return say is what the paths are
function META:ApplyAfter(analyzer--[[#: Analyzer]], statement--[[#: Nodes["statement_if"] ]])
	local state = self:GetState(statement)

	if not state then return end

	local env, skip = self:AfterEnv(analyzer, state)

	if not env then return end

	for _, branch in ipairs(state.branches or {}) do
		local scope = branch.returned and branch.scope

		if scope and not scope.left_function then state.left_loop = scope:GetNearestLoopScope() end
	end

	apply(analyzer, state, env, true, skip)
end

do
	-- assert(x): what x says when it is true is what the paths are after it, the code after it is not run when it is not
	function META:ApplyAssertion(analyzer--[[#: Analyzer]], node--[[#: Node]])
		if not analyzer.apply_refinements then return end

		local ctx = context_at(analyzer, scopes.GetScope(analyzer))
		ctx.aliases = self.aliases
		-- the value the analysis gave of an expression that was analyzed
		ctx.value = node_results.GetLastAssociatedType
		local when_true = refinement.Refine(analyzer, ctx, node, nothing)
		self:Correlate(analyzer, ctx, when_true)
		apply(analyzer, {ctx = ctx}, when_true, true, {})
	end
end

-- what was said after an if in the function is not known of what it shares when the function is done, see apply
function META:RemovePersistentNarrowing(function_scope--[[#: LexicalScope]])
	for _, entry in ipairs(function_scope.persistent_narrowing or {}) do
		entry.obj.mutator:RemoveNarrowingOfFunction(entry.scope)
	end

	function_scope.persistent_narrowing = nil
end

-- the left side of an and or an or is analyzed, what it says when it is true or false is what the right side sees
function META:BeginExpression(analyzer--[[#: Analyzer]], node--[[#: Node]])--[[#: nil | ExpressionState]]
	if not analyzer.apply_refinements and not self.compare then return nil end

	local paths, seen = {}, {}
	refinement.CollectPaths(analyzer, node, paths, seen)

	if not paths[1] then return nil end

	local ctx = context_at(analyzer, scopes.GetScope(analyzer))

	-- what the paths are before the condition is analyzed, which narrowing applied after it can't change
	for _, path in ipairs(paths) do
		refinement.TypeOf(ctx, nothing, path)
	end

	ctx.aliases = self.aliases
	local values = self.values
	refinement.CollectValueNodes(analyzer, node, values)
	ctx.value = function(_, node--[[#: Node]])
		return values[node] or nil
	end
	return {node = node, paths = paths, ctx = ctx}
end

-- the right side is analyzed when the left side is true (and) or false (or), in the scope the right side is analyzed in
function META:ApplyExpression(analyzer--[[#: Analyzer]], state--[[#: ExpressionState]], truthy--[[#: boolean]])
	local ctx = state.ctx
	ctx.modeled = true
	local when_true, when_false = refinement.Refine(analyzer, ctx, state.node, nothing)
	local env = truthy and when_true or when_false
	self:Correlate(analyzer, ctx, env)

	if analyzer.apply_refinements then apply(analyzer, state, env, false, {}, true) end

	if self.compare then
		self:Compare(analyzer, state, truthy and "and" or "or", env, ctx.modeled, state.node, nil)
	end
end

-- the body of a while loop is run when its condition is true (kind "while"), and what is after it when it is false,
-- after a repeat loop when it is true (kinds "after while", "after repeat"), which is only so when the loop can't be left
-- by a break
function META:ApplyCondition(
	analyzer--[[#: Analyzer]],
	state--[[#: ExpressionState]],
	kind--[[#: string]],
	truthy--[[#: boolean]],
	after--[[#: boolean]]
)
	local ctx = state.ctx
	ctx.modeled = true
	local when_true, when_false = refinement.Refine(analyzer, ctx, state.node, nothing)
	local env = truthy and when_true or when_false
	self:Correlate(analyzer, ctx, env)

	if analyzer.apply_refinements then apply(analyzer, state, env, after, {}) end

	if self.compare then self:Compare(analyzer, state, kind, env, ctx.modeled, state.node, nil) end
end

local function says_nothing(refined--[[#: Refinement]])--[[#: boolean]]
	return not next(refined.paths) and not refined.worlds and not refined.unreachable
end

-- what StoreAlias is given for a variable that is given what was analyzed, nil when it says nothing. The names in it are
-- looked up here, so it is before the variable is made, local x = x ~= nil is of the x before it
function META:GetAlias(analyzer--[[#: Analyzer]], state--[[#: ExpressionState]])--[[#: Alias | nil]]
	local ctx = state.ctx
	ctx.modeled = true
	local when_true, when_false = refinement.Refine(analyzer, ctx, state.node, nothing)

	if says_nothing(when_true) and says_nothing(when_false) then return nil end

	return {
		when_true = when_true,
		when_false = when_false,
		copy_of = refinement.PathOf(analyzer, state.node, nil, ctx.value),
	}
end

-- a variable is given a condition (local ok = x ~= nil), what it says when the variable is true and when it is false is
-- what an if of the variable says too, until the variable or what it is about is given another value
function META:StoreAlias(alias--[[#: Alias]], upvalue--[[#: TUpvalue]])
	self.aliases[upvalue] = alias

	for _, refined in ipairs({alias.when_true, alias.when_false}) do
		for path in pairs(refined.paths) do
			local root = path

			while root.parent do
				local hash = root.key and root.key:GetHashForMutationTracking()

				if hash ~= nil and hash ~= false then
					local list = self.alias_keys[hash] or {}
					self.alias_keys[hash] = list
					table_insert(list, upvalue)
				end

				root = root.parent
			end

			local list = self.alias_roots[root.upvalue] or {}
			self.alias_roots[root.upvalue] = list
			table_insert(list, upvalue)
		end
	end
end

-- the root of each path of the refinements
local function roots_of(refinements--[[#: List<|Refinement|>]], out--[[#: Map<|Root, true|>]])
	for _, refined in ipairs(refinements) do
		for path in pairs(refined.paths) do
			-- a field has the variable of its root
			out[path.upvalue] = true
		end
	end

	return out
end

-- after an if, what its conditions say together (F of a and b is that a is false, or that a is true and b is false) is
-- known of the variables, until one of them is given another value
function META:StoreFacts(analyzer--[[#: Analyzer]], env--[[#: Refinement]])
	local worlds = env.worlds

	if not worlds then return end

	local scope = scopes.GetScope(analyzer)
	local fact = {worlds = worlds, scope = scope, dead = false}
	local by_scope = self.scope_facts[scope] or {}
	self.scope_facts[scope] = by_scope
	table_insert(by_scope, fact)

	for upvalue in pairs(roots_of(worlds, {})) do
		local list = self.facts[upvalue] or {}
		self.facts[upvalue] = list
		table_insert(list, fact)
	end

	-- a field with the key is given a value, see ForgetAliasKey
	local seen = {}

	for _, world in ipairs(worlds) do
		for path in pairs(world.paths) do
			local hash = path.key and path.key:GetHashForMutationTracking()

			if hash ~= nil and hash ~= false and not seen[hash] then
				seen[hash] = true
				local list = self.fact_keys[hash] or {}
				self.fact_keys[hash] = list
				table_insert(list, fact)
			end
		end
	end
end

-- the path is what the operator gives of what the others are, which a variable of them being given a value ends
function META:StoreDerivedFact(
	analyzer--[[#: Analyzer]],
	derived--[[#: Derived]]
)
	local fact = {worlds = {}, derived = derived, scope = scopes.GetScope(analyzer), dead = false}

	for _, path in ipairs({derived.result, derived.left, derived.right}) do
		if path.Type == "path" then
			local list = self.facts[path.upvalue] or {}
			self.facts[path.upvalue] = list
			table_insert(list, fact)
			local hash = path.key and path.key:GetHashForMutationTracking()

			if hash ~= nil and hash ~= false then
				local keys = self.fact_keys[hash] or {}
				self.fact_keys[hash] = keys
				table_insert(keys, fact)
			end
		end
	end
end

-- target = source where what is known of source with other variables is known of target too, as it is the same value
function META:StoreCopyFact(analyzer--[[#: Analyzer]], target--[[#: Path]], source_node--[[#: Node]])
	if not analyzer.apply_refinements then return end

	-- {sum = z}, the field is z in what is known of z with others, also in a table in it
	if source_node.Type == "expression_table" then
		for _, entry in ipairs(source_node.children) do
			if entry.Type == "sub_statement_table_key_value" and entry.value_expression then
				self:StoreCopyFact(
					analyzer,
					refinement.FieldPath(target, LString(entry:GetToken("identifier"):GetValueString())),
					entry.value_expression
				)
			end
		end

		return
	end

	local source = refinement.PathOf(analyzer, source_node)

	if not source or source == target then return end

	local facts = self.facts[source.upvalue]

	if not facts then return end

	local scope = scopes.GetScope(analyzer)

	-- the facts that are stored here are of the source too, they are not copied again
	for i = 1, #facts do
		local fact = facts[i]

		if
			not fact.dead and
			(
				fact.scope == scope or
				fact.scope:Contains(scope)
			)
			and
			fact.derived and
			fact.derived.result == source
		then
			self:StoreDerivedFact(
				analyzer,
				{node = fact.derived.node, result = target, left = fact.derived.left, right = fact.derived.right}
			)
		elseif
			not fact.dead and
			(
				fact.scope == scope or
				fact.scope:Contains(scope)
			)
			and
			fact.worlds[1] and
			fact.worlds[1].paths[source]
		then
			local worlds = {}--[[# as List<|Refinement|>]]

			for i, world in ipairs(fact.worlds) do
				local copy = refinement.Copy(world)
				copy.paths[target] = world.paths[source]
				worlds[i] = copy
			end

			self:StoreFacts(analyzer, refinement.New(worlds))
		end
	end
end

-- the value an __index function of the typesystem gave of a field where the index operator read it
function META:ObserveField(tbl--[[#: TypeObject]], key--[[#: TypeObject]], val--[[#: TypeObject]])
	local hash = key:GetHashForMutationTracking()

	if hash == nil then return end

	local by_key = self.observed[tbl]

	if not by_key then
		by_key = {}
		self.observed[tbl] = by_key
	end

	by_key[hash] = val
end

-- local a, b = f() where f gives one of several tuples, a and b are what one of the tuples has, see StoreFacts
function META:StoreTupleFact(analyzer--[[#: Analyzer]], members--[[#: List<|{upvalue = TUpvalue, source = TupleSource}|>]])
	local by_source = {}--[[# as Map<|TupleSource["source"], List<|{upvalue = TUpvalue, index = number}|>|>]]

	for _, member in ipairs(members) do
		local list = by_source[member.source.source] or {}
		by_source[member.source.source] = list
		table_insert(list, {upvalue = member.upvalue, index = member.source.index})
	end

	for source, list in pairs(by_source) do
		if list[2] and source.tuples[2] then
			local worlds = {}--[[# as List<|Refinement|>]]

			for _, tuple in ipairs(source.tuples) do
				local world = refinement.New()

				for _, member in ipairs(list) do
					local val = tuple:GetWithNumber(member.index)

					-- the rest of the values, like ...any of (true, ...any), is what the variable has of it
					if val and val.Type == "tuple" then val = val:GetWithNumber(1) end

					world.paths[refinement.RootPath(member.upvalue)] = val or Nil()
				end

				table_insert(worlds, world)
			end

			self:StoreFacts(analyzer, refinement.New(worlds))
		end
	end
end

-- what is known of variables together at the end of each branch of an if that does not return (a, b = f() in one,
-- a, b = g() in another, or what was known before the if and what the condition says without an else) is after it
-- what one of them has
function META:JoinFacts(analyzer--[[#: Analyzer]], state--[[#: IfState]])
	local assigned = state.assigned

	if not assigned then return end

	local scope = scopes.GetScope(analyzer)
	local roots = {}
	local outer = {}--[[# as List<|Fact|>]]
	local seen = {}
	local any_facts = false

	for _, info in pairs(assigned) do
		roots[info.upvalue] = info

		for _, fact in ipairs(info.facts or {}) do
			if
				not seen[fact] and
				(
					fact.scope == scope or
					fact.scope:Contains(scope)
				)
			then
				seen[fact] = true
				table_insert(outer, fact)
				any_facts = true
			end
		end
	end

	local through = {}

	for _, branch in ipairs(state.branches or {}) do
		if
			(
				branch.analyzed and
				not branch.returned or
				branch.implicit and
				not branch.analyzed
			)
			and
			not branch.env.unreachable
		then
			local facts = {}
			local changed = {}

			for name in pairs(branch.assigned or {}) do
				local info = assigned[name]

				if info then changed[info.upvalue] = true end
			end

			for _, fact in ipairs(branch.facts or {}) do
				table_insert(facts, fact)
				any_facts = true
			end

			-- what was known before the if is so at the end of the branch when it assigns none of its variables
			for _, fact in ipairs(outer) do
				local kept = true

				for upvalue in pairs(roots_of(fact.worlds, {})) do
					if changed[upvalue] then kept = false end
				end

				if kept then table_insert(facts, fact) end
			end

			table_insert(through, {branch = branch, facts = facts, changed = changed})
		end
	end

	if not any_facts or not through[2] then return end

	local joined = {}--[[# as List<|Refinement|>]]

	for _, entry in ipairs(through) do
		local branch = entry.branch
		local changed = entry.changed
		local worlds = {refinement.New()}

		for _, fact in ipairs(entry.facts) do
			local product = {}--[[# as List<|Refinement|>]]

			for _, world in ipairs(worlds) do
				for _, other in ipairs(fact.worlds) do
					local both = refinement.Copy(world)

					for path, value in pairs(other.paths) do
						if roots[path.upvalue] then both.paths[path] = value end
					end

					-- what the condition of the branch says of what it does not assign holds at its end
					local restricted = refinement.Restrict(both, branch.env, changed)

					if restricted then table_insert(product, restricted) end
				end
			end

			worlds = product

			if #worlds > refinement.MAX_WORLDS then return end
		end

		for upvalue, info in pairs(roots) do
			local path = refinement.RootPath(upvalue)
			local val

			if branch.analyzed then
				val = read_variable(upvalue, assert(branch.scope))
			else
				val = branch.env.paths[path] or info.value
			end

			for _, world in ipairs(worlds) do
				if not world.paths[path] then
					if not val then return end

					world.paths[path] = val
				end
			end
		end

		for _, world in ipairs(worlds) do
			table_insert(joined, world)
		end

		if #joined > refinement.MAX_WORLDS then return end
	end

	self:StoreFacts(analyzer, refinement.New(joined))
end

do
	local ops = {
		["+"] = function(a--[[#: number]], b--[[#: number]])
			return a + b
		end,
		["-"] = function(a--[[#: number]], b--[[#: number]])
			return a - b
		end,
		["*"] = function(a--[[#: number]], b--[[#: number]])
			return a * b
		end,
		["/"] = function(a--[[#: number]], b--[[#: number]])
			return a / b
		end,
	}

	-- the constants a side of the arithmetic can be, with the path it is of
	local function operand(analyzer--[[#: Analyzer]], node--[[#: Node]])--[[#: ({[1] = TypeObject}, false) | (List<|TypeObject|>, Path) | (nil, nil)]]
		local literal = refinement.LiteralOf(node)

		if literal then return {literal}, false end

		local path = refinement.PathOf(analyzer, node)

		if not path or path.parent then return nil, nil end

		-- the path of a global has a parent
		local val = read_variable(path.upvalue--[[# as TUpvalue]], scopes.GetScope(analyzer))

		if not val then return nil, nil end

		return members(val), path
	end

	-- local z = x + y where x and y are constants, z is what it is of the constants x and y are, one world for each
	function META:StoreArithmeticFact(analyzer--[[#: Analyzer]], upvalue--[[#: TUpvalue]], node--[[#: Nodes["expression_binary_operator"] ]])
		if not analyzer.apply_refinements then return end

		local op = ops[node.value.sub_type]

		if not op then return end

		local left, left_path = operand(analyzer, node.left)

		if not left then return end

		local right, right_path = operand(analyzer, node.right)

		if not right or not left_path and not right_path then return end

		local result = refinement.RootPath(upvalue)
		local constant = #left * #right <= refinement.MAX_WORLDS

		for _, list in ipairs({left, right}) do
			for _, obj in ipairs(list) do
				if obj.Type ~= "number" or not obj:IsLiteral() then constant = false end
			end
		end

		-- what it is of ranges or of many constants is worked out of what they are narrowed to, see Correlate
		if not constant then
			self:StoreDerivedFact(
				analyzer,
				{node = node, result = result, left = left_path or left[1], right = right_path or right[1]}
			)
			return
		end

		local worlds = {}--[[# as List<|Refinement|>]]

		for _, a in ipairs(left) do
			for _, b in ipairs(right) do
				-- they are all literal numbers, see constant above
				local x = a.Type == "number" and a:GetData()
				local y = b.Type == "number" and b:GetData()

				-- x + x is the same value on both sides
				if x and y and (left_path ~= right_path or x == y) then
					local world = refinement.New()

					if left_path then world.paths[left_path] = a end

					if right_path then world.paths[right_path] = b end

					world.paths[result] = LNumber(op(x, y))
					table_insert(worlds, world)
				end
			end
		end

		self:StoreFacts(analyzer, refinement.New(worlds))
	end
end

-- what z = x + y is of what x and y are in the refinement, nil when the operator can't tell
function arithmetic(analyzer--[[#: Analyzer]], ctx--[[#: Context]], env--[[#: Refinement]], derived--[[#: Derived]])--[[#: TypeObject | nil]]
	local a, b = derived.left, derived.right

	if a.Type == "path" then a = refinement.TypeOf(ctx, env, a) end

	if b.Type == "path" then b = refinement.TypeOf(ctx, env, b) end

	if not a or not b then return nil end

	local op = assert(derived.node.value.sub_type)
	local out = Union()

	for _, l in ipairs(members(a)) do
		for _, r in ipairs(members(b)) do
			local value = BinaryInner(analyzer, derived.node, l, r, op)

			if not value then return nil end

			out:AddType(value)
		end
	end

	return out:Simplify()
end

do
	-- what the operand is in each world of the fact, a variable it says something of or what an operation of them gave
	local function per_world(self--[[#: META.@SelfArgument]], obj--[[#: TypeObject]], fact--[[#: Fact]])--[[#: List<|TypeObject|> | nil]]
		local tag = self.world_values[obj]

		if tag and tag.fact == fact then return tag.values end

		local upvalue = obj:GetUpvalue()
		local path = upvalue and refinement.RootPath(upvalue)

		if not path or not assert(fact.worlds[1]).paths[path] then return nil end

		local values = {}

		for i, world in ipairs(fact.worlds) do
			values[i] = world.paths[path]
		end

		return values
	end

	local function find_fact(self--[[#: META.@SelfArgument]], analyzer--[[#: Analyzer]], obj--[[#: TypeObject]])--[[#: List<|Fact|>]]
		local tag = self.world_values[obj]

		if tag then return {tag.fact} end

		local upvalue = obj:GetUpvalue()
		return upvalue and self.facts[upvalue] or {}
	end

	-- the values of l and r that can be together in each world, when what is known of them together says which, like
	-- x + y in a branch of x ~= y
	function META:CorrelatedPairs(analyzer--[[#: Analyzer]], l--[[#: TypeObject]], r--[[#: TypeObject]])--[[#: (List<|{TypeObject, TypeObject, number}|>, Fact) | (nil, nil)]]
		if l:GetUpvalue() and l:GetUpvalue() == r:GetUpvalue() then return nil end

		local scope = scopes.GetScope(analyzer)

		for _, fact in ipairs(find_fact(self, analyzer, l)) do
			if
				fact.worlds[1] and
				not fact.dead and
				(
					fact.scope == scope or
					fact.scope:Contains(scope)
				)
			then
				local a, b = per_world(self, l, fact), per_world(self, r, fact)

				if a and b then
					local paired = {}

					-- the values of a world that the operands are not anymore, narrowed after the fact, are not paired
					for i in ipairs(fact.worlds) do
						local a, b = assert(a[i]), assert(b[i])

						for _, x in ipairs(a.Type == "union" and a:GetData() or {a}) do
							if shared.IsValueSubsetOf(x, l) then
								for _, y in ipairs(b.Type == "union" and b:GetData() or {b}) do
									if shared.IsValueSubsetOf(y, r) then table_insert(paired, {x, y, i}) end
								end
							end
						end
					end

					return paired, fact
				end
			end
		end

		return nil
	end

	-- what an operation of values that CorrelatedPairs paired gave in each world, for the operations it is part of
	function META:TagWorldValues(obj--[[#: TypeObject]], fact--[[#: Fact]], values--[[#: List<|TypeObject|>]])
		self.world_values[obj] = {fact = fact, values = values}
	end
end

-- what is known of the variables of the refinement together with others narrows it
function META:Correlate(analyzer--[[#: Analyzer]], ctx--[[#: Context]], env--[[#: Refinement]])
	local facts = self.facts

	if not next(facts) then return end

	local scope = scopes.GetScope(analyzer)
	local done = {}
	local seen = {}
	local pending = roots_of(env.worlds or {}, roots_of({env}, {}))

	-- what a fact narrows of a variable narrows what other facts of it say (b = a + 1 after a = x + y)
	while next(pending) do
		local narrowed = {}

		for upvalue in pairs(pending) do
			seen[upvalue] = true

			for _, fact in ipairs(facts[upvalue] or {}) do
				if
					not done[fact] and
					not fact.dead and
					(
						fact.scope == scope or
						fact.scope:Contains(scope)
					)
				then
					done[fact] = true
					local derived = fact.derived

					if derived then
						local value = arithmetic(analyzer, ctx, env, derived)

						if value then
							refinement.Narrow(ctx, env, derived.result, value)
							narrowed[derived.result.upvalue] = true
						end
					else
						refinement.Correlate(ctx, env, fact.worlds)
						roots_of(fact.worlds, narrowed)
					end
				end
			end
		end

		for upvalue in pairs(narrowed) do
			if seen[upvalue] then narrowed[upvalue] = nil end
		end

		pending = narrowed
	end
end

-- the variable is given a value, what it was given and what was known of it with other variables are not so anymore
function META:ForgetAlias(upvalue--[[#: TUpvalue]])
	local facts = self.facts[upvalue]

	if facts then
		for _, fact in ipairs(facts) do
			fact.dead = true
		end

		self.facts[upvalue] = nil
	end

	local aliases = self.aliases

	if not next(aliases) then return end

	aliases[upvalue] = nil
	local list = self.alias_roots[upvalue]

	if not list then return end

	for _, alias in ipairs(list) do
		aliases[alias] = nil
	end

	self.alias_roots[upvalue] = nil
end

-- a field with the key is given a value, what was known of a field with that key is not so anymore
function META:ForgetAliasKey(key--[[#: TypeObject]])
	local hash = key:GetHashForMutationTracking()
	local facts = hash ~= nil and self.fact_keys[hash]

	if facts then
		for _, fact in ipairs(facts) do
			fact.dead = true
		end

		self.fact_keys[hash] = nil
	end

	if not next(self.alias_keys) then return end
	local list = hash ~= nil and self.alias_keys[hash]

	if not list then return end

	for _, alias in ipairs(list) do
		self.aliases[alias] = nil
	end

	self.alias_keys[hash] = nil
end

-- the number of comparisons of each kind and how they compare, and the ones that differ
function META:Print(write--[[#: function=(string)>()]], max--[[#: number]], filter--[[#: nil | string]])
	for _, which in ipairs({"modeled", "unmodeled"}) do
		write(which .. " conditions:\n")

		for _, kind in ipairs({"then", "elseif", "else", "after", "and", "or", "while", "after while", "after repeat"}) do
			local counts = self.counts[which][kind]

			if counts and next(counts) then
				local line = "  " .. kind .. ":"

				for _, rel in ipairs({"same", "new narrower", "old narrower", "different", "unknown", "new unreachable"}) do
					if counts[rel] then line = line .. " " .. rel .. "=" .. counts[rel] end
				end

				write(line .. "\n")
			end
		end
	end

	local reasons = {}--[[# as List<|{reason = string, count = number}|>]]

	for reason, count in pairs(self.reasons) do
		table_insert(reasons, {reason = reason, count = count})
	end

	table.sort(reasons, by_count)

	write("parts of conditions that are not modeled:\n")

	for _, entry in ipairs(reasons) do
		write("  " .. entry.count .. " " .. entry.reason .. "\n")
	end

	local shown = 0

	for _, diff in ipairs(self.diffs) do
		if shown >= max then break end

		local node = diff.node
		local where = node:GetCode():GetName() .. ":" .. node:GetCode():SubPosToLineChar(node.code_start, node.code_stop).line_start
		local line = where .. " [" .. diff.kind .. (
				diff.modeled and
				"" or
				", unmodeled"
			) .. "] " .. diff.relation .. " " .. diff.path .. ": old " .. diff.old:gsub("%s+", " ") .. " | new " .. diff.new:gsub("%s+", " ")

		if not filter or line:find(filter, 1, true) then
			shown = shown + 1
			write(line:sub(1, 400) .. "\n")
		end
	end
end

return META
