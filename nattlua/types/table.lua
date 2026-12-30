local setmetatable = _G.setmetatable
local next = _G.next
local mutator = require("nattlua.analyzer.mutator")
local table = _G.table
local ipairs = _G.ipairs
local tostring = _G.tostring
local assert = _G.assert
local Union = require("nattlua.types.union").Union
local Nil = require("nattlua.types.symbol").Nil
local Number = require("nattlua.types.number").Number
local LNumber = require("nattlua.types.number").LNumber
local LString = require("nattlua.types.string").LString
local String = require("nattlua.types.string").String
local Tuple = require("nattlua.types.tuple").Tuple
local error_messages = require("nattlua.error_messages")
local context = require("nattlua.analyzer.context")
local current_environment = require("nattlua.analyzer.base.current_environment")
local table_sort = require("nattlua.other.sort")
local Any = require("nattlua.types.any").Any
local shared = require("nattlua.types.shared")
local math_huge = math.huge
local MAX_TABLE_LENGTH = require("nattlua.types.number").MAX_TABLE_LENGTH
local NextAbove = require("nattlua.types.number").NextAbove
local NextBelow = require("nattlua.types.number").NextBelow
local META = require("nattlua.types.base")()
--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
-- a type of any kind, which the code tells apart by its Type
--[[#local type { TypeObject, CopyMap } = import("~/nattlua/types/type_object.lua")]]
--[[#local type TBaseType = TypeObject]]
--[[#local type { LexicalScope, TableMutator, Mutation, MutationKey, RefinementPath } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type TTable = META.@SelfArgument]]
--[[#type TTable.Type = "table"]]
--[[#local type KeyVal = {
	key = TBaseType,
	val = TBaseType,
	-- written in a loop that is run any number of times, for a key that is a range
	some_of_range = nil | true,
}]]
--[[#type TTable.literal_data_cache = Map<|string | TBaseType, KeyVal|>]]
--[[#type TTable.potential_self = TBaseType | false]]
--[[#type TTable.size = number | false]]
--[[#type TTable.disabled_unique_id = number | false]]
-- Data and literal_data_cache are those of the contract, see NewInstance
--[[#type TTable.shared_data = boolean]]
-- made by NewInstance, a value of its contract whose fields are values of their types, which it keeps the environment of
--[[#type TTable.is_value_of_type = boolean]]
-- of the environment of the typesystem, what the strings have as their metatable
--[[#type TTable.string_metatable = false | TTable]]
-- the mutations of the fields, see mutator.lua
--[[#type TTable.mutator = TableMutator]]
-- of the tables that are what a C declaration points to, see ffi/analyzer.lua: what it points to is const, and it is
-- given a string
--[[#type TTable.const_pointer = nil | true]]
--[[#type TTable.is_string = nil | true]]
-- a cdata that is being filled in with what it is made with, see ffi/main.lua
--[[#type TTable.cdata_initializing = nil | boolean]]
-- what refinement.lua keeps of a table that is the environment
--[[#type TTable.RefinementPath = false | RefinementPath]]
--[[#type META.@Name = "TTable"]]
META.Type = "table"
META:GetSet("Data", nil--[[# as List<|KeyVal|>]])
META:GetSet("ReferenceId", nil--[[# as string | false]])
META:GetSet("Contracts", nil--[[# as List<|TBaseType|>]])
-- the type the table is a value of, which what is written to it is checked against and what it has when it is not
-- written to. Only a table has one, a variable says what other values are declared as (TUpvalue.DeclaredContract)
META:GetSet("Contract", false--[[# as TBaseType | false]])
META:GetSet("CreationScope", false--[[# as false | LexicalScope]])
META:GetSet("SelfArgument", false--[[# as false | TBaseType]])

-- self in the methods of a class is its @SelfArgument, which has the fields of the class. The methods
-- are on the class itself, so it is also the metatable of self.
function META:SetSelfArgument(self_argument--[[#: TBaseType | false]])
	self.SelfArgument = self_argument

	-- it is the self argument of itself too, for self.@SelfArgument in the methods and for IsClassType. One that is a
	-- union is that for each of its tables
	for _, member in ipairs(
		self_argument and
			(
				self_argument.Type == "union" and
				self_argument:GetData() or
				{self_argument}
			) or
			{}
	) do
		if member.Type == "table" and not member:GetSelfArgument() then
			member.SelfArgument = member
		end
	end

	-- a self argument made with & from another class's starts with that class as its metatable, and one that is
	-- shared by two classes belongs to the last that set it
	if self_argument and self_argument ~= self and self_argument.Type == "table" then
		self_argument:SetMetaTable(self)
	end

	return self
end
META:GetSet("AnalyzerEnvironment", false--[[# as false | "runtime" | "typesystem"]])
META:GetSet("MutationLimit", 100)
META:GetSet("NullPointer", nil--[[# as nil | boolean]])
-- the table that a function argument sees through its contract, see new_view in function_call_body.lua
META:GetSet("ViewOf", false--[[# as false | TTable]])

-- the table that this one is a lens of, local b: T = a: the same table seen through another contract, see NewLens
META:GetSet("LensOf", false--[[# as false | TTable]])-- the types that this table was given as, in the arguments of a call to a function that says what it takes. It is
-- the table of the type, which is what the fields of it are the fields of
META:GetSet("GivenAs", false--[[# as false | List<|TBaseType|>]])

function META:AddGivenAs(contract--[[#: TBaseType]])
	local given = self.GivenAs

	if not given then
		given = {}
		self.GivenAs = given
	end

	for _, other in ipairs(given) do
		if other == contract then return end
	end

	table.insert(given, contract)
end

-- the table that this was made from by copying, which every copy of a table has in common (nil when it is not a
-- copy), so a table is known as the same one wherever the analysis copied it to. See GetOrigin
META:GetSet("Origin", false--[[# as false | TTable]])

function META:GetOrigin()--[[#: TTable]]
	return self.Origin or self
end

-- the entries of an instance are those of its type until it is written to, see NewInstance
-- what the literal_data_cache keeps a key under: its hash, or the object of an integer that is a key by identity (see
-- TInteger.Identity), which is found only by itself
local function cache_key(key--[[#: TBaseType]])--[[#: string | TBaseType | false | nil]]
	if key.Type == "integer" and key.Identity then return key end

	return key.Hash
end

local function own_data(self--[[#: TTable]])
	if not self.shared_data then return end

	local data = {}
	local literal_data_cache = {}

	for i, keyval in ipairs(self.Data) do
		local entry = {key = keyval.key, val = keyval.val}

		if keyval.some_of_range then entry.some_of_range = true end

		data[i] = entry

		local ck = cache_key(keyval.key)

		if ck then literal_data_cache[ck] = entry end
	end

	self.Data = data
	self.literal_data_cache = literal_data_cache
	self.shared_data = false
end

-- what a lens has is what the table has, only the contract is its own
function META:NewLens(contract--[[#: TBaseType]])--[[#: TTable]]
	local root = self.LensOf or self
	-- a lens shares the entries of its table, which can then not be those of the table's type
	own_data(root)
	local lens = META.New()
	lens.Data = root.Data
	lens.literal_data_cache = root.literal_data_cache
	lens.mutator = root.mutator
	lens.MetaTable = root.MetaTable
	lens.CreationScope = root.CreationScope
	lens.AnalyzerEnvironment = root.AnalyzerEnvironment
	lens.ReferenceId = root.ReferenceId
	lens.Origin = root:GetOrigin()
	lens.Contract = contract
	lens.LensOf = root
	return lens
end

-- a new table that is only what the type says, self being the type
-- a class type is the self argument of its own methods (see SetSelfArgument), it is what values of the class
-- are, and not a value
function META:IsClassType()--[[#: boolean]]
	return self.SelfArgument == self
end

-- what it has is its own, written to its mutations, and a field it has not been given is a new value of the
-- type of the field once it is read (see initialize_table_mutation_bucket)
function META:NewInstance()--[[#: TTable]]
	local instance = META.New()
	instance:SetContract(self)
	-- what is not written to it is what the type has, which whole table operations (equality, printing) see
	instance.Data = self.Data
	instance.literal_data_cache = self.literal_data_cache
	instance.shared_data = true
	instance.MetaTable = self.MetaTable
	instance.ReadOnlyKeys = self.ReadOnlyKeys
	instance.AnalyzerEnvironment = self.AnalyzerEnvironment
	instance.is_value_of_type = true
	instance.CreationScope = self.CreationScope
	instance.UniqueID = self.UniqueID
	instance.Name = self.Name
	instance.TypeOverride = self.TypeOverride
	instance.ReferenceId = self.ReferenceId
	instance.Origin = self:GetOrigin()
	instance.MutationLimit = self.MutationLimit
	instance.NullPointer = self.NullPointer
	-- an instance of a class is not the class, the class is what its methods are analyzed with as self
	instance.SelfArgument = self.SelfArgument
	return instance
end

-- the names of the fields that are set when the table is made and not written to after, {readonly Type = string}
META:GetSet("ReadOnlyKeys", false--[[# as false | Map<|string, true|>]])

function META:AddReadOnlyKey(name--[[#: string]])
	self.ReadOnlyKeys = self.ReadOnlyKeys or {}
	self.ReadOnlyKeys[name] = true
end

function META:IsReadOnlyKey(key--[[#: TBaseType]])--[[#: boolean]]
	return self.ReadOnlyKeys ~= false and
		key.Type == "string" and
		key:IsLiteral() and
		self.ReadOnlyKeys[key:GetData()] == true
end

do -- comes from tbl.@Name = "my name"
	META:GetSet("Name", false--[[# as false | TBaseType]])

	function META:SetName(name--[[#: TBaseType | false]])
		if name then assert(name:IsLiteral()) end

		self.Name = name
	end
end

function META:GetName()--[[#: TBaseType | false]]
	if not self.Name then
		local meta = self:GetMetaTable()

		if meta and meta ~= self and meta.Type == "table" then
			return (meta--[[# as TTable]]):GetName()
		end
	end

	return self.Name
end

do
	META:GetSet("MetaTable", false--[[# as TBaseType | false]])

	function META:GetMetaTable()--[[#: TBaseType | false]]
		local contract = self:GetContract()

		if contract and contract.Type == "table" and (contract--[[# as TTable]]).MetaTable then
			return (contract--[[# as TTable]]).MetaTable
		end

		return self.MetaTable
	end
end

local level = 0

function META:__tostring()--[[#: string]]
	local self = self

	if self:IsSuppressed() then return "current_table" end

	self:PushSuppress()

	do
		local contract = self:GetContract()

		if contract and contract.Type == "table" and (contract--[[# as TTable]]).Name then -- never called
			self:PopSuppress()
			return tostring(((contract--[[# as TTable]]).Name--[[# as TBaseType]]):GetData())
		end
	end

	if self.Name then
		self:PopSuppress()
		return tostring(self.Name:GetData())
	end

	local meta = self:GetMetaTable()

	if meta and meta.Type == "table" then
		local func = meta:Get(LString("__tostring"))

		if func then
			local analyzer = context:GetCurrentAnalyzer()

			if analyzer then
				-- what is analyzed in the call makes its text of types whole (a union is told apart by it)
				local limit = error_messages.type_string_limit
				error_messages.type_string_limit = false
				-- what the text of a type says is not what the program being analyzed does, so it reports nothing
				local suppressed = analyzer.SuppressDiagnostics
				analyzer.SuppressDiagnostics = true
				-- the function is given a value of the table, as what it writes to self would be written to the type
				local value = self:NewInstance()
				value.mutator:Set(self.mutator:CopyRaw())
				value:PushSuppress()
				-- the call is made with the reports of the analyzer off, so what it did not give is not told
				local returned = analyzer:Call(func, Tuple({value}))
				local str = returned and returned:GetFirstValue()
				analyzer.SuppressDiagnostics = suppressed
				error_messages.type_string_limit = limit

				if str and str.Type == "string" and str:IsLiteral() then
					self:PopSuppress()
					return tostring(str:GetData())
				end

				-- a string that is not known says nothing of the table, so it is shown as a table
				if not str or str.Type ~= "string" then
					self:PopSuppress()
					return "DEBUG: __tostring returned: " .. tostring(str)
				end
			else
				self:PopSuppress()
				return "DEBUG: no analyzer in context to call __tostring"
			end
		end
	end

	local s = {}
	level = level + 1
	local indent = ("\t"):rep(level)

	if #self.Data <= 1 then indent = " " end

	local contract = self:GetContract()
	local limit = error_messages.type_string_limit
	local total = 0

	if contract and contract.Type == "table" and contract ~= self then
		local contract_data = contract:GetData()
		local contract_len = #contract_data

		for i = 1, contract_len do
			local keyval = assert(contract_data[i])
			local table_kv = self:FindKeyValExact(keyval.key)
			local key = tostring(table_kv and table_kv.key or "nil")
			local val = tostring(table_kv and table_kv.val or "nil")
			local tkey = tostring(keyval.key)
			local tval = tostring(keyval.val)

			if key == tkey then
				s[i] = indent .. "[" .. key .. "]"
			else
				s[i] = indent .. "[" .. key .. " as " .. tkey .. "]"
			end

			if val == tval then
				s[i] = s[i] .. " = " .. val
			else
				s[i] = s[i] .. " = " .. val .. " as " .. tval
			end

			if limit then
				total = total + #s[i] + 2

				if total > limit + 2 then break end
			end
		end
	else
		local data = self.Data
		local len = #data

		for i = 1, len do
			local keyval = assert(data[i])
			local key, val = tostring(keyval.key), tostring(keyval.val)
			s[i] = indent .. "[" .. key .. "]" .. " = " .. val

			if limit then
				total = total + #s[i] + 2

				if total > limit + 2 then break end
			end
		end
	end

	level = level - 1
	self:PopSuppress()
	local str

	if #self.Data <= 1 then
		str = "{" .. table.concat(s, ",") .. " }"
	else
		str = "{\n" .. table.concat(s, ",\n") .. "\n" .. ("\t"):rep(level) .. "}"
	end

	if limit and #str > limit then str = str:sub(1, limit + 1) end

	return str
end

function META:GetArrayLength()--[[#: TBaseType]]
	local contract = self:GetContract()

	if contract then
		if contract ~= self and contract.Type == "table" then
			for _, kv in ipairs(contract.Data) do
				if kv.key.Type == "range" then return kv.key:Copy() end
			end
		end

		if contract.Type == "union" then
			for _, t in ipairs(contract.Data) do
				if t.Type == "table" then
					for _, kv in ipairs(t.Data) do
						if kv.key.Type == "range" then return kv.key:Copy() end
					end
				end
			end
		end
	end

	if #self.Data == 0 then
		if contract and contract ~= self and contract.Type == "table" then
			return (contract--[[# as TTable]]):GetArrayLength()
		end
	end

	local len = 0
	local data = self.Data
	local data_len = #data

	for i = 1, data_len do
		local key = data[i].key

		if key.Type == "range" then
			-- TODO: not very accurate
			if key:IsLiteral() then return key:Copy() end

			return key
		elseif key.Type == "number" then
			local n = key:GetData()

			if not n then return key end

			if len + 1 == n then
				len = n
			else
				break
			end
		elseif key.Type == "union" and key:IsNumeric() then
			if not key:IsLiteral() then return key end

			break
		end
	end

	return LNumber(len)
end

local function has_only_keys_of(self--[[#: TTable]], contract--[[#: TTable]])--[[#: boolean]]
	for _, keyval in ipairs(self.Data) do
		if not contract:FindKeyValExact(keyval.key) then return false end
	end

	return true
end

function META:FollowsContract(contract--[[#: TTable]])--[[#: (true, nil) | (false, Reason | string)]]
	-- it is what it is, as it is for every other type (a ref argument is checked against itself)
	if self == contract then return true end

	if self:IsSuppressed() then return true end

	if self:GetContract() == contract then return true end

	if not shared.HasMetaTableOf(self, contract) then
		return false, error_messages.metatable_subset(self, contract)
	end

	if not self.Data[1] and contract:CanBeEmpty() then return true end

	for _, keyval in ipairs(contract:GetData()) do
		local required_key = keyval.key

		if required_key:IsLiteral() then
			local res, err = self:FindKeyValExact(required_key)

			local metatable = self:GetMetaTable()

			if not res and metatable and metatable.Type == "table" then
				res, err = (metatable--[[# as TTable]]):FindKeyValExact(required_key)
			end

			local in_cdata = not res and shared.FindInCData(self, required_key)

			-- a key that the contract says can be nil, like a field of any, does not have to be there
			if in_cdata then
				local ok, err = shared.IsCDataFieldSubsetOf(in_cdata.val, keyval.val)

				if not ok then
					return false,
					error_messages.because(error_messages.table_subset(in_cdata.key), err)
				end
			elseif not res then
				if not keyval.val:CanBeNil() then return res, err end
			else
				local ok, err = shared.IsSubsetOf(res.val, keyval.val)

				if not ok then
					return false,
					error_messages.because(error_messages.table_subset(res.key), err)
				end
			end
		else
			local found_anything = false

			for _, keyval2 in ipairs(self.Data) do
				if shared.IsSubsetOf(keyval2.key, required_key) then
					self:PushSuppress()
					local ok, err = shared.IsSubsetOf(keyval2.val, keyval.val)
					self:PopSuppress()
					found_anything = true

					if not ok then
						return false,
						error_messages.because(error_messages.table_subset(keyval2.key), err)
					end
				end
			end

			-- an index whose value can be nil, like the list of List<|T|>, does not need entries, but a table with keys the
			-- contract does not have is not one without them
			if not found_anything and not (keyval.val:CanBeNil() and has_only_keys_of(self, contract)) then
				return false, error_messages.table_index(self, required_key)
			end
		end
	end

	local data = self.Data
	local len = #data

	for i = 1, len do
		local keyval = data[i]

		if not keyval.val:IsNil() then
			local res, err = contract:FindKeyValExact(keyval.key)

			-- it's ok if the key is not found, as we're doing structural checking
			if res then
				-- if it is found, we make sure its type matches
				local ok, err = shared.IsSubsetOf(keyval.val, res.val)

				if not ok then
					return false,
					error_messages.because(error_messages.table_subset(res.key), err)
				end
			end
		end
	end

	return true
end

function META:CanBeEmpty()--[[#: boolean]]
	local data = self.Data
	local len = #data

	for i = 1, len do
		if not data[i].val:CanBeNil() then return false end
	end

	return true
end

function META:IsEmpty()--[[#: boolean]]
	local contract = self:GetContract()

	if contract and contract ~= self and contract.Type == "table" then
		return (contract--[[# as TTable]]):IsEmpty()
	end

	return not self.Data[1]
end

function META.IsSubsetOf(a--[[#: TTable]], b--[[#: TBaseType]])--[[#: (true, string | nil) | (false, Reason | string)]]
	return shared.IsSubsetOf(a, b)
end

-- a table assigned to a contract can't have keys the contract doesn't allow
function META:ContainsOnlyKeysIn(contract--[[#: TTable]])
	for _, keyval in ipairs(self.Data) do
		if not contract:FindKeyValWide(keyval.key) then
			return false, error_messages.key_not_in_contract(keyval.key, contract)
		end
	end

	return true
end

function META:ContainsAllKeysIn(contract--[[#: TTable]])
	for _, keyval in ipairs(contract:GetData()) do
		if keyval.key:IsLiteral() then
			local ok, err = self:FindKeyValExact(keyval.key)

			-- a key that can be nil does not have to be there, the keys after it still do, nor does any key where nil is
			-- not checked
			if
				not ok and
				not shared.FindInCData(self, keyval.key) and
				not keyval.val:CanBeNil() and
				not shared.IsNilUnchecked()
			then
				return false,
				error_messages.because(error_messages.key_missing_contract(keyval.key, contract), err)
			end
		end
	end

	return true
end

local function write_cache(
	self--[[#: TTable]],
	key--[[#: TBaseType]],
	val--[[#: KeyVal | nil]]
)
	local ck = cache_key(key)

	if ck then self.literal_data_cache[ck] = val end
end

local function read_cache(self--[[#: TTable]], key--[[#: TBaseType]])
	local ck = cache_key(key)

	if ck then
		local val = self.literal_data_cache[ck]

		if val then return val end

		return false, error_messages.table_index(self, key)
	end

	return nil
end

-- why a key was not found. Comparing a literal key against every literal key of the table only
-- repeats that they differ, so a reason is only kept when the table has a wider key to explain.
local MAX_REASONS = 3

-- the list of reasons is made when the first one is kept, as most lookups find the key or keep none
local function is_informative_reason(key--[[#: TBaseType]], table_key--[[#: TBaseType]], reasons--[[#: Reason | false]])
	if reasons and #reasons >= MAX_REASONS then return false end

	return not (key:IsLiteral() and table_key:IsLiteral())
end

local function table_index_error(self--[[#: TTable]], key--[[#: TBaseType]], reasons--[[#: Reason | false]], is_empty--[[#: boolean | nil]])
	local err = error_messages.table_index(self, key)

	if is_empty then return error_messages.because(err, {"the table is empty"}) end

	if reasons then return error_messages.because(err, reasons) end

	return err
end

local function is_literal_key(key--[[#: TBaseType]])
	return (key.Type == "string" or key.Type == "number") and key:IsLiteral()
end

local function is_other_literal_key(key--[[#: TBaseType]], other--[[#: TBaseType]])
	return other.Type == key.Type and other:IsLiteral()
end

local function read_cache_no_error(self--[[#: TTable]], key--[[#: TBaseType]])
	local ck = cache_key(key)

	if ck then return self.literal_data_cache[ck] end

	return nil
end

function META:AddKey(
	keyval--[[#: KeyVal | false | nil]],
	key--[[#: TBaseType]],
	val--[[#: TBaseType]]
)
	if self.shared_data then
		local key = keyval and keyval.key
		own_data(self)
		keyval = nil

		if key then
			for _, entry in ipairs(self.Data) do
				if entry.key == key then
					keyval = entry

					break
				end
			end
		end
	end

	if not keyval then
		local keyval = {key = key, val = val}
		table.insert(self.Data, keyval)
		write_cache(self, key, keyval)
	else
		if keyval.key:IsLiteral() and shared.Equal(keyval.key, key) then
			keyval.val = val
		else
			keyval.val = Union({keyval.val, val})
		end
	end
end

function META:RemoveRedundantNilValues()
	own_data(self)

	for i = #self.Data, 1, -1 do
		local keyval = assert(self.Data[i])

		if
			keyval.key.Type == "number" and
			keyval.val.Type == "symbol" and
			keyval.val:IsNil()
		then
			table.remove(self.Data, i)
			write_cache(self, keyval.key, nil)
		else
			break
		end
	end
end

function META:Delete(key--[[#: TBaseType]])--[[#: true]]
	own_data(self)

	for i = #self.Data, 1, -1 do
		local keyval = self.Data[i]

		if keyval and shared.Equal(key, keyval.key) then
			table.remove(self.Data, i)
			write_cache(self, keyval.key, nil)
		end
	end

	return true
end

do
	function META:Insert(val--[[#: TBaseType]])
		self.size = (self.size--[[# as number]]) or 1
		self:Set(LNumber(self.size--[[# as number]]), val)
		self.size = (self.size--[[# as number]]) + 1
	end

	function META:Concat(separator--[[#: TBaseType | nil]])--[[#: TBaseType | string]]
		if not self:IsLiteral() then return String() end

		if
			separator and
			(
				(
					separator.Type ~= "string" or
					not separator:IsLiteral()
				)
				and
				(
					separator.Type ~= "symbol" or
					(
						separator
					):IsBoolean()
				)
			)
		then
			return String()
		end

		local out = {}

		for i, keyval in ipairs(self.Data) do
			local val = keyval.val

			-- only strings and numbers can be joined, what else is in it is an error of the call
			if not val:IsLiteral() or (val.Type ~= "string" and val.Type ~= "number") then
				return String()
			end

			out[i] = val:GetData()--[[# as string | number]]
		end

		return table.concat(out, separator and separator:GetData()--[[# as string]] or nil)
	end

	function META:Remove(index--[[#: TBaseType]])--[[#: (TBaseType, nil) | (false, Reason)]]
		local index_num = index:GetData()
		own_data(self)
		local removed_val--[[#: TBaseType | nil]] = nil
		local found_index--[[#: number | nil]] = nil

		for i = #self.Data, 1, -1 do
			local keyval = self.Data[i]

			if keyval and keyval.key.Type == "number" and keyval.key:IsLiteral() then
				local key_num = keyval.key:GetData()

				if key_num == index_num then
					removed_val = keyval.val
					found_index = i
					table.remove(self.Data, i)
					write_cache(self, keyval.key, nil)

					break
				end
			end
		end

		if not found_index then
			return false, error_messages.table_index(self, index)
		end

		for i, keyval in ipairs(self.Data) do
			if keyval and keyval.key.Type == "number" and keyval.key:IsLiteral() then
				local key_num = keyval.key:GetData()--[[# as number]]

				if key_num > (index_num--[[# as number]]) then
					write_cache(self, keyval.key, nil)
					local new_key = LNumber(key_num - 1)
					keyval.key = new_key
					write_cache(self, new_key, keyval)
				end
			end
		end

		if self.size and (self.size--[[# as number]]) > (index_num--[[# as number]]) then
			self.size = (self.size--[[# as number]]) - 1
		end

		return removed_val--[[# as TBaseType]]
	end
end

function META:GetValueUnion()--[[#: TBaseType]]
	local union = Union()

	for _, keyval in ipairs(self.Data) do
		union:AddType(keyval.val:Copy())
	end

	return union
end

function META:HasKey(key--[[#: TBaseType]])--[[#: boolean]]
	if key.Type == "deferred" then key = key:Unwrap() end

	if read_cache_no_error(self, key) then return true end

	local skip_literals = is_literal_key(key)

	for i, keyval in ipairs(self.Data) do
		if not (skip_literals and is_other_literal_key(key, keyval.key)) then
			if shared.Equal(key, keyval.key) or shared.IsSubsetOfWithoutReason(key, keyval.key) then
				return true
			end
		end
	end

	return false
end

function META:FindKeyValExact(key--[[#: TBaseType]])--[[#: (KeyVal, nil) | (false, Reason)]]
	if key.Type == "deferred" then key = key:Unwrap() end

	local keyval = read_cache(self, key)

	if keyval then return keyval end

	local reasons = false--[[# as Reason | false]]

	for i, keyval in ipairs(self.Data) do
		if keyval then
			local ok, reason = shared.IsSubsetOf(keyval.key, key)

			if ok then return keyval end

			if reason and is_informative_reason(key, keyval.key, reasons) then
				reasons = reasons or {}
				table.insert(reasons, reason)
			end
		end
	end

	return false, table_index_error(self, key, reasons)
end

function META:FindKeyValWide(key--[[#: TBaseType]], reverse--[[#: boolean | nil]])--[[#: (KeyVal, nil) | (false, Reason)]]
	if key.Type == "deferred" then key = key:Unwrap() end

	local keyval = read_cache_no_error(self, key)

	if keyval then return keyval end

	local data = self.Data
	local len = #data

	-- a table has no nil key, which unchecked_nil would make a subset of all of them
	if key.Type == "symbol" and key:IsNil() then
		return false, table_index_error(self, key, false, len == 0)
	end

	local reasons = false--[[# as Reason | false]]
	local skip_literals = is_literal_key(key)

	for i = 1, len do
		local keyval = data[i]

		-- a literal key that missed the cache can't equal or be a subset of another literal key, and comparing them gives
		-- no reason worth keeping (see is_informative_reason)
		if
			keyval and
			not (skip_literals and is_other_literal_key(key, keyval.key)) and
			not (key.Type == "integer" and key.Identity and keyval.key.Type == "integer" and keyval.key.Identity)
		then

			local ok, reason

			if reverse then
				ok, reason = shared.IsSubsetOf(keyval.key, key)
			else
				ok, reason = shared.IsSubsetOf(key, keyval.key)
			end

			if ok then return keyval end

			if i <= 20 and is_informative_reason(key, keyval.key, reasons) then
				reasons = reasons or {}
				table.insert(reasons, reason)
			end
		end
	end

	return false, table_index_error(self, key, reasons, len == 0)
end

function META:Set(key--[[#: TBaseType]], val--[[#: TBaseType | nil]], no_delete--[[#: boolean | nil]])--[[#: (true, nil) | (false, Reason | string)]]
	if
		key.Type == "string" and
		key:IsLiteral() and
		(
			key
		):GetData():sub(1, 1) == "@"
	then
		local a = context:GetCurrentAnalyzer()

		if a and current_environment.GetCurrentAnalyzerEnvironment(a) == "typesystem" then
			-- the setter that is told by the name, each takes a type of its own
			local func = self["Set" .. key:GetData():sub(2)]--[[# as function=(TTable, TBaseType | nil)>(TTable) | nil]]

			if not func then
				return false, error_messages.unknown_special_field(key)
			end

			func(self, val)
			return true
		end
	end

	if key.Type == "symbol" and key:IsNil() then
		return false, error_messages.invalid_table_index(key)
	end

	if key.Type == "number" and key:IsNan() then
		return false, error_messages.invalid_table_index(key)
	end

	-- delete entry
	if not no_delete and not self:GetContract() then
		if (not val or (val.Type == "symbol" and val:IsNil())) then
			return self:Delete(key)
		end
	end

	local contract = self:GetContract()

	if contract and contract.Type == "table" then -- TODO
		local keyval, reason = (contract--[[# as TTable]]):FindKeyValWide(key)

		if not keyval then return keyval, reason end

		local ok, reason = shared.IsSubsetOf(val--[[# as TBaseType]], keyval.val)

		if not ok then return ok, reason end
	end

	-- if the key exists, check if we can replace it and maybe the value
	local keyval, reason = self:FindKeyValWide(key)
	self:AddKey(keyval, key, val or Nil())
	return true
end

function META:SetExplicit(key--[[#: TBaseType]], val--[[#: TBaseType]])--[[#: (true, nil) | (false, Reason | string)]]
	if key.Type == "string" and key:IsLiteral() and key:GetData():sub(1, 1) == "@" then
		-- the setter that is told by the name, each takes a type of its own
		local func = self["Set" .. key:GetData():sub(2)]--[[# as function=(TTable, TBaseType | nil)>(TTable) | nil]]

		if not func then return false, error_messages.unknown_special_field(key) end

		func(self, val)
		return true
	end

	if key.Type == "symbol" and key:IsNil() then
		return false, error_messages.table_key("is nil")
	end

	-- if the key exists, check if we can replace it and maybe the value
	self:AddKey(read_cache_no_error(self, key), key, val)
	return true
end

local function by_min(a--[[#: {[1] = number, [2] = number}]], b--[[#: {[1] = number, [2] = number}]])
	return a[1] < b[1]
end

function META:Get(key--[[#: TBaseType]])--[[#: (TBaseType, nil) | (false, Reason)]]
	if
		key.Type == "string" and
		key:IsLiteral() and
		(
			key
		):GetData():sub(1, 1) == "@"
	then
		local a = context:GetCurrentAnalyzer()

		if a and current_environment.GetCurrentAnalyzerEnvironment(a) == "typesystem" then
			-- the getter that is told by the name, what it gives is made a type of
			local func = self["Get" .. key:GetData():sub(2)]--[[# as function=(TTable)>(any) | nil]]

			if not func then
				return false, error_messages.unknown_special_field(key)
			end

			-- lua_functions requires the types, so it can not be required at the top
			return require("nattlua.analyzer.base.lua_functions").LuaTypesToTuple({func(self) or Nil()}):GetFirstValue()
		end
	end

	if key.Type == "union" then
		if key:IsEmpty() then
			return false, error_messages.union_key_empty()
		end

		local union = Union()
		local errors = {}

		for _, k in ipairs(key:GetData()) do
			local obj, reason = self:Get(k)

			if obj then
				union:AddType(obj)
			else
				table.insert(errors, assert(reason))
			end
		end

		if union:GetCardinality() == 0 then return false, errors end

		return union
	end

	if (key.Type == "string" or key.Type == "number") and not key:IsLiteral() then
		local is_bounded = key.Type == "number" and key.LengthSourceTable == self
		local union = is_bounded and Union() or Union({Nil()})
		local found_non_literal = false

		for _, keyval in ipairs(self.Data) do
			if keyval.key.Type == "union" then
				for _, ukey in ipairs(keyval.key:GetData()) do
					if shared.IsSubsetOf(ukey, key) then
						local val = keyval.val

						if is_bounded and val.Type == "union" and val:IsNil() then
							val = val:Copy()
							val:RemoveType(Nil())
						end

						union:AddType(val)
					end
				end
			elseif
				keyval.key.Type == key.Type or
				keyval.key.Type == "any" or
				-- {[0 .. 9] = string}[number]
				(
					keyval.key.Type == "range" and
					key.Type == "number"
				)
			then
				if keyval.key:IsLiteral() or keyval.key.Type == "range" then
					local val = keyval.val

					if is_bounded and val.Type == "union" and val:IsNil() then
						val = val:Copy()
						val:RemoveType(Nil())
					end

					union:AddType(val)
				elseif is_bounded then
					local val = keyval.val

					if val.Type == "union" and val:IsNil() then
						val = val:Copy()
						val:RemoveType(Nil())
					end

					union:AddType(val)
				else
					found_non_literal = true

					break
				end
			end
		end

		if not (found_non_literal--[[# as boolean]]) then return union end
	end

	if key.Type == "range" then
		local union = Union()
		local min, max = key:GetMin(), key:GetMax()
		local is_bounded = key.LengthSourceTable == self
		-- a range as large as a length can be is as unbounded as 1 .. inf, it is what a length or a loop counter is
		-- when its end is not known, and what is known of a table is not all of its keys
		local is_infinite = min <= -MAX_TABLE_LENGTH or max >= MAX_TABLE_LENGTH
		-- the range is every number in it, and not only the whole ones, so it is covered by keys that are ranges
		-- that have all of it, or by a key that is any number
		local covered = false
		local spans = {}

		for _, keyval in ipairs(self.Data) do
			local overlaps = false

			-- a key that is one of several numbers, like the size of an array that is not known, is each of them
			for _, k in ipairs(keyval.key.Type == "union" and keyval.key:GetData() or {keyval.key}) do
				if k.Type == "number" then
					if k:IsLiteral() then
						local n = k:GetData()--[[# as number]]

						if n >= min and n <= max then
							overlaps = true
							table.insert(spans, {n, n})
						end
					else
						overlaps = true
						covered = true
					end
				elseif k.Type == "range" then
					if k:GetMin() <= max and k:GetMax() >= min then
						overlaps = true
						table.insert(spans, {k:GetMin(), k:GetMax()})
					end
				elseif k.Type == "any" then
					overlaps = true
					covered = true
				end
			end

			if overlaps then
				local val = keyval.val

				-- Strip nil from the value when access is bounded by #table
				if is_bounded and val.Type == "union" and val:IsNil() then
					val = val:Copy()
					val:RemoveType(Nil())
				end

				union:AddType(val)
			end
		end

		if not covered and spans[1] then
			table.sort(spans, by_min)
			local reached = NextBelow(min)

			for _, span in ipairs(spans) do
				if span[1] > NextAbove(reached) then break end

				if span[2] > reached then reached = span[2] end
			end

			covered = reached >= max
		end

		if not is_bounded and (is_infinite or not covered) then union:AddType(Nil()) end

		return union
	end

	if key.Type == "any" then
		local union = Union({Nil()})

		for _, keyval in ipairs(self.Data) do
			union:AddType(keyval.val)
		end

		return union
	end

	local keyval, reason = self:FindKeyValWide(key)

	if keyval then return keyval.val end

	local contract = self:GetContract()

	if contract and contract.Type == "table" then
		local keyval, reason = (contract--[[# as TTable]]):FindKeyValWide(key)

		if keyval then return keyval.val end

		return false, reason
	end

	return false, reason
end

function META:IsNumericallyIndexed()--[[#: boolean]]
	for _, keyval in ipairs(self.Data) do
		if not keyval.key:IsNumeric() then return false end -- TODO, check if there are holes?
	end

	return true
end

-- whether it is a list that the key is a name in, which is nil: a list is told apart from an object by a field that
-- only the object has
function META:IsNameInList(key--[[#: TBaseType]])--[[#: boolean]]
	if key.Type ~= "string" or self:GetMetaTable() then return false end

	local contract = self:GetContract()
	local list = contract and contract.Type == "table" and contract or self
	return not list:IsEmpty() and list:IsNumericallyIndexed()
end

function META:CopyLiteralness(from--[[#: TypeObject]], map--[[#: CopyMap | nil]])--[[#: TTable]]
	if from.Type ~= "table" then return self end

	if shared.Equal(self, from) then return self end

	map = map or {}

	local done = map[from]--[[# as TTable | nil]]

	if done then return done end

	local copy = self:Copy()
	map[from] = copy

	for _, keyval_from in ipairs(from:GetData()) do
		local keyval = copy:FindKeyValExact(keyval_from.key)

		if keyval then
			keyval.key = keyval.key:CopyLiteralness(keyval_from.key, map)
			keyval.val = keyval.val:CopyLiteralness(keyval_from.val, map)
		end
	end

	return copy--[[# as TTable]]
end

function META:CopyLiteralness2(from--[[#: TBaseType]])
	if from.Type ~= self.Type then return self end

	if shared.Equal(self, from) then return self end

	local ref_map = {[from] = self}

	for _, keyval_from in ipairs(from:GetData()) do
		local keyval, reason = self:FindKeyValExact(keyval_from.key)

		if keyval then
			self:Delete(keyval.key)
			self:AddKey(nil, keyval_from.key:Copy(ref_map), keyval_from.val:Copy(ref_map))
		end
	end

	return self
end

-- keys that are not in the contract are left alone, not following the contract is reported when
-- the table is checked against it
function META:CoerceUntypedFunctions(from--[[#: TTable]])
	for _, kv in ipairs(self.Data) do
		local kv_from = from:FindKeyValWide(kv.key)

		if
			kv_from and
			kv.val.Type == "function" and
			kv_from.val.Type == "function" and
			not kv.val:IsExplicitInputSignature()
		then
			kv.val:SetInferredInputSignature(kv_from.val:GetInputSignature())
			kv.val:SetOutputSignature(kv_from.val:GetOutputSignature())
			kv.val:SetExplicitOutputSignature(true)
			kv.val:SetExplicitInputSignature(true)
			kv.val:SetCalled(false)
		end
	end
end

local function copy_val(val--[[#: TBaseType | false]], map--[[#: CopyMap]], copy_tables--[[#: boolean | nil]])
	if not val then return val end

	if map[val] then
		-- if the specific reference is already copied, just return it
		return map[val]
	end

	map[val] = val:Copy(map, copy_tables)
	return map[val]
end

local function copy_val_for_return(val--[[#: TBaseType | false]], map--[[#: CopyMap]])
	if not val then return val end

	local val_type = val.Type

	if
		val_type ~= "tuple" and
		val_type ~= "union" and
		val_type ~= "table" and
		val_type ~= "function"
	then
		return val
	end

	if map[val] then return map[val] end

	return val:CopyForReturn(map)
end

function META:Copy(map--[[#: CopyMap | nil]], copy_tables--[[#: boolean | nil]], of_class--[[#: boolean | nil]])--[[#: TTable]]
	map = map or {}
	local existing = map[self]

	if existing then return existing--[[# as TTable]] end

	-- a class that what is copied refers to is still that class. A copy of it would be a copy of every class that it
	-- refers to in turn, which are then compared field by field with the ones they are copies of. The class itself has
	-- its self argument copied with it (of_class)
	if not of_class and next(map) and self:IsClassType() then return self end

	local copy = META.New()
	local d = copy.Data
	local literal_data_cache = copy.literal_data_cache
	map[self] = copy -- map any lua references from self to this new copy

	local self_argument = self.SelfArgument

	-- the methods of a class that is copied take the self argument of the copy, so it is copied before they are
	if
		self_argument and
		self_argument ~= self and
		self_argument.Type == "table" and
		not self.is_value_of_type
	then
		(self_argument--[[# as TTable]]):Copy(map, copy_tables, true)
	end

	local src = self.Data

	for i = 1, #src do
		local keyval = src[i]
		local k = keyval.key
		local mapped = map[k]

		-- what Any(), Nil(), LNumber(1) give is not written to, a copy can have it as it is
		if mapped then
			k = mapped
		elseif not k:IsShareable() then
			map[k] = k:Copy(map, copy_tables)
			k = map[k]
		end

		local v = keyval.val
		mapped = map[v]

		if mapped then
			v = mapped
		elseif v:IsShareable() then

		else
			map[v] = v:Copy(map, copy_tables)
			v = map[v]
		end

		local entry = {key = k, val = v}

		if keyval.some_of_range then entry.some_of_range = true end

		d[i] = entry

		local ck = cache_key(k)

		if ck then literal_data_cache[ck] = entry end
	end

	-- the metatable is also copied if it is part of what is copied, as it is for a class and the self type of it
	copy.MetaTable = self.MetaTable and map[self.MetaTable] or self.MetaTable
	-- one that is its own contract (@Contract = self) still is
	copy.Contract = self.Contract == self and copy or self.Contract
	copy.is_value_of_type = self.is_value_of_type
	copy.ReadOnlyKeys = self.ReadOnlyKeys
	copy.AnalyzerEnvironment = self.AnalyzerEnvironment
	copy.mutator:Set(self.mutator:CopyRaw())
	copy.CreationScope = self.CreationScope
	copy.UniqueID = self.UniqueID
	copy.Name = self.Name
	copy.TypeOverride = self.TypeOverride
	copy.ReferenceId = self.ReferenceId
	copy.Origin = self:GetOrigin()
	copy.MutationLimit = self.MutationLimit
	copy.NullPointer = self.NullPointer

	if self_argument then
		copy.SelfArgument = self_argument:Copy(map, copy_tables)
	end

	return copy
end

-- a copy whose keys and values are the ones of this table, and not copies of them
function META:ShallowCopy()--[[#: TTable]]
	local map = {}

	for _, keyval in ipairs(self.Data) do
		if keyval.key ~= self then map[keyval.key] = keyval.key end

		if keyval.val ~= self then map[keyval.val] = keyval.val end
	end

	if self.SelfArgument then map[self.SelfArgument] = self.SelfArgument end

	return self:Copy(map, nil, true)
end

function META:CopyForReturn(map--[[#: CopyMap | nil]], of_class--[[#: boolean | nil]])--[[#: TTable]]
	-- what a call gives of a class type is a value of it, and not a copy of all the types the class is made of. The
	-- class itself has its self argument copied with it (of_class), which more fields can be declared in
	if not of_class and self:IsClassType() then return self:NewInstance() end

	map = map or {}
	local existing = map[self]

	if existing then return existing--[[# as TTable]] end

	-- what an instance has not been written to is what its type has, which is not copied to give another instance
	if self.shared_data then
		local copy = self:NewInstance()
		map[self] = copy
		copy.MetaTable = self.MetaTable and map[self.MetaTable] or self.MetaTable
		copy.Contract = self.Contract
		copy.mutator:Set(self.mutator:CopyRaw())
		copy.ReferenceId = false
		return copy
	end

	local copy = META.New()
	local d = copy.Data
	local literal_data_cache = copy.literal_data_cache
	map[self] = copy
	local src = self.Data

	for i = 1, #src do
		local keyval = src[i]
		local k = keyval.key
		local k_type = k.Type

		if
			k_type == "tuple" or
			k_type == "union" or
			k_type == "table" or
			k_type == "function"
		then
			local mapped = map[k]

			if mapped then k = mapped else k = k:CopyForReturn(map) end
		end

		local v = keyval.val
		local v_type = v.Type

		if
			v_type == "tuple" or
			v_type == "union" or
			v_type == "table" or
			v_type == "function"
		then
			local mapped = map[v]

			if mapped then v = mapped else v = v:CopyForReturn(map) end
		end

		local entry = {key = k, val = v}

		if keyval.some_of_range then entry.some_of_range = true end

		d[i] = entry

		local ck = cache_key(k)

		if ck then literal_data_cache[ck] = entry end
	end

	-- the metatable is also copied if it is part of what is copied, as it is for a class and the self type of it
	copy.MetaTable = self.MetaTable and map[self.MetaTable] or self.MetaTable
	copy.Contract = self.Contract == self and copy or self.Contract
	copy.is_value_of_type = self.is_value_of_type
	copy.ReadOnlyKeys = self.ReadOnlyKeys
	copy.AnalyzerEnvironment = self.AnalyzerEnvironment
	copy.mutator:Set(self.mutator:CopyRaw())
	copy.CreationScope = self.CreationScope
	copy.UniqueID = self.UniqueID
	copy.Name = self.Name
	copy.TypeOverride = self.TypeOverride
	copy.ReferenceId = false
	copy.Origin = self:GetOrigin()
	copy.MutationLimit = self.MutationLimit
	copy.NullPointer = self.NullPointer

	local self_argument = self:GetSelfArgument()

	if self_argument then
		copy.SelfArgument = self_argument:CopyForReturn(map, true)
	end

	return copy
end

function META:GetContract()--[[#: TBaseType | false]]
	return self.Contracts[#self.Contracts] or self.Contract
end

function META:PushContract(contract--[[#: TBaseType]])
	table.insert(self.Contracts, contract)
end

function META:PopContract()
	table.remove(self.Contracts)
end

function META:HasLiteralKeys()--[[#: boolean]]
	if self:IsSuppressed() then return true end

	local contract = self:GetContract()

	if
		contract and
		contract.Type == "table" and
		contract ~= self and
		not (
			contract
		--[[# as TTable]]):HasLiteralKeys()
	then
		return false
	end

	for _, v in ipairs(self.Data) do
		if
			v.val ~= self and
			v.key ~= self and
			v.val.Type ~= "function" and
			v.key.Type ~= "function"
		then
			self:PushSuppress()
			local ok, reason = v.key:IsLiteral()
			self:PopSuppress()

			if not ok then return false end
		end
	end

	return true
end

function META:IsLiteral()--[[#: boolean]]
	if self:IsSuppressed() then return true end

	if self:GetContract() then return false end

	for _, v in ipairs(self.Data) do
		if
			v.val ~= self and
			v.key ~= self and
			v.val.Type ~= "function" and
			v.key.Type ~= "function"
		then
			self:PushSuppress()
			local ok, reason = v.key:IsLiteral()
			self:PopSuppress()

			if not ok then return false end

			self:PushSuppress()
			local ok, reason = v.val:IsLiteral()
			self:PopSuppress()

			if not ok then return false end
		end
	end

	return true
end

local function unpack_keyval(keyval--[[#: ref {key = TBaseType, val = TBaseType}]])
	local key, val = keyval.key, keyval.val
	return key, val
end

function META.Extend(a--[[#: TTable]], b--[[#: TTable]])--[[#: (TTable, nil) | (false, Reason | string)]]
	local own_contract = a:GetContract() == a
	a = a:Copy()
	b = b:Copy()
	local ref_map = {[b] = a}

	for _, keyval in ipairs(b:GetData()) do
		local key, val = keyval.key:Copy(ref_map), keyval.val:Copy(ref_map)
		local ok, reason = a:SetExplicit(key, val)

		if not ok then return ok, reason end
	end

	-- what the @ fields of the extension say of the table is said of what it makes, A & {@Name = "B"} is named B
	if b.MetaTable then a.MetaTable = b.MetaTable end

	if b.Name then a.Name = b.Name end

	if own_contract then a.Contract = a end

	return a
end

function META.Union(a--[[#: TTable]], b--[[#: TTable]])--[[#: TTable]]
	assert(b.Type == "table")
	local copy = META.New()

	for _, keyval in ipairs(a:GetData()) do
		copy:Set(unpack_keyval(keyval))
	end

	for _, keyval in ipairs(b:GetData()) do
		copy:Set(unpack_keyval(keyval))
	end

	return copy
end

do
	-- a table of the program in a contract, like a table that a contract was inferred from, is that table
	local function is_type(obj--[[#: TBaseType]])
		return obj.Type == "table" and obj:GetAnalyzerEnvironment() ~= "runtime"
	end

	local function new_value(tbl--[[#: TTable]])--[[#: TTable]]
		-- a table that has a type of its own, {foo = "foo"} as Object, gives values of that type
		local contract = tbl:GetContract()

		if contract and contract ~= tbl and contract.Type == "table" then
			return (contract--[[# as TTable]]):NewInstance()
		end

		return tbl:NewInstance()
	end

	local function value_of_type(obj--[[#: TBaseType]])--[[#: TBaseType]]
		if obj.Type == "deferred" and obj:IsResolved() then obj = obj:Unwrap() end

		if is_type(obj) then return new_value(obj--[[# as TTable]]) end

		if obj.Type == "union" then
			-- a member that is a type declared before what it is, like Operator | nil, is the table it is now
			local members = obj:GetResolvedData()

			for _, member in ipairs(members) do
				if is_type(member) then
					local union = Union()

					for _, member in ipairs(members) do
						union:AddType(is_type(member) and new_value(member--[[# as TTable]]) or member)
					end

					return union
				end
			end
		end

		return obj
	end

	-- a field has a copy of its own of an unknown value that is shared (what Number() gives), which is the key that
	-- the field is read as (t[s.i]) until it is written to, see TNumber:GetHashForMutationTracking
	local function own(val--[[#: TBaseType]])--[[#: TBaseType]]
		if val:IsShareable() and not val:IsLiteral() then return val:Copy() end

		return val
	end

	local value_when_read = {
		__index = function(entry--[[#: {of_type = TBaseType, value = TBaseType | nil}]], k--[[#: string]])
			if k ~= "value" then return nil end

			local val = own(value_of_type(entry.of_type))
			rawset(entry, "value", val)
			return val
		end,
	}

	local function initialize_table_mutation_bucket(self--[[#: TTable]], scope--[[#: LexicalScope]], key--[[#: TBaseType]], hash--[[#: MutationKey]])
		local bucket = self.mutator:InitBucket(hash)

		-- keyed by a variable, see Upvalue:RegisterKeyUser
		if type(hash) == "table" and hash.Type == "upvalue" then
			hash:RegisterKeyUser(self, key)
		end

		if bucket[1] == nil then
			if (self.Type--[[# as string]]) == "table" then
				-- initialize the table mutations with an existing value or nil, a lens shares them with its table
				local owner = self

				if self.LensOf then owner = self.LensOf--[[# as TTable]] end

				local contract = owner:GetContract()
				local val = (((contract or owner)--[[# as TTable]]):Get(key) or Nil())--[[# as TBaseType]]
				-- a field of a value of a type is a value of the field's type, which is this table's own
				local of_type = contract and
					contract ~= owner and
					(self:GetAnalyzerEnvironment() == "runtime" or owner.is_value_of_type) or
					-- self in a method is the class type, what is written to a table in it is not written to the type
					owner:IsClassType() and
					owner:GetAnalyzerEnvironment() == "typesystem"

				-- a table that has no contract has the entry of a wide key, [string] = 1, if it
				-- was set for some key, a variable that is a string might not be that key. Get says that
				-- of a range of numbers already, by the keys that are in it
				if
					not owner:GetContract() and
					self:GetAnalyzerEnvironment() == "runtime" and
					key.Type ~= "range" and
					not val:CanBeNil()
				then
					local keyval = key:IsLiteral() and owner:FindKeyValWide(key)

					if not key:IsLiteral() or keyval and keyval.some_of_range then
						val = Union({val, Nil()})
					end
				end

				local creation = self:GetCreationScope()

				if creation then
					if not scope:IsFlowCertainFromScope(creation) then scope = creation end
				else
					-- a table that was not made here (a copy of a type, what a function with a return type gives)
					-- had what it has before anything here wrote to it
					scope = assert(scope:GetRoot())
				end

				-- initial says that it is what the table has, and not something that was written to it
				if of_type then
					-- the value of the type is made when it is read, most fields are written to before that
					table.insert(
						bucket,
						setmetatable(
							{
								scope = scope,
								of_type = val,
								key = key,
								initial = true,
								from_tracking = false,
								invalidation = false,
							},
							value_when_read
						)--[[# as Mutation]]
					)
				else
					table.insert(bucket, {scope = scope, value = own(val), key = key, initial = true})
				end
			end
		end
	end

	function META:GetMutatedValue(key--[[#: TBaseType]], scope--[[#: LexicalScope]])
		local hash = key:GetHashForMutationTracking()

		if hash == nil then return end

		initialize_table_mutation_bucket(self, scope, key, hash)
		return self.mutator:Resolve(hash, scope, self)
	end

	function META:Mutate(key--[[#: TBaseType]], val--[[#: TBaseType]], scope--[[#: LexicalScope]], from_tracking--[[#: boolean | nil]])
		local hash = key:GetHashForMutationTracking()

		if hash == nil then return end

		initialize_table_mutation_bucket(self, scope, key, hash)
		self.mutator:Track{
			hash = hash,
			scope = scope,
			value = own(val),
			from_tracking = from_tracking,
			key = key,
			limit = self:GetMutationLimit(),
		}
	end

	-- the variable that was the key of hash was assigned a new value, so we no longer know
	-- what t[key] is. Go back to what the table says for the new key, in the scope of the assignment.
	function META:InvalidateKey(hash--[[#: MutationKey]], new_key--[[#: TBaseType]], scope--[[#: LexicalScope]])
		local buckets = self.mutator:Get()
		local bucket = buckets and buckets[hash]

		if not bucket then return end

		-- nothing was written since the last time, don't pile up entries in loops
		local last = bucket[#bucket]

		if last and last.invalidation and last.scope == scope then return end

		self.mutator:Track{
			hash = hash,
			scope = scope,
			value = (self:GetContract() or self):Get(new_key) or Nil(),
			key = new_key,
			limit = self:GetMutationLimit(),
			invalidation = true,
		}
	end

	function META:GetMutatedFromScope(scope--[[#: LexicalScope]], done--[[#: Map<|TBaseType, TTable|> | nil]])--[[#: TTable]]
		if not self.mutator:HasMutations() then return self end

		done = done or {}
		local known = done[self]

		if known then return known end

		local out = META.New()
		done[self] = out

		-- there is no list of the mutations of a table that was given them without the list
		for _, mutations in ipairs(self.mutator:GetList() or {}) do
			for _, mutation in ipairs(mutations) do
				local key = assert(mutation.key)
				local val = self:GetMutatedValue(key, scope)

				if val then
					if done[val] then break end

					if val.Type == "union" then
						local union = Union()

						for _, val in ipairs(val:GetData()) do
							if val.Type == "table" then
								union:AddType(val:GetMutatedFromScope(scope, done))
							else
								union:AddType(val)
							end
						end

						out:Set(key, union)
					elseif val.Type == "table" then
						out:Set(key, val:GetMutatedFromScope(scope, done))
					else
						out:Set(key, val)
					end

					break
				end
			end
		end

		return out
	end
end

do
	--[[#type TTable.disabled_unique_id = number | false]]
	META:GetSet("UniqueID", false--[[# as false | number]])
	local ref = 0

	function META:MakeUnique(b--[[#: boolean]])
		if b then
			self.UniqueID = ref
			ref = ref + 1
		else
			self.UniqueID = false
		end

		return self
	end

	function META:IsUnique()
		return self.UniqueID ~= false
	end

	function META:DisableUniqueness()
		self.disabled_unique_id = self.UniqueID
		self.UniqueID = false--[[# as false | number]]
	end

	function META:EnableUniqueness()
		self.UniqueID = self.disabled_unique_id
	end

	function META:GetHashForMutationTracking()--[[#: MutationKey | nil]]
		if self.UniqueID ~= false then return self.UniqueID end

		return nil
	end

	function META.IsSameUniqueType(a--[[#: TTable]], b--[[#: TTable]])--[[#: (true, nil) | (false, Reason)]]
		if (b.Type--[[# as string]]) ~= "table" then
			return false, error_messages.subset(a, b)
		end

		if (a.UniqueID--[[# as number | false]]) and not b.UniqueID then
			return false, error_messages.unique_type_type_mismatch(a, b)
		end

		if (a.UniqueID--[[# as number | false]]) ~= b.UniqueID then
			return false, error_messages.unique_type_mismatch(a, b)
		end

		return true
	end
end

do -- comes from tbl.@TypeOverride = "my name"
	META:GetSet("TypeOverride", false--[[# as false | TBaseType]])

	function META:SetTypeOverride(name--[[#: false | TBaseType]])
		self.TypeOverride = name
	end
end

function META:GetLuaType()
	local contract = self:GetContract()

	if contract then
		local to = contract.Type == "table" and contract.TypeOverride

		if to and to.Type == "string" and to.Data then return to.Data end
	end

	local to = self.TypeOverride
	return to and to.Type == "string" and to.Data or self.Type
end

function META.New()--[[#: TTable]]
	return META.NewObject{
		Type = "table",
		TruthyFalsy = "truthy",
		Data = {},
		CreationScope = false,
		AnalyzerEnvironment = false,
		Upvalue = false,
		DerivedKey = false,
		UniqueID = false,
		Name = false,
		Self = false,
		literal_data_cache = {},
		Contracts = {},
		TypeOverride = false,
		mutator = mutator.Hashed(),
		potential_self = false,
		string_metatable = false,
		size = false,
		disabled_unique_id = false,
		co_func = false,
		func = false,
		ReferenceId = false,
		RefinementPath = false,
		Origin = false,
		GivenAs = false,
		MetaTable = false,
		Contract = false,
		ViewOf = false,
		LensOf = false,
		ReadOnlyKeys = false,
		MutationLimit = 100,
		shared_data = false,
		is_value_of_type = false,
	}
end

return {
	TTable = TTable,
	Table = META.New,
}
