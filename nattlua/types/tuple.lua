--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
--ANALYZE
local tostring = tostring
local table = _G.table
local math = math
local assert = assert
local debug = debug
local error = error
local setmetatable = _G.setmetatable
local Union = require("nattlua.types.union").Union
local Nil = require("nattlua.types.symbol").Nil
local Any = require("nattlua.types.any").Any
local error_messages = require("nattlua.error_messages")
local shared = require("nattlua.types.shared")
local ipairs = _G.ipairs
local type = _G.type
local table_unpack = _G.unpack or _G.table.unpack
-- Set refuses to build tuples with more elements than this one by one
local MAX_SET_INDEX = 32
local META = require("nattlua.types.base")()
-- a type of any kind, which the code tells apart by its Type
--[[#local type { TypeObject, CopyMap } = import("~/nattlua/types/type_object.lua")]]
--[[#local type TBaseType = TypeObject]]
META.Type = "tuple"
--[[#type META.@Name = "TTuple"]]
--[[#local type TTuple = META.@SelfArgument]]
--[[#type TTuple.Type = "tuple"]]
META:GetSet("Data", nil--[[# as List<|TBaseType|>]])
META:GetSet("Unpackable", false--[[# as boolean]])
--[[#type TTuple.Remainder = TTuple | false]]
META.Repeat = false
--[[#type TTuple.Repeat = number | false]]

function META:__tostring()
	if self:IsSuppressed() then return "current_tuple" end

	self:PushSuppress()
	local strings--[[#: List<|string|>]] = {}
	local data = self.Data
	local len = #data
	local limit = error_messages.type_string_limit
	local total = 0

	for i = 1, len do
		local str = tostring(data[i])
		strings[i] = str

		if limit then
			total = total + #str + 2

			if total > limit + 2 then break end
		end
	end

	if self.Remainder then table.insert(strings, tostring(self.Remainder)) end

	local s = "("

	if #strings == 1 and strings[1] then
		s = s .. strings[1] .. ","
	else
		s = s .. table.concat(strings, ", ")
	end

	s = s .. ")"

	if self.Repeat then s = s .. "*" .. tostring(self.Repeat) end

	self:PopSuppress()

	if limit and #s > limit then s = s:sub(1, limit + 1) end

	return s
end

function META:Merge(tup--[[#: TTuple]])--[[#: TTuple]]
	local src = self.Data
	-- one at the end that can be nil is still a value, what is repeated or comes after them is copied below
	local len = (tup.Repeat == math.huge or tup.Repeat == 0) and 0 or #tup.Data

	for i = 1, len do
		local a = self:GetWithNumber(i)
		local b = tup:GetWithNumber(i)

		if a and b then src[i] = Union({a, b}) elseif b then src[i] = b:Copy() end
	end

	self.Remainder = tup.Remainder or self.Remainder
	self.Repeat = tup.Repeat or self.Repeat
	return self
end

function META:Copy(map--[[#: CopyMap | nil]], copy_tables--[[#: boolean | nil]])--[[#: TTuple]]
	map = map or {}
	local existing = map[self]

	if existing then return existing--[[# as TTuple]] end

	local copy = META.New({})
	map[self] = copy
	local data = self.Data
	local copy_data = copy.Data
	local len = #data

	for i = 1, len do
		local val = data[i]
		local mapped = map[val]

		if mapped then
			copy_data[i] = mapped
		elseif val:IsShareable() then
			-- what Any(), Nil(), LNumber(1) give is not written to, a copy can have it as it is
			copy_data[i] = val
		else
			map[val] = val:Copy(map, copy_tables)
			copy_data[i] = map[val]
		end
	end

	copy.Repeat = self.Repeat
	copy.Remainder = self.Remainder and self.Remainder:Copy(map, copy_tables) or false
	copy.Unpackable = self.Unpackable
	return copy
end

function META:CopyForReturn(map--[[#: CopyMap | nil]])--[[#: TTuple]]
	map = map or {}
	local existing = map[self]

	if existing then return existing--[[# as TTuple]] end

	local copy = META.New({})
	map[self] = copy
	local data = self.Data
	local copy_data = copy.Data
	local len = #data

	for i = 1, len do
		local val = data[i]

		-- a type that is declared before what it is gives what it is, the class types of it are values of them
		if val.Type == "deferred" and val:IsResolved() then val = val:Unwrap() end

		local val_type = val.Type

		if
			val_type ~= "tuple" and
			val_type ~= "union" and
			val_type ~= "table" and
			val_type ~= "function"
		then
			copy_data[i] = val
		else
			local mapped = map[val]

			if mapped then
				copy_data[i] = mapped
			else
				copy_data[i] = val:CopyForReturn(map)
			end
		end
	end

	copy.Repeat = self.Repeat

	do
		local remainder = self.Remainder

		if not remainder then
			copy.Remainder = false
		else
			local remainder_type = remainder.Type

			if
				remainder_type ~= "tuple" and
				remainder_type ~= "union" and
				remainder_type ~= "table" and
				remainder_type ~= "function"
			then
				copy.Remainder = remainder
			else
				local mapped = map[remainder]

				if mapped then
					copy.Remainder = mapped--[[# as TTuple]]
				else
					copy.Remainder = remainder:CopyForReturn(map)
				end
			end
		end
	end

	copy.Unpackable = self.Unpackable
	return copy
end

function META.IsSubsetOfTupleWithoutExpansion(a--[[#: TTuple]], b--[[#: TBaseType]])--[[#: boolean, Reason | string | nil, TBaseType | nil, TBaseType | string | nil, number | nil]]
	for i, a_val in ipairs(a:GetData()) do
		local b_val, err = b:GetWithoutExpansion(i)

		if not b_val then return b_val, err, a_val, "nil", i end

		local ok, err = shared.IsSubsetOf(a_val, b_val)

		if not ok then return ok, err, a_val, b_val, i end
	end

	return true
end

function META.IsSubsetOfTupleAtIndexWithoutExpansion(a--[[#: TTuple]], b--[[#: TTuple]], i--[[#: number]])--[[#: (true, nil) | (false, Reason | string, TBaseType, TBaseType, number)]]
	local a_val, a_err = a:GetWithNumber(i)

	if not a_val then
		if b:HasInfiniteValues() or b:IsInfinite() or b:HasVariadicElement() then
			return true
		end

		local b_val, b_err = b:GetWithoutExpansion(i)

		if b_val and b_val:CanBeNil() then
			a_val = Nil()
		else
			return false, a_err, Nil(), b_val or Nil(), i
		end
	end

	local b_val, err = b:GetWithoutExpansion(i)

	if not b_val then return false, err, a_val, Nil(), i end

	-- f(a, ...) gives f the values of ... from where it is, what this argument is is the first of them
	if a_val.Type == "tuple" and i == #a.Data and b_val.Type ~= "tuple" then
		a_val = a_val:GetFirstValue() or Nil()
	end

	local ok, err = shared.IsSubsetOf(a_val, b_val)

	if not ok then return false, err, a_val, b_val or Nil(), i end

	return true
end

-- a missing value is the index missing, which is what getting it says
function META.IsSubsetOfTupleAtIndex(a--[[#: TTuple]], b--[[#: TTuple]], i--[[#: number]])--[[#: (true, nil) | (false, Reason | string, TBaseType, TBaseType, number)]]
	local a_val = a:GetWithNumber(i)
	local b_val = b:GetWithNumber(i)

	if a_val and a_val.Type == "union" then a_val = a_val:GetAtTupleIndex(1) end

	if b_val and b_val.Type == "union" then b_val = b_val:GetAtTupleIndex(1) end

	if not a_val then
		-- If b has infinite values (variadic), missing args are allowed
		if b:HasInfiniteValues() or b:IsInfinite() or b:HasVariadicElement() then
			return true
		end

		if b_val and b_val:CanBeNil() then
			a_val = Nil()
		else
			return false, error_messages.missing_index(i), Nil(), b_val or Nil(), i
		end
	end

	if not b_val then return false, error_messages.missing_index(i), a_val, Nil(), i end

	if b_val.Type == "tuple" then
		b_val = b_val:GetWithNumber(1)

		if not b_val then return false, error_messages.missing_index(i), a_val, Nil(), i end
	end

	local ok, reason = shared.IsSubsetOf(a_val, b_val)

	if not ok then return false, reason, a_val, b_val, i end

	return true
end

function META.IsSubsetOfTuple(a--[[#: TTuple]], b--[[#: TTuple]])--[[#: boolean, Reason | string | nil, TBaseType | nil, TBaseType | string | nil, number | nil]]
	if shared.Equal(a, b) then return true end

	for i = 1, math.max(a:GetMinimumLength2(), b:GetMinimumLength2()) do
		local ok, reason, a_val, b_val, i = a.IsSubsetOfTupleAtIndex(a, b, i)

		if not ok then return ok, reason, a_val, b_val, i end
	end

	return true
end

--[[#local type TupleSubsetError = {[1] = Reason | string, [2] = TBaseType, [3] = TBaseType, [4] = number}]]

function META.SubsetOrFallbackWithTuple(a--[[#: TTuple]], b--[[#: TTuple]])--[[#: TTuple, List<|TupleSubsetError|>]]
	if shared.Equal(a, b) then return a, {} end

	local errors = {}--[[# as List<|TupleSubsetError|>]]

	for i = 1, math.max(a:GetMinimumLength2(), b:GetMinimumLength2()) do
		local ok, reason, a_val, b_val, offset = a.IsSubsetOfTupleAtIndex(a, b, i)

		if not ok then
			if not errors[1] then a = a:Copy() end

			a:Set(i, b_val)
			table.insert(errors, {reason, a_val, b_val, offset})
		end
	end

	return a, errors
end

function META.IsNotSubsetOfTuple(a--[[#: TTuple]], b--[[#: TTuple]])--[[#: List<|TupleSubsetError|> | nil]]
	if shared.Equal(a, b) then return nil end

	local errors = {}--[[# as List<|TupleSubsetError|>]]
	local expected = b:GetMinimumLength2()

	-- (number, string) in parentheses is a tuple at the end of b, whose values are expected too
	if b.Remainder then
		local rest = b.Remainder:GetMinimumLength2()

		if rest > 0 then expected = #b.Data + rest end
	end

	for i = 1, math.max(a:GetMinimumLength2(), expected) do
		local ok, reason, a_val, b_val, offset = a.IsSubsetOfTupleAtIndex(a, b, i)

		if not ok then table.insert(errors, {reason, a_val, b_val, offset}) end
	end

	return errors[1] and errors or nil
end

-- with keep_last a tuple that is the last value of a is one value, so what can be nil in b after it is not there
function META.SubsetWithoutExpansionOrFallbackWithTuple(a--[[#: TTuple]], b--[[#: TTuple]], keep_last--[[#: boolean | nil]])--[[#: TTuple, List<|TupleSubsetError|>]]
	if shared.Equal(a, b) then return a, {} end

	local errors = {}--[[# as List<|TupleSubsetError|>]]

	local len = math.max(a:GetMinimumLength2(), b:GetMinimumLength2())

	if keep_last then len = math.max(#a.Data, b:GetMinimumLength()) end

	for i = 1, len do
		local ok, reason, a_val, b_val, offset = a.IsSubsetOfTupleAtIndexWithoutExpansion(a, b, i)

		if not ok then
			if not errors[1] then a = a:Copy() end

			a:Set(i, b_val)
			table.insert(errors, {reason, a_val, b_val, offset})
		end
	end

	return a, errors
end

function META:HasTuples()--[[#: boolean]]
	for _, v in ipairs(self.Data) do
		if v.Type == "tuple" then return true end
	end

	if self.Remainder and self.Remainder.Type == "tuple" then return true end

	return false
end

function META:GetUnpackedElementCount()--[[#: number]]
	local len = 0

	for i, v in ipairs(self.Data) do
		if v.Type == "tuple" then
			len = len + v:GetUnpackedElementCount()
		elseif v.Type == "union" then
			local length = 0

			for i, v in ipairs(v:GetData()) do
				if v.Type == "tuple" then
					length = math.max(length, v:GetUnpackedElementCount())
				else
					length = math.max(length, 1)
				end
			end

			len = len + length
		else
			len = len + 1
		end
	end

	local remainder = self.Remainder and self.Remainder:GetUnpackedElementCount() or 0
	local rep = self.Repeat or 1
	return (len + remainder) * rep
end

function META:GetTupleLength()--[[#: number]]
	local len = self:GetUnpackedElementCount()

	for _, obj in ipairs(self.Data) do
		if obj.Type == "union" or obj.Type == "tuple" then
			len = math.max(len, obj:GetTupleLength())
		else
			len = math.max(len, 1)
		end
	end

	return len
end

function META:IsInfinite()--[[#: boolean]]
	return self.Remainder and self.Remainder.Repeat == math.huge
end

function META:HasVariadicElement()--[[#: boolean]]
	-- Check if any element in the tuple is itself an infinite/variadic tuple
	for _, v in ipairs(self.Data) do
		if v.Type == "tuple" and (v:HasInfiniteValues() or v:IsInfinite()) then
			return true
		end
	end

	return false
end

-- the second value is true when it is an infinite tuple, or why there is no value
function META:GetAtTupleIndex(i--[[#: number]])--[[#: TBaseType | false | nil, boolean | Reason | nil]]
	if i > self:GetTupleLength() then return nil end

	local obj = self:GetWithNumber(i)

	if obj then
		if obj.Type == "union" then
			return obj:GetAtTupleIndexUnion(i)
		elseif obj.Type == "tuple" then
			if obj:IsInfinite() then return obj, true end

			return obj:GetWithNumber(i)
		end
	end

	return obj
end

function META:GetWithNumber(i--[[#: number]])--[[#: (TBaseType, nil) | (false, Reason)]]
	local val = self.Data[i]

	-- f(a, g()) where g gives one of several tuples, what is at the place of g is the first value of them. A tuple of
	-- only such a union, like a signature that returns one of several tuples, is that union
	if val and i > 1 and i == #self.Data and val.Type == "union" and val:HasTuples() then val = nil end

	if not val and self.Repeat and i <= (#self.Data * self.Repeat) then
		return self.Data[((i - 1) % #self.Data) + 1]--[[# as TBaseType]]
	end

	if not val and self.Remainder then
		return self.Remainder:GetWithNumber(i - #self.Data)
	end

	if not val then
		local last = self.Data[#self.Data]

		if last then
			if last.Type == "tuple" and (last.Repeat or last.Remainder) then
				return last:GetWithNumber(i)
			end

			if last.Type == "tuple" and last.Repeat == math.huge then return last end

			if last.Type == "union" and last:HasTuples() then
				local i = i - #self.Data + 1
				local found = Union()

				for _, v in ipairs(last:GetData()) do
					if v.Type == "tuple" then
						local obj = v:GetWithNumber(i)

						if obj then found:AddType(obj) end
					elseif v.Type == "union" then
						if i == 1 then
							local obj = v:GetAtTupleIndexUnion(i)

							if obj then found:AddType(obj) end
						end
					elseif i == 1 then
						found:AddType(v)
					end
				end

				if found:GetCardinality() == 1 then return found:GetData()[1]--[[# as TBaseType]] end

				return found
			end
		end
	end

	if not val then return false, error_messages.missing_index(i) end

	return val
end

function META:Get(key--[[#: TBaseType]])--[[#: (TBaseType, nil) | (false, Reason)]]
	if key.Type == "union" then
		local union = Union()

		for _, v in ipairs(key:GetData()) do
			if v.Type == "number" then
				local val = self:Get(v)

				if val then union:AddType(val) end
			end
		end

		return union--[[# as TBaseType]]
	end

	if key.Type ~= "number" then
		return false, {"attempt to index tuple with", key.Type}
	end

	if key:IsLiteral() then return self:GetWithNumber(key:GetData()) end

	local union = Union()

	-- the values up to the minimum length are always there
	for i = 1, self:GetMinimumLength() do
		union:AddType(assert(self:GetWithNumber(i)))
	end

	return union
end

function META:IsLiteral()
	for _, v in ipairs(self.Data) do
		if not v:IsLiteral() then return false end
	end

	return true
end

function META:GetWithoutExpansion(i--[[#: number]])--[[#: (TBaseType, nil) | (false, Reason)]]
	local val = self.Data[i]

	if not val then if self.Remainder then return self.Remainder end end

	if not val then return false, error_messages.missing_index(i) end

	return val
end

-- TODO, this should really be SetWithNumber, and Set should take a number object
function META:Set(i--[[#: number | TBaseType]], val--[[#: TBaseType]])--[[#: (true, nil) | (false, Reason)]]
	local index = i--[[# as number]]

	-- the index can be the number type
	if type(i) == "table" then
		local number_type = i

		if number_type.Type ~= "number" then return false, {"expected number"} end

		local number = number_type:GetData()

		if not number then return false, {"the index of a tuple must be a known number"} end

		index = number
	end

	if val.Type == "tuple" and val:HasOneValue() then
		val = assert(val:GetWithNumber(1))
	end

	self.Data[index] = val

	if index > MAX_SET_INDEX then error("tuple too long", 2) end

	return true
end

function META:IsEmpty()--[[#: boolean]]
	return self:GetElementCount() == 0
end

function META:HasInfiniteValues()--[[#: boolean]]
	return self:GetElementCount() == math.huge
end

-- true if the tuple (infinite or a long repeat) cannot be copied one element at a time with Set
function META:IsTooLongForSet()--[[#: boolean]]
	return self:GetElementCount() > MAX_SET_INDEX
end

function META:HasOneValue()--[[#: boolean]]
	return self:GetElementCount() == 1
end

function META:IsTruthy()--[[#: boolean]]
	local obj = self:GetWithNumber(1)

	if obj then return obj:IsTruthy() end

	return false
end

function META:IsFalsy()--[[#: boolean]]
	local obj = self:GetWithNumber(1)

	if obj then return obj:IsFalsy() end

	return false
end

function META:GetElementCount()--[[#: number]]
	local remainder = self.Remainder and self.Remainder:GetElementCount() or 0
	local rep = self.Repeat or 1
	return (#self.Data + remainder) * rep
end

-- how many of the values are compared with those of another tuple, a value at the end that is nil or that can be
-- anything is what one that is not there is. One that can be nil is still compared, for what else it can be
function META:GetMinimumLength2()--[[#: number]]
	if self.Repeat == math.huge or self.Repeat == 0 then return 0 end

	local len = #self.Data

	for i = #self.Data, 1, -1 do
		local obj = self.Data[i]--[[# as TBaseType]]

		if
			not obj:IsCertainlyNil() and
			obj.Type ~= "any" and
			not (
				obj.Type == "union" and
				obj:HasType("any") and
				obj:CanBeNil()
			)
		then
			return len
		end

		len = len - 1
	end

	return len
end

function META:GetMinimumLength()--[[#: number]]
	if self.Repeat == math.huge or self.Repeat == 0 then return 0 end

	local len = #self.Data

	-- the values of a tuple at the end come after the others, (number, string) in parentheses is only that
	if self.Remainder then
		local rest = self.Remainder:GetMinimumLength()

		if rest > 0 then return len + rest end
	end

	for i = #self.Data, 1, -1 do
		local obj = self.Data[i]--[[# as TBaseType]]

		if obj:CanBeNil() then len = i - 1 else break end
	end

	return len
end

function META:GetSafeLength(arguments--[[#: TTuple | nil]])--[[#: number]]
	if arguments then
		local len = self:GetElementCount()
		local arg_len = arguments:GetElementCount()

		if len == math.huge or arg_len == math.huge then
			if (arg_len--[[# as number]]) == math.huge then
				return math.max(
					len ~= math.huge and len or self:GetMinimumLength(),
					arguments:GetMinimumLength()
				)
			else
				return math.max(self:GetMinimumLength(), arguments:GetMinimumLength(), arg_len)
			end
		end

		return len
	end

	local len = self:GetElementCount()

	if len == math.huge then return self:GetMinimumLength() end

	return len
end

function META:AddRemainder(obj--[[#: TTuple]])--[[#: TTuple]]
	self.Remainder = obj
	return self
end

function META:SetRepeat(amt--[[#: number]])--[[#: TTuple]]
	assert(amt > 0)
	self.Repeat = amt
	return self
end

function META:ToTable(length--[[#: nil | number]])--[[#: List<|TBaseType|>]]
	length = length or self:GetElementCount()
	length = math.min(length, self:GetElementCount())
	assert(length ~= math.huge, "length must be finite")
	local out = {}

	for i = 1, length do
		out[i] = self:GetWithNumber(i) or Nil()
	end

	return out
end

function META:Unpack(length--[[#: nil | number]])
	return table_unpack(self:ToTable(length))
end

function META:ToTableWithoutExpansion()--[[#: List<|TBaseType|>]]
	local tbl = {}

	for i = 1, #self.Data do
		tbl[i] = self.Data[i]
	end

	if self.Remainder then table.insert(tbl, self.Remainder) end

	return tbl
end

function META:Slice(start--[[#: number | nil]], stop--[[#: number | nil]])--[[#: TTuple]]
	-- TODO: not accurate yet
	start = start or 1
	stop = stop or #self.Data
	local data = {}

	for i = start, stop do
		local val, err = self:GetWithNumber(i)
		table.insert(data, val or Nil())
	end

	local copy = META.New(data)
	copy.Repeat = self.Repeat
	copy.Remainder = self.Remainder and self.Remainder:Copy() or false
	copy.Unpackable = self.Unpackable
	return copy
end

function META:GetFirstValue()--[[#: (TBaseType, nil) | (false, Reason)]]
	if self.Remainder then return self.Remainder:GetFirstValue() end

	local first, err = self:GetWithNumber(1)

	if not first then return first, err end

	if first.Type == "tuple" or first.Type == "union" then return first:GetFirstValue() end

	return first
end

function META:Concat(tup--[[#: TTuple]])--[[#: TTuple]]
	local start = self:GetElementCount()

	for i, v in ipairs(tup:GetData()) do
		self:Set(start + i, v)
	end

	return self
end

function META:SetTable(data--[[#: List<|TBaseType|>]])--[[#: nil]]
	self.Data = {}

	for i, v in ipairs(data) do
		if
			i == #data and
			v.Type == "tuple" and
			not (
				v
			--[[# as TTuple]]).Remainder and
			v ~= self
		then
			self:AddRemainder(v--[[# as TTuple]])
		else
			table.insert(self.Data, v)
		end
	end
end

function META.New(data--[[#: nil | List<|TBaseType|>]])--[[#: TTuple]]
	local self = META.NewObject{
		Type = "tuple",
		Data = {},
		Unpackable = false,
		Remainder = false,
		Repeat = false,
		TruthyFalsy = "unknown",
		Upvalue = false,
		DerivedKey = false,
		MetaTable = false,
	}

	if data and data[1] then self:SetTable(data) end

	return self
end

return {
	TTuple = TTuple,
	Tuple = META.New,
	VarArg = function(t--[[#: TBaseType]])
		local self = META.New({t})
		self:SetRepeat(math.huge)
		return self
	end,
}
