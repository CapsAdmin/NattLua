--[[#local type { TTable, TFunction, TUnion } = import("~/nattlua/types/kinds.lua")]]

--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]

local ipairs = ipairs
local tostring = tostring
local current_environment = require("nattlua.analyzer.base.current_environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local error_handling = require("nattlua.analyzer.base.error_handling")
local scopes = require("nattlua.analyzer.base.scopes")
local control_flow = require("nattlua.analyzer.control_flow")
local mutator_helpers = require("nattlua.analyzer.mutator_helpers")
local LString = require("nattlua.types.string").LString
local Any = require("nattlua.types.any").Any
local Union = require("nattlua.types.union").Union
local Nil = require("nattlua.types.symbol").Nil
local LNumber = require("nattlua.types.number").LNumber
local Tuple = require("nattlua.types.tuple").Tuple
local error_messages = require("nattlua.error_messages")
local shared = require("nattlua.types.shared")
local newindex_operator = {}

local function newindex_union(
	analyzer--[[#: Analyzer]],
	obj--[[#: TUnion]],
	key--[[#: TypeObject]],
	val--[[#: TypeObject]]
)--[[#: true]]
	for _, v in ipairs(obj:GetData()) do
		-- the nil of a value that can be nil is not assigned to when nil is unchecked
		if not (v:IsNil() and shared.IsNilUnchecked()) then
			newindex_operator.NewIndexOperator(analyzer, v, key, val)
		end
	end

	return true
end

local function newindex_tuple(
	analyzer--[[#: Analyzer]],
	obj--[[#: TypeObject]],
	key--[[#: TypeObject]],
	val--[[#: TypeObject]]
)--[[#: (true, nil) | (false, Reason)]]
	if current_environment.IsRuntime(analyzer) then
		-- get().x = 1 sets x on the first value that is returned, not on the tuple
		newindex_operator.NewIndexOperator(analyzer, error_handling.GetFirstValue(analyzer, obj), key, val)
		return true
	end

	return obj:Set(key, val)
end

local newindex_table

-- a __newindex function gives what it returns
local function write_with_metamethod(
	analyzer--[[#: Analyzer]],
	obj--[[#: TTable]],
	func--[[#: TFunction | TTable]],
	key--[[#: TypeObject]],
	val--[[#: TypeObject]]
)--[[#: (true | TypeObject, nil) | (false, Reason | string)]]
	if func.Type == "table" then return newindex_table(analyzer, func, key, val) end

	return analyzer:Call(func, Tuple({obj, key, val}), analyzer_state.GetCurrentStatement(analyzer))
end

function newindex_table(
	analyzer--[[#: Analyzer]],
	obj--[[#: TTable]],
	key--[[#: TypeObject]],
	val--[[#: TypeObject]],
	raw--[[#: boolean | nil]],
	allow_nil_set--[[#: boolean | nil]]
)--[[#: (true | TypeObject, nil) | (false, Reason | string)]]
	local meta = not raw and obj:GetMetaTable()
	local key_name = key.Type == "string" and key:GetData()

	-- tbl.@Name = "x" sets what the analyzer knows of the table, it is not a field, like the index of it
	if meta and not (key_name and key_name:sub(1, 1) == "@") then
		local func = meta:Get(LString("__newindex"))

		if func and (func.Type == "table" or func.Type == "function") then
			-- it is only used for a key that the table does not have. One that is written in a type says what any write
			-- to values of it does, like the one of Immutable, and only a table that the program makes has an id
			local existing = meta.Type == "table" and
				meta:GetReferenceId() and
				current_environment.IsRuntime(analyzer) and
				obj:GetMutatedValue(key, scopes.GetScope(analyzer))

			if existing and existing:CanBeNil() and not existing:IsCertainlyNil() then
				-- one of the two is done, like in the branches of an if
				local statement = assert(analyzer_state.GetCurrentStatement(analyzer))
				local execution = {else_variables = false, else_fields = false}
				local called = control_flow.PushConditionalScope(analyzer, statement, true, true)
				called.IfExecution = execution
				local ok, err = write_with_metamethod(analyzer, obj, func, key, val)
				control_flow.PopConditionalScope(analyzer)

				if not ok then return ok, err end

				local written = control_flow.PushConditionalScope(analyzer, statement, true, true)
				written.IfExecution = execution
				written:SetElseConditionalScope(true)
				called:SetNextConditionalSibling(written)
				written:SetPreviousConditionalSibling(called)
				ok, err = newindex_table(analyzer, obj, key, val, true, allow_nil_set)
				control_flow.PopConditionalScope(analyzer)
				return ok, err
			end

			if not existing or existing:IsCertainlyNil() then
				return write_with_metamethod(analyzer, obj, func, key, val)
			end
		end
	end

	if key.Type == "integer" and current_environment.IsRuntime(analyzer) then
		error_handling.Warning(analyzer, error_messages.integer_key(key))
	end

	-- a class type is what values of it are, a write to it is a write to such a value, which can't add to
	-- or change what the class is. What is written is known where it is written
	if current_environment.IsRuntime(analyzer) and obj:IsClassType() then
		local keyval, reason = obj:FindKeyValWide(key)

		if not keyval then return false, reason end

		local ok, reason = shared.IsSubsetOf(val, keyval.val)

		if not ok then return false, reason end

		mutator_helpers.MutateTable(analyzer, obj, key, val)
		return true
	end

	local contract = obj:GetContract()

	if contract then
		if current_environment.IsRuntime(analyzer) then
			if contract.Type == "table" and (contract--[[# as TTable]]):IsReadOnlyKey(key) then
				error_handling.Error(analyzer, error_messages.readonly_field(key))
			end

			local existing
			local err

			-- what is written has to be to a key that the contract has, a string is not one of "a" | "b", and is checked
			-- against what those keys are declared as. What is read with it can have nil when it is not a key of the
			-- table, or not have it when it is one, like i of for i = 1, #t
			if contract.Type == "table" then
				if key.Type == "union" then
					existing = Union()

					for _, member in ipairs(key:GetData()) do
						local keyval, reason = (contract--[[# as TTable]]):FindKeyValWide(member)

						if not keyval then return false, reason end

						existing:AddType(keyval.val)
					end
				else
					local keyval, reason = (contract--[[# as TTable]]):FindKeyValWide(key)

					if not keyval then return false, reason end

					existing = keyval.val
				end

				if obj == contract and obj:GetMetaTable() then
					mutator_helpers.MutateTable(analyzer, obj, key, val)
					return (obj--[[# as TTable]]):SetExplicit(key, val)
				end
			else
				existing, err = contract:Get(key)
			end

			if existing then
				local declared = existing

				-- nil | function is given as the function it can be
				if declared.Type == "union" then declared = declared:RemoveCertainlyFalsy() end

				-- only a function with code to check is typed by it, another one is what it is and is compared below
				if
					val.Type == "function" and
					declared.Type == "function" and
					val:GetFunctionBodyNode() and
					not val:GetAnalyzerFunction()
				then
					-- a function type that is only a signature has no names to count
					local existing_identifiers = declared:GetInputIdentifiers()

					for i, v in ipairs(assert(val:GetInputIdentifiers())) do
						-- ... takes what is left, which can be nothing
						if
							existing_identifiers and
							not existing_identifiers[i] and
							not (
								v.Type == "expression_value" and
								v.value.sub_type == "..."
							)
						then
							error_handling.Error(analyzer, error_messages.too_many_arguments())

							break
						end
					end

					;
					(val--[[# as TFunction]]):SetInferredInputSignature(declared:GetInputSignature())

					-- what it says that it returns is compared below
					if not val:IsExplicitOutputSignature() then
						val:SetOutputSignature(declared:GetOutputSignature())
						val:SetExplicitOutputSignature(true)
					end

					;
					(val--[[# as TFunction]]):SetExplicitInputSignature(true)

					;
					(val--[[# as TFunction]]):SetCalled(false)
				end

				local ok, err = shared.IsSubsetOf(val, existing)

				if ok then
					if obj == contract then
						mutator_helpers.MutateTable(analyzer, obj, key, val)
						return true
					end

					-- what is written is widened to the contract, as it is for a local with a contract, a
					-- lens writes it to the table as it is and is widened when it is read
					if not obj.LensOf then
						val = val:CopyLiteralness(existing)
					end
				else
					-- what the field is here can be less than what it is declared as, like after if t.x then
					if obj == contract or (existing.Type == "symbol" and existing:IsNil()) then
						-- a contract like T | nil, of a table that is given to a variable declared as it
						local contract_keyval

						for _, member in ipairs(contract.Type == "union" and contract:GetData() or {contract}) do
							if member.Type == "table" then
								contract_keyval = member:FindKeyValWide(key)

								if contract_keyval then break end
							end
						end

						if contract_keyval then
							local ok, reason = shared.IsSubsetOf(val, contract_keyval.val)

							if not ok then error_handling.Error(analyzer, reason) end
						else
							error_handling.Error(analyzer, err)
						end
					else
						error_handling.Error(analyzer, err)
					end
				end
			elseif err then
				error_handling.Error(analyzer, err)

				if obj == contract then
					mutator_helpers.MutateTable(analyzer, obj, key, val)

					;
					(obj--[[# as TTable]]):SetExplicit(key, val)
				end
			end
		elseif current_environment.IsTypesystem(analyzer) and contract.Type == "table" then
			return contract:SetExplicit(key, val)
		end
	end

	if current_environment.IsTypesystem(analyzer) then
		if val.Type ~= "symbol" or not val:IsNil() then
			return (obj--[[# as TTable]]):SetExplicit(key, val)
		else
			return obj:Set(key, val)
		end
	end

	mutator_helpers.MutateTable(analyzer, obj, key, val)

	if not obj:GetContract() then
		local ok, err = obj:Set(key, val, allow_nil_set)
		local creation = key.Type == "range" and obj:GetCreationScope()

		-- in a loop that is run any number of times it is only written for some of the range
		if creation and scopes.GetScope(analyzer):IsFlowUncertainFromScope(creation) then
			local keyval = obj:FindKeyValExact(key)

			if keyval then keyval.some_of_range = true end
		end

		return ok, err
	end

	return true
end

-- a union of keys that are known
-- the keys a key that is one of several can be, for "a" | "b", and for t[#t + 1] = v where #t is 0 .. 2
local function expand_key(key--[[#: TypeObject]])--[[#: List<|TypeObject|> | false]]
	if key.Type == "range" then
		local min, max = key:GetMin(), key:GetMax()

		if
			min ~= math.floor(min) or
			max ~= math.floor(max)
			or
			max - min < 1 or
			max - min > 100
		then
			return false
		end

		local keys = {}

		for i = min, max do
			keys[#keys + 1] = LNumber(i)
		end

		return keys
	end

	if key.Type ~= "union" or key:GetCardinality() < 2 then return false end

	for _, k in ipairs(key:GetData()) do
		if not k:IsLiteral() or (k.Type ~= "string" and k.Type ~= "number") then
			return false
		end
	end

	return key:GetData()
end

-- a push says that a list is not empty, and nil at the end of it that it might be
local function track_empty(analyzer--[[#: Analyzer]], obj--[[#: TypeObject]], key--[[#: TypeObject]], val--[[#: TypeObject]])
	if
		obj.Type ~= "table" or
		(
			key.Type ~= "number" and
			key.Type ~= "range"
		)
		or
		key:IsLiteral() or
		not current_environment.IsRuntime(analyzer)
	then
		return
	end

	local contract = obj:GetContract() or obj

	if key.NextAfterTable then
		if (key.NextAfterTable == obj or key.NextAfterTable == contract) and not val:CanBeNil() then
			mutator_helpers.SetNotEmpty(analyzer, obj, val)
		end
	elseif key.LengthSourceTable then
		if (key.LengthSourceTable == obj or key.LengthSourceTable == contract) and val:CanBeNil() then
			mutator_helpers.SetMaybeEmpty(analyzer, obj)
		end
	end
end

function newindex_operator.NewIndexOperator(
	self--[[#: Analyzer]],
	obj--[[#: TypeObject]],
	key--[[#: TypeObject]],
	val--[[#: TypeObject]],
	raw--[[#: boolean | nil]],
	allow_nil_set--[[#: boolean | nil]]
)
	if obj.Type == "any" then return true end

	-- t[k] = v with k being "a" | "b" sets one of them, each of them is v or what it was
	local expanded = obj.Type == "table" and current_environment.IsRuntime(self) and expand_key(key)

	if expanded then
		for _, k in ipairs(expanded) do
			local merged = Union()
			merged:AddType(val)
			merged:AddType((obj--[[# as TTable]]):GetMutatedValue(k, scopes.GetScope(self)) or Nil())
			newindex_operator.NewIndexOperator(self, obj, k, merged, raw, true)
		end

		track_empty(self, obj, key, val)
		return true
	end

	-- what was read or written of a key that the range has can be what is written now
	local buckets = obj.Type == "table" and
		current_environment.IsRuntime(self) and
		key.Type == "range" and
		obj.mutator:Get()

	if buckets then
		local min, max = key:GetMin(), key:GetMax()
		local keys = {}

		for _, bucket in pairs(buckets) do
			local entry = bucket[#bucket]
			local k = entry and entry.key

			if
				k and
				k.Type == "number" and
				k:IsLiteral() and
				k:GetData() >= min and
				k:GetData() <= max
			then
				table.insert(keys, k)
			end
		end

		for _, k in ipairs(keys) do
			local current = (obj--[[# as TTable]]):GetMutatedValue(k, scopes.GetScope(self)) or Nil()
			mutator_helpers.MutateTable(self, obj, k, Union({current, val}))
		end
	end

	local ok, err

	if obj.Type == "union" then
		ok, err = newindex_union(self, obj, key, val)
	elseif obj.Type == "tuple" then
		ok, err = newindex_tuple(self, obj, key, val)
	elseif obj.Type == "table" then
		ok, err = newindex_table(self, obj, key, val, raw, allow_nil_set)
	else
		ok, err = obj:Set(key, val)
	end

	if not ok then
		error_handling.Error(self, assert(err))
		return
	end

	track_empty(self, obj, key, val)
end

return newindex_operator
