--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
local tostring = tostring
local table = _G.table
local type = _G.type
local ipairs = _G.ipairs
local Nil = require("nattlua.types.symbol").Nil
local True = require("nattlua.types.symbol").True
local False = require("nattlua.types.symbol").False
local error_messages = require("nattlua.error_messages")
local table_concat = _G.table.concat
local table_remove = _G.table.remove
local table_sort = require("nattlua.other.sort")
local table_clear = require("nattlua.other.tablex").clear
local shared = require("nattlua.types.shared")
local assert = _G.assert
local math_max = _G.math.max
local math_huge = _G.math.huge

--[[#local type { TSymbol } = require("nattlua.types.symbol")]]

--[[#local type { TNumber } = require("nattlua.types.number")]]

local META = require("nattlua.types.base")()
-- a type of any kind, which the code tells apart by its Type
--[[#local type { TypeObject, CopyMap, TTable } = import("~/nattlua/types/type_object.lua")]]
--[[#local type { MutationKey } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type TBaseType = TypeObject]]
--[[#type META.@Name = "TUnion"]]
--[[#local type TUnion = META.@SelfArgument]]
--[[#type TUnion.Type = "union"]]
--[[#type TUnion.literal_data_cache = Map<|string, TBaseType|>]]
--[[#type TUnion.tuple_source_union = {union = TUnion, index = number} | false]]
META.Type = "union"
META:GetSet("Data", false--[[# as List<|TBaseType|>]])

function META:GetNullPointer()--[[#: boolean | nil]]
	local data = self:GetData()

	if #data == 0 then return nil end

	for _, member in ipairs(data) do
		if member.Type == "table" and member:GetNullPointer() ~= false then
			return nil
		end
	end

	return false
end

do
	local MAX_MEMBERS = 64

	-- The text of a table or a function is all of its fields and signatures, and theirs, which can be more than
	-- there is time for. A union that has one, or is large, is tracked as the variable it is of or as itself
	function META:GetHashForMutationTracking()--[[#: MutationKey | nil]]
		if self.DerivedKey then return self.DerivedKey end

		local data = self.Data
		local by_identity = #data > MAX_MEMBERS

		for i = 1, #data do
			if by_identity then break end

			local obj_type = data[i].Type
			by_identity = obj_type == "table" or obj_type == "function" or obj_type == "tuple"
		end

		if not by_identity then return tostring(self) end

		local upvalue = self:GetUpvalue()

		if upvalue then return upvalue:GetHashForMutationTracking() end

		return self
	end
end

local sort = function(a--[[#: string]], b--[[#: string]])
	return a < b
end

function META:__tostring()--[[#: string]]
	if self:IsSuppressed() then return "current_union" end

	if error_messages.IsOverTypeStringBudget() then return "..." end

	local s = {}
	self:PushSuppress()
	local data = self.Data
	local len = #data

	for i = 1, len do
		s[i] = tostring(data[i])
	end

	if not (s[1]--[[# as string | nil]]) then
		self:PopSuppress()
		return "|"
	end

	self:PopSuppress()

	if len == 1 then return (s[1]--[[# as string]]) .. "|" end

	table_sort(s, sort)
	local str = table_concat(s, " | ")
	-- the text of the members is whole up to the limit, which is all that their order depends on
	local limit = error_messages.type_string_limit

	if limit and #str > limit then str = str:sub(1, limit + 1) end

	if self.DerivedKey then
		return "(" .. str .. ") --[[" .. self.DerivedKey.name .. "]]"
	end

	return str
end

local ANY_TYPE = {}
local STRING_TYPE = {}
local NUMBER_TYPE = {}

local function hash(obj--[[#: TBaseType]])
	return obj.Hash
end

local function remove(self--[[#: TUnion]], index--[[#: number]])
	local obj = assert(self.Data[index])
	table_remove(self.Data, index)
	local s = hash(obj)

	if s then self.literal_data_cache[s] = nil end
end

local LIntegerOf = require("nattlua.types.integer").LIntegerOf

local function add(self--[[#: TUnion]], obj--[[#: TBaseType]])
	-- ranges of integers that overlap or are next to each other are one range, 0LL..4LL | 5LL..9LL is 0LL..9LL. A
	-- literal stays itself, 1LL | 2LL is what x == 1 narrows
	if obj.Type == "integer" and obj.Data == false then
		local i = 1

		while i <= #self.Data do
			local m = assert(self.Data[i])

			if
				m.Type == "integer" and
				m.Data == false and
				m.CType == obj.CType and
				(
					m.Max >= obj.Min or
					m.Max + 1 == obj.Min
				)
				and
				(
					obj.Max >= m.Min or
					obj.Max + 1 == m.Min
				)
			then
				remove(self, i)
				obj = LIntegerOf(obj.CType, m.Min < obj.Min and m.Min or obj.Min, m.Max > obj.Max and m.Max or obj.Max)
				i = 1
			else
				i = i + 1
			end
		end
	end

	local s = hash(obj)

	if s then self.literal_data_cache[s] = obj end

	self.Data[#self.Data + 1] = obj
end

-- the literal string that a table has at the key, like the Type of a kind of node
local function get_tag(tbl--[[#: TTable]], key--[[#: string]])--[[#: string | false]]
	local keyval = tbl.literal_data_cache[key]
	return keyval and keyval.val.Type == "string" and keyval.val.Hash or false
end

local function find_index(self--[[#: TUnion]], obj--[[#: TBaseType]])
	local data = self.Data
	local len = #data
	-- most tables in a union are told apart by one key, which is cheaper to look at than whether they are Equal
	local key = shared.GetTagHash()
	local tag = false--[[# as string | false]]

	if key and obj.Type == "table" and not obj:IsUnique() and not obj.Name then
		local contract = obj:GetContract()

		-- tables with the same name are Equal whatever is in them
		if not contract or contract.Type ~= "table" or not contract.Name then
			tag = get_tag(obj, key)
		end
	end

	for i = 1, len do
		local v = data[i]

		if tag and key and v.Type == "table" then
			local other = get_tag(v, key)

			if other and other ~= tag then goto continue end
		end

		-- functions of other bodies are not the same, which is cheaper to tell than whether they are Equal
		if
			v.Type == obj.Type and
			(
				v.Type ~= "function" or
				obj.Type ~= "function" or
				v.FunctionBodyNode == obj.FunctionBodyNode
			)
			and
			shared.Equal(v, obj)
		then
			return i
		end

		::continue::
	end

	return nil
end

-- shared.Equal only compares the hash of these types, so if the union has no entry
-- for the hash it cannot contain an equal type, and there is no need to scan it
local equal_by_hash = {number = true, string = true, range = true, integer = true}

local function contains_equal(self--[[#: TUnion]], obj--[[#: TBaseType]])
	local s = hash(obj)

	if s then
		if self.literal_data_cache[s] then return true end

		if equal_by_hash[obj.Type] then return false end
	end

	-- a value of a type is most often equal to a value of the same type, which is found before comparing it with
	-- the others, like in a union of the kinds of a class
	if obj.Type == "table" then
		local contract = obj:GetContract()

		if contract then
			local data = self.Data

			for i = 1, #data do
				local v = data[i]

				if v.Type == "table" and v:GetContract() == contract and shared.Equal(v, obj) then return true end
			end
		end
	end

	return find_index(self, obj) ~= nil
end

function META:AddType(e--[[#: TBaseType]])
	if e.Type == "union" then
		for i = 1, #e.Data do
			self:AddType(e.Data[i])
		end

		return self
	end

	if contains_equal(self, e) then return self end

	add(self, e)
	return self
end

-- what is known to not be Equal to any of the members, like a member of another union is to the other members of it
function META:AddDistinctType(e--[[#: TBaseType]])
	add(self, e)
	return self
end

local function add_data(self--[[#: TUnion]], data--[[#: List<|TBaseType|>]])
	local len = #data
	-- the first value of each type, as many unions can be of values of the same types, like a field that all kinds of a
	-- class have
	local by_contract = {}--[[# as Map<|TBaseType, TBaseType|>]]

	for i = 1, len do
		local v = data[i]

		if v.Type == "union" then
			local ulen = #v.Data

			for j = 1, ulen do
				local w = v.Data[j]
				local contract = w.Type == "table" and w:GetContract()
				local first = contract and by_contract[contract]

				if first and shared.Equal(first, w) or contains_equal(self, w) then goto w_continue end

				add(self, w)

				if contract and not first then by_contract[contract] = w end

				::w_continue::
			end

			goto continue
		end

		if contains_equal(self, v) then goto continue end

		add(self, v)

		::continue::
	end
end

function META:GetData()--[[#: List<|TBaseType|>]]
	return self.Data
end

function META:GetCardinality()--[[#: number]]
	return #self.Data
end

function META:RemoveType(e--[[#: TBaseType]])
	if e.Type == "union" then
		for i, v in ipairs(e.Data) do
			self:RemoveType(v)
		end

		return self
	end

	local index = find_index(self, e)

	if index then remove(self, index) end

	return self
end

function META:Clear()
	table_clear(self.Data)
	table_clear(self.literal_data_cache)
end

function META:HasTuples()
	for _, obj in ipairs(self.Data) do
		if obj.Type == "tuple" then return true end
	end

	return false
end

-- what several results of a call give as one value is what the first value of each of them is
function META:GetFirstValue()--[[#: TBaseType]]
	if not self:HasTuples() then return self end

	return self:GetAtTupleIndexUnion(1) or Nil()
end

function META:GetTupleLength()
	local len = 0

	for _, obj in ipairs(self.Data) do
		if obj.Type == "union" or obj.Type == "tuple" then
			len = math_max(len, obj:GetTupleLength())
		else
			len = math_max(len, 1)
		end
	end

	return len
end

function META:GetAtTupleIndex(i--[[#: number]])
	if i > self:GetTupleLength() then return nil end

	local obj = self:GetAtTupleIndexUnion(i)

	if obj then
		if obj.Type == "union" then
			return obj:GetAtTupleIndexUnion(i)
		elseif obj.Type == "tuple" then
			return obj:GetWithNumber(i)
		end
	end

	return obj
end

function META:GetAtTupleIndexUnion(i--[[#: number]])
	if not self:HasTuples() then return self:Simplify() end

	local val--[[#: TBaseType | nil]]
	local is_inf = false

	for _, obj in ipairs(self.Data) do
		if obj.Type == "tuple" then
			local found, err = obj:GetWithNumber(i)

			if found then
				if obj:GetElementCount() == math_huge then is_inf = true end

				if found.Type == "union" then
					found, err = found:GetAtTupleIndexUnion(1)
				elseif found.Type == "tuple" then
					found, err = found:GetAtTupleIndex(1)
				end
			end

			if found then
				if val then val = self.New({val, found}) else val = found end
			else
				if val then val = self.New({val, Nil()}) else val = Nil() end
			end
		elseif i == 1 then
			if val then val = self.New({val, obj}) else val = obj end
		else
			if val then val = self.New({val, Nil()}) else val = Nil() end
		end
	end

	-- a union that has tuples has a member
	val = assert(val)

	if
		(
			val.Type == "symbol" or
			val.Type == "union" and
			val:GetCardinality() == 1
		)
		and
		val:IsNil()
	then
		return nil
	end

	if val.Type == "union" and val:GetCardinality() == 1 then return val.Data[1] end

	return val, is_inf
end

function META:HasTypeObject(obj--[[#: TBaseType]])
	for i, v in ipairs(self.Data) do
		if shared.IsSubsetOfWithoutReason(obj, v) then return v end
	end

	return false
end

function META:IsEmpty()
	return self.Data[1] == nil
end

function META:RemoveCertainlyFalsy()
	local copy = META.New()

	for _, obj in ipairs(self.Data) do
		if not obj:IsCertainlyFalse() then add(copy, obj) end
	end

	return copy:Simplify()
end

function META:GetTruthy()
	local copy = META.New()

	for _, obj in ipairs(self.Data) do
		if obj:IsTruthy() then add(copy, obj) end
	end

	return copy
end

function META:GetFalsy()
	local copy = META.New()

	for _, obj in ipairs(self.Data) do
		if obj:IsFalsy() then add(copy, obj) end
	end

	return copy
end

function META:IsTypeExceptNil(typ--[[#: string]])
	if self:IsEmpty() then return false end

	for _, obj in ipairs(self.Data) do
		if obj.Type == "symbol" and obj:IsNil() then

		elseif obj.Type == typ then
			return true
		end
	end

	return false
end

function META:HasClassType()--[[#: boolean]]
	for _, obj in ipairs(self.Data) do
		if obj.Type == "table" and obj:IsClassType() then return true end
	end

	return false
end

function META:HasType(typ--[[#: string]])
	return self:GetType(typ) ~= false
end

function META:IsNil()--[[#: boolean]]
	for _, obj in ipairs(self.Data) do
		if obj:IsNil() then return true end
	end

	return false
end

function META:CanBeNil()--[[#: boolean]]
	for _, obj in ipairs(self.Data) do
		if obj:CanBeNil() then return true end
	end

	return false
end

function META:IsCertainlyNil()--[[#: boolean]]
	for _, obj in ipairs(self.Data) do
		if not obj:IsCertainlyNil() then return false end
	end

	return #self.Data > 0
end

function META:IsCertainlyNotNil()
	for _, obj in ipairs(self.Data) do
		if not obj:IsCertainlyNotNil() then return false end
	end

	return #self.Data > 0
end

function META:GetType(typ--[[#: ref string]])
	for _, obj in ipairs(self.Data) do
		if obj.Type == typ then return obj end
	end

	return false
end

function META:Union(union--[[#: TUnion]])
	local copy = self:Copy()

	for _, e in ipairs(union.Data) do
		copy:AddType(e)
	end

	return copy
end

do
	-- a deferred type in a union (false | T where T is declared before what it is) is what it refers to, a union of
	-- the union then, which a copy has the members of
	local function add_members(out--[[#: List<|TBaseType|>]], data--[[#: List<|TBaseType|>]])
		for _, obj in ipairs(data) do
			if obj.Type == "deferred" then obj = obj:Unwrap() end

			if obj.Type == "union" then
				add_members(out, obj.Data)
			else
				table.insert(out, obj)
			end
		end
	end

	-- the members, with what a deferred one is in place of it
	function META:GetResolvedData()--[[#: List<|TBaseType|>]]
		for _, obj in ipairs(self.Data) do
			if obj.Type == "deferred" then
				local out = {}
				add_members(out, self.Data)
				return out
			end
		end

		return self.Data
	end
end

function META:Copy(map--[[#: CopyMap | nil]], copy_tables--[[#: nil | boolean]])--[[#: TUnion]]
	map = map or {}
	local existing = map[self]

	if existing then return existing--[[# as TUnion]] end -- TODO map[self] doesn't make return map[self] not nil
	local copy = META.New()
	map[self] = copy
	local data = copy.Data
	local literal_data_cache = copy.literal_data_cache
	local src = self:GetResolvedData()

	for i = 1, #src do
		local obj = src[i]
		local mapped = map[obj]

		if mapped then
			obj = mapped
		elseif obj:IsShareable() then

		-- what Any(), Nil(), LNumber(1) give is not written to, a copy can have it as it is
		elseif obj.Type == "table" and not copy_tables then

		-- keep shared table references when the caller explicitly asked for it
		else
			map[obj] = obj:Copy(map, copy_tables)
			obj = map[obj]
		end

		local s = hash(obj)

		if s then literal_data_cache[s] = obj end

		data[i] = obj
	end

	return copy
end

-- 0 | 1 is a counter that is any number later, like 0 is, unless a loop counts with it. The strings of a union are most often
-- the names of what something can be, which are all there are
function META:Widen()--[[#: TBaseType]]
	local widened = META.New()

	for _, obj in ipairs(self:GetResolvedData()) do
		widened:AddType(obj.Type == "number" and not obj:IsDontWiden() and obj:Widen() or obj)
	end

	return widened:Simplify()
end

-- a union of the same members, for when members are added or taken out and the ones it has are not changed
function META:ShallowCopy()--[[#: TUnion]]
	local copy = META.New()
	local src = self:GetResolvedData()

	for i = 1, #src do
		add(copy, src[i])
	end

	return copy
end

function META:CopyForReturn(map--[[#: CopyMap | nil]])--[[#: TUnion]]
	map = map or {}
	local existing = map[self]

	if existing then return existing--[[# as TUnion]] end

	local copy = META.New()
	map[self] = copy
	local data = copy.Data
	local literal_data_cache = copy.literal_data_cache
	local src = self:GetResolvedData()

	for i = 1, #src do
		local obj = src[i]
		local obj_type = obj.Type

		if
			obj_type == "tuple" or
			obj_type == "union" or
			obj_type == "table" or
			obj_type == "function"
		then
			local mapped = map[obj]

			if mapped then obj = mapped else obj = obj:CopyForReturn(map) end
		end

		local s = hash(obj)

		if s then literal_data_cache[s] = obj end

		data[i] = obj
	end

	return copy
end

function META:IsTruthy()--[[#: boolean]]
	for _, v in ipairs(self.Data--[[# as List<|TBaseType|>]]) do
		if v:IsTruthy() then return true end
	end

	return false
end

function META:IsFalsy()--[[#: boolean]]
	for _, v in ipairs(self.Data--[[# as List<|TBaseType|>]]) do
		if v:IsFalsy() then return true end
	end

	return false
end

function META:IsLiteral()--[[#: boolean]]
	for _, obj in ipairs(self.Data--[[# as List<|TBaseType|>]]) do
		if not obj:IsLiteral() then return false end
	end

	return true
end

function META:SetTupleSourceUnion(source_union--[[#: TUnion]], index--[[#: number]])
	self.tuple_source_union = {union = source_union, index = index}
end

function META:GetTupleSourceUnion()
	return self.tuple_source_union
end

function META.New(data--[[#: nil | List<|TBaseType|>]])--[[#: TUnion]]
	local self = META.NewObject{
		Type = "union",
		Data = {},
		literal_data_cache = {},
		suppress = false--[[# as boolean]],
		tuple_source_union = false,
		TruthyFalsy = "unknown",
		Upvalue = false,
		DerivedKey = false,
	}

	local list = data--[[# as List<|TBaseType|> | nil]]

	if list then add_data(self, list) end

	return self
end

-- whether it is one function with several signatures, and not one of several functions: every function in it is only a
-- signature, or an analyzer function that checks its arguments against its signature
function META:IsOverloads()--[[#: boolean]]
	for _, obj in ipairs(self.Data) do
		if obj.Type ~= "function" or obj:GetFunctionBodyNode() and not obj:GetAnalyzerFunction() then
			return false
		end
	end

	return true
end

function META:Simplify()
	return #self.Data == 1 and self.Data[1] or self
end

function META:IsNumeric()--[[#: boolean]]
	for _, obj in ipairs(self.Data--[[# as List<|TBaseType|>]]) do
		if not obj:IsNumeric() then return false end
	end

	return true
end

function META:Get(key--[[#: TBaseType]])--[[#: (TBaseType, nil) | (false, Reason)]]
	local union = META.New()
	local errors = {}

	for _, obj in ipairs(self.Data) do
		if obj.Type == "table" and obj:IsEmpty() then

		else
			local val, err = obj:Get(key)

			if val then union:AddType(val) else table.insert(errors, err) end
		end
	end

	if union:GetCardinality() == 0 then return false, errors end

	return union:Simplify()
end

return {
	TUnion = TUnion,
	Union = META.New,
	Nilable = function(typ--[[#: TBaseType]])
		return META.New({typ, Nil()})
	end,
	Boolean = function()
		return META.New{True(), False()}
	end,
}
