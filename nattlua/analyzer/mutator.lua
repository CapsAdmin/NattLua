--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]
-- the kinds of types require this, so it can't import kinds.lua (it would see the kinds that are not done yet as any)
--[[#local type { TypeObject } = import("~/nattlua/types/type_object.lua")]]
--[[#local type { TUnion } = require("nattlua.types.union")]]
--[[#local type { TTuple } = require("nattlua.types.tuple")]]
local ipairs = _G.ipairs
local pairs = _G.pairs
local setmetatable = _G.setmetatable
local table_concat = _G.table.concat
local table_insert = _G.table.insert
local table_remove = _G.table.remove
local shared = require("nattlua.types.shared")
local M = {}
-- the assignment of several values from one tuple a value is from, and which of them it is
--[[#local type TupleSource = {source = {tuples = List<|TTuple|>, id = number}, index = number}]]
--[[#type M.TupleSource = TupleSource]]
-- a value something was given in a scope, which of the scopes it is told by the scope
--[[#local type Mutation = {
	scope = LexicalScope,
	value = TypeObject,
	from_tracking = boolean | nil,
	key = TypeObject | nil,
	invalidation = boolean | nil,
	-- what the table has, and not what was written to it
	initial = boolean | nil,
	-- the type of a field of a value of a type, whose value is made when the entry's value is read (see TTable)
	of_type = TypeObject | nil,
	-- only on what is given to Track, what a bucket stores does not have them
	hash = any,
	limit = number | nil,
	tuple_source = nil | TupleSource,
}]]

-- is made further down, where what it needs is
local at_call_site--[[#: function=(LexicalScope)>(LexicalScope)]]

do
	local ipairs = _G.ipairs
	local table = _G.table
	local table_remove = _G.table.remove
	local Union = require("nattlua.types.union").Union
	local shallow_copy = require("nattlua.other.tablex").copy

	-- is made further down, where what it needs is
	local reached_by_every_way--[[#: function=(LexicalScope | false, LexicalScope, List<|Mutation|>, number)>(boolean)]]

	-- The scopes that are run for the scope that reads the value to run, and the times ifs were run that they are a
	-- branch of (see LexicalScope:IsSameIfExecution)
	local function get_reader(scope--[[#: LexicalScope]])
		local scopes = {}--[[# as Map<|any, true|>]]
		local executions = {}--[[# as Map<|any, true|>]]
		local current = scope--[[# as any]]

		for _ = 1, 1000 do
			for _, reading in ipairs(current.ParentList--[[# as List<|LexicalScope|>]]) do
				scopes[reading] = true

				if reading.IfExecution then executions[reading.IfExecution] = true end

				if reading.CallerScope then break end
			end

			current = current:GetNextFlowScope()

			if not current then break end
		end

		return scopes, executions
	end

	-- whether a scope that is in a branch of an if (or is it) and the scope that reads the value are in different
	-- branches of the same time the if was run. The scopes are the ones that are run for them to run, a write in a
	-- function is in the branch that the function is called from
	local function in_sibling_branch(mutation_scope--[[#: LexicalScope]], scope--[[#: LexicalScope]])--[[#: boolean]]
		local scopes, executions = get_reader(scope)
		local current = mutation_scope--[[# as any]]

		for _ = 1, 1000 do
			for _, branch in ipairs(current.ParentList--[[# as List<|LexicalScope|>]]) do
				-- from here on up it is what the one that reads it is in too
				if scopes[branch] then return false end

				if branch.IfExecution and executions[branch.IfExecution] and not branch:IsConditionScope() then
					return true
				end

				if branch.CallerScope then break end
			end

			current = current:GetNextFlowScope()

			if not current then break end
		end

		return false
	end

	-- what a condition says holds in the scopes in it, and in the body of a function that is called there when the
	-- function is analyzed for that call (a function analyzed once for all calls can't know it)
	local function narrowing_reaches(narrowing_scope--[[#: LexicalScope]], scope--[[#: LexicalScope]])--[[#: boolean]]
		local current = scope--[[# as any]]

		for _ = 1, 1000 do
			if narrowing_scope:Contains(current) then return true end

			local function_scope = current:GetNearestFunctionScope()

			if not function_scope or not function_scope.AnalyzedPerCall or not function_scope.CallerScope then
				return false
			end

			current = function_scope.CallerScope
		end

		return false
	end

	-- a write in a branch that returned, or that broke out of a loop, is not on the way to what is read after the branch in
	-- the function or the loop that it left
	local function ended_before(mutation_scope--[[#: LexicalScope]], scope--[[#: LexicalScope]])--[[#: boolean]]
		for _, ended in ipairs(mutation_scope.ParentList--[[# as List<|LexicalScope|>]]) do
			if ended:Contains(scope) then return false end

			if ended.left_by_return then
				local function_scope = ended:GetNearestFunctionScope()

				if function_scope and function_scope:Contains(scope) then return true end
			end

			if ended.broke_out_of and ended.broke_out_of:Contains(scope) then return true end
		end

		return false
	end

	local function is_part_of_sibling_scope(mut--[[#: Mutation]], scope--[[#: LexicalScope]])--[[#: boolean | nil]]
		if scope == mut.scope then return false end

		if scope:IsSameIfExecution(mut.scope) then return true end

		-- the mutation is in a scope in the branch of an if, and the read is in another branch of it
		if in_sibling_branch(mut.scope, scope) then return true end

		if ended_before(mut.scope, scope) then return true end

		return mut.from_tracking and not narrowing_reaches(mut.scope, scope)
	end

	local function certain_override(
		mut--[[#: Mutation]],
		scope--[[#: LexicalScope]],
		obj--[[#: TypeObject]],
		test_scope_a--[[#: LexicalScope]]
	)--[[#: boolean]]
		if mut.scope == scope then return false end

		local test_scope_b = mut.scope:FindFirstConditionalScope()
		return test_scope_b ~= nil and
			test_scope_b ~= test_scope_a and
			obj.Type ~= "table" and
			test_scope_a:RefinesSameAs(test_scope_b)
	end

	-- Filter out mutations that are contained in other mutations' scopes
	local function filter_non_contained_mutations(mutations--[[#: List<|Mutation|>]], scope--[[#: LexicalScope]])--[[#: List<|Mutation|>]]
		local filtered = {}

		for i = 1, #mutations do
			local mut = mutations[i]

			if not is_part_of_sibling_scope(mut, scope) then
				local should_keep = true

				-- Check if this mutation is contained in later mutations' scopes
				for j = i + 1, #mutations do
					local later = mutations[j]--[[# as Mutation]]

					if
						later.scope:FlowContains(mut.scope) or
						(
							not later.from_tracking and
							not mut.from_tracking and
							at_call_site(later.scope):FlowContains(at_call_site(mut.scope))
						)
					then
						if
							not mut.scope:IsLoopScope() or
							(
								mut.scope:GetNearestLoopScope() == scope:GetNearestLoopScope()
							)
						then
							should_keep = false

							break
						end
					end
				end

				if should_keep then table.insert(filtered, mut) end
			end
		end

		return filtered
	end

	-- if the scope is a branch that comes after the other one in the same if statement, like an else after
	-- the branch before it. The branch of the same statement from an earlier time, like the one of the last
	-- time around a loop, is not
	local function comes_after_branch(scope--[[#: LexicalScope]], other--[[#: LexicalScope]], mutations--[[#: List<|Mutation|>]])--[[#: boolean]]
		-- the siblings are told by the scope, which is any, as a scope has scopes
		local sibling = scope:GetPreviousConditionalSibling()

		while sibling do
			if sibling == other then return true end

			-- the other is in the branch before, like the branch of an if in a branch, when it is set on all of the ways
			-- through that branch
			if
				(sibling--[[# as LexicalScope]]):FlowContains(other) and
				reached_by_every_way(other, sibling--[[# as LexicalScope]], mutations, 1)
			then
				return true
			end

			sibling = sibling:GetPreviousConditionalSibling()
		end

		return false
	end

	-- Handle else conditional cases by removing redundant certain mutations
	local function handle_else_conditionals(mutations--[[#: List<|Mutation|>]], scope--[[#: LexicalScope]])--[[#: List<|Mutation|>]]
		local result = shallow_copy(mutations)--[[# as List<|Mutation|>]]

		for i = #result, 1, -1 do
			local mut = result[i]--[[# as Mutation]]

			if mut.scope:IsElseConditionalScope() then
				-- Find first non-certain mutation before else
				for j = i - 1, 1, -1 do
					local prev_mut = result[j]--[[# as Mutation]]

					-- the mutations of the branches before the else and of the else are all the ways to get past the
					-- if, so it is only then that what was certain before it can't be seen
					if
						comes_after_branch(mut.scope, prev_mut.scope, result) and
						not prev_mut.scope:IsSameIfExecution(scope) and
						not prev_mut.scope:IsFlowCertainFromScope(scope)
					then
						-- Remove redundant certain mutations
						for k = j, 1, -1 do
							if (result[k]--[[# as Mutation]]).scope:IsFlowCertainFromScope(scope) then
								table.remove(result, k)
							end
						end

						break
					end
				end

				break
			end
		end

		return result
	end

	-- Process final mutations based on certain overrides
	local function process_certain_overrides(
		mutations--[[#: List<|Mutation|>]],
		scope--[[#: LexicalScope]],
		obj--[[#: TypeObject]]
	)--[[#: List<|Mutation|>]]
		local test_scope_a = scope:FindFirstConditionalScope()

		if test_scope_a then
			for i = #mutations, 1, -1 do
				local mut = mutations[i]

				if
					certain_override(mut, scope, obj, test_scope_a) or
					mut.scope:IsFlowCertainFromScope(scope)
				then
					-- Create new array with remaining mutations
					local remaining = {}

					for j = i, #mutations do
						table.insert(remaining, mutations[j])
					end

					return remaining
				end
			end
		end

		return mutations
	end

	local function remove_redundant_mutations(
		mutations--[[#: List<|Mutation|>]],
		scope--[[#: LexicalScope]],
		obj--[[#: TypeObject]]
	)--[[#: List<|Mutation|> | nil]]
		-- Early exit for simple cases
		if #mutations <= 1 then return mutations end

		-- First pass: Filter out sibling scope mutations and contained scopes
		local filtered = filter_non_contained_mutations(mutations, scope)

		if not filtered or #filtered == 0 then return nil end

		-- Second pass: Handle else conditional cases
		local after_else_handling = handle_else_conditionals(filtered, scope)

		if #after_else_handling == 0 then return nil end

		-- Final pass: Process based on certain overrides
		return process_certain_overrides(after_else_handling, scope, obj)
	end

	local function get_value(mut--[[#: Mutation]])--[[#: TypeObject]]
		local value = mut.value

		if value.Type == "union" then
			local data = (value--[[# as TUnion]]):GetData()
			local first = data[1]

			if first and #data == 1 then
				-- a key that is not known is the variable it is read through (t[k]), which the value has to say
				local upvalue = value:GetUpvalue()

				if
					upvalue and
					first:GetUpvalue() ~= upvalue and
					(
						first.Type == "string" or
						first.Type == "number" or
						first.Type == "any"
					)
					and
					not first:IsLiteral()
				then
					first = first:Copy()
					first:SetUpvalue(upvalue)
				end

				return first
			end
		end

		return value
	end

	-- Check if union has both generic number and range types
	local function has_generic_number_and_range(data--[[#: List<|TypeObject|>]])--[[#: boolean]]
		local has_generic_number, has_range = false, false

		for _, elem in ipairs(data) do
			if elem.Type == "number" and not elem:IsLiteral() then
				has_generic_number = true
			elseif elem.Type == "range" then
				has_range = true
			end

			if has_generic_number and has_range then return true end
		end

		return false
	end

	-- Narrow: remove generic number when range is present (inside if-block)
	local function narrow_number_ranges(union--[[#: TypeObject]], first--[[#: TypeObject]])--[[#: nil]]
		if first.Type ~= "number" or first:IsLiteral() or union.Type ~= "union" then
			return
		end

		local union = union--[[# as TUnion]]
		local data = union:GetData()

		if has_generic_number_and_range(data) then
			for i = #data, 1, -1 do
				if data[i].Type == "number" and not data[i]:IsLiteral() then
					((union--[[# as TUnion]])--[[# as TUnion]]):RemoveType(data[i])
				end
			end
		end
	end

	-- Widen: remove ranges when generic number is present (after if-blocks)
	local function widen_number_ranges(union--[[#: TypeObject]], first--[[#: TypeObject]])--[[#: nil]]
		if first.Type ~= "number" or first:IsLiteral() or union.Type ~= "union" then
			return
		end

		local union = union--[[# as TUnion]]
		local data = union:GetData()

		if has_generic_number_and_range(data) then
			for i = #data, 1, -1 do
				if data[i].Type == "range" then ((union--[[# as TUnion]])--[[# as TUnion]]):RemoveType(data[i]) end
			end
		end
	end

	-- if the value is given in the scope by one of the mutations
	local function gives_value_in(mutations--[[#: List<|Mutation|>]], branch--[[#: LexicalScope]])--[[#: boolean]]
		for _, mut in ipairs(mutations) do
			if
				not mut.from_tracking and
				(
					mut.scope == branch or
					(
						branch:FlowContains(mut.scope) and
						mut.scope:IsFlowCertainFromScope(branch)
					)
				)
			then
				return true
			end
		end

		return false
	end

	-- The ways to get past an if statement with an else are its branches. The value from before it is only
	-- the value of a branch when the other branches give a value themselves, as then it is not the
	-- value after the statement in any other way
	local function other_branches_give_value(branch--[[#: LexicalScope]], mutations--[[#: List<|Mutation|>]])--[[#: boolean]]
		local parent = branch:GetParent()--[[# as LexicalScope | false]]

		if not parent then return false end

		local has_else = branch:IsElseConditionalScope()
		local others = {}--[[# as List<|LexicalScope|>]]

		for _, child in ipairs(parent:GetChildren()--[[# as List<|LexicalScope|>]]) do
			if child ~= branch and not child:IsConditionScope() and child:IsSameIfExecution(branch) then
				if child:IsElseConditionalScope() then has_else = true end

				table_insert(others, child)
			end
		end

		if not has_else or not others[1] then return false end

		for _, other in ipairs(others) do
			if not gives_value_in(mutations, other) then return false end
		end

		return true
	end

	-- whether the scope is run on every way to get to where the value is read, going up from the scope
	reached_by_every_way = function(
		current--[[#: LexicalScope | false]],
		scope--[[#: LexicalScope]],
		mutations--[[#: List<|Mutation|>]],
		depth--[[#: number]]
	)--[[#: boolean]]
		if not current then return true end

		local uncertain, uncertain_scope = current:IsFlowUncertainFromScope(scope)

		if not uncertain then return true end

		if depth > 100 or not uncertain_scope then return false end

		local branch = uncertain_scope--[[# as LexicalScope]]

		if not other_branches_give_value(branch, mutations) then return false end

		return reached_by_every_way(branch:GetParent()--[[# as LexicalScope | false]], scope, mutations, depth + 1)
	end

	-- What the condition of an if says about the value is only where the if is reached, which is not all
	-- of the places it is read from when the if is in a scope that is not certain from where it is read.
	-- It is when that scope is a branch and all of the other ways to get to where it is read give a value
	local function if_is_certain_from(mut--[[#: Mutation]], scope--[[#: LexicalScope]], mutations--[[#: List<|Mutation|>]])--[[#: boolean]]
		return reached_by_every_way(mut.scope:GetParent()--[[# as LexicalScope | false]], scope, mutations, 1)
	end

	-- Apply narrowing for upvalue in if-statement scope
	local function narrow_upvalue(union--[[#: TUnion]], mut--[[#: Mutation]], obj--[[#: TypeObject]], scope--[[#: LexicalScope]], mutations--[[#: List<|Mutation|>]])--[[#: nil]]
		if mut.scope:GetStatementType() ~= "statement_if" then return end

		if not if_is_certain_from(mut, scope, mutations) then return end

		local val = mut.scope:GetRefinedUpvalue(obj)

		if val and (val.Type ~= "union" or not (val--[[# as TUnion]]):IsEmpty()) then
			union:RemoveType(val)
		end
	end

	-- Apply narrowing for table in if-statement scope
	local function narrow_table(union--[[#: TUnion]], mut--[[#: Mutation]], obj--[[#: TypeObject]], scope--[[#: LexicalScope]], mutations--[[#: List<|Mutation|>]])--[[#: boolean]]
		if mut.scope:GetStatementType() ~= "statement_if" or not mut.key then
			return false
		end

		if not if_is_certain_from(mut, scope, mutations) then return false end

		local val = mut.scope:GetRefinedField(obj, mut.key)

		if val and (val.Type ~= "union" or not (val--[[# as TUnion]]):IsEmpty()) then
			union:RemoveType(val)
			return true
		end

		return false
	end

	-- a, b = f() in one branch and a, b = g() in another are from the tuples of both, that a and b still tell apart
	-- after the branches are joined. Both are given the same union of them, which is how they are told to be siblings
	local merged_tuple_sources = setmetatable({}, {__mode = "v"})
	local is_merged_tuple_source = setmetatable({}, {__mode = "k"})

	-- the siblings of a value from a merged source are the values the variables have where they are read, and not what
	-- they were last given
	function M.IsMergedTupleSource(union--[[#: TUnion]])--[[#: boolean]]
		return is_merged_tuple_source[union] == true
	end

	local function merged_tuple_source(mutations--[[#: List<|Mutation|>]])--[[#: TUnion | false, number | nil]]
		local index
		local ids = {}
		local sources = {}

		for i, mut in ipairs(mutations) do
			local tuple_source = mut.tuple_source

			if not tuple_source then return false end

			if index and index ~= tuple_source.index then return false end

			index = tuple_source.index
			ids[i] = tuple_source.source.id
			sources[i] = tuple_source.source
		end

		local key = table_concat(ids, ",")
		local merged = merged_tuple_sources[key]

		if not merged then
			merged = Union()

			for _, source in ipairs(sources) do
				for _, tuple in ipairs(source.tuples) do
					merged:AddType(tuple)
				end
			end

			merged_tuple_sources[key] = merged
			is_merged_tuple_source[merged] = true
		end

		return merged, index
	end

	function M.SolveMutations(mutations--[[#: List<|Mutation|>]], scope--[[#: LexicalScope]], obj--[[#: TypeObject]])--[[#: TypeObject | nil]]
		local last = mutations[#mutations]

		-- common case early exit, if the last mutation was done in the same scope
		if last and last.scope == scope then
			local first = get_value(last)

			-- one value is what a union of it would simplify to, which is not made for every read
			if first.Type ~= "union" then return first end

			local union = first.Type == "union" and (first--[[# as TUnion]]):ShallowCopy() or Union({first})

			if obj.Type == "upvalue" then union:SetUpvalue(obj) end

			narrow_number_ranges(union, first)
			local result = union:Simplify()
			-- what one assignment of several values gave is still a value of that tuple
			local source = first.Type == "union" and first:GetTupleSourceUnion()

			if source and result.Type == "union" then
				result:SetTupleSourceUnion(source.union, source.index)
			end

			return result
		end

		local mutations = remove_redundant_mutations(mutations, scope, obj)

		if not mutations then return end

		local first_mutation = mutations[1]--[[# as Mutation]]
		local first = get_value(first_mutation)

		if not mutations[2] and first.Type ~= "union" then return first end
		local union = first.Type == "union" and (first--[[# as TUnion]]):ShallowCopy() or Union()
		local start = first.Type == "union" and 2 or 1

		for i = start, #mutations do
			local mut = mutations[i]--[[# as Mutation]]
			local value = get_value(mut)

			if i > 1 then
				if obj.Type == "upvalue" then
					narrow_upvalue(union, mut, obj, scope, mutations)
				elseif obj.Type == "table" then
					local narrowed = narrow_table(union, mut, obj, scope, mutations)

					if
						not narrowed and
						value.Type ~= "any" and
						-- any has every value, a value that is written does not say that it was replaced
						first_mutation.value.Type ~= "any" and
						first_mutation.value.Type ~= "union" and
						first_mutation.value.Type ~= "function" and
						union:HasTypeObject(value) and
						-- one value object is now shared by every value of a type (number), a write of it in
						-- another branch, or the same write again in a loop, can not tell that the first value was
						-- replaced. Only narrowing can, or the first value is in what is written and is not lost
						(
							mut.from_tracking or
							shared.IsSubsetOf(first_mutation.value, value)
						) and
						-- a value that the first one has, like 5 and number, does not say that it was replaced
						not shared.IsSubsetOf(value, first_mutation.value)
					then
						union:RemoveType(first_mutation.value)
					end
				end
			end

			union:AddType(value)
		end

		if obj.Type == "upvalue" then union:SetUpvalue(obj) end

		widen_number_ranges(union, first)
		local result = union:Simplify()

		if obj.Type == "upvalue" and result.Type == "union" then
			local source = #mutations == 1 and first.Type == "union" and first:GetTupleSourceUnion()

			if source then
				result:SetTupleSourceUnion(source.union, source.index)
			else
				local merged, index = merged_tuple_source(mutations)

				if merged then result:SetTupleSourceUnion(merged, index) end
			end
		end

		return result
	end

	-- whether what is read in the scope is what a condition narrowed it to, and not only what was assigned
	function M.IsNarrowed(mutations--[[#: List<|Mutation|>]], scope--[[#: LexicalScope]], obj--[[#: TypeObject]])--[[#: boolean]]
		local last = mutations[#mutations]

		if last and last.scope == scope then return last.from_tracking == true end

		local visible = remove_redundant_mutations(mutations, scope, obj)

		if not visible then return false end

		for _, mut in ipairs(visible) do
			if mut.from_tracking then return true end
		end

		return false
	end
end

-- Narrowing says what a value is inside the scope it was made in, a read from anywhere else does not
-- see it. When the scopes it was made in are left it is dead, and a function that checks a lot of
-- fields would otherwise reach the limit of mutations by what was only true for a block that is over.
local function remove_dead_narrowing(list--[[#: List<|Mutation|>]], scope--[[#: LexicalScope]])
	for i = #list, 1, -1 do
		local mut = list[i]--[[# as Mutation]]

		if mut.from_tracking and not mut.scope:Contains(scope) then
			table_remove(list, i)
		end
	end
end

-- Past the limit the writes are not followed one by one: the first of them, usually where the value was made, is all
-- that it was given, widened, and the writes after it are followed again. A read sees a wider type than it could, and
-- never a value that was replaced
local fold_mutations

do
	local Union = require("nattlua.types.union").Union

	fold_mutations = function(list--[[#: List<|Mutation|>]], first_index--[[#: number]])
		local first = list[first_index]--[[# as Mutation]]
		local union = Union()

		for i = first_index, #list do
			local mut = list[i]--[[# as Mutation]]

			if not mut.invalidation and not mut.from_tracking then union:AddType(mut.value:Widen()) end
		end

		for i = #list, first_index + 1, -1 do
			table_remove(list, i)
		end

		first.value = union
	end
end

-- A do block always runs, a write in it is a write in the scope around it. If it were not it would not be known that
-- the write is in the branch of an if that the do is in, and the value from before the if would be a way to get past it
local function without_do_blocks(scope--[[#: LexicalScope]])--[[#: LexicalScope]]
	while scope:GetStatementType() == "statement_do" do
		local parent = scope:GetParent()--[[# as LexicalScope | false]]

		if not parent then break end

		scope = parent
	end

	return scope
end

-- A write that is in the scope of a function (not in an if or a loop of it) is done where the function is called. A
-- call in a branch of an if is then a write in that branch, and a write after it replaces it like it would replace a
-- write that is not in a function. Narrowing is not, it is only so inside the function
at_call_site = function(scope--[[#: LexicalScope]])--[[#: LexicalScope]]
	for _ = 1, 1000 do
		local caller = scope.CallerScope

		if not caller or caller.UncalledFunctionScope then break end

		scope = without_do_blocks(caller)
	end

	return scope
end

-- whether the narrowing of a mutation is gone when the scope is over (all of the narrowing if there is no scope)
local function narrowing_ends_with(mut--[[#: Mutation]], scope--[[#: LexicalScope | nil]])--[[#: boolean]]
	if not mut.from_tracking then return false end

	if not scope then return true end

	local ended = scope--[[# as LexicalScope]]
	return rawequal(mut.scope, ended) or ended:Contains(mut.scope)
end

-- A write in the same scope as the write before it makes that one dead, nothing can see it any more.
-- Not in a loop though, there the writes of all the iterations are what the value after the loop can
-- be, and not narrowing, which says what the value is and does not change it. What a table has before it is
-- written to is dead in a loop too: a table made in the loop is a new one each time around it.
local function replaces_previous(previous--[[#: Mutation | nil]], entry--[[#: Mutation]])--[[#: boolean | nil]]
	return previous and
		previous.scope == entry.scope and
		not previous.from_tracking and
		not entry.from_tracking and
		not previous.invalidation and
		not entry.invalidation and
		(
			previous.initial or
			not entry.scope:GetNearestLoopScope():IsLoopScope()
		)
end

do -- upvalues
	local LinearMutator = {}
	LinearMutator.__index = LinearMutator

	function LinearMutator.New()
		return setmetatable({
			mutations = false,
		}, LinearMutator)
	end

	function LinearMutator:Init()
		self.mutations = self.mutations or {}
	end

	function LinearMutator:Track(entry)
		self:Init()
		entry.scope = without_do_blocks(entry.scope)

		if replaces_previous(self.mutations[#self.mutations], entry) then
			table_remove(self.mutations)
		end

		if self.mutations[100] then remove_dead_narrowing(self.mutations, entry.scope) end

		if self.mutations[100] then fold_mutations(self.mutations, 1) end

		table_insert(self.mutations, entry)
	end

	function LinearMutator.Resolve(
		self--[[#: {mutations = false | List<|Mutation|>}]],
		scope--[[#: LexicalScope]],
		obj--[[#: TypeObject]]
	)
		-- nothing was tracked yet
		if not self.mutations then return nil end

		return M.SolveMutations(self.mutations, scope, obj)
	end

	function LinearMutator.IsNarrowed(
		self--[[#: {mutations = false | List<|Mutation|>}]],
		scope--[[#: LexicalScope]],
		obj--[[#: TypeObject]]
	)--[[#: boolean]]
		if not self.mutations then return false end

		return M.IsNarrowed(self.mutations, scope, obj)
	end

	function LinearMutator:Clear()
		self.mutations = false
	end

	function LinearMutator:HasMutations()
		return self.mutations ~= false
	end

	-- what was only so for a scope is not so any more when it is over
	function LinearMutator:RemoveScope(scope--[[#: LexicalScope]])
		local mutations = self.mutations

		if not mutations then return end

		for i = #mutations, 1, -1 do
			if mutations[i].scope == scope then table_remove(mutations, i) end
		end
	end

	-- what was narrowed in a scope, or in what is in it, is not known any more when it is over, what was narrowed in
	-- the scopes that it is in is
	function LinearMutator:ClearTracked(scope--[[#: LexicalScope | nil]])
		local mutations = self.mutations

		if not mutations then return end

		for i = #mutations, 1, -1 do
			local mut = mutations[i]--[[# as Mutation]]

			if narrowing_ends_with(mut, scope) then table_remove(mutations, i) end
		end
	end

	function LinearMutator:Get()
		return self.mutations
	end

	M.Linear = LinearMutator.New
end

do -- table
	local HashedMutator = {}
	HashedMutator.__index = HashedMutator

	function HashedMutator.New()
		return setmetatable({
			mutations = false,
			mutations_list = false,
		}, HashedMutator)
	end

	function HashedMutator:Init()
		self.mutations = self.mutations or {}
		self.mutations_list = self.mutations_list or {}
	end

	-- the mutations of a key in the order they were made, and how many of them are invalidations
	function HashedMutator:InitBucket(hash--[[#: any]], scope--[[#: LexicalScope]], key--[[#: TypeObject]])--[[#: {[number] = Mutation, invalidations = number | nil}]]
		self:Init()

		if not self.mutations[hash] then
			self.mutations[hash] = {}
			table_insert(self.mutations_list, self.mutations[hash])
		end

		return self.mutations[hash]--[[# as {[number] = Mutation, invalidations = number | nil}]]
	end

	function HashedMutator:Track(entry)
		entry.scope = without_do_blocks(entry.scope)
		local hash = entry.hash
		local bucket = self:InitBucket(hash, entry.scope, entry.key)
		local mutations = bucket--[[# as List<|Mutation|>]]

		if replaces_previous(mutations[#mutations], entry) then table_remove(mutations) end

		local invalidations = bucket.invalidations or 0

		if entry.invalidation then
			-- these only say that the earlier writes no longer apply, they are not counted as writes
			-- (but there is a limit, or a long function could pile them up)
			if invalidations >= entry.limit then return end

			bucket.invalidations = invalidations + 1
		elseif #mutations - invalidations > entry.limit then
			remove_dead_narrowing(mutations, entry.scope)

			if #mutations - invalidations > entry.limit then fold_mutations(mutations, 1) end
		end

		table_insert(
			mutations,
			{
				scope = entry.scope,
				value = entry.value,
				from_tracking = entry.from_tracking,
				key = entry.key,
				invalidation = entry.invalidation,
			}
		)
	end

	function HashedMutator:Resolve(hash--[[#: any]], scope--[[#: LexicalScope]], obj--[[#: TypeObject]])
		return M.SolveMutations((self.mutations--[[# as Map<|any, List<|Mutation|>|>]])[hash]--[[# as List<|Mutation|>]], scope, obj)
	end

	function HashedMutator:Clear()
		self.mutations = false
		self.mutations_list = false
	end

	function HashedMutator:HasMutations()
		return self.mutations ~= false
	end

	-- What is known of the table that is not what was written to it, to be given back with Restore. The writes are not, the
	-- table is shared by everything that has the type of it, and what was written to it somewhere else is not what the
	-- function that is called has to do with
	function HashedMutator:Snapshot()
		if not self.mutations then return false end

		local mutations, list = {}, {}

		for hash, bucket in pairs(self.mutations--[[# as Map<|any, List<|Mutation|>|>]]) do
			local copy = {}--[[# as {[number] = Mutation, invalidations = number | nil}]]

			for _, mut in ipairs(bucket) do
				if mut.from_tracking or mut.initial then table_insert(copy, mut) end
			end

			if copy[1] then
				mutations[hash] = copy
				table_insert(list, copy)
			end
		end

		return {mutations = mutations, list = list}
	end

	function HashedMutator:Restore(snapshot--[[#: any]])
		if not snapshot then
			self.mutations = false
			self.mutations_list = false
			return
		end

		self.mutations = snapshot.mutations
		self.mutations_list = snapshot.list
	end

	-- the keys that something was written to, what is narrowed is not
	function HashedMutator:GetWrittenKeys()--[[#: List<|TypeObject|>]]
		local keys = {}--[[# as List<|TypeObject|>]]

		if not self.mutations then return keys end

		for _, bucket in ipairs(self.mutations_list--[[# as List<|List<|Mutation|>|>]]) do
			for _, mut in ipairs(bucket) do
				if not mut.from_tracking and not mut.initial then
					table_insert(keys, mut.key--[[# as TypeObject]])

					break
				end
			end
		end

		return keys
	end

	-- whether something was written to it, what is narrowed is not
	function HashedMutator:HasWrites()
		if not self.mutations then return false end

		for _, bucket in ipairs(self.mutations_list--[[# as List<|List<|Mutation|>|>]]) do
			for _, mut in ipairs(bucket) do
				if not mut.from_tracking and not mut.initial then return true end
			end
		end

		return false
	end

	function HashedMutator:RemoveScope(scope--[[#: LexicalScope]])
		if not self:HasMutations() then return end

		for _, bucket in ipairs(self.mutations_list--[[# as List<|List<|Mutation|>|>]]) do
			for i = #bucket, 1, -1 do
				if bucket[i].scope == scope then table_remove(bucket, i) end
			end
		end
	end

	function HashedMutator:ClearTracked(scope--[[#: LexicalScope | nil]])
		if not self:HasMutations() then return end

		for _, bucket in ipairs(self.mutations_list--[[# as List<|List<|Mutation|>|>]]) do
			for i = #bucket, 1, -1 do
				local mut = bucket[i]--[[# as Mutation]]

				if narrowing_ends_with(mut, scope) then table_remove(bucket, i) end
			end
		end
	end

	function HashedMutator:Get()
		return self.mutations
	end

	function HashedMutator:Set(mutations--[[#: false | Map<|any, List<|Mutation|>|>]])
		self.mutations = mutations
		self.mutations_list = false

		if not mutations then return end

		self.mutations_list = {}

		for _, bucket in pairs(mutations) do
			table_insert(self.mutations_list, bucket)
		end
	end

	-- the key has the value from the start, what was written to it before is not, like on a copy of a table whose field
	-- is narrowed
	function HashedMutator:Restart(hash--[[#: any]], entry--[[#: Mutation]])
		self:Init()
		local bucket = {entry}

		if self.mutations[hash] then
			for i, list in ipairs(self.mutations_list) do
				if list == self.mutations[hash] then self.mutations_list[i] = bucket end
			end
		else
			table_insert(self.mutations_list, bucket)
		end

		self.mutations[hash] = bucket
	end

	function HashedMutator:GetList()
		return self.mutations_list
	end

	-- a copy of a table is another table, what is written to it is not written to the table it is a copy of. A table
	-- that is the same table seen another way, a lens, has the mutator of it instead
	function HashedMutator.CopyRaw(
		self--[[#: {mutations = false | Map<|any, {[number] = Mutation, invalidations = number | nil}|>}]]
	)--[[#: false | Map<|any, {[number] = Mutation, invalidations = number | nil}|>]]
		if not self.mutations then return false end

		local out = {}

		for hash, bucket in pairs(self.mutations) do
			local copy = {invalidations = bucket.invalidations}

			for i = 1, #bucket do
				copy[i] = bucket[i]
			end

			out[hash] = copy
		end

		return out
	end

	M.Hashed = HashedMutator.New
end

return M
