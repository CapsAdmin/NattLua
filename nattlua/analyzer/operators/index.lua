--[[#local type { LexicalScope } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TTable, TUnion, TString, TTuple } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { TNumber, TRange } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
local ipairs = _G.ipairs
local timeout = require("nattlua.analyzer.base.timeout")
local type_values = require("nattlua.analyzer.type_values")
local current_environment = require("nattlua.analyzer.base.current_environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local error_handling = require("nattlua.analyzer.base.error_handling")
local scopes = require("nattlua.analyzer.base.scopes")
local LString = require("nattlua.types.string").LString
local LNumber = require("nattlua.types.number").LNumber
local Nil = require("nattlua.types.symbol").Nil
local Tuple = require("nattlua.types.tuple").Tuple
local String = require("nattlua.types.string").String
local Union = require("nattlua.types.union").Union
local shared = require("nattlua.types.shared")
local Any = require("nattlua.types.any").Any
local error_messages = require("nattlua.error_messages")

-- a table that was made outside of the function, like a cache the function fills in, is not
-- what it was when it was made when the function is called, so a key it does not have is not known to be nil
local index_operator = {}
local function is_made_outside_function(analyzer--[[#: Analyzer]], tbl--[[#: TTable]])
	local creation = tbl:GetCreationScope()
	local scope = scopes.GetScope(analyzer)

	if not current_environment.IsRuntime(analyzer) or not creation or not scope then return false end

	local func = scope:GetNearestFunctionScope()
	return func ~= scope:GetRoot() and creation:GetNearestFunctionScope() ~= func
end

-- the length of a list is 0 when it is empty, where t[#t] is nil. A list that is not empty has a first entry
local function is_length_of_empty(analyzer--[[#: Analyzer]], tbl--[[#: TTable]], key--[[#: TNumber | TRange]])--[[#: boolean]]
	local source = key.LengthSourceTable

	if source ~= tbl and source ~= tbl:GetContract() then return false end

	if key:IsLiteral() or key.Type == "range" and key:GetMin() > 0 then return false end

	local first = index_operator.IndexOperator(analyzer, tbl, LNumber(1), true)
	return not first or first:CanBeNil()
end

local function is_string_key(key--[[#: TypeObject]])
	if key.Type == "string" then return not key:IsLiteral() end

	if key.Type ~= "union" or key:GetCardinality() < 2 then return false end

	for _, k in ipairs(key:GetData()) do
		if k.Type ~= "string" then return false end
	end

	return true
end

-- whether something was written to the key, and not only that it is narrowed or not known what it is anymore
local function is_written(tbl--[[#: TTable]], key--[[#: TypeObject]])--[[#: boolean]]
	local hash = key:GetHashForMutationTracking()
	local buckets = hash ~= nil and tbl.mutator:Get()

	for _, mut in ipairs(buckets and buckets[hash] or {}) do
		if not mut.initial and not mut.invalidation and not mut.from_tracking then return true end
	end

	return false
end

-- a table or a function, or one of several
local function is_object_key(key--[[#: TypeObject]])
	if key.Type ~= "union" then return key.Type == "table" or key.Type == "function" end

	for _, k in ipairs(key:GetData()) do
		if k.Type ~= "table" and k.Type ~= "function" then return false end
	end

	return not key:IsEmpty()
end

-- what is read of a field is of the type the field is declared as, but a table is not of a union of tables the field is
-- declared as, which would say that it has what each of them has
local function set_field_contract(val--[[#: TypeObject]], contract--[[#: TypeObject]])
	if val.Type ~= "table" or val:GetContract() then return end

	local resolved = contract.Type == "deferred" and contract:IsResolved() and contract:Unwrap() or contract

	-- a field declared as T | nil has a table of T, the one table of the union
	if resolved.Type == "union" then
		local found = false

		for _, member in ipairs(resolved:GetData()) do
			if member.Type == "table" then
				if found then return end

				found = member
			end
		end

		if not found then return end

		resolved = found
	end

	if resolved.Type ~= "table" then return end

	val:SetContract(resolved)
end

-- a condition said what the key is here, like t[1] in t[1] and t[1].x, which a key of a list past its end is not
local function is_narrowed_in(tbl--[[#: TTable]], key--[[#: TypeObject]], scope--[[#: LexicalScope]])--[[#: boolean]]
	local hash = key:GetHashForMutationTracking()
	local buckets = hash ~= nil and tbl.mutator:Get()
	local bucket = buckets and buckets[hash]

	if not bucket then return false end

	for _, mut in ipairs(bucket) do
		if mut.from_tracking and (mut.scope == scope or mut.scope:Contains(scope)) then return true end
	end

	return false
end

-- a field that was written where it is not known if it was, like a method that is replaced in an if, is what __index has
-- when it was not
local function fall_back_to_index(
	analyzer--[[#: Analyzer]],
	self--[[#: TTable]],
	key--[[#: TypeObject]],
	val--[[#: TypeObject]]
)--[[#: TypeObject]]
	if not val:IsCertainlyNil() and (val.Type ~= "union" or not val:CanBeNil()) then
		return val
	end

	local meta = self:GetMetaTable()
	local index = meta and meta.Type == "table" and meta:Get(LString("__index"))

	if not index or index.Type ~= "table" or index == self then return val end

	index = index:GetContract() or index

	if index.Type ~= "table" or not index:HasKey(key) then return val end

	local inherited = index_operator.IndexOperator(analyzer, index, key)

	if not inherited then return val end

	if val.Type ~= "union" or val:IsCertainlyNil() then return inherited end

	val = val:Copy()
	val:RemoveType(Nil())
	return Union({val, inherited})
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
		local index = meta and meta.Type == "table" and meta:Get(LString("__index"))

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
		local index = (self:GetMetaTable()--[[# as TTable]]):Get(LString("__index"))

		if index then
			if index == self then return self:Get(key) end

			local index_meta = index.Type == "table" and index:GetMetaTable()

			if index.Type == "table" then
				local declared = index:GetContract() or index
				local has_key = declared.Type == "table" and declared:HasKey(key)

				if has_key or (index_meta and index_meta.Type == "table" and index_meta:HasKey(LString("__index"))) then
					local val, err = index_operator.IndexOperator(analyzer, declared, key)

					-- a key that is not anywhere the lookup goes is one the table that was indexed does not have, not the
					-- last metatable the lookup went through
					if not val and not has_key then return val, error_messages.table_index(self, key) end

					return val, err
				end
			end

			if index.Type == "function" then
				-- a key that was written to is what was written, the others are what __index gives
				if self.mutator and self.mutator:HasMutations() then
					local hash = key:GetHashForMutationTracking()
					local buckets = self.mutator:Get()

					if hash ~= nil and buckets and buckets[hash] then
						local mutated = self:GetMutatedValue(key, scopes.GetScope(analyzer))

						if mutated and mutated.Type ~= "symbol" then return mutated end
					end
				end

				local obj, err = analyzer:Call(index, Tuple({self, key}), analyzer_state.GetCurrentStatement(analyzer)--[[# as Node]])

				if not obj then return obj, err end

				local val = obj:GetWithNumber(1)

				if val and (val.Type ~= "symbol" or not val:IsNil()) then
					local body = index:GetFunctionBodyNode()

					if body and body.environment == "runtime" then
						if val.Type == "union" and val:IsNil() then val:RemoveType(Nil()) end
					else
						-- what the refinements read of the field, which do not call __index (see read_field)
						analyzer.narrowing:ObserveField(self, key, val)
					end

					return type_values.ValueOfDeclaredType(analyzer, val)
				end
			end
		end
	end

	if current_environment.IsTypesystem(analyzer) then
		if analyzer_state.IsNilAccessAllowed(analyzer) and not self:FindKeyValExact(key) then
			return Nil()
		end

		-- a table of the code that was given a type, like {Result = {}} as M, is that type here
		local contract = self:GetContract()

		if contract and contract.Type == "table" then
			local val = contract:Get(key)

			if val then return val end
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

	if
		(
			key.Type == "number" or
			key.Type == "range"
		)
		and
		key.LengthSourceTable and
		current_environment.IsRuntime(analyzer) and
		is_length_of_empty(analyzer, self, key)
	then
		-- it is still the key that is the same variable
		local index = key:Copy()
		index.LengthSourceTable = nil
		index.Upvalue = key.Upvalue
		index.DerivedKey = key.DerivedKey
		key = index
	end

	local contract = self:GetContract()

	if contract then
		local val, err = contract:Get(key)

		if not val then return val, err end

		-- a field declared as a type that was deferred is what that type is now
		if val.Type == "deferred" and val:IsResolved() then val = val:Unwrap() end

		local contract_val = val

		local scope = scopes.GetScope(analyzer)
		local tracked = self:GetMutatedValue(key, scope)

		-- the table that a lens is of has no type of its own, and does not say that others have not added the key
		if
			tracked and
			self.LensOf and
			tracked:IsCertainlyNil() and
			(
				is_string_key(key) or
				is_object_key(key)
			)
			and
			not is_narrowed_in(self, key, scope) and
			is_made_outside_function(analyzer, self.LensOf)
		then
			tracked = nil
		end

		-- t[n] was read before n was known to be in the list
		if
			tracked and
			tracked.Type == "union" and
			tracked:CanBeNil() and
			(
				key.Type == "number" or
				key.Type == "range"
			)
			and
			key.LengthSourceTable == contract and
			not is_written(self, key) and
			not is_narrowed_in(self, key, scope)
		then
			tracked = tracked:Copy()
			tracked:RemoveType(Nil())
		end

		do
			local val = tracked

			if val then
				if val.Type == "deferred" and val:IsResolved() then val = val:Unwrap() end

				if val.Type == "union" then val = val:Copy() end

				-- what a lens reads is what the table has, as its own contract says
				if self.LensOf then val = val:CopyLiteralness(contract_val) end

				set_field_contract(val, contract_val)
				return type_values.ValueOfDeclaredType(analyzer, val)
			end
		end

		-- a value of what the field is declared as, and not the tables that are declared
		if val.Type == "union" or val.Type == "deferred" or val.Type == "table" then
			local made = type_values.NewValueOfType(analyzer, val)

			if made ~= val then
				val = made
			elseif val.Type == "union" then
				val = val:Copy(nil, true)
			end
		end

		return type_values.ValueOfDeclaredType(analyzer, val)
	end

	local val = self:GetMutatedValue(key, scopes.GetScope(analyzer))

	if
		val and
		val.Type == "symbol" and
		val:IsNil() and
		(
			is_string_key(key) or
			is_object_key(key)
		)
		and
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
		(
			key.Type == "number" or
			key.Type == "range"
		)
		and
		key.LengthSourceTable == self
	then
		val = val:Copy()
		val:RemoveType(Nil())

		if val:GetCardinality() == 0 then val = nil end
	end

	if key:IsLiteral() and not is_narrowed_in(self, key, scopes.GetScope(analyzer)) then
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
		if not raw then val = fall_back_to_index(analyzer, self, key, val) end

		return type_values.ValueOfDeclaredType(analyzer, val)
	end

	val = self:Get(key)

	-- a key that is not known and not tracked (t[f()]) can be one that was never written, like a field that is tracked
	-- starts as (see initialize_table_mutation_bucket)
	if
		val and
		not key:IsLiteral() and
		key:GetHashForMutationTracking() == nil and
		not self:GetContract() and
		self:GetAnalyzerEnvironment() == "runtime" and
		not val:CanBeNil()
	then
		val = Union({val, Nil()})
	end

	if val then return type_values.ValueOfDeclaredType(analyzer, val) end

	-- a cache that is filled in by the function has what an earlier call put there, also when a table is the key
	if
		is_object_key(key) and
		not self:GetContract() and
		is_made_outside_function(analyzer, self)
	then
		return Any()
	end

	return Nil()
end

local function index_union(analyzer--[[#: Analyzer]], obj--[[#: TUnion]], key--[[#: TypeObject]])--[[#: TUnion]]
	local union = Union()
	local is_missing = false
	-- why the lists do not have the key, which is only said when nothing else has it
	local list_errors = nil--[[# as nil | List<|Reason|>]]

	for _, obj in ipairs(obj:GetResolvedData()) do
		if obj.Type == "tuple" then obj = error_handling.GetFirstValue(analyzer, obj) end

		-- if we have a union with an empty table, don't do anything
		-- ie {[number] = string} | {}
		if obj.Type == "table" and obj:IsEmpty() then

		-- the nil of a value that can be nil is not indexed when nil is unchecked
		elseif obj:IsNil() and shared.IsNilUnchecked() then

		else
			local val, err = index_operator.IndexOperator(analyzer, obj, key)

			if val then
				union:AddType(val)
			else
				if obj.Type == "table" and current_environment.IsRuntime(analyzer) and obj:IsNameInList(key) then
					list_errors = list_errors or {}
					table.insert(list_errors, err)
				else
					error_handling.Error(analyzer, err)
				end

				-- indexing the others, like a nil, stops the program
				if obj.Type == "table" or obj.Type == "string" then is_missing = true end
			end
		end
	end

	if list_errors and union:IsEmpty() then
		for _, err in ipairs(list_errors) do
			error_handling.Error(analyzer, err)
		end
	end

	-- when none of them has the key it is only an error
	if is_missing and not union:IsEmpty() and current_environment.IsRuntime(analyzer) then
		union:AddType(Nil())
	end

	return union
end

local function index_string(analyzer--[[#: Analyzer]], obj--[[#: TString]], key--[[#: TypeObject]])--[[#: (TypeObject, nil) | (false, Reason)]]
	local index = (obj:GetMetaTable()--[[# as TTable]]):Get(LString("__index"))--[[# as TTable]]

	if index:HasKey(key) then return index_operator.IndexOperator(analyzer, index, key) end

	return obj:Get(key)
end

local function index_tuple(analyzer--[[#: Analyzer]], obj--[[#: TTuple]], key--[[#: TypeObject]])--[[#: (TypeObject, nil) | (false, Reason)]]
	if current_environment.IsRuntime(analyzer) then
		return index_operator.IndexOperator(analyzer, error_handling.GetFirstValue(analyzer, obj), key)
	end

	return obj:Get(key)
end

	function index_operator.IndexOperator(self--[[#: Analyzer]], obj--[[#: TypeObject]], key--[[#: TypeObject]], raw--[[#: boolean | nil]])--[[#: (TypeObject, nil) | (false, Reason)]]
		timeout.CheckTimeout(self)

		if current_environment.IsRuntime(self) then
			obj = error_handling.GetFirstValue(self, obj)
			key = error_handling.GetFirstValue(self, key)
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

return index_operator
