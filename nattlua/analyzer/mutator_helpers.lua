--[[#local type { TupleSource, Reach } = require("nattlua.analyzer.mutator")]]

--[[#local type { TNumber, TTable } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]

--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]

local ipairs = _G.ipairs
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local scopes = require("nattlua.analyzer.base.scopes")
local type_values = require("nattlua.analyzer.type_values")
local shared = require("nattlua.types.shared")
local Union = require("nattlua.types.union").Union
local Nil = require("nattlua.types.symbol").Nil
local LNumber = require("nattlua.types.number").LNumber
local LNumberRange = require("nattlua.types.range").LNumberRange
local MAX_TABLE_LENGTH = require("nattlua.types.number").MAX_TABLE_LENGTH
local mutator_helpers = {}
local get_array_length--[[#: function=(Analyzer, TypeObject)>(TypeObject)]]

-- In a loop that runs a number of times that is not known, what is added to a table that is made outside of it
-- can be added any number of times, so the length of it is at least what it is
function mutator_helpers.GetArrayLengthFromTable(self--[[#: Analyzer]], tbl--[[#: TypeObject]])--[[#: TypeObject]]
	local len = get_array_length(self, tbl)
	local scope = scopes.GetScope(self)
	local creation_scope = tbl.Type == "table" and tbl:GetCreationScope()

	if
		creation_scope and
		analyzer_state.IsWrittenAnyNumberOfTimes(self, scope, creation_scope)
	then
		local literal_len = len.Type == "number" and len:GetData()

		if literal_len then
			return LNumberRange(literal_len, MAX_TABLE_LENGTH)
		elseif len.Type == "range" then
			return LNumberRange(len:GetMin(), MAX_TABLE_LENGTH)
		end
	end

	return len
end

get_array_length = function(self--[[#: Analyzer]], tbl--[[#: TypeObject]])--[[#: TypeObject]]
	if tbl.Type ~= "table" then return LNumber(0) end

	local len_type = tbl:GetArrayLength()
	local scope = scopes.GetScope(self)
	local len = 0

	-- a length that is a range (like the one of a list that is added to in a loop) is at least as long as the keys
	-- at the start of it that are there for sure, which can be less than the start of the range when they were
	-- written where it is not certain
	if len_type.Type == "range" then
		local min = len_type:GetMin()
		local certain = 0

		for i = 1, math.min(min, 100) do
			local val = tbl:GetMutatedValue(LNumber(i), scope)

			if not val or val:CanBeNil() then break end

			certain = i
		end

		if certain < min then return LNumberRange(certain, len_type:GetMax()) end

		return len_type
	end

	if len_type.Type ~= "number" or not len_type:IsLiteral() then
		return len_type
	end

	len = len_type:GetData()
	-- grow
	local cur = len + 1
	local max_grow = 100

	while cur < len + max_grow do
		local val = tbl:GetMutatedValue(LNumber(cur), scope)

		if not val or (val.Type == "symbol" and val:GetData() == nil) then break end

		cur = cur + 1
	end

	local final_len = cur - 1
	-- shrink
	cur = final_len

	while cur > 0 do
		local val = tbl:GetMutatedValue(LNumber(cur), scope)

		if val and val.Type == "symbol" and val:GetData() == nil then
			cur = cur - 1
		else
			break
		end
	end

	final_len = cur

	if final_len == 0 and not len_type:IsLiteral() then return len_type end

	-- what was added where it is not known if it was (in a branch, or in a loop that may not run) is there for
	-- the length that is the most, and not for the one that is the least
	local certain_len = 0

	for i = 1, final_len do
		local val = tbl:GetMutatedValue(LNumber(i), scope)

		-- a value that is nil for sure is what {nil, 1} has, it is only when it is not known
		if not val or (val.Type == "union" and val:CanBeNil()) then
			break
		end

		certain_len = i
	end

	if certain_len < final_len then return LNumberRange(certain_len, final_len) end

	return LNumber(final_len)
end

function mutator_helpers.GetMutatedTableValue(self--[[#: Analyzer]], tbl--[[#: TTable]], key--[[#: TypeObject]])
	return tbl:GetMutatedValue(key, scopes.GetScope(self))
end

function mutator_helpers.MutateTable(
	self--[[#: Analyzer]],
	tbl--[[#: TTable]],
	key--[[#: TypeObject]],
	val--[[#: TypeObject]],
	from_tracking--[[#: boolean | nil]],
	reach--[[#: Reach | nil]]
)
	local scope = scopes.GetScope(self)

	-- like for an upvalue, narrowing is not a write that is done any number of times, it says what the field is there
	local creation_scope = tbl:GetCreationScope()

	if creation_scope and not from_tracking then
		if
			-- a table made in the loop is a new one each time around it
			analyzer_state.IsWrittenAnyNumberOfTimes(self, scope, creation_scope) and
			not (
				val.Type == "number" and
				(
					val
				--[[# as TNumber]]):IsDontWiden()
			)
		then
			val = val:Widen()
		elseif analyzer_state.IsInUncertainLoop(self, scope) then
			val = val:Copy()
		end
	end

	tbl:Mutate(key, val, scope, from_tracking, reach)

	if not from_tracking then self.narrowing:ForgetAliasKey(key) end
end

-- the first entry says whether a list is empty, which bounds t[#t], see index.lua. What was pushed is the first entry of
-- a list that was empty
function mutator_helpers.SetNotEmpty(self--[[#: Analyzer]], tbl--[[#: TTable]], pushed--[[#: TypeObject]])
	local first = LNumber(1)
	local current = tbl:GetMutatedValue(first, scopes.GetScope(self)) or Nil()

	if not current:CanBeNil() then return end

	local value = Union({current})
	value:RemoveType(Nil())

	if value:IsEmpty() or not tbl:GetContract() then value:AddType(pushed) end

	mutator_helpers.MutateTable(self, tbl, first, value:Simplify())
end

function mutator_helpers.SetMaybeEmpty(self--[[#: Analyzer]], tbl--[[#: TTable]])
	local first = LNumber(1)
	local current = tbl:GetMutatedValue(first, scopes.GetScope(self)) or Nil()

	if not current:CanBeNil() then
		mutator_helpers.MutateTable(self, tbl, first, Union({current, Nil()}))
	end
end

function mutator_helpers.GetMutatedUpvalue(self--[[#: Analyzer]], upvalue--[[#: TUpvalue]])
	return upvalue:GetMutatedValue(scopes.GetScope(self))
end

function mutator_helpers.MutateUpvalue(
	self--[[#: Analyzer]],
	upvalue--[[#: TUpvalue]],
	val--[[#: TypeObject]],
	from_tracking--[[#: boolean | nil]],
	narrowing--[[#: boolean | nil]],
	tuple_source--[[#: TupleSource | nil]],
	ends_with_function--[[#: boolean | nil]],
	reach--[[#: Reach | nil]]
)
	local scope = scopes.GetScope(self)

	-- what is assigned in a loop that runs any number of times is what it is for all of the times, narrowing is not
	-- an assignment and says what the value is there
	local creation_scope = upvalue:GetScope()
	local any_number_of_times = creation_scope and analyzer_state.IsWrittenAnyNumberOfTimes(self, scope, creation_scope)

	if
		(
			any_number_of_times or
			analyzer_state.IsInUncertainLoop(self, scope)
		) and
		creation_scope and
		not from_tracking and
		not narrowing
	then
		-- a value of a tuple is still one of it when it is copied or widened
		local source = val.Type == "union" and val:GetTupleSourceUnion()

		if
			(
				val.Type == "number" and
				(
					val
				--[[# as TNumber]]):IsDontWiden()
			) or
			-- a variable made in the loop is a new one each time around it
			not any_number_of_times
		then
			val = val:Copy()
		else
			local widened = val:Widen()
			local contract = upvalue:GetDeclaredContract()

			-- a variable declared with a type is not widened to more than it can be
			if
				contract and
				contract.Type ~= "tuple" and
				widened.Type ~= "table" and
				not shared.IsSubsetOfWithoutReason(widened, contract)
			then
				val = type_values.NewValueOfType(self, contract)
			else
				val = widened
			end
		end

		if source and val.Type == "union" then
			val:SetTupleSourceUnion(source.union, source.index)
		end
	end

	upvalue:Mutate(val, scope, from_tracking, tuple_source, ends_with_function, reach)

	-- narrowing refines the value of the variable, only a real assignment makes it another key
	if not from_tracking and not narrowing then
		upvalue:InvalidateKeyUsers(val, scope)
		self.narrowing:ForgetAlias(upvalue)
	end
end

return mutator_helpers
