--ANALYZE
local math = _G.math
local assert = _G.assert
local error = _G.error
local tostring = _G.tostring
local tonumber = _G.tonumber
local math_huge = math.huge
local setmetatable = _G.setmetatable
local type = _G.type
local ipairs = _G.ipairs
local shared = require("nattlua.types.shared")
local error_messages = require("nattlua.error_messages")
local bit = require("nattlua.other.bit")
local jit = _G.jit
local False = require("nattlua.types.symbol").False

--[[#local type { TNumber } = require("nattlua.types.number")]]

local META = require("nattlua.types.base")()
-- a type of any kind, which the code tells apart by its Type
--[[#local type { TypeObject, CIntegerType } = import("~/nattlua/types/type_object.lua")]]
--[[#local type { MutationKey } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type TBaseType = TypeObject]]
--[[#type META.@Name = "TRange"]]
--[[#local type TRange = META.@SelfArgument]]
--[[#type TRange.DontWiden = boolean]]
--[[#type TRange.Type = "range"]]
--[[#type TRange.Data = nil]]
-- the C integer type of a range that is what a field of that type holds, see ffi/analyzer.lua
--[[#type TRange.CIntegerType = false | CIntegerType]]
-- the same as they are on a number, see number.lua
--[[#type TRange.LengthSourceTable = TypeObject | nil]]
--[[#type TRange.NextAfterTable = TypeObject | nil]]
META.Type = "range"
META:GetSet("MinNumber", false--[[# as TNumber]])
META:GetSet("MaxNumber", false--[[# as TNumber]])
META:GetSet("Hash", ""--[[# as string]])
local VERSION = jit and "LUAJIT" or _VERSION
local mod = nil

local function LNumber(num--[[#: number | nil]])
	mod = mod or require("nattlua.types.number")
	return mod.LNumber(num)
end

function META.New(min--[[#: TNumber]], max--[[#: TNumber]])
	return META.NewObject{
		Type = META.Type,
		MinNumber = min,
		MaxNumber = max,
		TruthyFalsy = "truthy",
		Upvalue = false,
		DerivedKey = false,
		Hash = min.Hash .. ".." .. max.Hash,
		CIntegerType = false,
		DontWiden = false,
	}
end

local function LNumberRange(from--[[#: number]], to--[[#: number]])
	assert(type(from) == "number")
	assert(type(to) == "number")
	return META.New(LNumber(from), LNumber(to))
end

function META:GetLuaType()--[[#: string]]
	return "number"
end

-- a range is one value that is not known, like a number that is not, it is the value of where it is kept and not
-- of every range that is the same
function META:GetHashForMutationTracking()--[[#: MutationKey | nil]]
	if self:IsNan() then return nil end

	local upvalue = self:GetUpvalue()

	if upvalue then return upvalue:GetHashForMutationTracking() end

	if self.DerivedKey then return self.DerivedKey end

	return self
end

function META:IsLiteral()--[[#: boolean]]
	return false
end

function META:CopyLiteralness(obj--[[#: TBaseType]])--[[#: TRange]]
	local self = self:Copy()

	if obj.Type == "range" then

	else
		if obj.Type == "union" then
			local x = obj:GetType("range")

			if x then return self end
		end
	end

	return self
end

function META:Copy()--[[#: TRange]]
	local copy = LNumberRange(self:GetMin(), self:GetMax())
	copy.LengthSourceTable = self.LengthSourceTable
	copy.NextAfterTable = self.NextAfterTable
	return copy
end

-- how many digits a number is written with, 5 is 1 and 4.999999999999999 is 16, inf and max are 0
local function digits(str--[[#: string]])--[[#: number]]
	if str:find("[a-df-z]") then return 0 end

	return #str:gsub("^%-", ""):gsub("e.*", ""):gsub("%.", ""):gsub("^0+", "")
end

-- an end that is the double next to a number of fewer digits is written as that number, 0<..<5 is above 0 and below 5
function META:__tostring()
	mod = mod or require("nattlua.types.number")
	local min, max = self:GetMin(), self:GetMax()
	local min_str, max_str = mod.FormatNumber(min), mod.FormatNumber(max)

	if type(min) == "number" then
		local below = mod.FormatNumber(mod.NextBelow(min))

		if digits(below) + 2 < digits(min_str) then min_str = below .. "<" end
	end

	if type(max) == "number" then
		local above = mod.FormatNumber(mod.NextAbove(max))

		if digits(above) + 2 < digits(max_str) then max_str = "<" .. above end
	end

	local str = min_str .. ".." .. max_str

	if self.DerivedKey and not self:GetUpvalue() then
		return str .. " --[[" .. self.DerivedKey.name .. "]]"
	end

	return str
end

function META:GetMax()--[[#: number]]
	return self.MaxNumber.Data--[[# as number]] -- always literal numbers
end

function META:GetMin()--[[#: number]]
	return self.MinNumber.Data--[[# as number]] -- always literal numbers
end

function META:UnpackRange()
	return self:GetMin(), self:GetMax()
end

function META:IsNan()--[[#: boolean]]
	return self:GetMin() ~= self:GetMin() or self:GetMax() ~= self:GetMax()
end

-- number.MAX, number.lua can not be required before this file is loaded
local MAX = 1.7976931348623157e308

-- the smallest and the largest value of l op r when l is somewhere in lmin..lmax and r in rmin..rmax, and whether
-- it can be nan. A range has its ends in it, so one that ends at inf has inf in it
local function interval_operator(
	op--[[#: string]],
	lmin--[[#: number]],
	lmax--[[#: number]],
	rmin--[[#: number]],
	rmax--[[#: number]]
)--[[#: number | nil, number | nil, boolean | nil]]
	if op == "+" then
		return lmin + rmin,
		lmax + rmax,
		(
			lmin == -math_huge and
			rmax == math_huge
		)
		or
		(
			lmax == math_huge and
			rmin == -math_huge
		)
	elseif op == "-" then
		return lmin - rmax,
		lmax - rmin,
		(
			lmax == math_huge and
			rmax == math_huge
		)
		or
		(
			lmin == -math_huge and
			rmin == -math_huge
		)
	elseif op == "*" then
		local lo, hi = math_huge, -math_huge

		for _, a in ipairs{lmin, lmax} do
			for _, b in ipairs{rmin, rmax} do
				local product = a * b

				-- 0 * inf is nan, the other values of that end are 0 or the other ends
				if product ~= product then product = 0 end

				if product < lo then lo = product end

				if product > hi then hi = product end
			end
		end

		local l_zero = lmin <= 0 and lmax >= 0
		local r_zero = rmin <= 0 and rmax >= 0
		local l_inf = lmin == -math_huge or lmax == math_huge
		local r_inf = rmin == -math_huge or rmax == math_huge
		return lo, hi, (l_zero and r_inf) or (r_zero and l_inf)
	elseif op == "/" then
		local l_inf = lmin == -math_huge or lmax == math_huge

		-- dividing by something that has 0 in it can give anything, 0 / 0 is nan
		if rmin <= 0 and rmax >= 0 then
			return -math_huge,
			math_huge,
			(
				lmin <= 0 and
				lmax >= 0
			)
			or
			(
				l_inf and
				(
					rmin == -math_huge or
					rmax == math_huge
				)
			)
		end

		local lo, hi = math_huge, -math_huge

		for _, a in ipairs{lmin, lmax} do
			for _, b in ipairs{rmin, rmax} do
				local quotient = a / b

				-- inf / inf is nan, the other values of that end are between those of the other ends
				if quotient == quotient then
					if quotient < lo then lo = quotient end

					if quotient > hi then hi = quotient end
				end
			end
		end

		return lo, hi, l_inf and (rmin == -math_huge or rmax == math_huge)
	elseif op == "%" then
		-- a % b is a - floor(a / b) * b in doubles, which is nan when b is 0 or inf or a is inf, and anything when a / b
		-- overflows
		if rmin == 0 and rmax == 0 then return nil, nil, true end

		local a = math.max(-lmin, lmax)
		local b = math.min(math.abs(rmin), math.abs(rmax))

		if
			(
				rmin <= 0 and
				rmax >= 0
			)
			or
			rmin == -math_huge or
			rmax == math_huge or
			a >= 2 ^ 1023 or
			a / b > MAX / 2
		then
			return -math_huge, math_huge, true
		end

		-- floor(a / b) * b is not exact when b has many significant bits or the quotient is large, which can put the
		-- result a few ulp of a outside of 0 .. b, like 64.1 * 3 % 64.1 is a tiny negative number
		local error = a * 2 ^ -50

		if rmin == rmax then
			local m = math.frexp(b)
			local bits = 0

			while m ~= math.floor(m) do
				m = m * 2
				bits = bits + 1
			end

			if a / b < 2 ^ (53 - bits) then error = 0 end
		end

		if rmin > 0 then
			-- the result is 0 .. divisor, a divisor and not below it as -1e-20 % 1 is 1. If the left side is a short
			-- range that doesn't wrap around at the divisor it is only a part of that
			if error == 0 and rmin == rmax and lmax - lmin < rmin then
				local lo, hi = lmin % rmin, lmax % rmin

				if lo <= hi then return lo, hi, false end
			end

			local hi = rmax

			-- what is not negative is not made larger
			if lmin >= 0 then hi = math.min(hi, lmax) end

			-- a tiny a of the other sign is a, as a / b underflows to -0, like -4.9e-324 % 3
			local lo = -error

			if lmin < 0 then lo = math.min(lo, -math.min(-lmin, rmax * 2 ^ -1074)) end

			return lo, hi + error, false
		end

		local lo = rmin

		if lmax <= 0 then lo = math.max(lo, lmin) end

		local hi = error

		if lmax > 0 then hi = math.max(hi, math.min(lmax, -rmin * 2 ^ -1074)) end

		return lo - error, hi, false
	elseif op == "^" then
		-- pow is monotonic in each side when the base is not negative, so the corners are the extremes
		if lmin >= 0 then
			local lo, hi = math_huge, -math_huge

			for _, a in ipairs{lmin, lmax} do
				for _, b in ipairs{rmin, rmax} do
					local v = a ^ b

					if v < lo then lo = v end

					if v > hi then hi = v end
				end
			end

			return lo, hi, false
		end

		if rmin == rmax and rmin % 1 == 0 then
			local n = rmin

			if n == 0 then return 1, 1, false end

			local a, b = lmin ^ n, lmax ^ n
			local lo, hi = math.min(a, b), math.max(a, b)

			if lmin <= 0 and lmax >= 0 then
				if n % 2 == 0 then
					-- x ^ 2 is smallest at 0, x ^ -2 is largest at 0
					if n > 0 then lo = 0 else hi = math_huge end
				elseif n < 0 then
					-- 1 / x goes through inf at 0
					lo, hi = -math_huge, math_huge
				end
			end

			return lo, hi, false
		end

		-- |x ^ y| is |x| ^ y, which is monotonic in each side. A finite negative base to a finite power that is not a
		-- whole number is nan
		local abs_lo = lmax >= 0 and 0 or -lmax
		local abs_hi = math.max(-lmin, lmax)
		local hi = 0

		for _, a in ipairs{abs_lo, abs_hi} do
			for _, b in ipairs{rmin, rmax} do
				hi = math.max(hi, a ^ b)
			end
		end

		-- a finite negative base
		local negative = lmin < 0 and lmax > -math_huge

		if rmin == rmax and rmin % 1 ~= 0 and rmin ~= math_huge and rmin ~= -math_huge then
			-- a power that is not a whole number gives no sign, (-inf) ^ 0.5 is inf
			if lmax < 0 and lmin > -math_huge then return nil, nil, true end

			return 0, hi, negative
		end

		return -hi, hi, negative and rmin ~= rmax
	elseif op == "&" or op == "|" or op == "~" or op == "<<" or op == ">>" then
		-- the operands are rounded to whole numbers and wrapped to 32 bits, inf and nan are 0
		local l_max = math.floor(lmax + 0.5)
		local r_max = math.floor(rmax + 0.5)
		local l_positive = lmin >= -0.5 and l_max <= 0x7FFFFFFF
		local r_positive = rmin >= -0.5 and r_max <= 0x7FFFFFFF

		if op == "&" then
			if l_positive and r_positive then return 0, math.min(l_max, r_max), false end

			if l_positive then return 0, l_max, false end

			if r_positive then return 0, r_max, false end
		elseif op == "|" or op == "~" then
			if l_positive and r_positive then
				local largest = math.max(l_max, r_max)
				local all_bits = 0

				while all_bits < largest do
					all_bits = all_bits * 2 + 1
				end

				return 0, all_bits, false
			end
		elseif op == ">>" then
			if l_positive then return 0, l_max, false end
		end

		return -0x80000000, 0x7FFFFFFF, false
	end
end

local function interval_result(lo--[[#: number | nil]], hi--[[#: number | nil]], nan--[[#: boolean | nil]])--[[#: TBaseType | nil]]
	if lo == nil or hi == nil then
		-- it can only be nan
		if nan then return LNumber(0 / 0) end

		return nil
	end

	if lo ~= lo or hi ~= hi or (nan and lo == -math_huge and hi == math_huge) then
		mod = mod or require("nattlua.types.number")
		return mod.Number()
	end

	-- not -0
	if lo == 0 then lo = 0 end

	if hi == 0 then hi = 0 end

	local result = lo == hi and LNumber(lo) or META.New(LNumber(lo), LNumber(hi))

	if nan then return require("nattlua.types.union").Union({result, LNumber(0 / 0)}) end

	return result
end

function META.BinaryOperator(l--[[#: TRange]], r--[[#: TRange | TNumber]], op--[[#: string]])
	do
		local lmin, lmax = l:GetMin(), l:GetMax()
		local rmin, rmax

		if r.Type == "range" then
			rmin, rmax = r:GetMin(), r:GetMax()
		else
			local data = r:GetData()

			-- a number that is not known can be nan, and nan op anything is nan
			if not data then
				mod = mod or require("nattlua.types.number")
				return mod.Number()
			end

			if data ~= data then return r end

			rmin, rmax = data, data
		end

		if type(lmin) == "number" and type(lmax) == "number" and type(rmin) == "number" then
			local result = interval_result(interval_operator(op, lmin, lmax, rmin, rmax))

			if result then return result end
		end
	end

	if r.Type == "range" then
		return META.New(
			assert(l.MinNumber:NumberOperator(r.MinNumber, op)),
			assert(l.MaxNumber:NumberOperator(r.MaxNumber, op))
		)
	else
		local r_min = r
		local r_max = r
		local num = r:GetData()

		if op == "%" then
			if not num then
				r_min = LNumber(-math.huge)
				r_max = LNumber(math.huge)
			else
				r_max = LNumber(num - 1)
			end

			return META.New(assert(l.MinNumber:NumberOperator(r_min, op)), r_max)
		else
			if not num then
				r_min = LNumber(-math.huge)
				r_max = LNumber(math.huge)
			end

			return META.New(
				assert(l.MinNumber:NumberOperator(r_min, op)),
				assert(l.MaxNumber:NumberOperator(r_max, op))
			)
		end
	end

	error("NYI")
end

function META.PrefixOperator(x--[[#: TRange]], op--[[#: string]])
	if op == "not" then return False() end

	-- ~x wraps around at 32 bits
	if op == "~" and (x:GetMin() < -0x80000000 - 0.5 or x:GetMax() >= 0x7FFFFFFF + 0.5) then
		return LNumberRange(-0x80000000, 0x7FFFFFFF)
	end

	local min = assert(x.MinNumber:PrefixOperator(op))
	local max = assert(x.MaxNumber:PrefixOperator(op))

	if min.Type ~= "number" then return False() end

	if max.Type ~= "number" then return False() end

	-- the smallest value of -x is the negated largest value of x, same for ~x
	if op == "-" or op == "~" then
		-- not -0..-inf, 0 is not signed in a range
		if min:GetData() == 0 then min = LNumber(0) end

		if max:GetData() == 0 then max = LNumber(0) end

		return META.New(max, min)
	end

	return META.New(min, max)
end

function META:IsNumeric()--[[#: boolean]]
	return type(self:GetMin()) == "number" and type(self:GetMax()) == "number"
end

-- what a number operator on a number and a range is
local function number_range_operator(
	op--[[#: string]],
	l--[[#: number]],
	rmin--[[#: number]],
	rmax--[[#: number]]
)
	if l ~= l then return LNumber(l) end

	return interval_result(interval_operator(op, l, l, rmin, rmax))
end

return {
	LNumberRange = LNumberRange,
	TRange = TRange,
	NumberRangeOperator = number_range_operator,
}
