--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
--ANALYZE
local math = _G.math
local assert = _G.assert
local error = _G.error
local tostring = _G.tostring
local tonumber = _G.tonumber
local string_format = _G.string.format
local setmetatable = _G.setmetatable
local type = _G.type
local error_messages = require("nattlua.error_messages")
local bit = require("nattlua.other.bit")
local loadstring = require("nattlua.other.loadstring")
local string_to_integer = require("nattlua.other.integer")
local jit = _G.jit
local False = require("nattlua.types.symbol").False
local shared = require("nattlua.types.shared")
local META = require("nattlua.types.base")()
--[[#type META.@Name = "TNumber"]]
--[[#local type TNumber = META.@SelfArgument]]
--[[#type TNumber.Type = "number"]]
-- set when the number is the length of a table, see numeric for
--[[#local type { TypeObject } = import("~/nattlua/types/type_object.lua")]]
--[[#local type { MutationKey } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type TBaseType = TypeObject]]
--[[#type TNumber.LengthSourceTable = TypeObject | nil]]
-- set when it is one more than the length of a table, where what is written is pushed
--[[#type TNumber.NextAfterTable = TypeObject | nil]]
-- a type of any kind, which the code tells apart by its Type
META.Type = "number"
META:GetSet("Data", false--[[# as number | false]])
META:GetSet("Hash", "")
META:IsSet("DontWiden", false--[[# as boolean]])
local LNumberRange = require("nattlua.types" .. ".range"--[[# as any]]).LNumberRange--[[# as function=(number, number)>(TBaseType)]]

-- it is not allowed, and it is not an error of the analysis that this function throws when it is called
function META:SetData()
	(error--[[# as any]])("cannot mutate data")
end

--[[#local type TUnion = {
	@Name = "TUnion",
	Type = "union",
	GetLargestNumber = function=(self)>(TNumber | nil, nil | any),
}]]
-- 17 digits tell every double apart, tostring gives 14 and would make 0.1 + 0.2 the same literal as 0.3
local function compute_hash(num--[[#: number | false | nil]])
	if not num then return "N" end

	local n = tonumber(num)--[[# as number]]

	if n ~= n then return "nan" end

	return string_format("%.17g", n)
end

local MAX = 1.7976931348623157e308
-- LJ_MAX_STR in lj_def.h
local MAX_STRING_LENGTH = 0x7fffff00
-- the border lj_tab.c finds, its search stops below 0x7ffffffd
local MAX_TABLE_LENGTH = 0x7ffffffc

-- the double after and before a number, the step a comparison like x > 5 narrows by
local next_above, next_below

function next_above(x--[[#: number]])--[[#: number]]
	if x ~= x or x == math.huge then return x end

	if x == -math.huge then return -MAX end

	if x == 0 then return 2 ^ -1074 end

	-- not -0, a range does not tell 0 and -0 apart
	if x < 0 then return -next_below(-x) + 0 end

	local _, e = math.frexp(x)
	return x + math.ldexp(1, math.max(e - 53, -1074))
end

function next_below(x--[[#: number]])--[[#: number]]
	if x ~= x or x == -math.huge then return x end

	if x == math.huge then return MAX end

	if x == 0 then return -2 ^ -1074 end

	if x < 0 then return -next_above(-x) + 0 end

	local m, e = math.frexp(x)
	-- below a power of two the doubles are twice as close
	return x - math.ldexp(1, math.max(m == 0.5 and e - 54 or e - 53, -1074))
end

-- the shortest text that is the same double, and max for the largest one that is not inf
local function format_number(n--[[#: number]])--[[#: string]]
	if type(n) ~= "number" then return tostring(n) end

	if n == MAX then return "max" end

	if n == -MAX then return "-max" end

	for digits = 14, 16 do
		local str = string_format("%." .. digits .. "g", n)

		if tonumber(str) == n then return str end
	end

	return string_format("%.17g", n)
end

function META.New(data--[[#: number | false | nil]])
	return META.NewObject{
		Type = META.Type,
		Data = data or false,
		TruthyFalsy = "truthy",
		Upvalue = false,
		DerivedKey = false,
		DontWiden = false,
		Hash = compute_hash(data),
	}
end

-- what Number() gives is one number, and what LNumber gives one for each value, which nothing writes to: a variable
-- or a field is given a copy of its own (see TUpvalue:Mutate)
local shared_number = META.New()
local literals = setmetatable({}--[[# as Map<|string, TNumber|>]], {__mode = "v"})

local function Number()--[[#: TNumber]]
	return shared_number
end

function META:IsShareable()--[[#: boolean]]
	return self == shared_number or self.Data ~= false and literals[self.Hash] == self
end

local function LNumber(num--[[#: number | nil]])
	if type(num) ~= "number" then return META.New(num) end

	local hash = compute_hash(num)
	local obj = literals[hash]

	if obj then return obj end

	obj = META.New(num)
	literals[hash] = obj
	return obj
end

function META:GetHashForMutationTracking()--[[#: MutationKey | nil]]
	if self:IsNan() then return nil end

	if self.Data ~= false then return self.Data end

	local upvalue = self:GetUpvalue()

	if upvalue then return upvalue:GetHashForMutationTracking() end

	if self.DerivedKey then return self.DerivedKey end

	-- an unknown number is the one value of where it is kept, a variable or a field that has a copy of its own. The
	-- one every caller is given is kept nowhere, and can't be named again
	if self:IsShareable() then return nil end

	return self
end

function META:IsLiteral()--[[#: boolean]]
	return self.Data ~= false
end

function META:Widen()
	return Number()
end

function META:CopyLiteralness(obj--[[#: TBaseType]])--[[#: TNumber]]
	local self = self:Copy()

	if obj.Type == "range" then

	else
		if obj.Type == "union" then
			local x = obj:GetType("range")

			if x then return self end
		end

		if not obj:IsLiteral() then
			self.Data = false
			self.Hash = "N"
		end
	end

	return self
end

function META:Copy()--[[#: TNumber]]
	local copy = self.New(self.Data)
	copy.LengthSourceTable = self.LengthSourceTable
	copy.NextAfterTable = self.NextAfterTable
	copy:SetDontWiden(self:IsDontWiden())
	return copy
end

function META:IsNan()--[[#: boolean]]
	return self.Data ~= self.Data
end

function META:IsInf()--[[#: boolean]]
	return self.Data and math.abs(self.Data) == math.huge
end

function META:__tostring()--[[#: string]]
	local n = self.Data

	if self:IsNan() then return "nan" end

	if n then return format_number(n) end

	-- the value of i - 1, which is another value than the one of i - 2
	if self.DerivedKey and not self:GetUpvalue() then
		return "number --[[" .. self.DerivedKey.name .. "]]"
	end

	return "number"
end

function META:UnpackRange()
	return self.Data, self.Data
end

do
	local operators--[[#: Map<|string, function=(number, number)>(number)|>]] = {
		["+"] = function(l--[[#: number]], r--[[#: number]])
			return l + r
		end,
		["-"] = function(l--[[#: number]], r--[[#: number]])
			return l - r
		end,
		["*"] = function(l--[[#: number]], r--[[#: number]])
			return l * r
		end,
		["/"] = function(l--[[#: number]], r--[[#: number]])
			return l / r
		end,
		["/idiv/"] = function(l--[[#: number]], r--[[#: number]])
			return (math.modf(l / r))
		end,
		["%"] = function(l--[[#: number]], r--[[#: number]])
			return l % r
		end,
		["^"] = function(l--[[#: number]], r--[[#: number]])
			return l ^ r
		end,
		["&"] = function(l--[[#: number]], r--[[#: number]])
			return bit.band(l, r)
		end,
		["|"] = function(l--[[#: number]], r--[[#: number]])
			return bit.bor(l, r)
		end,
		["~"] = function(l--[[#: number]], r--[[#: number]])
			return bit.bxor(l, r)
		end,
		["<<"] = function(l--[[#: number]], r--[[#: number]])
			return bit.lshift(l, r)
		end,
		[">>"] = function(l--[[#: number]], r--[[#: number]])
			return bit.rshift(l, r)
		end,
	}

	-- two numbers give a number, a range is only made with a range
	function META.NumberOperator(l--[[#: TNumber]], r--[[#: TNumber]], op--[[#: string]])--[[#: (TNumber, nil) | (nil, Reason)]]
		local func = operators[op]

		if not func then return nil, error_messages.binary(op, l, r) end

		local ldata, rdata = l.Data, r.Data

		if not ldata or not rdata then return Number() end

		return LNumber(func(ldata, rdata))
	end

	function META.BinaryOperator(l--[[#: TNumber]], r--[[#: TypeObject]], op--[[#: string]])
		if r.Type ~= "range" then return l:NumberOperator(r--[[# as TNumber]], op) end

		local func = operators[op]

		if not func then return nil, error_messages.binary(op, l, r) end

		if l.Data == false then return Number() end

		local l_min = l.Data
		local l_max = l.Data
		local r_min = r:GetMin()
		local r_max = r:GetMax()
		local result = require("nattlua.types" .. ".range").NumberRangeOperator(op, l_min, r_min, r_max)

		if result then return result end

		return LNumberRange(func(l_min, r_min), func(l_max, r_max))
	end
end

do
	local operators--[[#: {[string] = function=(number)>(number)}]] = {
		["+"] = function(x--[[#: number]])
			return x
		end,
		["-"] = function(x--[[#: number]])
			return -x
		end,
		["~"] = function(x--[[#: number]])
			return bit.bnot(x)
		end,
	}

	if bit == _G.bit32 then
		operators["~"] = function(x--[[#: number]])
			local result = bit32.bnot(x)

			if result > 0x7FFFFFFF then return result - 0x100000000 end

			return result
		end
	end

	function META.PrefixOperator(x--[[#: TNumber]], op--[[#: keysof<|operators|>]])
		local func = operators[op]

		if op == "not" then return False() end

		if not x.Data then return Number() end

		return LNumber(func(x.Data))
	end
end

function META:IsNumeric()--[[#: boolean]]
	return true
end

return {
	MAX = MAX,
	NextAbove = next_above,
	NextBelow = next_below,
	MAX_STRING_LENGTH = MAX_STRING_LENGTH,
	MAX_TABLE_LENGTH = MAX_TABLE_LENGTH,
	FormatNumber = format_number,
	Number = Number,
	LNumber = LNumber,
	LNumberFromString = function(str--[[#: string]])
		local num

		if str:sub(1, 2) == "0b" then
			num = tonumber(str:sub(3), 2)
		elseif str:lower():sub(-2) == "ll" then
			num = string_to_integer(str)

			-- 42LL is an integer, a cdata, where there is an ffi
			if type(num) == "cdata" then
				return require("nattlua.types.integer").LInteger(num)
			end
		else
			num = tonumber(str)
		end

		if not num then return nil end

		return LNumber(num)
	end,
	TNumber = TNumber,
}
