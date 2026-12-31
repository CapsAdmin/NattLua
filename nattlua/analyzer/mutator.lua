--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]
-- the kinds of types require this, so it can't import kinds.lua (it would see the kinds that are not done yet as any)
--[[#local type { TypeObject, TTable } = import("~/nattlua/types/type_object.lua")]]
--[[#local type { TUnion } = require("nattlua.types.union")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--[[#local type { VariableMutator, TableMutator, MutatorSnapshot, Mutation, IfExecution, MutationKey, TupleSource, Reach } = import("~/nattlua/analyzer/forward.lua")]]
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
--[[#type TupleSource = {source = {tuples = List<|TTuple|>, id = number}, index = number}]]
--[[#type M.TupleSource = TupleSource]]
-- Where what is known after an if that a branch of left is so: in the scope, and when the branch went around a loop again
-- only until the next time around it, as what the branch wrote is what the variable is then
--[[#type Reach = {scope = LexicalScope, loop = LexicalScope | nil, pass = number | nil}]]
--[[#type M.Reach = Reach]]
-- a value something was given in a scope, which of the scopes it is told by the scope
--[[#type Mutation = {
	scope = LexicalScope,
	value = TypeObject,
	from_tracking = boolean | nil,
	key = TypeObject | nil,
	invalidation = boolean | nil,
	-- what the table has, and not what was written to it
	initial = boolean | nil,
	-- what is initial is what the field of a copy is narrowed to, and not what the table has
	narrowed = boolean | nil,
	-- the one that was made after it has a larger one
	order = number | nil,
	-- the type of a field of a value of a type, whose value is made when the entry's value is read (see TTable)
	of_type = TypeObject | nil,
	-- only on what is given to Track, what a bucket stores does not have them
	hash = MutationKey | nil,
	limit = number | nil,
	tuple_source = nil | TupleSource,
	-- narrowing after an if of a variable from outside of the function, which is removed when the function is over
	ends_with_function = boolean | nil,
	-- of narrowing after an if that a branch left the loop in
	reach = Reach | nil,
}]]
-- what is written to a field, which says the field and how many writes to it are kept
--[[#local type FieldMutation = Mutation & {hash = MutationKey, limit = number}]]
-- the mutations of a key in the order they were made, how many of them are invalidations, and how many writes there were,
-- also the ones that are not kept
--[[#local type Bucket = {[number] = Mutation | nil, invalidations = number | nil, write_count = number | nil}]]

-- A do block always runs, a write in it is a write in the scope around it. If it were not it would not be known that
-- the write is in the branch of an if that the do is in, and the value from before the if would be a way to get past it
local function without_do_blocks(scope--[[#: LexicalScope]])--[[#: LexicalScope]]
	-- what comes after a do that might be left is in a conditional scope with the do as its statement
	while scope:GetStatementType() == "statement_do" and not scope:IsConditionalScope() do
		local parent = scope:GetParent()

		if not parent then break end

		scope = parent
	end

	return scope
end

-- A write that is in the scope of a function (not in an if or a loop of it) is done where the function is called. A
-- call in a branch of an if is then a write in that branch, and a write after it replaces it like it would replace a
-- write that is not in a function. Narrowing is not, it is only so inside the function
local function at_call_site(scope--[[#: LexicalScope]])--[[#: LexicalScope]]
	for _ = 1, 1000 do
		local caller = scope.CallerScope

		if not caller or caller.UncalledFunctionScope then break end

		scope = without_do_blocks(caller)
	end

	return scope
end

do
	local Union = require("nattlua.types.union").Union
	local shallow_copy = require("nattlua.other.tablex").copy

	-- is made further down, where what it needs is
	local reached_by_every_way--[[#: function=(LexicalScope | false, LexicalScope, List<|Mutation|>)>(boolean)]]

	-- The scopes that are run for the scope that reads the value to run, and the times ifs were run that they are a
	-- branch of (see LexicalScope:IsSameIfExecution)
	local function get_reader(scope--[[#: LexicalScope]])
		local scopes = {}--[[# as Map<|LexicalScope, true|>]]
		local executions = {}--[[# as Map<|IfExecution, true|>]]
		local current = scope

		for _ = 1, 1000 do
			for _, reading in ipairs(current.ParentList) do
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
	local function in_sibling_branch(
		mutation_scope--[[#: LexicalScope]],
		scopes--[[#: Map<|LexicalScope, true|>]],
		executions--[[#: Map<|IfExecution, true|>]]
	)--[[#: boolean]]
		local current = mutation_scope

		for _ = 1, 1000 do
			for _, branch in ipairs(current.ParentList) do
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
		local current = scope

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

	-- it was only so for an earlier time around the loop
	local function is_over(mut--[[#: Mutation]])--[[#: boolean]]
		local reach = mut.reach
		return reach ~= nil and reach.loop ~= nil and reach.loop.pass ~= reach.pass
	end

	-- a write is known everywhere, narrowing where what it says holds
	local function is_known_in(mut--[[#: Mutation]], scope--[[#: LexicalScope]])--[[#: boolean]]
		if is_over(mut) then return false end

		local reach = mut.reach

		if mut.from_tracking then return narrowing_reaches(mut.scope, scope) end

		return not reach or narrowing_reaches(reach.scope, scope)
	end

	-- a write in a branch that returned, or that broke out of a loop, is not on the way to what is read after the branch in
	-- the function or the loop that it left
	local function ended_before(mutation_scope--[[#: LexicalScope]], scope--[[#: LexicalScope]])--[[#: boolean]]
		for _, ended in ipairs(mutation_scope.ParentList) do
			if ended:Contains(scope) then return false end

			if ended.left_function then
				local function_scope = ended:GetNearestFunctionScope()

				if function_scope and function_scope:Contains(scope) then return true end
			end

			if ended.broke_out_of and ended.broke_out_of:Contains(scope) then return true end

			if ended.jumped_out_of and ended.jumped_out_of:Contains(scope) then return true end
		end

		return false
	end

	-- reader_scopes and reader_executions are what get_reader gives for scope
	local function is_part_of_sibling_scope(
		mut--[[#: Mutation]],
		scope--[[#: LexicalScope]],
		reader_scopes--[[#: Map<|LexicalScope, true|>]],
		reader_executions--[[#: Map<|IfExecution, true|>]]
	)--[[#: boolean | nil]]
		if scope:IsSameIfExecution(mut.scope) then return true end

		-- the mutation is in a scope in the branch of an if, and the read is in another branch of it
		if in_sibling_branch(mut.scope, reader_scopes, reader_executions) then return true end

		if ended_before(mut.scope, scope) then return true end

		return not is_known_in(mut, scope)
	end

	local function certain_override(
		mut--[[#: Mutation]],
		scope--[[#: LexicalScope]],
		obj--[[#: TUpvalue | TypeObject]],
		test_scope_a--[[#: LexicalScope]]
	)--[[#: boolean]]
		if mut.scope == scope then return false end

		local test_scope_b = mut.scope:FindFirstConditionalScope()

		if
			not test_scope_b or
			test_scope_b == test_scope_a or
			obj.Type == "table" or
			not test_scope_a:RefinesSameAs(test_scope_b)
		then
			return false
		end

		-- the first of the two ifs is run too
		local parent = test_scope_b:GetParent()
		return not parent or not parent:IsFlowUncertainFromScope(scope)
	end

	-- Filter out mutations that are contained in other mutations' scopes
	local function filter_non_contained_mutations(mutations--[[#: List<|Mutation|>]], scope--[[#: LexicalScope]])--[[#: List<|Mutation|>]]
		local filtered = {}
		-- the scopes of the reader are the same for all of the mutations, and walking them is most of the work
		local reader_scopes, reader_executions

		for i = 1, #mutations do
			local mut = mutations[i]

			if mut.scope ~= scope and not reader_scopes then
				reader_scopes, reader_executions = get_reader(scope)
			end

			if
				mut.scope == scope and
				not is_over(mut) or
				mut.scope ~= scope and
				not is_part_of_sibling_scope(mut, scope, reader_scopes--[[# as Map<|LexicalScope, true|>]], reader_executions--[[# as Map<|IfExecution, true|>]])
			then
				local should_keep = true

				-- Check if this mutation is contained in later mutations' scopes
				for j = i + 1, #mutations do
					local later = mutations[j]--[[# as Mutation]]

					if
						(
							later.scope:FlowContains(mut.scope) or
							(
								not later.from_tracking and
								not mut.from_tracking and
								at_call_site(later.scope):FlowContains(at_call_site(mut.scope))
							)
						)
						and
						-- what is only known in a block does not replace the write for what is read outside of it
						is_known_in(later, scope)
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

	-- a write in a branch of an if is what the value is after it, and not what it was before the if, when every
	-- other way past the if gives a value too or leaves the function
	local function handle_else_conditionals(mutations--[[#: List<|Mutation|>]], scope--[[#: LexicalScope]])--[[#: List<|Mutation|>]]
		for i = #mutations, 2, -1 do
			local mut = mutations[i]--[[# as Mutation]]

			if
				not mut.from_tracking and
				mut.scope:IsFlowUncertainFromScope(scope) and
				reached_by_every_way(mut.scope, scope, mutations)
			then
				local result = shallow_copy(mutations)--[[# as List<|Mutation|>]]

				for k = i - 1, 1, -1 do
					if (result[k]--[[# as Mutation]]).scope:IsFlowCertainFromScope(scope) then
						table.remove(result, k)
					end
				end

				return result
			end
		end

		return mutations
	end

	-- Process final mutations based on certain overrides
	local function process_certain_overrides(
		mutations--[[#: List<|Mutation|>]],
		scope--[[#: LexicalScope]],
		obj--[[#: TUpvalue | TypeObject]]
	)--[[#: List<|Mutation|>]]
		local test_scope_a = scope:FindFirstConditionalScope()

		for i = #mutations, 1, -1 do
			local mut = mutations[i]

			if
				test_scope_a and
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

		return mutations
	end

	local function remove_redundant_mutations(
		mutations--[[#: List<|Mutation|>]],
		scope--[[#: LexicalScope]],
		obj--[[#: TUpvalue | TypeObject]]
	)--[[#: List<|Mutation|> | nil]]
		-- Early exit for simple cases
		if #mutations <= 1 then return mutations end

		-- First pass: Filter out sibling scope mutations and contained scopes
		local filtered = filter_non_contained_mutations(mutations, scope)

		if not filtered[1] then return nil end

		-- Second pass: Handle else conditional cases
		filtered = handle_else_conditionals(filtered, scope)

		-- Final pass: Process based on certain overrides
		return process_certain_overrides(filtered, scope, obj)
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

	-- the ranges that a number that is not known was narrowed to in a branch are that number after it
	local function remove_ranges_of_number(union--[[#: TUnion]])
		local data = union:GetData()

		for i = 1, #data do
			local number = data[i]--[[# as TypeObject]]

			if number.Type == "number" and not number:IsLiteral() then
				for i = #data, 1, -1 do
					local member = data[i]--[[# as TypeObject]]

					if member.Type == "range" then union:RemoveType(member) end
				end

				break
			end
		end
	end

	-- if the value is given in the scope by one of the mutations
	local function gives_value_in(mutations--[[#: List<|Mutation|>]], branch--[[#: LexicalScope]])--[[#: boolean]]
		-- what comes after the if is not reached from it
		if branch.left_function then return true end

		for _, mut in ipairs(mutations) do
			if
				not mut.from_tracking and
				(
					mut.scope == branch or
					(
						branch:FlowContains(mut.scope) and
						reached_by_every_way(mut.scope, branch, mutations)
					)
				)
			then
				return true
			end
		end

		return false
	end

	-- the other branches of the time the if was run that the branch is of
	local function get_other_branches(branch--[[#: LexicalScope]])--[[#: List<|LexicalScope|>]]
		local others = {}
		local parent = branch:GetParent()

		if not parent then return others end

		for _, child in ipairs(parent:GetChildren()) do
			if child ~= branch and not child:IsConditionScope() and child:IsSameIfExecution(branch) then
				table_insert(others, child)
			end
		end

		return others
	end

	-- The ways to get past an if statement with an else are its branches. The value from before it is only
	-- the value of a branch when the other branches give a value themselves, as then it is not the
	-- value after the statement in any other way
	local function other_branches_give_value(branch--[[#: LexicalScope]], mutations--[[#: List<|Mutation|>]])--[[#: boolean]]
		local others = get_other_branches(branch)
		local has_else = branch:IsElseConditionalScope()

		for _, other in ipairs(others) do
			if other:IsElseConditionalScope() then has_else = true end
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
		mutations--[[#: List<|Mutation|>]]
	)--[[#: boolean]]
		for _ = 1, 100 do
			if not current then return true end

			local uncertain, branch = current:IsFlowUncertainFromScope(scope)

			if not uncertain then return true end

			if not branch or not other_branches_give_value(branch, mutations) then return false end

			current = branch:GetParent()
		end

		return false
	end

	-- if a mutation before the one at the index was done in the branch
	local function is_written_before(mutations--[[#: List<|Mutation|>]], index--[[#: number]], branch--[[#: LexicalScope]])--[[#: boolean]]
		for i = 1, index - 1 do
			local mut = mutations[i]--[[# as Mutation]]

			if not mut.from_tracking and (mut.scope == branch or branch:FlowContains(mut.scope)) then
				return true
			end
		end

		return false
	end

	-- tables are told apart by what they are, another one can have the same fields
	local function has_value(obj--[[#: TypeObject]], value--[[#: TypeObject]])--[[#: boolean]]
		for _, member in ipairs(obj.Type == "union" and (obj--[[# as TUnion]]):GetData() or {obj}) do
			if member.Type == "table" and value.Type == "table" then
				if member == value or shared.Equal(member, value) then return true end
			elseif shared.IsValueSubsetOf(value, member) then
				return true
			end
		end

		return false
	end

	-- what the branch says the variable, or the field of the table, is
	local function get_refined(
		branch--[[#: LexicalScope]],
		obj--[[#: TUpvalue | TypeObject]],
		hash--[[#: MutationKey | nil]]
	)--[[#: false | TypeObject]]
		if obj.Type == "upvalue" then return branch:GetRefinedUpvalue(obj) end

		-- a key that is not known has none
		if hash == nil then return false end

		return branch:GetRefinedField(obj, hash)
	end

	-- whether another way past the if than the branch, that gives no value, can have the value
	local function is_left_elsewhere(
		value--[[#: TypeObject]],
		branch--[[#: LexicalScope]],
		mutations--[[#: List<|Mutation|>]],
		hash--[[#: MutationKey | nil]],
		obj--[[#: TUpvalue | TypeObject]],
		scope--[[#: LexicalScope]]
	)--[[#: boolean]]
		local execution = branch.IfExecution

		if execution and execution.else_variables then
			local other

			if obj.Type == "upvalue" then
				local refined = execution.else_variables[obj]
				other = refined and refined.value
			else
				local fields = execution.else_fields and execution.else_fields[obj]
				local refined = fields and hash ~= nil and fields[hash]
				other = refined and refined.value
			end

			if not other or has_value(other, value) then return true end
		end

		for _, child in ipairs(get_other_branches(branch)) do
			if
				child:GetRefinedVariables() and
				not gives_value_in(mutations, child) and
				not ended_before(child, scope)
			then
				local other = get_refined(child, obj, hash)

				if not other or has_value(other, value) then return true end
			end
		end

		return false
	end

	-- the value from before the if can be one that another branch wrote too, which is still a value after the if
	local function add_written_elsewhere(
		union--[[#: TUnion]],
		removed--[[#: TypeObject]],
		mutations--[[#: List<|Mutation|>]],
		index--[[#: number]],
		branch--[[#: LexicalScope]]
	)
		local others = get_other_branches(branch)

		for i = 1, index - 1 do
			local mut = mutations[i]--[[# as Mutation]]

			for _, other in ipairs(others) do
				if not mut.from_tracking and (mut.scope == other or other:FlowContains(mut.scope)) then
					local value = get_value(mut)

					for _, member in ipairs(value.Type == "union" and (value--[[# as TUnion]]):GetData() or {value}) do
						if has_value(removed, member) then union:AddType(member) end
					end

					break
				end
			end
		end
	end

	-- A branch that is run only when the value is false, and that gives another value, leaves nothing of the value that
	-- was false. The write can be in the branch itself or in an if in it whose other branches write or leave too
	local function remove_refined(
		union--[[#: TUnion]],
		mutations--[[#: List<|Mutation|>]],
		index--[[#: number]],
		obj--[[#: TUpvalue | TypeObject]],
		scope--[[#: LexicalScope]]
	)--[[#: boolean]]
		local mut = mutations[index]--[[# as Mutation]]
		local branch = mut.scope
		local hash = mut.key and mut.key:GetHashForMutationTracking()
		local removed = false

		for _ = 1, 100 do
			if branch:GetStatementType() ~= "statement_if" then break end

			-- what the branch wrote first is a value it leaves, also when it is what the condition says
			if
				branch ~= mut.scope and
				is_written_before(mutations, index, branch)
			then
				break
			end

			local parent = branch:GetParent()

			-- what the condition says is only so where the if is reached, which is not all of the places it is read
			-- from when the if is in a branch, unless the other ways to get there give a value
			if reached_by_every_way(parent, scope, mutations) then
				local val = get_refined(branch, obj, hash)

				if val then
					for _, member in ipairs(val.Type == "union" and (val--[[# as TUnion]]):GetData() or {val}) do
						if not is_left_elsewhere(member, branch, mutations, hash, obj, scope) then
							union:RemoveType(member)
							add_written_elsewhere(union, member, mutations, index, branch)
							removed = true
						end
					end
				end
			end

			if not parent or not other_branches_give_value(branch, mutations) then break end

			local uncertain, uncertain_scope = parent:IsFlowUncertainFromScope(scope)

			if not uncertain or not uncertain_scope then break end

			branch = uncertain_scope--[[# as LexicalScope]]
		end

		return removed
	end

	-- a, b = f() in one branch and a, b = g() in another are from the tuples of both, that a and b still tell apart
	-- after the branches are joined. Both are given the same union of them, which is how they are told to be siblings
	local merged_tuple_sources = setmetatable({}, {__mode = "v"})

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
		end

		return merged, index
	end

	-- whether nothing was written to the table or narrowed of it before that, it could be any value of its type
	local function was_as_declared(tbl--[[#: TTable]], order--[[#: number]])--[[#: boolean]]
		for _, bucket in pairs(tbl.mutator:Get() or {}) do
			for _, mut in ipairs(bucket) do
				if (not mut.initial or mut.narrowed) and (mut.order or 0) < order then return false end
			end
		end

		return true
	end

	-- Two values of a declared type are Equal, so a union has one of them. What was written to that one or narrowed of
	-- it before the variable was given the other is not so for the other, so it has to be one that could be any value of
	-- the type, or both. What is narrowed after that is narrowed of the variable, whichever of them it is
	local function add_value(union--[[#: TUnion]], value--[[#: TypeObject]], order--[[#: number]])
		for _, new in ipairs(value.Type == "union" and value:GetData() or {value}) do
			local contract = new.Type == "table" and new:GetContract()
			local distinct = false

			if contract then
				for _, old in ipairs(union:GetData()) do
					if old == new then
						distinct = false

						break
					end

					if
						old.Type == "table" and
						old:GetContract() == contract and
						not was_as_declared(old, order) and
						shared.Equal(old, new)
					then
						if was_as_declared(new--[[# as TTable]], order) then
							union:RemoveType(old)

							break
						end

						distinct = true
					end
				end
			end

			if distinct then union:AddDistinctType(new) else union:AddType(new) end
		end
	end

	function M.SolveMutations(mutations--[[#: List<|Mutation|>]], scope--[[#: LexicalScope]], obj--[[#: TUpvalue | TypeObject]])--[[#: TypeObject | nil]]
		local last = mutations[#mutations]

		-- common case early exit, if the last mutation was done in the same scope
		if last and last.scope == scope and not is_over(last) then
			local first = get_value(last)

			-- one value is what a union of it would simplify to, which is not made for every read
			if first.Type ~= "union" then return first end

			local union = (first--[[# as TUnion]]):ShallowCopy()

			if obj.Type == "upvalue" then union:SetUpvalue(obj) end

			-- what one assignment of several values gave is still a value of that tuple
			local source = (first--[[# as TUnion]]):GetTupleSourceUnion()

			if source then union:SetTupleSourceUnion(source.union, source.index) end

			return union
		end

		local mutations = remove_redundant_mutations(mutations, scope, obj)

		if not mutations then return end

		local first_mutation = mutations[1]--[[# as Mutation]]
		local first = get_value(first_mutation)

		if not mutations[2] and first.Type ~= "union" then return first end
		local union = first.Type == "union" and (first--[[# as TUnion]]):ShallowCopy() or Union({first})

		for i = 2, #mutations do
			local mut = mutations[i]--[[# as Mutation]]
			local value = get_value(mut)
			local narrowed = remove_refined(union, mutations, i, obj, scope)

			if
				obj.Type == "table" and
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

			add_value(union, value, mut.order or 0)
		end

		if obj.Type == "upvalue" then union:SetUpvalue(obj) end

		if first.Type == "number" and not first:IsLiteral() then remove_ranges_of_number(union) end

		local result = union:Simplify()

		if obj.Type == "upvalue" and result.Type == "union" then
			local source = #mutations == 1 and first.Type == "union" and first:GetTupleSourceUnion()

			if source then
				result:SetTupleSourceUnion(source.union, source.index)
			else
				local merged, index = merged_tuple_source(mutations)

				if merged and index then result:SetTupleSourceUnion(merged, index) end
			end
		end

		return result
	end

	-- whether what is read in the scope is what a condition narrowed it to, and not only what was assigned
	function M.IsNarrowed(mutations--[[#: List<|Mutation|>]], scope--[[#: LexicalScope]], obj--[[#: TUpvalue | TypeObject]])--[[#: boolean]]
		local last = mutations[#mutations]

		if last and last.scope == scope and not is_over(last) then return last.from_tracking == true end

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
		-- the write is what is left when the narrowing is removed
		(
			not entry.ends_with_function or
			previous.ends_with_function
		) and
		(
			previous.initial or
			not entry.scope:GetNearestLoopScope():IsLoopScope()
		)
end

local last_order = 0

local function next_order()--[[#: number]]
	last_order = last_order + 1
	return last_order
end

do -- upvalues
	local LinearMutator = {}
	LinearMutator.__index = LinearMutator
	--[[#type LinearMutator.@Name = "LinearMutator"]]
	--[[#type LinearMutator.@SelfArgument = {
		mutations = false | List<|Mutation|>,
		@MetaTable = LinearMutator,
	}]]

	function LinearMutator.New()
		return setmetatable({
			mutations = false,
		}, LinearMutator)
	end

	function LinearMutator:Track(entry--[[#: Mutation]])
		local mutations = self.mutations or {}
		self.mutations = mutations
		entry.scope = without_do_blocks(entry.scope)

		if replaces_previous(mutations[#mutations], entry) then table_remove(mutations) end

		if mutations[100] then remove_dead_narrowing(mutations, entry.scope) end

		if mutations[100] then fold_mutations(mutations, 1) end

		entry.order = next_order()
		table_insert(mutations, entry)
	end

	function LinearMutator:Resolve(scope--[[#: LexicalScope]], obj--[[#: TUpvalue]])--[[#: TypeObject | nil]]
		-- nothing was tracked yet
		if not self.mutations then return nil end

		return M.SolveMutations(self.mutations, scope, obj)
	end

	function LinearMutator:IsNarrowed(scope--[[#: LexicalScope]], obj--[[#: TUpvalue]])--[[#: boolean]]
		if not self.mutations then return false end

		return M.IsNarrowed(self.mutations, scope, obj)
	end

	function LinearMutator:HasMutations()
		return self.mutations ~= false
	end

	function LinearMutator:RemoveNarrowingOfFunction(scope--[[#: LexicalScope]])
		local mutations = self.mutations

		if not mutations then return end

		scope = without_do_blocks(scope)

		for i = #mutations, 1, -1 do
			local mut = mutations[i]--[[# as Mutation]]

			if mut.ends_with_function and mut.scope == scope then
				table_remove(mutations, i)
			end
		end
	end

	-- takes away what was written in the scopes
	function LinearMutator:RemoveScopes(is_removed--[[#: function=(LexicalScope)>(boolean)]])--[[#: nil]]
		local mutations = self.mutations

		if not mutations then return end

		for i = #mutations, 1, -1 do
			if is_removed((mutations[i]--[[# as Mutation]]).scope) then table_remove(mutations, i) end
		end

		if not mutations[1] then self.mutations = false end
	end

	function LinearMutator:Get()
		return self.mutations
	end

	M.Linear = LinearMutator.New
	--[[#type VariableMutator = LinearMutator.@SelfArgument]]
end

do -- table
	--[[#type MutatorSnapshot = false | {mutations = Map<|MutationKey, Bucket|>, list = List<|Bucket|>}]]
	local HashedMutator = {}
	HashedMutator.__index = HashedMutator
	--[[#type HashedMutator.@Name = "HashedMutator"]]
	--[[#type HashedMutator.@SelfArgument = {
		-- by what GetHashForMutationTracking gives of the key, both are false or neither is
		mutations = false | Map<|MutationKey, Bucket|>,
		mutations_list = false | List<|Bucket|>,
		@MetaTable = HashedMutator,
	}]]

	function HashedMutator.New()
		return setmetatable({
			mutations = false,
			mutations_list = false,
		}, HashedMutator)
	end

	function HashedMutator:InitBucket(hash--[[#: MutationKey]])--[[#: Bucket]]
		local mutations = self.mutations or {}
		self.mutations = mutations
		local bucket = mutations[hash]

		if not bucket then
			bucket = {}
			mutations[hash] = bucket
			local list = self.mutations_list or {}
			self.mutations_list = list
			table_insert(list, bucket)
		end

		return bucket
	end

	function HashedMutator:Track(entry--[[#: FieldMutation]])
		entry.scope = without_do_blocks(entry.scope)
		local limit = entry.limit
		local bucket = self:InitBucket(entry.hash)
		local mutations = bucket--[[# as List<|Mutation|>]]

		if replaces_previous(mutations[#mutations], entry) then table_remove(mutations) end

		if not entry.from_tracking then
			bucket.write_count = (bucket.write_count or 0) + 1
		end

		local invalidations = bucket.invalidations or 0

		if entry.invalidation then
			-- these only say that the earlier writes no longer apply, they are not counted as writes
			-- (but there is a limit, or a long function could pile them up)
			if invalidations >= limit then return end

			bucket.invalidations = invalidations + 1
		elseif #mutations - invalidations > limit then
			remove_dead_narrowing(mutations, entry.scope)

			if #mutations - invalidations > limit then fold_mutations(mutations, 1) end
		end

		table_insert(
			mutations,
			{
				scope = entry.scope,
				value = entry.value,
				from_tracking = entry.from_tracking,
				key = entry.key,
				invalidation = entry.invalidation,
				reach = entry.reach,
				order = next_order(),
			}
		)
	end

	function HashedMutator:Resolve(hash--[[#: MutationKey]], scope--[[#: LexicalScope]], obj--[[#: TypeObject]])--[[#: TypeObject | nil]]
		local bucket = self.mutations and self.mutations[hash]

		if not bucket then return nil end

		return M.SolveMutations(bucket, scope, obj)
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
	function HashedMutator:Snapshot()--[[#: MutatorSnapshot]]
		if not self.mutations then return false end

		local mutations, list = {}, {}

		for hash, bucket in pairs(self.mutations) do
			local copy = {}--[[# as Bucket]]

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

	function HashedMutator:Restore(snapshot--[[#: MutatorSnapshot]])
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

		local list = self.mutations_list

		if not list then return keys end

		for _, bucket in ipairs(list) do
			for _, mut in ipairs(bucket) do
				if not mut.from_tracking and not mut.initial then
					table_insert(keys, mut.key--[[# as TypeObject]])

					break
				end
			end
		end

		return keys
	end

	-- how many times the key was written to, or was made not to be known what it is
	function HashedMutator:GetWriteCount(hash--[[#: MutationKey]])--[[#: number]]
		local bucket = self.mutations and self.mutations[hash]
		return bucket and bucket.write_count or 0
	end

	function HashedMutator:Get()
		return self.mutations
	end

	-- the key has the value from the start, what was written to it before is not, like on a copy of a table whose field
	-- is narrowed
	function HashedMutator:Restart(hash--[[#: MutationKey]], entry--[[#: Mutation]])
		local mutations = self.mutations or {}
		local list = self.mutations_list or {}
		self.mutations, self.mutations_list = mutations, list
		entry.order = next_order()
		local bucket = {entry}
		local previous = mutations[hash]

		if previous then
			for i, other in ipairs(list) do
				if other == previous then list[i] = bucket end
			end
		else
			table_insert(list, bucket)
		end

		mutations[hash] = bucket
	end

	-- takes away what was written in the scopes, and the keys that are variables or objects which were only read, as
	-- what the table has for them is found again when it is read
	function HashedMutator:RemoveScopes(is_removed--[[#: function=(LexicalScope)>(boolean)]])--[[#: nil]]
		local mutations = self.mutations

		if not mutations then return end

		local list = {}--[[# as List<|Bucket|>]]
		local kept = {}--[[# as Map<|MutationKey, Bucket|>]]

		for hash, bucket in pairs(mutations) do
			local first = bucket[1]
			local copy = {write_count = bucket.write_count}--[[# as Bucket]]

			for _, mut in ipairs(bucket) do
				if not is_removed(mut.scope) then table_insert(copy, mut) end
			end

			local next = copy[1]

			if next and not (type(hash) == "table" and next.initial and not copy[2]) then
				if first and first.initial and not next.initial then
					-- what it has from the start is so for the ones that are left
					first.scope = assert(next.scope:GetRoot())
					table_insert(copy, 1, first)
				end

				copy.invalidations = bucket.invalidations
				kept[hash] = copy
				table_insert(list, copy)
			end
		end

		self.mutations = list[1] and kept or false
		self.mutations_list = list[1] and list or false
	end

	function HashedMutator:GetList()
		return self.mutations_list
	end

	-- a copy of a table is another table, what is written to it is not written to the table it is a copy of. A table
	-- that is the same table seen another way, a lens, has the mutator of it instead
	function HashedMutator:CopyFrom(other--[[#: HashedMutator.@SelfArgument]])
		self:Clear()

		if not other.mutations then return end

		local mutations = {}--[[# as Map<|MutationKey, Bucket|>]]
		local list = {}--[[# as List<|Bucket|>]]

		for hash, bucket in pairs(other.mutations) do
			local copy = {invalidations = bucket.invalidations}--[[# as Bucket]]

			for i = 1, #bucket do
				copy[i] = bucket[i]
			end

			mutations[hash] = copy
			table_insert(list, copy)
		end

		self.mutations, self.mutations_list = mutations, list
	end

	M.Hashed = HashedMutator.New
	--[[#type TableMutator = HashedMutator.@SelfArgument]]
end

return M
