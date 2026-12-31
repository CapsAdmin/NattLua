--[[#local type { TypeObject } = import("~/nattlua/types/type_object.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--[[#local type { TFunction } = import("~/nattlua/types/function.lua")]]
--[[#local type { Node, NodeKind } = import("~/nattlua/parser/node.lua")]]
--[[#local type { Analyzer, MutatorSnapshot, IfExecution, MutationKey } = import("~/nattlua/analyzer/forward.lua")]]
local ipairs = ipairs
local pairs = _G.pairs
local error = error
local tostring = tostring
local assert = assert
local setmetatable = setmetatable
local Union = require("nattlua.types.union").Union
local table_insert = table.insert
local table = _G.table
local type = _G.type
local class = require("nattlua.other.class")
local Upvalue = require("nattlua.analyzer.base.upvalue").New
local shared = require("nattlua.types.shared")
local META = class.CreateTemplate("lexical_scope")
--[[#type META.@Name = "LexicalScope"]]
-- with the write_count of what it is of where the branch is entered
--[[#local type BranchVariables = Map<|TUpvalue, {value = TypeObject, write_count = number}|>]]
-- by the table and what GetHashForMutationTracking gives of the key
--[[#local type BranchFields = Map<|TypeObject, Map<|MutationKey, {value = TypeObject, write_count = number}|>|>]]
--[[#type IfExecution = {else_variables = false | BranchVariables, else_fields = false | BranchFields}]]
--[[#type META.BranchVariables = BranchVariables]]
--[[#type META.BranchFields = BranchFields]]
--[[#type META.@SelfArgument = {
	-- the function that it is the scope of a call of
	obj = false | nil | TFunction,
	CachedLoopScope = false | self,
	CachedFunctionScope = false | self,
	CachedConditionalScope = false | self,
	upvalue_position = number,
	uncertain_function_return = boolean,
	loop_iteration = false | number,
	returns = false | List<|{node = Node, types = List<|TypeObject|>}|>,
	statement = false | Node,
	node = false | Node,
	analyzer = false | Analyzer,
	missing_return = boolean,
	-- the scopes that threw an error out of this function
	lua_silent_error = false | List<|self|>,
	-- that an error can be thrown out of this function, by it or by one it calls. It is only what pcall gives that
	-- depends on it, lua_silent_error is what says that code is not reached
	can_throw = boolean,
	certain_return = boolean,
	-- the loop that a break in this scope, or in one that always runs it, left
	broke_out_of = false | self,
	-- the same for a goto, the scope of the statements that it can jump over
	jumped_out_of = false | self,
	-- the loop that a continue in this scope, or a goto that goes back up, or one in a scope that always runs it, starts
	-- the next time around of
	goes_around = false | self,
	-- that a return, an error or a loop that never ends in this scope, or in one that always runs it, left the function
	left_function = boolean,
	-- that what comes after it in the scope is not run: a return, a break, a continue or an error in it, or in a scope
	-- that always runs it
	ended = boolean,
	-- the tables that the methods that are running were called on, and what their mutators had before
	receivers = List<|{tbl = TypeObject, snapshot = MutatorSnapshot}|>,
	-- it and the scopes around it, going up, and how many they are
	ParentList = List<|self|>,
	depth = number,
	-- a scope is made after its parents and the scope it is called from
	created_at = number,
	-- the scope that the function of this scope was called from, see IsUncertainFromScope
	CallerScope = false | self,
	-- GetNextFlowScope, false when there is none and nil before it is asked for
	next_flow_scope = nil | false | self,
	-- the same for the scopes of one time an if is run, see IsSameIfExecution, with what the else says when it is not
	-- written, false when there is no way past the if without a branch
	IfExecution = false | IfExecution,
	-- the scope a function that is not called is analyzed in, at the end (CrawlFunctionWithoutOrigin)
	UncalledFunctionScope = boolean,
	-- a function scope of a call that its function is analyzed for, which what is known where it is called holds in
	AnalyzedPerCall = boolean,
	-- a loop scope that is analyzed once for any number of times it is run
	AnyNumberOfTimes = boolean,
	-- a loop scope of the statements that a goto goes back up in, which a break or a continue in it is not of
	GotoLoop = boolean,
	-- where the variables of the time around a loop that is analyzed start, see scopes.StartNextPass
	pass_position = number,
	-- which time around it is analyzed for, see Reach in mutator.lua
	pass = number,
	Root = false | self,
	throws = boolean,
	upvalues = {
		runtime = {list = List<|TUpvalue|>, map = Map<|string, TUpvalue|>},
		typesystem = {list = List<|TUpvalue|>, map = Map<|string, TUpvalue|>},
	},
}]]
--[[#type META.LexicalScope = META.@SelfArgument]]
-- what is narrowed after an if until the function is done, see narrowing.lua
--[[#type META.LexicalScope.persistent_narrowing = nil | List<|{obj = TUpvalue, scope = META.LexicalScope}|>]]
--[[#local type { LexicalScope } = import("~/nattlua/analyzer/forward.lua")]]
--[[#type LexicalScope = META.LexicalScope]]

do
	function META:IsUncertain()--[[#: boolean]]
		return self:IsTruthy() and self:IsFalsy()
	end

	function META:IsCertain()--[[#: boolean]]
		return not self:IsUncertain()
	end

	function META:IsCertainlyFalse()--[[#: boolean]]
		return self:IsFalsy() and not self:IsTruthy()
	end

	function META:IsCertainlyTrue()--[[#: boolean]]
		return self:IsTruthy() and not self:IsFalsy()
	end

	META:IsSet("Falsy", false--[[# as boolean]])
	META:IsSet("Truthy", false--[[# as boolean]])
end

META:IsSet("ConditionalScope", false--[[# as boolean]])
META:GetSet("Parent", false--[[# as false | META.LexicalScope]])
META:GetSet("Children", {}--[[# as List<|META.LexicalScope|>]])

-- what comes after in this scope is not run, and in the scopes around it up to until that always run it
function META:End(until_scope--[[#: META.LexicalScope]])
	for _, scope in ipairs(self.ParentList) do
		if scope == until_scope then break end

		scope.ended = true

		if scope:IsUncertain() then break end
	end
end

function META:Contains(scope--[[#: META.LexicalScope]])
	return scope.ParentList[scope.depth - self.depth + 1] == self
end

-- The scopes that are run for this one to run are the parents of it up to the function it is in, and then the ones of
-- the place the function was called from, as the parents of a function scope are where the function was made.
-- This is the scope that the function this scope is in was called from, the next of them
-- The parents of a scope and their CallerScope (set when a function scope is made) do not change, so it is found once.
function META:GetNextFlowScope()--[[#: false | META.LexicalScope]]
	local known = self.next_flow_scope

	if known ~= nil then return known end

	local next = false--[[# as false | META.LexicalScope]]

	for _, scope in ipairs(self.ParentList) do
		if scope.CallerScope then
			next = scope.CallerScope

			break
		end
	end

	self.next_flow_scope = next
	return next
end

-- like Contains, but through the calls of functions, see GetNextFlowScope. The ones further up are older, so it is not
-- one of them when it is newer than where the walk has come to
function META:FlowContains(scope--[[#: META.LexicalScope]])--[[#: boolean]]
	local current = scope--[[# as false | META.LexicalScope]]

	while current and current.created_at >= self.created_at do
		if self:Contains(current) then return true end

		current = current:GetNextFlowScope()
	end

	return false
end

function META:GetRoot()
	return self.Root
end

function META:FindUpvalue(key--[[#: string | TypeObject]], env--[[#: "runtime" | "typesystem"]])--[[#: TUpvalue | nil]]
	if type(key) == "table" and key.Type == "string" and key:IsLiteral() then
		key = key:GetData()
	end

	for i, scope in ipairs(self.ParentList) do
		local upvalue = scope.upvalues[env].map[key]

		local previous = self.ParentList[i - 1]
		local upvalue_position = previous and previous.upvalue_position

		-- a local of an earlier time around the loop, which only what was made then has
		if
			upvalue and
			upvalue:GetPosition() < scope.pass_position and
			(
				not upvalue_position or
				upvalue_position >= scope.pass_position
			)
		then
			upvalue = nil
		end

		if upvalue then
			if upvalue_position then
				if upvalue:GetPosition() >= upvalue_position then
					local upvalue = upvalue:GetShadow()

					for _ = 1, 30 do
						if not upvalue then break end

						if upvalue:GetPosition() <= upvalue_position then return upvalue end

						upvalue = upvalue:GetShadow()
					end
				end
			end

			return upvalue
		end
	end
end

local pos = 0

function META:CreateUpvalue(key--[[#: string]], obj--[[#: TypeObject]], env--[[#: "runtime" | "typesystem"]])--[[#: TUpvalue]]
	local shadow

	if env == "runtime" and key ~= "..." then
		shadow = self.upvalues[env].map[key]
	end

	local upvalue = Upvalue(obj, key, self)
	upvalue:SetShadow(shadow or false)
	table_insert(self.upvalues[env].list, upvalue)
	self.upvalues[env].map[key] = upvalue
	upvalue:SetPosition(pos)
	pos = pos + 1
	return upvalue
end

-- the locals of the other scope are found from this one too
function META:AdoptUpvalues(scope--[[#: META.LexicalScope]])
	for _, env in ipairs({"runtime", "typesystem"}) do
		for name, upvalue in pairs(scope.upvalues[env].map) do
			self.upvalues[env].map[name] = upvalue
		end
	end
end

function META:GetUpvalues(type--[[#: "runtime" | "typesystem"]])
	return self.upvalues[type].list
end

-- what the condition of the branch says the variables and the fields of tables are in it, see ApplyBranch, false when
-- it says that the branch can't be run
META:GetSet("RefinedVariables", false--[[# as false | BranchVariables]])
META:GetSet("RefinedFields", false--[[# as false | BranchFields]])

function META:GetRefinedUpvalue(upvalue--[[#: TUpvalue]])--[[#: false | TypeObject]]
	local variables = self:GetRefinedVariables()
	local refined = variables and variables[upvalue]
	return refined and refined.value or false
end

function META:GetRefinedField(tbl--[[#: TypeObject]], hash--[[#: MutationKey]])--[[#: false | TypeObject]]
	local tables = self:GetRefinedFields()
	local fields = tables and tables[tbl]
	local refined = fields and fields[hash]
	return refined and refined.value or false
end

-- that the branch is run whenever the variables and the fields are what the condition says they are in it, and not only
-- when something else is so too
META:IsSet("RunByRefined", false--[[# as boolean]])

local function is_same_refined(
	a--[[#: nil | {value = TypeObject, write_count = number}]],
	b--[[#: {value = TypeObject, write_count = number}]]
)--[[#: boolean]]
	return a ~= nil and a.write_count == b.write_count and shared.Equal(a.value, b.value)
end

-- what the condition of this branch says is enough for the other one to have been run, like two ifs of the same
-- variables that are not given other values between them
function META:RefinesSameAs(scope--[[#: META.LexicalScope]])--[[#: boolean]]
	if not scope:IsRunByRefined() then return false end

	local variables, other_variables = self:GetRefinedVariables(), scope:GetRefinedVariables()
	local tables, other_tables = self:GetRefinedFields(), scope:GetRefinedFields()

	if not variables or not other_variables or not tables or not other_tables then
		return false
	end

	for upvalue, refined in pairs(other_variables) do
		if not is_same_refined(variables[upvalue], refined) then return false end
	end

	for tbl, other_fields in pairs(other_tables) do
		local fields = tables[tbl]

		if not fields then return false end

		for hash, refined in pairs(other_fields) do
			if not is_same_refined(fields[hash], refined) then return false end
		end
	end

	return true
end

META:GetSet("PreviousConditionalSibling", false--[[# as false | META.LexicalScope]])
META:GetSet("NextConditionalSibling", false--[[# as false | META.LexicalScope]])
META:IsSet("ElseConditionalScope", false--[[# as boolean]])
META:IsSet("LoopScope", false--[[# as boolean]])
-- the scope that the condition of an elseif is looked at in, it is not one of the branches that the if goes to
META:IsSet("ConditionScope", false--[[# as boolean]])

function META:SetStatement(statement--[[#: Node]])
	self.statement = statement
end

function META:SetLoopIteration(i--[[#: number | nil]])
	self.loop_iteration = i or false
end

function META:FindLoopIteration()
	return self:GetNearestLoopScope().loop_iteration
end

function META:GetStatementType()--[[#: false | NodeKind]]
	return self.statement and self.statement.Type
end

function META.BelongsToIfStatement(a--[[#: META.LexicalScope]], b--[[#: META.LexicalScope]])
	if not a.statement or not b.statement then return false end

	local yes = a:GetStatementType() == "statement_if" and
		b:GetStatementType() == "statement_if" and
		a.statement == b.statement

	if yes then
		local a_iteration = a:FindLoopIteration()
		local b_iteration = b:FindLoopIteration()
		return a_iteration == b_iteration
	end

	return yes
end

-- Whether the scopes are of the same time an if is run, its branches and the conditions of its elseifs. The same if in
-- another iteration of a loop, or in another call of the function it is in, is run again. BelongsToIfStatement is
-- the same if statement
function META.IsSameIfExecution(a--[[#: META.LexicalScope]], b--[[#: META.LexicalScope]])
	return a.IfExecution ~= false and a.IfExecution == b.IfExecution
end

-- the branch that the scope is in, false when it is not in one. What a function does in a branch is done where it is
-- called, which might not be there
function META:FindFirstConditionalScope()--[[#: false | META.LexicalScope]]
	if self.CachedConditionalScope then return self.CachedConditionalScope end

	for _, scope in ipairs(self.ParentList) do
		if scope.returns then break end

		if scope:IsConditionalScope() then
			self.CachedConditionalScope = scope
			return scope
		end
	end

	return false
end

do
	-- the analyzer tells what the node was last analyzed as, which is the function that is called
	function META:MakeFunctionScope(node--[[#: Node]], analyzer--[[#: Analyzer]])
		self.returns = {}
		self.node = node
		self.analyzer = analyzer
	end

	-- what the node of the function scope was last analyzed as, see node_results.GetLastAssociatedType. That file is
	-- not required here, what it imports imports this file
	function META:GetAnalyzedFunction()--[[#: TypeObject | TUpvalue | nil]]
		if not self.node then return nil end

		local types = assert(self.analyzer).node_types[self.node]

		if not types or types.Type then return types end

		return types[#types]
	end

	function META:IsFunctionScope()
		return self.returns ~= false
	end

	function META:CollectOutputSignatures(node--[[#: Node]], types--[[#: List<|TypeObject|>]])
		table.insert(self:GetNearestFunctionScope():GetOutputSignature(), {node = node, types = types})
	end

	function META:DidCertainReturn()
		return self.certain_return ~= false
	end

	function META:ClearCertainReturn()
		self.certain_return = false
	end

	-- a return is certain for the scopes around it that always run it. The scopes outside of one that
	-- might not run it are not ended by it
	function META:CertainReturn()
		for _, scope in ipairs(self.ParentList) do
			scope.certain_return = true

			if scope.returns or scope:IsUncertain() then break end
		end
	end

	function META:UncertainReturn()
		self:GetNearestFunctionScope().uncertain_function_return = true
	end

	function META:DidUncertainReturn()
		return self:GetNearestFunctionScope().uncertain_function_return == true
	end

	function META:GetNearestFunctionScope()--[[#: META.LexicalScope]]
		-- it is made a function scope after it is made, and what was found before that is another scope
		if self.returns then return self end

		if self.CachedFunctionScope then return self.CachedFunctionScope end

		for _, scope in ipairs(self.ParentList) do
			if scope.returns then
				self.CachedFunctionScope = scope
				return scope
			end
		end

		self.CachedFunctionScope = self
		return self
	end

	function META:GetNearestLoopScope()--[[#: META.LexicalScope]]
		if self.CachedLoopScope then return self.CachedLoopScope end

		for _, scope in ipairs(self.ParentList) do
			if scope.LoopScope then
				self.CachedLoopScope = scope
				return scope
			end
		end

		self.CachedLoopScope = self
		return self
	end

	-- the loop that a break leaves
	function META:GetNearestBreakScope()--[[#: META.LexicalScope]]
		local scope = self:GetNearestLoopScope()

		while scope.GotoLoop do
			scope = assert(scope:GetParent()):GetNearestLoopScope()
		end

		return scope
	end

	-- what each return of the function scope gives
	function META:GetOutputSignature()
		return assert(self.returns)
	end

	function META:ClearCertainOutputSignatures()
		self.returns = {}
	end

	function META:IsCertainFromScope(from--[[#: META.LexicalScope]])
		return not self:IsUncertainFromScope(from)
	end

	function META:IsUncertainFromScope(from--[[#: META.LexicalScope]])
		if from == self then return false end

		if self:BelongsToIfStatement(from) then return true end

		if self:Contains(from) then return false end

		for _, scope in ipairs(self.ParentList) do
			if scope == from then break end

			if scope:IsFunctionScope() then
				local func = scope:GetAnalyzedFunction()

				if func and func.Type == "function" and not scope:Contains(from) then
					return not func:IsCalled()
				end
			end

			if scope:IsTruthy() and scope:IsFalsy() then
				if scope:Contains(from) then return false end

				return true, scope
			end
		end

		return false
	end

	function META:IsFlowCertainFromScope(from--[[#: META.LexicalScope]])
		return not self:IsFlowUncertainFromScope(from)
	end

	-- Like IsUncertainFromScope, but for what a value is when it is read in from. What is done in a function is
	-- done where the function is called, which can be in an if, and the parents of a function scope are where the
	-- function was made. See GetNextFlowScope
	function META:IsFlowUncertainFromScope(from--[[#: META.LexicalScope]])
		if from == self then return false end

		if self:IsSameIfExecution(from) then return true end

		if self:FlowContains(from) then return false end

		for _, scope in ipairs(self.ParentList) do
			if scope == from then break end

			local func = scope:GetAnalyzedFunction()

			if func and func.Type ~= "function" then func = false end

			if (func or scope.CallerScope) and not scope:FlowContains(from) then
				-- the scope of a call, it is as certain as the call. A function that is not called is analyzed at the
				-- end (UncalledFunctionScope), what it does might not happen
				if scope.CallerScope then
					if scope.CallerScope.UncalledFunctionScope then return true end

					return scope.CallerScope:IsFlowUncertainFromScope(from)
				end

				-- the function the node was made into last, which might not be the one of this scope
				if func and not func:IsCalled() then return true end

				return false
			end

			if scope:IsTruthy() and scope:IsFalsy() then
				if scope:FlowContains(from) then return false end

				return true, scope
			end
		end

		return false
	end
end

function META:__tostring()
	local x = #self.ParentList
	local y = 1

	local parent = self:GetParent()

	if parent then
		for i, v in ipairs(parent:GetChildren()) do
			if v == self then
				y = i

				break
			end
		end
	end

	local s = "scope[" .. x .. "," .. y .. "]" .. "[" .. (
			self:IsUncertain() and
			"uncertain" or
			"certain"
		) .. "]"

	if self.node then s = s .. tostring(self.node) end

	return s
end

function META:DumpScope()
	local s = {}

	for i, v in ipairs(self.upvalues.runtime.list) do
		table.insert(s, "local " .. tostring(v:GetKey()) .. " = " .. tostring(v:GetValue()))
	end

	for i, v in ipairs(self.upvalues.typesystem.list) do
		table.insert(s, "local type " .. tostring(v:GetKey()) .. " = " .. tostring(v:GetValue()))
	end

	for i, v in ipairs(self:GetChildren()) do
		table.insert(s, "do\n" .. v:DumpScope() .. "\nend\n")
	end

	return table.concat(s, "\n")
end

function META:FindUnusedUpvalues(unused--[[#: List<|TUpvalue|> | nil]])--[[#: List<|TUpvalue|>]]
	-- the ones of the typesystem are not emitted, so they do not matter
	unused = unused or {}

	for _, upvalue in ipairs(self.upvalues.runtime.list) do
		if
			upvalue.RuntimeUseCount == 0 and
			upvalue:GetUseCount() == 0 and
			upvalue:GetKey() ~= "..."
		then
			table.insert(unused, upvalue)
		end
	end

	for _, child in ipairs(self:GetChildren()) do
		child:FindUnusedUpvalues(unused)
	end

	return unused
end

function META:GetAllVisibleUpvalues()
	local upvalues--[[#: Map<|string, TUpvalue|>]] = {}

	for _, scope in ipairs(self.ParentList) do
		for _, upvalue in ipairs(scope.upvalues.runtime.list) do
			if not upvalues[upvalue:GetKey()] then
				upvalues[upvalue:GetKey()] = upvalue
			end
		end

		for _, upvalue in ipairs(scope.upvalues.typesystem.list) do
			if not upvalues[upvalue:GetKey()] then
				upvalues[upvalue:GetKey()] = upvalue
			end
		end
	end

	return upvalues
end

function META.New(parent--[[#: META.LexicalScope | nil]], upvalue_position--[[#: number | nil]], obj--[[#: TFunction | nil]])--[[#: META.LexicalScope]]
	local scope = META.NewObject{
		obj = obj,
		CachedLoopScope = false,
		CachedFunctionScope = false,
		CachedConditionalScope = false,
		Children = {},
		upvalue_position = upvalue_position or pos,
		uncertain_function_return = false,
		loop_iteration = false,
		returns = false,
		statement = false,
		node = false,
		analyzer = false,
		missing_return = false,
		lua_silent_error = false,
		can_throw = false,
		certain_return = false,
		broke_out_of = false,
		jumped_out_of = false,
		goes_around = false,
		left_function = false,
		ended = false,
		receivers = {},
		ParentList = {},
		depth = 1,
		created_at = pos,
		CallerScope = false,
		IfExecution = false,
		UncalledFunctionScope = false,
		AnalyzedPerCall = false,
		AnyNumberOfTimes = false,
		GotoLoop = false,
		pass_position = 0,
		pass = 0,
		Root = false,
		throws = false,
		ElseConditionalScope = false,
		ConditionalScope = false,
		Truthy = false,
		Falsy = false,
		Parent = parent or false,
		LoopScope = false,
		ConditionScope = false,
		NextConditionalSibling = false,
		PreviousConditionalSibling = false,
		upvalues = {
			runtime = {
				list = {},
				map = {},
			},
			typesystem = {
				list = {},
				map = {},
			},
		},
	}
	pos = pos + 1
	scope.ParentList[1] = scope

	if parent then
		for i, around in ipairs(parent.ParentList) do
			scope.ParentList[i + 1] = around
		end

		scope.depth = parent.depth + 1
		scope.Root = parent.Root
		table_insert(parent:GetChildren(), scope)
	else
		scope.Root = scope
	end

	return scope
end

return META
