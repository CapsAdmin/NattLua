--ANALYZE
local math = _G.math
local assert = _G.assert
local error = _G.error
local tostring = _G.tostring
local tonumber = _G.tonumber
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
--[[#local type { TypeObject } = import("~/nattlua/types/type_object.lua")]]
--[[#local type TBaseType = TypeObject]]
--[[#type META.@Name = "TRange"]]
--[[#local type TRange = META.@SelfArgument]]
--[[#type TRange.DontWiden = boolean]]
--[[#type TRange.Type = "range"]]
--[[#type TRange.Data = nil]]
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
		DontWiden = false,
	}
end

function META:GetLuaType()
	if type(self:GetMin()--[[# as any]]) == "cdata" then return "cdata" end

	return self.Type
end

local function LNumberRange(from--[[#: number]], to--[[#: number]])
	assert(type(from) == "number")
	assert(type(to) == "number")
	return META.New(LNumber(from), LNumber(to))
end

-- a range is one value that is not known, like a number that is not, it is the value of where it is kept and not
-- of every range that is the same
function META:GetHashForMutationTracking()
	if self:IsNan() then return nil end

	local upvalue = self:GetUpvalue()

	if upvalue then return upvalue:GetHashForMutationTracking() end

	if self.DerivedKey then return self.DerivedKey end

	return self
end

function META:IsLiteral()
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
	return copy
end

function META:__tostring()
	mod = mod or require("nattlua.types.number")
	local str = mod.FormatNumber(self:GetMin()) .. ".." .. mod.FormatNumber(self:GetMax())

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

function META:IsNan()
	return self:GetMin() ~= self:GetMin() or self:GetMax() ~= self:GetMax()
end

local math_huge = math.huge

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
		if rmin > 0 then
			-- the result is 0 .. divisor - 1, but if the left side is a short range that doesn't
			-- wrap around at the divisor it is only a part of that
			if
				(rmin--[[# as number]]) == rmax and
				rmin ~= math_huge and
				lmin ~= -math_huge and
				lmax ~= math_huge and
				lmax - lmin < rmin
			then
				local lo, hi = lmin % rmin, lmax % rmin

				if lo <= hi then return lo, hi end
			end

			return 0, rmax == math_huge and math_huge or rmax - 1
		elseif rmax < 0 then
			return rmin == -math_huge and -math_huge or rmin + 1, 0
		end

		return -math_huge, math_huge
	end
end

local function interval_result(lo--[[#: number | nil]], hi--[[#: number | nil]], nan--[[#: boolean | nil]])--[[#: TBaseType | nil]]
	if lo == nil or hi == nil then return nil end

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

		if type(lmin--[[# as any]]) == "number" and type(lmax--[[# as any]]) == "number" and type(rmin--[[# as any]]) == "number" then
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

function META:IsNumeric()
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
