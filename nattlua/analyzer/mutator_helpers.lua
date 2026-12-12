--[[#local type { TupleSource } = require("nattlua.analyzer.mutator")]]
--[[#local type { TNumber } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
local ipairs = _G.ipairs
local LNumber = require("nattlua.types.number").LNumber
local LNumberRange = require("nattlua.types.range").LNumberRange
local ConstraintStore = require("nattlua.analyzer.constraint_store")
local NarrowingStore = require("nattlua.analyzer.narrowing_store")
return function(META--[[#: ref any]])
	META:AddInitializer(function(self)
		self.constraint_store = ConstraintStore.new()
		self.narrowing_store = NarrowingStore.new()
	end)

	local get_array_length--[[#: function=(any, any)>(any)]]

	-- In a loop that runs a number of times that is not known, what is added to a table that is made outside of it
	-- can be added any number of times, so the length of it is at least what it is
	function META:GetArrayLengthFromTable(tbl)
		local len = get_array_length(self, tbl)
		local scope = self:GetScope()

		if
			tbl.Type == "table" and
			self:IsInUncertainLoop(scope) and
			scope:GetNearestLoopScope().AnyNumberOfTimes and
			tbl:GetCreationScope() and
			not scope:GetNearestLoopScope():Contains(tbl:GetCreationScope())
		then
			local literal_len = len.Type == "number" and len:GetData()

			if literal_len then
				return LNumberRange(literal_len, math.huge)
			elseif len.Type == "range" then
				return LNumberRange(len:GetMin(), math.huge)
			end
		end

		return len
	end

	get_array_length = function(self--[[#: any]], tbl--[[#: any]])
		if tbl.Type ~= "table" then
			if tbl.GetArrayLength then return tbl:GetArrayLength() end

			return LNumber(0)
		end

		local len_type = tbl:GetArrayLength()
		local scope = self:GetScope()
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

			if not val or (val.Type == "symbol" and val:GetData() == nil) then
				break
			end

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
			if not val or (val.Type == "union" and val:CanBeNil()) then break end

			certain_len = i
		end

		if certain_len < final_len then return LNumberRange(certain_len, final_len) end

		return LNumber(final_len)
	end

	function META:GetMutatedTableValue(tbl, key--[[#: TypeObject]])
		return tbl:GetMutatedValue(key, self:GetScope())
	end

	function META:MutateTable(tbl, key--[[#: TypeObject]], val--[[#: TypeObject]], from_tracking--[[#: boolean | nil]])
		local scope = self:GetScope()

		if self:IsInUncertainLoop(scope) and tbl:GetCreationScope() then
			if
				(
					val.Type == "number" and
					(val--[[# as TNumber]]):IsDontWiden()
				) or
				scope:Contains(tbl:GetCreationScope())
			then
				val = val:Copy()
			else
				val = val:Widen()
			end
		end

		self:AssertWarning(tbl:Mutate(key, val, scope, from_tracking))

		if not from_tracking then self.refinement_shadow:ForgetAliasKey(key) end
	end

	function META:GetMutatedUpvalue(upvalue)
		return upvalue:GetMutatedValue(self:GetScope())
	end

	function META:MutateUpvalue(
		upvalue,
		val--[[#: TypeObject]],
		from_tracking--[[#: boolean | nil]],
		narrowing--[[#: boolean | nil]],
		tuple_source--[[#: TupleSource | nil]]
	)
		local scope = self:GetScope()

		if self:IsInUncertainLoop(scope) and upvalue:GetScope() then
			-- a value of a tuple is still one of it when it is copied or widened
			local source = val.Type == "union" and val:GetTupleSourceUnion()

			if (val.Type == "number" and (val--[[# as TNumber]]):IsDontWiden()) or scope:Contains(upvalue:GetScope()) then
				val = val:Copy()
			else
				val = val:Widen()
			end

			if source and val.Type == "union" then
				val:SetTupleSourceUnion(source.union, source.index)
			end
		end

		self:AssertWarning(upvalue:Mutate(val, scope, from_tracking, tuple_source))

		-- narrowing refines the value of the variable, only a real assignment makes it another key
		if not from_tracking and not narrowing then
			upvalue:InvalidateKeyUsers(val, scope)
			self.narrowing_store:ForgetEqualities(upvalue)
			self.refinement_shadow:ForgetAlias(upvalue)
		end

		-- Trigger arithmetic dependency recomputation
		self.constraint_store:RecomputeArithmeticFor(upvalue)
	end
end
