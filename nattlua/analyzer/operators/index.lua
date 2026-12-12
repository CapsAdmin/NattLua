--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TTable, TUnion, TString, TTuple } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
local ipairs = _G.ipairs
local LString = require("nattlua.types.string").LString
local Nil = require("nattlua.types.symbol").Nil
local Tuple = require("nattlua.types.tuple").Tuple
local String = require("nattlua.types.string").String
local Union = require("nattlua.types.union").Union
local Any = require("nattlua.types.any").Any
local error_messages = require("nattlua.error_messages")
local ConstString = require("nattlua.types.string").ConstString

-- a field that is declared as a type that is declared before what it is (local type T = deferred) is what it is, as a
-- value of its own that the field is the parent of, and not the type that others are of too
local function resolve_deferred(val--[[#: TypeObject]])--[[#: TypeObject]]
	if val.Type ~= "deferred" or not val:IsResolved() then return val end

	val = val:Unwrap()

	if val.Type == "union" then return val:Copy() end

	return val
end

-- what is read of a table knows the table and key it is of, which narrowing it says where it is
local function track_index(
	analyzer--[[#: Analyzer]],
	tbl--[[#: TTable]],
	key--[[#: TypeObject]],
	val--[[#: TypeObject]]
)--[[#: TypeObject]]
	val = resolve_deferred(val)

	if val.Type == "union" then
		analyzer.narrowing_store:TrackTableIndex(tbl, key, val, analyzer)
	else
		val:SetParentTable(tbl, key)
	end

	return val
end

-- a table that was made outside of the function, like a cache the function fills in, is not
-- what it was when it was made when the function is called, so a key it does not have is not known to be nil
local function is_made_outside_function(analyzer--[[#: Analyzer]], tbl--[[#: TTable]])
	local creation = tbl:GetCreationScope()
	local scope = analyzer:GetScope()

	if not analyzer:IsRuntime() or not creation or not scope then return false end

	local func = scope:GetNearestFunctionScope()
	return func ~= scope:GetRoot() and creation:GetNearestFunctionScope() ~= func
end

local function is_string_key(key--[[#: TypeObject]])
	if key.Type == "string" then return not key:IsLiteral() end

	if key.Type ~= "union" or key:GetCardinality() < 2 then return false end

	for _, k in ipairs(key:GetData()) do
		if k.Type ~= "string" then return false end
	end

	return true
end

-- what is read of a field is of the type the field is declared as, but a table is not of a union of tables the field is
-- declared as, which would say that it has what each of them has
local function set_field_contract(val--[[#: TypeObject]], contract--[[#: TypeObject]])
	if val:GetContract() then return end

	if val.Type == "table" then
		local resolved = contract.Type == "deferred" and contract:IsResolved() and contract:Unwrap() or contract

		if resolved.Type ~= "table" then return end
	end

	val:SetContract(contract)
end

local function index_table(
	analyzer--[[#: Analyzer]],
	self--[[#: TTable]],
	key--[[#: TypeObject]],
	raw--[[#: boolean | nil]]
)--[[#: (TypeObject, nil) | (false, Reason)]]
	-- With an unknown key the result can be a field, but also anything __index returns.
	-- Collecting the fields alone would include things like the internals of cdata.
	if
		not raw and
		not self:GetContract()
		and
		(
			key.Type == "any" or
			(
				key.Type == "string" and
				not key:IsLiteral()
			)
		)
	then
		local meta = self:GetMetaTable()
		local index = meta and meta.Type == "table" and meta:Get(ConstString("__index"))

		-- a string can name a method that __index provides. If __index is a function it is
		-- called with the key below, but for any it can't tell us what the key is either
		if index and (key.Type == "any" or index.Type == "table") then return Any() end
	end

	if
		not raw and
		self:GetMetaTable() and
		(
			key.Type ~= "string" or
			not key:IsLiteral()
			or
			key:GetData():sub(1, 1) ~= "@"
		)
		and
		not self:HasKey(key)
	then
		local index = (self:GetMetaTable()--[[# as TTable]]):Get(ConstString("__index"))

		if index then
			if index == self then return self:Get(key) end

			local index_meta = index.Type == "table" and index:GetMetaTable()

			if
				index.Type == "table" and
				(
					(
						index:GetContract() or
						index
					):HasKey(key) or
					(
						index_meta and
						index_meta.Type == "table" and
						index_meta:HasKey(ConstString("__index"))
					)
				)
			then
				return analyzer:IndexOperator(index:GetContract() or index, key)
			end

			if index.Type == "function" then
				-- a key that was written to is what was written, the others are what __index gives
				if self.mutator and self.mutator:HasMutations() then
					local hash = key:GetHashForMutationTracking()
					local buckets = self.mutator:Get()

					if hash ~= nil and buckets and buckets[hash] then
						local mutated = self:GetMutatedValue(key, analyzer:GetScope())

						if mutated and mutated.Type ~= "symbol" then return mutated end
					end
				end

				analyzer:PushCurrentTypeTable(nil)
				local obj, err = analyzer:Call(index, Tuple({self, key}), analyzer:GetCurrentStatement()--[[# as Node]])
				analyzer:PopCurrentTypeTable()

				if not obj then return obj, err end

				local val = obj:GetWithNumber(1)

				if val and (val.Type ~= "symbol" or not val:IsNil()) then
					if
						index:GetFunctionBodyNode() and
						index:GetFunctionBodyNode().environment == "runtime"
					then
						if val.Type == "union" and val:IsNil() then val:RemoveType(Nil()) end
					else
						-- what the refinements read of the field, which do not call __index (see read_field)
						analyzer.refinement_shadow:ObserveField(self, key, val)
					end

					return track_index(analyzer, self, key, val)
				end
			end
		end
	end

	if analyzer:IsTypesystem() then
		if analyzer:IsNilAccessAllowed() and not self:FindKeyValExact(key) then
			return Nil()
		end

		return self:Get(key)
	end

	-- t[k] with k being "a" | "b" is t.a or t.b, a key the table does not have is nil
	if
		not raw and
		not self:GetContract() and
		not self:GetMetaTable() and
		key.Type == "union" and
		key:GetCardinality() >= 2 and
		key:IsLiteral()
	then
		local union = Union()
		local all_nil = true

		for _, k in ipairs(key:GetData()) do
			local val, err = index_table(analyzer, self, k, raw)

			if not val then return val, err end

			if val.Type ~= "symbol" or not val:IsNil() then all_nil = false end

			union:AddType(val)
		end

		-- a cache that is filled in by the function has what an earlier call put there
		if all_nil and is_string_key(key) and is_made_outside_function(analyzer, self) then
			return Any()
		end

		return union
	end

	local tracked = analyzer.narrowing_store:GetTrackedTableWithKey(self, key)

	if tracked then return tracked end

	-- what the refinements wrote for the right side of an and or an or is read like what is tracked, without being
	-- tracked again, which would say what it is when it is false from what it is when it is true
	local refined = analyzer.narrowing_store.refined[self]

	if refined then
		local hash = key:GetHashForMutationTracking()

		if hash ~= nil and refined[hash] then
			local val = self:GetMutatedValue(key, analyzer:GetScope())

			if val then return val end
		end
	end

	local contract = self:GetContract()

	if contract then
		local val, err = contract:Get(key)

		if not val then return val, err end

		local contract_val = val

		do
			local val = self:GetMutatedValue(key, analyzer:GetScope())

			if val then
				if val.Type == "union" then val = val:Copy() end

				-- what a lens reads is what the table has, as its own contract says
				if self.LensOf then val = val:CopyLiteralness(contract_val) end

				set_field_contract(val, contract_val)
				return track_index(analyzer, self, key, val)
			end
		end

		if val.Type == "union" then val = val:Copy(nil, true) end

		--TODO: this seems wrong, but it's for deferred analysis maybe not clearing up muations?
		if self.mutator:HasMutations() then
			local tracked = self:GetMutatedValue(key, analyzer:GetScope())

			if tracked then
				val = tracked
				set_field_contract(val, contract_val)
			end
		end

		return track_index(analyzer, self, key, val)
	end

	local val = self:GetMutatedValue(key, analyzer:GetScope())

	if
		val and
		val.Type == "symbol" and
		val:IsNil() and
		is_string_key(key) and
		is_made_outside_function(analyzer, self)
	then
		return Any()
	end

	-- If the key comes from a for loop bounded by #table (LengthSourceTable),
	-- and the table is the same one, then the access is guaranteed to be within bounds.
	-- Remove nil from the mutation result since all indices 1..#table are valid.
	if
		val and
		val.Type == "union" and
		val:IsNil() and
		key.LengthSourceTable and
		key.LengthSourceTable == self
	then
		val = val:Copy()
		val:RemoveType(Nil())

		if val:GetCardinality() == 0 then val = nil end
	end

	if key:IsLiteral() then
		local found_key = self:FindKeyValWide(key)

		if
			found_key and
			not found_key.key:IsLiteral()
			and
			(
				found_key.key.Type == "number" and
				not found_key.key:GetData()
			)
		then
			val = Union({Nil(), val})
		end
	end

	if val then
		return track_index(analyzer, self, key, val)
	end

	val = self:Get(key)

	if val then
		val = resolve_deferred(val)
		val:SetParentTable(self, key)
	end

	return val or Nil()
end

local function index_union(analyzer--[[#: Analyzer]], obj--[[#: TUnion]], key--[[#: TypeObject]])--[[#: TUnion]]
	local union = Union()

	for _, obj in ipairs(obj:GetResolvedData()) do
		if obj.Type == "tuple" then obj = analyzer:GetFirstValue(obj) end

		-- if we have a union with an empty table, don't do anything
		-- ie {[number] = string} | {}
		if obj.Type == "table" and obj:IsEmpty() then

		else
			local val, err = analyzer:IndexOperator(obj, key)

			if not val then analyzer:Error(err) else union:AddType(val) end
		end
	end

	return union
end

local function index_string(analyzer--[[#: Analyzer]], obj--[[#: TString]], key--[[#: TypeObject]])--[[#: (TypeObject, nil) | (false, Reason)]]
	local index = (obj:GetMetaTable()--[[# as TTable]]):Get(ConstString("__index"))--[[# as TTable]]

	if index:HasKey(key) then return analyzer:IndexOperator(index, key) end

	return obj:Get(key)
end

local function index_tuple(analyzer--[[#: Analyzer]], obj--[[#: TTuple]], key--[[#: TypeObject]])--[[#: (TypeObject, nil) | (false, Reason)]]
	if analyzer:IsRuntime() then
		return analyzer:IndexOperator(analyzer:GetFirstValue(obj), key)
	end

	return obj:Get(key)
end

return {
	Index = function(META--[[#: ref any]])
		function META:IndexOperator(obj--[[#: TypeObject]], key--[[#: TypeObject]], raw--[[#: boolean | nil]])--[[#: (TypeObject, nil) | (false, Reason)]]
			self:CheckTimeout()

			if self:IsRuntime() then
				obj = self:GetFirstValue(obj)
				key = self:GetFirstValue(key)
			end

			if obj.Type == "deferred" then obj = obj:Unwrap() end

			if obj.Type == "union" then
				return index_union(self, obj, key)
			elseif obj.Type == "tuple" then
				return index_tuple(self, obj, key)
			elseif obj.Type == "table" then
				return index_table(self, obj, key, raw)
			elseif obj.Type == "string" then
				return index_string(self, obj, key)
			end

			return obj:Get(key)
		end
	end,
}
