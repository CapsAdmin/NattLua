--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
--ANALYZE
-- the integers of LuaJIT's ffi: a box of a C integer type, 42LL, 42ULL, ffi.new("int64_t"). They are cdata and not
-- Lua numbers, see tmp/plan_integers.md. A range of them is closed, its ends are cdata so they are exact past 2^53
local tostring = _G.tostring
local assert = _G.assert
local type = _G.type
local error_messages = require("nattlua.error_messages")
local bit = require("nattlua.other.bit")
local False = require("nattlua.types.symbol").False
local META = require("nattlua.types.base")()
--[[#type META.@Name = "TInteger"]]
--[[#local type TInteger = META.@SelfArgument]]
--[[#type TInteger.Type = "integer"]]
--[[#local type { TypeObject } = import("~/nattlua/types/type_object.lua")]]
--[[#local type TBaseType = TypeObject]]
--[[#local type CType = "int64" | "uint64"]]
META.Type = "integer"
-- the value when it is one, a cdata
META:GetSet("Data", false--[[# as any]])
META:GetSet("Min", false--[[# as any]])
META:GetSet("Max", false--[[# as any]])
META:GetSet("CType", "int64"--[[# as CType]])
META:GetSet("Hash", ""--[[# as string]])
-- the ffi is only there in LuaJIT, without it 42LL is read as a number
local ffi = _G.jit and require("ffi")--[[# as any]]
local bounds = {}--[[# as {[CType] = {[1] = any, [2] = any}}]]

if ffi then
	local uint64_max = ffi.cast("uint64_t", -1)
	local int64_max = ffi.cast("int64_t", uint64_max / 2)
	bounds.int64 = {-int64_max - 1, int64_max}
	bounds.uint64 = {uint64_max - uint64_max, uint64_max}
end

local ctype_names = {int64 = "int64_t", uint64 = "uint64_t"}

-- the integer type of a cdata, nil when it is not one of them
local function ctype_of(v--[[#: any]])--[[#: CType | nil]]
	if not ffi or type(v) ~= "cdata" then return nil end

	if ffi.istype("int64_t", v) then return "int64" end

	if ffi.istype("uint64_t", v) then return "uint64" end

	return nil
end

function META.New(ctype--[[#: CType]], min--[[#: any]], max--[[#: any]])
	return META.NewObject{
		Type = META.Type,
		Data = min == max and min or false,
		Min = min,
		Max = max,
		CType = ctype,
		TruthyFalsy = "truthy",
		Upvalue = false,
		DerivedKey = false,
		Hash = min == max and tostring(min) or (tostring(min) .. ".." .. tostring(max)),
	}
end

-- what Integer and LInteger give is one value, which nothing writes to, see TNumber. Literals are kept, as a key of a
-- table is the literal itself (GetHashForMutationTracking)
local literals = {}--[[# as Map<|string, TInteger|>]]
local full = {}--[[# as Map<|CType, TInteger|>]]

-- every integer of the type, int64_t or uint64_t
local function Integer(ctype--[[#: CType]])--[[#: TInteger]]
	local obj = full[ctype]

	if obj then return obj end

	obj = META.New(ctype, bounds[ctype][1], bounds[ctype][2])
	full[ctype] = obj
	return obj
end

local function LInteger(v--[[#: any]])--[[#: TInteger]]
	local ctype = assert(ctype_of(v), "not an int64 or uint64 cdata")
	local hash = tostring(v)
	local obj = literals[hash]

	if obj then return obj end

	obj = META.New(ctype, v, v)
	literals[hash] = obj
	return obj
end

local function LIntegerRange(min--[[#: any]], max--[[#: any]])--[[#: TInteger]]
	local ctype = ctype_of(min) == "uint64" and ctype_of(max) == "uint64" and "uint64" or "int64"

	if min == max then return LInteger(min) end

	if min == bounds[ctype][1] and max == bounds[ctype][2] then return Integer(ctype) end

	return META.New(ctype, min, max)
end

function META:GetLuaType()
	return "cdata"
end

function META:IsLiteral()
	return self.Data ~= false
end

function META:IsShareable()
	return self == full[self.CType] or self.Data ~= false and literals[self.Hash] == self
end

function META:IsFull()--[[#: boolean]]
	return self.Min == bounds[self.CType][1] and self.Max == bounds[self.CType][2]
end

function META:Widen()
	return Integer(self.CType)
end

-- a literal given to a variable of every integer of its type is that type, like a number given to a number
function META:CopyLiteralness(obj--[[#: TBaseType]])--[[#: TInteger]]
	if obj.Type == "integer" and obj:IsFull() then return Integer(self.CType) end

	return self
end

function META:Copy()--[[#: TInteger]]
	return META.New(self.CType, self.Min, self.Max)
end

function META:GetHashForMutationTracking()
	if self.Data ~= false then return self end

	local upvalue = self:GetUpvalue()

	if upvalue then return upvalue:GetHashForMutationTracking() end

	if self.DerivedKey then return self.DerivedKey end

	if self:IsShareable() then return nil end

	return self
end

function META:__tostring()--[[#: string]]
	if self.Data ~= false then return tostring(self.Data) end

	if self:IsFull() then return ctype_names[self.CType] end

	return tostring(self.Min) .. ".." .. tostring(self.Max)
end

do
	local operators = {
		["+"] = function(l--[[#: any]], r--[[#: any]])
			return l + r
		end,
		["-"] = function(l--[[#: any]], r--[[#: any]])
			return l - r
		end,
		["*"] = function(l--[[#: any]], r--[[#: any]])
			return l * r
		end,
		["/"] = function(l--[[#: any]], r--[[#: any]])
			return l / r
		end,
		["%"] = function(l--[[#: any]], r--[[#: any]])
			return l % r
		end,
		["^"] = function(l--[[#: any]], r--[[#: any]])
			return l ^ r
		end,
		["&"] = function(l--[[#: any]], r--[[#: any]])
			return bit.band(l, r)
		end,
		["|"] = function(l--[[#: any]], r--[[#: any]])
			return bit.bor(l, r)
		end,
		["~"] = function(l--[[#: any]], r--[[#: any]])
			return bit.bxor(l, r)
		end,
		["<<"] = function(l--[[#: any]], r--[[#: any]])
			return bit.lshift(l, r)
		end,
		[">>"] = function(l--[[#: any]], r--[[#: any]])
			return bit.rshift(l, r)
		end,
	}--[[# as Map<|string, function=(any, any)>(any)|>]]

	-- the value a side is to arithmetic with an integer, a number is cut to an integer first. One that does not fit
	-- (nan, inf, 2^63) is converted differently on each platform, so it is not known
	local function operand(obj--[[#: TBaseType]])--[[#: any]]
		if obj.Type == "integer" then return obj.Data end

		if obj.Type == "number" then
			local n = obj:GetData()

			if n and n == n and n > -2 ^ 63 and n < 2 ^ 63 then return n end
		end

		return false
	end

	-- l or r is an integer, the other an integer, a number or a range of numbers
	function META.BinaryOperator(l--[[#: TBaseType]], r--[[#: TBaseType]], op--[[#: string]])--[[#: (TBaseType, nil) | (false, Reason)]]
		local func = operators[op]

		if not func then return false, error_messages.binary(op, l, r) end

		local ctype = (
				l.Type == "integer" and
				l.CType == "uint64" or
				r.Type == "integer" and
				r.CType == "uint64"
			)
			and
			"uint64" or
			"int64"
		local lv, rv = operand(l), operand(r)

		if lv and rv then return LInteger(func(lv, rv)) end

		return Integer(ctype)
	end

	local comparisons = {
		["<"] = function(l--[[#: any]], r--[[#: any]])
			return l < r
		end,
		["<="] = function(l--[[#: any]], r--[[#: any]])
			return l <= r
		end,
		[">"] = function(l--[[#: any]], r--[[#: any]])
			return l > r
		end,
		[">="] = function(l--[[#: any]], r--[[#: any]])
			return l >= r
		end,
		["=="] = function(l--[[#: any]], r--[[#: any]])
			return l == r
		end,
	}--[[# as Map<|string, function=(any, any)>(boolean)|>]]

	-- true or false when it is known, nil when it is not
	function META.Compare(l--[[#: TBaseType]], r--[[#: TBaseType]], op--[[#: string]])--[[#: boolean | nil]]
		local lv, rv = operand(l), operand(r)

		if lv and rv then return comparisons[op](lv, rv) end

		return nil
	end
end

function META.PrefixOperator(x--[[#: TInteger]], op--[[#: string]])
	if op == "not" then return False() end

	if x.Data == false then return Integer(x.CType) end

	if op == "-" then return LInteger(-x.Data) end

	if op == "~" then return LInteger(bit.bnot(x.Data)) end

	return x
end

return {
	TInteger = TInteger,
	Integer = Integer,
	LInteger = LInteger,
	LIntegerRange = LIntegerRange,
	CTypeOf = ctype_of,
	BinaryOperator = META.BinaryOperator,
	Compare = META.Compare,
}
