--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
-- Compares what the refinements of refinement.lua say of the paths in the conditions of ifs with what the narrowing
-- of the analyzer gives, when the config asks for it (refinement_shadow). The refinements are worked out from what
-- the paths were before the if, the analyzer is read where it applied its narrowing: at the start of each branch,
-- and after the if when a branch returned. Reads do not record anything, so the analysis is the same with it.
local ipairs = _G.ipairs
local pairs = _G.pairs
local next = _G.next
local tostring = _G.tostring
local table_insert = _G.table.insert
local table_remove = _G.table.remove
local refinement = require("nattlua.analyzer.refinement")
local shared = require("nattlua.types.shared")
local ConstString = require("nattlua.types.string").ConstString
local Union = require("nattlua.types.union").Union
local META = {}
META.__index = META
--[[#type META.@Name = "RefinementShadow"]]
-- a branch of an if, and the else that is not written when it has none (implicit)
--[[#local type Branch = {
	env = Map<|any, TypeObject|>,
	modeled = boolean,
	implicit = nil | true,
	analyzed = nil | true,
	returned = nil | boolean,
	assigned = nil | Map<|string, true|>,
}]]
-- an if that is being analyzed, what its conditions say is worked out when it starts
--[[#local type IfState = {
	statement = Nodes["statement_if"],
	paths = List<|any|>,
	ctx = any,
	branches = List<|Branch|>,
}]]
--[[#local type Counts = Map<|string, Map<|string, number|>|>]]
--[[#type META.@SelfArgument = {
	diffs = List<|any|>,
	all = false | List<|any|>,
	stack = List<|IfState|>,
	counts = {modeled = Counts, unmodeled = Counts},
	@MetaTable = META,
}]]

-- what the variable is to the analyzer where it is read
local function read_variable(upvalue--[[#: any]], scope--[[#: any]])--[[#: TypeObject | nil]]
	upvalue.mutator:Init()
	return upvalue.mutator:Resolve(scope, upvalue) or upvalue:GetValue() or nil
end

-- what a field of a table is to the analyzer where it is read, as the index operator finds it without what it records
local read_field

function read_field(analyzer--[[#: any]], tbl--[[#: any]], key--[[#: TypeObject]], scope--[[#: any]])--[[#: TypeObject | nil]]
	local tracked = analyzer.narrowing_store:GetTrackedTableWithKey(tbl, key)

	if tracked then return tracked end

	local val = tbl:GetMutatedValue(key, scope)

	if val then return val end

	val = tbl:Get(key)

	if val then return val end

	local contract = tbl:GetContract()

	if contract and contract.Type == "table" then
		val = contract:Get(key)

		if val then return val end
	end

	-- a key the table does not have is looked up in the __index of its metatable, like a method
	local meta = tbl:GetMetaTable()
	local index = meta and meta:Get(ConstString("__index"))

	if index and index.Type == "table" and index ~= tbl then
		return read_field(analyzer, index, key, scope)
	end

	return nil
end

local function context_at(analyzer--[[#: any]], scope--[[#: any]])
	local variables = {}
	local fields = {}
	return {
		variable = function(upvalue)
			local val = variables[upvalue]

			if val == nil then
				val = read_variable(upvalue, scope) or false
				variables[upvalue] = val
			end

			return val or nil
		end,
		field = function(tbl, key)
			local by_key = fields[tbl]

			if not by_key then
				by_key = {}
				fields[tbl] = by_key
			end

			local hash = key:GetHashForMutationTracking()
			local val = by_key[hash]

			if val == nil then
				val = read_field(analyzer, tbl, key, scope) or false
				by_key[hash] = val
			end

			return val or nil
		end,
		modeled = true,
	}
end

local function relation(old--[[#: TypeObject | nil]], new--[[#: TypeObject | nil]])--[[#: string]]
	if not old or not new then return "unknown" end

	local new_in_old = shared.IsSubsetOf(new, old)
	local old_in_new = shared.IsSubsetOf(old, new)

	if new_in_old and old_in_new then return "same" end

	if new_in_old then return "new narrower" end

	if old_in_new then return "old narrower" end

	return "different"
end

function META.New()
	return setmetatable(
		{
			diffs = {},
			-- every comparison, also the ones that are the same, when it is set (for tests)
			all = false--[[# as false | List<|any|>]],
			stack = {},
			-- kind -> relation -> count, for the conditions that are modeled and the ones that are not
			counts = {modeled = {}, unmodeled = {}},
		},
		META
	)
end

-- the names of the variables that are assigned in the statements, not in the functions in them
local function collect_assigned(statements--[[#: any]], out--[[#: Map<|string, true|>]])
	for _, statement in ipairs(statements) do
		if statement.Type == "statement_assignment" then
			for _, left in ipairs(statement.left) do
				local root = left

				while root.left and root.Type ~= "expression_value" do
					root = root.left
				end

				if root.Type == "expression_value" then out[root.value:GetValueString()] = true end
			end
		end

		local nested = statement.statements

		if nested then
			if nested[1] and not nested[1].Type then
				for _, block in ipairs(nested) do
					collect_assigned(block, out)
				end
			else
				collect_assigned(nested, out)
			end
		end
	end
end

function META:BeginIf(analyzer--[[#: any]], statement--[[#: Nodes["statement_if"] ]])
	local scope = analyzer:GetScope()
	local paths, seen = {}, {}

	for _, exp in ipairs(statement.expressions) do
		refinement.CollectPaths(analyzer, exp, paths, seen)
	end

	local ctx = context_at(analyzer, scope)
	local branches = {}
	local env = {}
	local else_modeled = true

	for i, exp in ipairs(statement.expressions) do
		ctx.modeled = true
		local when_true, when_false = refinement.Refine(analyzer, ctx, exp, env)
		branches[i] = {env = when_true, modeled = ctx.modeled and else_modeled}
		else_modeled = else_modeled and ctx.modeled
		env = when_false
	end

	branches[#statement.expressions + 1] = {env = env, modeled = else_modeled, implicit = true}
	table_insert(
		self.stack,
		{
			statement = statement,
			paths = paths,
			ctx = ctx,
			branches = branches,
			assigned = {},
		}
	)
end

function META:GetState(statement--[[#: Nodes["statement_if"] ]])
	for i = #self.stack, 1, -1 do
		local state = self.stack[i]

		if state.statement == statement then return state, i end
	end
end

local function branch_index(statement--[[#: Nodes["statement_if"] ]], block--[[#: any]])--[[#: number]]
	for i, statements in ipairs(statement.statements) do
		if statements == block.statements then return i end
	end

	return #statement.expressions + 1
end

function META:Compare(analyzer--[[#: any]], state--[[#: any]], kind--[[#: string]], env--[[#: any]], modeled--[[#: boolean]], node--[[#: Node]], skip--[[#: nil | Map<|string, true|>]])
	local old_ctx = context_at(analyzer, analyzer:GetScope())
	local counts = modeled and self.counts.modeled or self.counts.unmodeled
	counts[kind] = counts[kind] or {}

	for _, path in ipairs(state.paths) do
		local root = path

		while root.parent do
			root = root.parent
		end

		if not (skip and skip[root.name]) then
			local new = refinement.TypeOf(state.ctx, env, path)
			local old = refinement.TypeOf(old_ctx, {}, path)
			local rel = relation(old, new)
			counts[kind][rel] = (counts[kind][rel] or 0) + 1

			if rel ~= "same" or self.all then
				local entry = {
					kind = kind,
					modeled = modeled,
					relation = rel,
					path = path.name,
					old = old and tostring(old) or "?",
					new = new and tostring(new) or "?",
					node = node,
				}

				if rel ~= "same" then table_insert(self.diffs, entry) end

				if self.all then table_insert(self.all, entry) end
			end
		end
	end
end

-- the branch is entered and the analyzer has applied what the conditions say in it
function META:CompareBranch(analyzer--[[#: any]], statement--[[#: Nodes["statement_if"] ]], block--[[#: any]])
	local state = self:GetState(statement)

	if not state then return end

	local i = branch_index(statement, block)
	local branch = assert(state.branches[i])
	local kind = branch.implicit and "else" or i == 1 and "then" or "elseif"
	self:Compare(analyzer, state, kind, branch.env, branch.modeled, statement.expressions[i] or statement, nil)
end

function META:EndBranch(statement--[[#: Nodes["statement_if"] ]], block--[[#: any]], scope--[[#: any]])
	local state = self:GetState(statement)

	if not state then return end

	local branch = assert(state.branches[branch_index(statement, block)])
	branch.analyzed = true
	branch.returned = scope.left_by_return
	branch.assigned = {}
	collect_assigned(block.statements, branch.assigned)
end

-- after the if, where what the branches that returned did not say holds
function META:AfterIf(analyzer--[[#: any]], statement--[[#: Nodes["statement_if"] ]])
	local state, index = self:GetState(statement)

	if not state then return end

	for i = #self.stack, index, -1 do
		table_remove(self.stack, i)
	end

	local returned = false
	local through = {}
	local skip = {}
	local modeled = true

	for _, branch in ipairs(state.branches) do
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

	if not returned or not through[1] then return end

	local env = through[1].env

	for i = 2, #through do
		local joined = {}

		for _, refinement_map in ipairs({env, through[i].env}) do
			for path in pairs(refinement_map) do
				if not joined[path] then
					local a = refinement.TypeOf(state.ctx, env, path)
					local b = refinement.TypeOf(state.ctx, through[i].env, path)

					if a and b then
						joined[path] = Union({a, b}):Simplify()
					end
				end
			end
		end

		env = joined
	end

	self:Compare(analyzer, state, "after", env, modeled, statement, skip)
end

-- the number of comparisons of each kind and how they compare, and the ones that differ
function META:Print(write--[[#: function=(string)>()]], max--[[#: number]], filter--[[#: nil | string]])
	for _, which in ipairs({"modeled", "unmodeled"}) do
		write(which .. " conditions:\n")

		for _, kind in ipairs({"then", "elseif", "else", "after"}) do
			local counts = self.counts[which][kind]

			if counts and next(counts) then
				local line = "  " .. kind .. ":"

				for _, rel in ipairs({"same", "new narrower", "old narrower", "different", "unknown"}) do
					if counts[rel] then line = line .. " " .. rel .. "=" .. counts[rel] end
				end

				write(line .. "\n")
			end
		end
	end

	local shown = 0

	for _, diff in ipairs(self.diffs) do
		if shown >= max then break end

		local node = diff.node
		local where = node.Code:GetName() .. ":" .. node.Code:SubPosToLineChar(node.code_start, node.code_stop).line_start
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
