local ipairs = ipairs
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
-- scopes refer to each other, which a type declared here can't, so those are any
--[[#type META.@Name = "LexicalScope"]]
--[[#type META.@SelfArgument = {
	obj = any,
	CachedLoopScope = any,
	CachedFunctionScope = any,
	CachedConditionalScope = any,
	upvalue_position = number,
	uncertain_function_return = boolean,
	TrackedObjects = List<|any|>,
	persistent_narrowing = nil | List<|any|>,
	loop_iteration = any,
	returns = false | List<|{node = any, types = any}|>,
	statement = any,
	node = any,
	scope_helper = any,
	missing_return = boolean,
	missing_types = boolean,
	lua_silent_error = boolean,
	certain_return = boolean,
	-- the loop that a break in this scope, or in one that always runs it, left
	broke_out_of = any,
	-- that a return in this scope, or in one that always runs it, left the function
	left_by_return = boolean,
	-- that what comes after it in the scope is not run: a return, a break, a continue or an error in it, or in a scope
	-- that always runs it
	ended = boolean,
	receivers = List<|any|>,
	receiver_snapshots = List<|any|>,
	-- what is known of two values together after an and that returned, see RegisterImplications
	implications = any,
	ParentList = List<|any|>,
	-- the scope that the function of this scope was called from, see IsUncertainFromScope
	CallerScope = any,
	-- GetNextFlowScope, false when there is none and nil before it is asked for
	next_flow_scope = any,
	-- the same for the scopes of one time an if is run, see IsSameIfExecution
	IfExecution = any,
	-- the scope a function that is not called is analyzed in, at the end (CrawlFunctionWithoutOrigin)
	UncalledFunctionScope = boolean,
	-- a function scope of a call that its function is analyzed for, which what is known where it is called holds in
	AnalyzedPerCall = boolean,
	-- a loop scope that is analyzed once for any number of times it is run
	AnyNumberOfTimes = boolean,
	-- what the condition a function returns tracked of tables, see StartReturnCapture
	returned_narrowing = any,
	-- x ~= y of two variables that is the condition of this branch of an if, which is x == y after the if when it returns
	equality_when_not_taken = any,
	ParentMap = Map<|any, any|>,
	Root = any,
	dependencies = Map<|any, any|>,
	throws = boolean,
	TrackedUpvalues = any,
	TrackedTables = any,
	upvalues = {
		runtime = {list = List<|any|>, map = Map<|any, any|>},
		typesystem = {list = List<|any|>, map = Map<|any, any|>},
	},
}]]
--[[#type META.LexicalScope = META.@SelfArgument]]

do
	function META:IsUncertain()
		return self:IsTruthy() and self:IsFalsy()
	end

	function META:IsCertain()
		return not self:IsUncertain()
	end

	function META:IsCertainlyFalse()
		return self:IsFalsy() and not self:IsTruthy()
	end

	function META:IsCertainlyTrue()
		return self:IsTruthy() and not self:IsFalsy()
	end

	META:IsSet("Falsy", false--[[# as boolean]])
	META:IsSet("Truthy", false--[[# as boolean]])
end

META:IsSet("ConditionalScope", false--[[# as boolean]])
META:GetSet("Parent", false--[[# as any]])
META:GetSet("Children", {}--[[# as List<|any|>]])

function META:SetParent(parent--[[#: any]])
	self.Parent = parent

	if parent then table_insert(parent:GetChildren(), self) end

	self:BuildParentCache()
end

function META:BuildParentCache()
	self.ParentList[1] = self
	self.ParentMap[self] = self
	local parent = self.Parent

	if not parent then
		self.Root = self
		return
	end

	for i, scope in ipairs(parent.ParentList) do
		self.ParentList[i + 1] = scope
		self.ParentMap[scope] = scope
	end

	self.Root = parent.Root
end

function META:AddTrackedObject(val--[[#: any]])
	local scope = self:GetNearestFunctionScope()
	table.insert(scope.TrackedObjects, val)
end

function META:AddDependency(val--[[#: any]])
	self.dependencies[val] = val
end

-- what comes after in this scope is not run, and in the scopes around it up to until that always run it
function META:End(until_scope--[[#: any]])
	for _, scope in ipairs(self.ParentList) do
		if scope == until_scope then break end

		scope.ended = true

		if scope:IsUncertain() then break end
	end
end

function META:Contains(scope--[[#: any]])
	return scope.ParentMap[self] ~= nil
end

-- The scopes that are run for this one to run are the parents of it up to the function it is in, and then the ones of
-- the place the function was called from, as the parents of a function scope are where the function was made.
-- This is the scope that the function this scope is in was called from, the next of them
-- The parents of a scope and their CallerScope (set when a function scope is made) do not change, so it is found once.
function META:GetNextFlowScope()--[[#: any]]
	local next = self.next_flow_scope

	if next ~= nil then return next end

	next = false

	for _, scope in ipairs(self.ParentList) do
		if scope.CallerScope then
			next = scope.CallerScope

			break
		end
	end

	self.next_flow_scope = next
	return next
end

-- like Contains, but through the calls of functions, see GetNextFlowScope
function META:FlowContains(scope--[[#: any]])
	local current = scope

	for _ = 1, 1000 do
		if current.ParentMap[self] ~= nil then return true end

		current = current:GetNextFlowScope()

		if not current then return false end
	end

	return false
end

function META:GetRoot()
	return self.Root
end

function META:GetDependencies()
	local out = {}

	for val in pairs(self.dependencies) do
		table.insert(out, val)
	end

	return out
end

function META:FindUpvalue(key--[[#: any]], env--[[#: "runtime" | "typesystem"]])
	if type(key) == "table" and key.Type == "string" and key:IsLiteral() then
		key = key:GetData()
	end

	for i, scope in ipairs(self.ParentList) do
		local upvalue = scope.upvalues[env].map[key]

		if upvalue then
			local previous = self.ParentList[i - 1]
			local upvalue_position = previous and previous.upvalue_position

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

function META:CreateUpvalue(key--[[#: any]], obj--[[#: any]], env--[[#: "runtime" | "typesystem"]])
	local shadow

	if env == "runtime" and key ~= "..." then
		shadow = self.upvalues[env].map[key]
	end

	local upvalue = Upvalue(obj)
	upvalue:SetKey(key)
	upvalue:SetShadow(shadow or false)
	upvalue:SetScope(self)
	table_insert(self.upvalues[env].list, upvalue)
	self.upvalues[env].map[key] = upvalue
	upvalue:SetPosition(pos)
	pos = pos + 1
	return upvalue
end

function META:GetUpvalues(type--[[#: "runtime" | "typesystem"]])
	return self.upvalues[type].list
end

function META:GetAllUpvaluesInScope()
	local out = {}

	for _, scope in ipairs(self.ParentList) do
		for _, upvalue in ipairs(scope.upvalues.runtime.list) do
			table_insert(out, upvalue)
		end
	end

	return out
end

function META:Copy()
	local copy = self.New()

	for _, upvalue in ipairs(self.upvalues.typesystem.list) do
		copy:CreateUpvalue(upvalue:GetKey(), upvalue:GetValue(), "typesystem")
	end

	for _, upvalue in ipairs(self.upvalues.runtime.list) do
		copy:CreateUpvalue(upvalue:GetKey(), upvalue:GetValue(), "runtime")
	end

	copy.returns = self.returns
	copy:SetConditionalScope(self:IsConditionalScope())
	return copy
end

META:GetSet("TrackedNarrowings", false--[[# as any]])
-- what is known when the condition of the scope is true can't be turned around to what is known
-- when it is false if the condition has an and in it, as only one of its parts has to be false
META:GetSet("NarrowingsNegatable", true--[[# as boolean]])
-- a part of the condition is not tracked, see NarrowingStore:MarkPartlyUnknown
META:GetSet("NarrowingsPartlyUnknown", false--[[# as boolean]])

function META:FindTrackedUpvalue(upvalue--[[#: any]])
	local objects = self:GetTrackedNarrowings()

	if not objects then return false end

	for _, data in ipairs(objects) do
		if data.kind == "upvalue" and data.upvalue == upvalue then return data end
	end
end

function META:FindTrackedTable(tbl--[[#: any]], key--[[#: any]])
	local objects = self:GetTrackedNarrowings()

	if not objects then return false end

	local hash = key:GetHashForMutationTracking()

	if hash == nil then return false end

	for _, data in ipairs(objects) do
		if
			data.kind == "table" and
			data.obj == tbl and
			data.key and
			data.key:GetHashForMutationTracking() == hash
		then
			return data
		end
	end
end

function META:TracksSameAs(scope--[[#: any]], obj--[[#: any]])
	local objects_a = self:GetTrackedNarrowings()
	local objects_b = scope:GetTrackedNarrowings()

	if not objects_a or not objects_b then return false end

	for i, data_a in ipairs(objects_a) do
		for i, data_b in ipairs(objects_b) do
			if data_a.kind == "upvalue" and data_b.kind == "upvalue" then
				if data_a.upvalue == data_b.upvalue then
					if data_a.stack and data_b.stack then
						local a = data_a.stack[#data_a.stack].truthy
						local b = data_b.stack[#data_b.stack].truthy

						if shared.Equal(a, b) then return true end
					else
						return true
					end
				end
			elseif data_a.kind == "table" and data_b.kind == "table" then
				if data_a.obj == data_b.obj and data_a.obj == obj then return true end
			end
		end
	end

	return false
end

META:GetSet("PreviousConditionalSibling", false--[[# as any]])
META:GetSet("NextConditionalSibling", false--[[# as any]])
META:IsSet("ElseConditionalScope", false--[[# as boolean]])
META:IsSet("LoopScope", false--[[# as boolean]])
-- the scope that the condition of an elseif is looked at in, it is not one of the branches that the if goes to
META:IsSet("ConditionScope", false--[[# as boolean]])

function META:SetStatement(statement--[[#: any]])
	self.statement = statement
end

function META:SetLoopIteration(i--[[#: number | nil]])
	self.loop_iteration = i or false
end

function META:FindLoopIteration()
	return self:GetNearestLoopScope().loop_iteration
end

function META:GetStatementType()
	return self.statement and self.statement.Type
end

function META.BelongsToIfStatement(a--[[#: any]], b--[[#: any]])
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
function META.IsSameIfExecution(a--[[#: any]], b--[[#: any]])
	return a.IfExecution ~= false and a.IfExecution == b.IfExecution
end

function META:FindFirstConditionalScope()--[[#: any]]
	if self.CachedConditionalScope then return self.CachedConditionalScope end

	for _, scope in ipairs(self.ParentList) do
		if scope.ConditionalScope ~= nil then
			self.CachedConditionalScope = scope
			return scope
		end
	end
end

do
	function META:MakeFunctionScope(node--[[#: any]])
		self.returns = {}
		self.node = node
	end

	function META:IsFunctionScope()
		return self.returns ~= nil
	end

	function META:CollectOutputSignatures(node--[[#: any]], types--[[#: any]])
		table.insert(self:GetNearestFunctionScope().returns, {node = node, types = types})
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

	function META:GetNearestFunctionScope()--[[#: any]]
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

	function META:GetNearestLoopScope()--[[#: any]]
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

	function META:GetOutputSignature()
		return self.returns
	end

	function META:ClearCertainOutputSignatures()
		self.returns = {}
	end

	function META:IsCertainFromScope(from--[[#: any]])
		return not self:IsUncertainFromScope(from)
	end

	function META:IsUncertainFromScope(from--[[#: any]])
		if from == self then return false end

		if self:BelongsToIfStatement(from) then return true end

		if self:Contains(from) then return false end

		for _, scope in ipairs(self.ParentList) do
			if scope == from then break end

			if scope:IsFunctionScope() then
				if
					scope.node and
					scope.node:GetLastAssociatedType() and
					scope.node:GetLastAssociatedType().Type == "function" and
					not scope:Contains(from)
				then
					return not scope.node:GetLastAssociatedType():IsCalled()
				end
			end

			if scope:IsTruthy() and scope:IsFalsy() then
				if scope:Contains(from) then return false end

				return true, scope
			end
		end

		return false
	end

	function META:IsFlowCertainFromScope(from--[[#: any]])
		return not self:IsFlowUncertainFromScope(from)
	end

	-- Like IsUncertainFromScope, but for what a value is when it is read in from. What is done in a function is
	-- done where the function is called, which can be in an if, and the parents of a function scope are where the
	-- function was made. See GetFlowParentList
	function META:IsFlowUncertainFromScope(from--[[#: any]])
		if from == self then return false end

		if self:IsSameIfExecution(from) then return true end

		if self:FlowContains(from) then return false end

		for _, scope in ipairs(self.ParentList) do
			if scope == from then break end

			local func = scope.node and scope.node:GetLastAssociatedType()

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

	if self:GetParent() then
		for i, v in ipairs(self:GetParent():GetChildren()) do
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

function META:FindUnusedUpvalues(unused--[[#: List<|any|> | nil]])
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

	for _, upvalue in ipairs(self.upvalues.typesystem.list) do

	-- we don't care about unused typesystem upvalues for now since they are not emitted
	end

	for _, child in ipairs(self:GetChildren()) do
		child:FindUnusedUpvalues(unused)
	end

	return unused
end

function META:GetAllVisibleUpvalues()
	local upvalues--[[#: Map<|any, any|>]] = {}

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

function META.New(parent--[[#: any]], upvalue_position--[[#: number | nil]], obj--[[#: any]])
	local scope = META.NewObject{
		obj = obj,
		CachedLoopScope = false,
		CachedFunctionScope = false,
		CachedConditionalScope = false,
		Children = {},
		upvalue_position = upvalue_position or pos,
		uncertain_function_return = false,
		TrackedObjects = {},
		loop_iteration = false,
		returns = false,
		statement = false,
		node = false,
		scope_helper = false,
		missing_return = false,
		missing_types = false,
		lua_silent_error = false,
		certain_return = false,
		broke_out_of = false,
		left_by_return = false,
		ended = false,
		receivers = {},
		receiver_snapshots = {},
		implications = false,
		ParentList = {},
		CallerScope = false,
		IfExecution = false,
		UncalledFunctionScope = false,
		AnalyzedPerCall = false,
		AnyNumberOfTimes = false,
		returned_narrowing = false,
		equality_when_not_taken = false,
		ParentMap = {},
		Root = false,
		dependencies = {},
		throws = false,
		ElseConditionalScope = false,
		ConditionalScope = false,
		NarrowingsNegatable = true,
		NarrowingsPartlyUnknown = false,
		TrackedUpvalues = false,
		TrackedTables = false,
		Truthy = false,
		Falsy = false,
		Parent = false,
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
	scope:SetParent(parent or false)
	pos = pos + 1
	return scope
end

return META
