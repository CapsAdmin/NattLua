--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
--ANALYZE
-- the integers of LuaJIT's ffi: a box of a C integer type, 42LL, 42ULL, ffi.new("int64_t"). They are cdata and not
-- Lua numbers, see tmp/plan_integers.md. A range of them is closed, its ends are cdata so they are exact past 2^53
local tostring = _G.tostring
local string = _G.string
local tonumber = _G.tonumber
local ipairs = _G.ipairs
local math = _G.math
local table = _G.table
local assert = _G.assert
local type = _G.type
local error_messages = require("nattlua.error_messages")
local bit = require("nattlua.other.bit")
local False = require("nattlua.types.symbol").False
local Number = require("nattlua.types.number").Number
local META = require("nattlua.types.base")()
--[[#type META.@Name = "TInteger"]]
--[[#local type TInteger = META.@SelfArgument]]
--[[#type TInteger.Type = "integer"]]
--[[#local type { TypeObject, CIntegerType } = import("~/nattlua/types/type_object.lua")]]
--[[#local type { MutationKey } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type TBaseType = TypeObject]]
--[[#local type CType = CIntegerType]]
-- the value of an integer, a cdata
--[[#local type Box = int64_t | uint64_t]]
META.Type = "integer"
-- the value when it is one
META:GetSet("Data", false--[[# as Box | false]])
META:GetSet("Min", nil--[[# as Box]])
META:GetSet("Max", nil--[[# as Box]])
META:GetSet("CType", "int64"--[[# as CType]])
META:GetSet("Hash", ""--[[# as string]])
-- a key of a table is the cdata object in luajit, not its value. An integer of runtime code is an object of its own
-- (Identity): a literal is the one of its place in the code, an operation or a box makes a new one each time it runs
META:GetSet("Identity", false--[[# as boolean]])
-- the ffi is only there in LuaJIT, without it 42LL is read as a number
local ffi = _G.jit and require("ffi")
local bounds = {}--[[# as {[CType] = {[1] = Box, [2] = Box}}]]

-- a box of a type narrower than 64 bits, ffi.new("uint8_t", 3), has its ends as int64 and is an int64 to arithmetic,
-- comparisons and the bit library, like it is in luajit
if ffi then
	local uint64_max = ffi.cast("uint64_t", -1)
	local int64_max = ffi.cast("int64_t", uint64_max / 2)
	bounds.int64 = {-int64_max - 1, int64_max}
	bounds.uint64 = {uint64_max - uint64_max, uint64_max}

	for bits = 8, 32, 8 do
		if bits ~= 24 then
			bounds["int" .. bits] = {ffi.new("int64_t", -2 ^ (bits - 1)), ffi.new("int64_t", 2 ^ (bits - 1) - 1)}
			bounds["uint" .. bits] = {ffi.new("int64_t", 0), ffi.new("int64_t", 2 ^ bits - 1)}
		end
	end
end

local ctype_names = {
	int8 = "int8_t",
	uint8 = "uint8_t",
	int16 = "int16_t",
	uint16 = "uint16_t",
	int32 = "int32_t",
	uint32 = "uint32_t",
	int64 = "int64_t",
	uint64 = "uint64_t",
}

-- what a narrow box is to arithmetic
local function arithmetic_type(ctype--[[#: CType]])--[[#: CType]]
	return ctype == "uint64" and "uint64" or "int64"
end

-- the integer type of a cdata, nil when it is not one of them, which can be any value of a program
local function ctype_of(v--[[#: any]])--[[#: CType | nil]]
	if not ffi or type(v) ~= "cdata" then return nil end

	if ffi.istype("int64_t", v) then return "int64" end

	if ffi.istype("uint64_t", v) then return "uint64" end

	return nil
end

-- a narrow box is written like the call that makes it, uint8_t(3)
local function compute_hash(ctype--[[#: CType]], min--[[#: Box]], max--[[#: Box]])--[[#: string]]
	if ctype == "int64" or ctype == "uint64" then
		return min == max and tostring(min) or (tostring(min) .. ".." .. tostring(max))
	end

	local lo = string.format("%d", tonumber(min)--[[# as number]])

	if min == max then return ctype_names[ctype] .. "(" .. lo .. ")" end

	return ctype_names[ctype] .. "(" .. lo .. ".." .. string.format("%d", tonumber(max)--[[# as number]]) .. ")"
end

function META.New(ctype--[[#: CType]], min--[[#: Box]], max--[[#: Box]])
	return META.NewObject{
		Type = META.Type,
		Data = min == max and min or false,
		Min = min,
		Max = max,
		CType = ctype,
		TruthyFalsy = "truthy",
		Upvalue = false,
		DerivedKey = false,
		Hash = compute_hash(ctype, min, max),
		Identity = false,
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

local function LInteger(v--[[#: Box]])--[[#: TInteger]]
	local ctype = assert(ctype_of(v), "not an int64 or uint64 cdata")
	local hash = tostring(v)
	local obj = literals[hash]

	if obj then return obj end

	obj = META.New(ctype, v, v)
	literals[hash] = obj
	return obj
end

-- min..max of a type, a narrow type has its ends as int64
local function LIntegerOf(ctype--[[#: CType]], min--[[#: Box]], max--[[#: Box]])--[[#: TInteger]]
	if ctype ~= "uint64" then min, max = ffi.new("int64_t", min), ffi.new("int64_t", max) end

	if min == bounds[ctype][1] and max == bounds[ctype][2] then return Integer(ctype) end

	if min ~= max then return META.New(ctype, min, max) end

	local hash = compute_hash(ctype, min, max)
	local obj = literals[hash]

	if obj then return obj end

	obj = META.New(ctype, min, max)
	literals[hash] = obj
	return obj
end

local function LIntegerRange(min--[[#: Box]], max--[[#: Box]])--[[#: TInteger]]
	return LIntegerOf(ctype_of(min) == "uint64" and ctype_of(max) == "uint64" and "uint64" or "int64", min, max)
end

function META:GetLuaType()
	return "cdata"
end

function META:IsLiteral()--[[#: boolean]]
	return self.Data ~= false
end

function META:IsShareable()--[[#: boolean]]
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
	local copy = META.New(self.CType, self.Min, self.Max)
	copy.Identity = self.Identity
	return copy
end

-- obj as a new object of its own, see Identity
local function Fresh(obj--[[#: TBaseType]])--[[#: TBaseType]]
	if obj.Type ~= "integer" then return obj end

	local copy = META.New(obj.CType, obj.Min, obj.Max)
	copy.Identity = true
	return copy
end

function META:GetHashForMutationTracking()--[[#: MutationKey | nil]]
	if self.Data ~= false then return self end

	local upvalue = self:GetUpvalue()

	if upvalue then return upvalue:GetHashForMutationTracking() end

	if self.DerivedKey then return self.DerivedKey end

	if self:IsShareable() then return nil end

	return self
end

function META:__tostring()--[[#: string]]
	if self.Data ~= false then return self.Hash end

	if self:IsFull() and (self.CType == "int64" or self.CType == "uint64") then
		return ctype_names[self.CType]
	end

	return self.Hash
end

do
	local operators = {
		["+"] = function(l--[[#: Box]], r--[[#: Box]])
			return l + r
		end,
		["-"] = function(l--[[#: Box]], r--[[#: Box]])
			return l - r
		end,
		["*"] = function(l--[[#: Box]], r--[[#: Box]])
			return l * r
		end,
		["/"] = function(l--[[#: Box]], r--[[#: Box]])
			return l / r
		end,
		["%"] = function(l--[[#: Box]], r--[[#: Box]])
			return l % r
		end,
		["^"] = function(l--[[#: Box]], r--[[#: Box]])
			return l ^ r
		end,
		["&"] = function(l--[[#: Box]], r--[[#: Box]])
			return bit.band(l, r)
		end,
		["|"] = function(l--[[#: Box]], r--[[#: Box]])
			return bit.bor(l, r)
		end,
		["~"] = function(l--[[#: Box]], r--[[#: Box]])
			return bit.bxor(l, r)
		end,
		["<<"] = function(l--[[#: Box]], r--[[#: Box]])
			return bit.lshift(l, r)
		end,
		[">>"] = function(l--[[#: Box]], r--[[#: Box]])
			return bit.rshift(l, r)
		end,
	}--[[# as Map<|string, function=(Box, Box)>(Box)|>]]

	-- a double that is cut toward 0, the way the ffi converts it
	local function trunc(n--[[#: number]])--[[#: number]]
		return n >= 0 and math.floor(n) or math.ceil(n)
	end

	-- the ends of a side converted to the type of the operation, nil when they are not known or do not stay a range.
	-- A double is cut toward 0 and one that does not fit is converted differently on each platform, it goes to
	-- uint64 through int64 (lj_num2u64), so -1.5 is the largest uint64 on every one. An int64 that is negative wraps
	local function convert(obj--[[#: TBaseType]], ctype--[[#: CType]])--[[#: (Box, Box) | (nil, nil)]]
		local lo, hi

		if obj.Type == "integer" then
			lo, hi = obj.Min, obj.Max

			-- a narrow box has its ends as int64 already
			if obj.CType == ctype or ctype == "int64" then return lo, hi end
		elseif obj.Type == "number" or obj.Type == "range" then
			if obj.Type == "number" then
				lo = obj:GetData()
				hi = lo
			else
				lo, hi = obj:GetMin(), obj:GetMax()
			end

			if not lo or not hi or lo ~= lo or hi ~= hi then return nil end

			if lo < -2 ^ 63 or hi >= (ctype == "int64" and 2 ^ 63 or 2 ^ 64) then return nil end

			lo, hi = trunc(lo), trunc(hi)

			if ctype == "int64" then return ffi.new("int64_t", lo), ffi.new("int64_t", hi) end
		else
			return nil
		end

		-- to uint64, the negative ones wrap around
		if lo >= 0 or hi < 0 then
			return ffi.new("uint64_t", lo), ffi.new("uint64_t", hi)
		end

		return nil
	end

	local function add_ok(a--[[#: Box]], b--[[#: Box]], ctype--[[#: CType]])--[[#: boolean]]
		local min, max = bounds[ctype][1], bounds[ctype][2]

		if ctype == "uint64" then return a <= max - b end

		if b > 0 then return a <= max - b end

		return a >= min - b
	end

	local function sub_ok(a--[[#: Box]], b--[[#: Box]], ctype--[[#: CType]])--[[#: boolean]]
		local min, max = bounds[ctype][1], bounds[ctype][2]

		if ctype == "uint64" then return a >= b end

		if b > 0 then return a >= min + b end

		return a <= max + b
	end

	local function mul_ok(a--[[#: Box]], b--[[#: Box]], ctype--[[#: CType]])--[[#: boolean]]
		if a == 0 or b == 0 then return true end

		local min = bounds[ctype][1]

		if ctype == "int64" and (a == -1 and b == min or b == -1 and a == min) then
			return false
		end

		return (a * b) / b == a
	end

	-- x ^ e by multiplying, nil when it wraps
	local function pow(x--[[#: Box]], e--[[#: number]], ctype--[[#: CType]])--[[#: Box | nil]]
		local result = x - x + 1

		for _ = 1, e do
			if not mul_ok(result, x, ctype) then return nil end

			result = result * x
		end

		return result
	end

	-- the smallest and the largest of a list of cdata
	local function extremes(list--[[#: List<|Box|>]])--[[#: Box, Box]]
		local lo = assert(list[1])
		local hi = lo

		for _, value in ipairs(list) do
			if value < lo then lo = value end

			if value > hi then hi = value end
		end

		return lo, hi
	end

	-- a divisor without its 0, as the parts that are each of one sign
	local function nonzero_parts(b1--[[#: Box]], b2--[[#: Box]])--[[#: List<|{[1] = Box, [2] = Box}|>]]
		local parts = {}--[[# as List<|{[1] = Box, [2] = Box}|>]]
		local one = b1 - b1 + 1

		if b1 < 0 then table.insert(parts, {b1, b2 < 0 and b2 or -one}) end

		if b2 > 0 then table.insert(parts, {b1 > 0 and b1 or one, b2}) end

		return parts
	end

	-- what x / 0 and x % 0 give
	local function by_zero(ctype--[[#: CType]])--[[#: Box]]
		return ctype == "uint64" and ffi.new("uint64_t", 2 ^ 63) or bounds.int64[1]
	end

	-- the smallest and largest of l op r for l in a1..a2 and r in b1..b2, nil when it is all of the type. by_zero
	-- tells that x / 0 or x % 0 is one of them
	local function interval(op--[[#: string]], a1--[[#: Box]], a2--[[#: Box]], b1--[[#: Box]], b2--[[#: Box]], ctype--[[#: CType]])--[[#: (Box, Box, boolean | nil) | (nil, nil, true | nil)]]
		if op == "+" then
			if not add_ok(a1, b1, ctype) or not add_ok(a2, b2, ctype) then return nil end

			return a1 + b1, a2 + b2
		elseif op == "-" then
			if not sub_ok(a1, b2, ctype) or not sub_ok(a2, b1, ctype) then return nil end

			return a1 - b2, a2 - b1
		elseif op == "*" then
			for _, a in ipairs({a1, a2}) do
				for _, b in ipairs({b1, b2}) do
					if not mul_ok(a, b, ctype) then return nil end
				end
			end

			return extremes({a1 * b1, a1 * b2, a2 * b1, a2 * b2})
		elseif op == "/" or op == "%" then
			local zero = b1 <= 0 and b2 >= 0
			local parts = nonzero_parts(b1, b2)

			if not parts[1] then return nil, nil, true end

			local values = {}--[[# as List<|Box|>]]

			if op == "/" then
				for _, part in ipairs(parts) do
					-- min / -1 wraps to min, next to max / -1
					if ctype == "int64" and a1 == bounds.int64[1] and part[1] <= -1 and part[2] >= -1 then
						return nil
					end

					for _, a in ipairs({a1, a2}) do
						for _, b in ipairs({part[1], part[2]}) do
							table.insert(values, a / b)
						end
					end
				end

				local lo, hi = extremes(values)
				return lo, hi, zero
			end

			-- the remainder has the sign of what is divided and is closer to 0 than the divisor
			local nearest, farthest

			for _, part in ipairs(parts) do
				-- |b| - 1 written so that it does not wrap for min
				local near = part[1] > 0 and part[1] or -part[2]
				local far = part[1] > 0 and part[2] - 1 or -(part[1] + 1)

				if not nearest or near < nearest then nearest = near end

				if not farthest or far > farthest then farthest = far end
			end

			nearest, farthest = assert(nearest), assert(farthest)

			if a1 >= 0 and a2 < nearest or ctype == "int64" and a2 <= 0 and a1 > -nearest then
				return a1, a2, zero
			end

			local lo = a1 >= 0 and a1 - a1 or (a1 > -farthest and a1 or -farthest)
			local hi = a2 <= 0 and a2 - a2 or (a2 < farthest and a2 or farthest)
			return lo, hi, zero
		elseif op == "^" then
			-- a negative exponent is mostly 0, but not for -1, 0 and 1
			if b1 < 0 or b2 > 64 then return nil end

			local values = {}--[[# as List<|Box|>]]
			local crosses = a1 < 0 and a2 > 0

			for e = tonumber(b1)--[[# as number]], tonumber(b2)--[[# as number]] do
				for _, a in ipairs({a1, a2, crosses and (a1 - a1) or a1}) do
					local v = pow(a, e, ctype)

					if v == nil then return nil end

					table.insert(values, v)
				end
			end

			return extremes(values)
		end

		return nil
	end

	-- an operation with an uint64 is one of uint64
	local function operation_type(l--[[#: TBaseType]], r--[[#: TBaseType]])--[[#: "int64" | "uint64"]]
		return (
				l.Type == "integer" and
				l.CType == "uint64" or
				r.Type == "integer" and
				r.CType == "uint64"
			)
			and
			"uint64" or
			"int64"
	end

	-- l or r is an integer, the other an integer, a number or a range of numbers
	function META.BinaryOperator(l--[[#: TBaseType]], r--[[#: TBaseType]], op--[[#: string]])--[[#: (TBaseType, nil) | (false, Reason)]]
		local func = operators[op]

		if not func then return false, error_messages.binary(op, l, r) end

		local ctype = operation_type(l, r)
		local a1, a2 = convert(l, ctype)
		local b1, b2 = convert(r, ctype)

		if a1 == nil or b1 == nil then return Integer(ctype) end

		-- one value each, which luajit computes
		if a1 == a2 and b1 == b2 then return LInteger(func(a1, b1)) end

		local lo, hi, zero = interval(op, a1, a2, b1, b2, ctype)

		if zero then
			local special = LInteger(by_zero(ctype))

			if lo == nil then return special end

			return require("nattlua.types.union").Union({LIntegerRange(lo, hi), special})
		end

		if lo == nil then return Integer(ctype) end

		return LIntegerRange(lo, hi)
	end

	-- true or false when it is known, nil when it is not. The sides are converted like for arithmetic, 3LL < 3.5 is
	-- 3LL < 3LL
	function META.Compare(l--[[#: TBaseType]], r--[[#: TBaseType]], op--[[#: string]])--[[#: boolean | nil]]
		local ctype = operation_type(l, r)
		local a1, a2 = convert(l, ctype)
		local b1, b2 = convert(r, ctype)

		if a1 == nil or b1 == nil then return nil end

		if op == "<" then
			if a2 < b1 then return true end

			if a1 >= b2 then return false end
		elseif op == "<=" then
			if a2 <= b1 then return true end

			if a1 > b2 then return false end
		elseif op == ">" then
			if a1 > b2 then return true end

			if a2 <= b1 then return false end
		elseif op == ">=" then
			if a1 >= b2 then return true end

			if a2 < b1 then return false end
		elseif op == "==" then
			if a2 < b1 or b2 < a1 then return false end

			if a1 == a2 and b1 == b2 then return true end
		end

		return nil
	end

	-- what a value is when it is written to a field of the type or given to ffi.new, like luajit converts it, nil
	-- when it is not a number or an integer
	function META.ConvertTo(obj--[[#: TBaseType]], ctype--[[#: CType]])--[[#: TInteger | nil]]
		if obj.Type ~= "integer" and obj.Type ~= "number" and obj.Type ~= "range" then return nil end

		if obj.Type == "integer" and obj.CType == ctype then return obj end

		local target = arithmetic_type(ctype)
		local lo, hi

		if obj.Type == "integer" and obj.CType == "uint64" and target == "int64" then
			-- a uint64 wraps to the negative int64 above the largest one
			local max = bounds.int64[2]

			if obj.Max <= max or obj.Min > max then
				lo, hi = ffi.cast("int64_t", obj.Min), ffi.cast("int64_t", obj.Max)
			end
		else
			lo, hi = convert(obj, target)
		end

		if lo == nil then return Integer(ctype) end

		if ctype ~= target then
			-- a narrow type wraps around, a range that does not fit in it is all of it
			local name = ctype_names[ctype]

			if lo == hi then
				lo = ffi.cast(name, lo)
				return LIntegerOf(ctype, lo, lo)
			end

			if lo < bounds[ctype][1] or hi > bounds[ctype][2] then return Integer(ctype) end
		end

		return LIntegerOf(ctype, lo, hi)
	end

	-- what x is when x op y is true, nil when it can not be. y is an integer, a number, a range or a union of them.
	-- An int64 compared with a uint64 is converted to one, which this does not narrow
	function META.NarrowBy(x--[[#: TInteger]], y--[[#: TBaseType]], op--[[#: string]])--[[#: TInteger | nil]]
		local ctype = arithmetic_type(x.CType)
		local b1, b2

		for _, member in ipairs(y.Type == "union" and y:GetData() or {y}) do
			if member.Type == "integer" and member.CType == "uint64" and ctype == "int64" then return x end

			local lo, hi = convert(member, ctype)

			if lo == nil then return x end

			if b1 == nil or lo < b1 then b1 = lo end

			if b2 == nil or hi > b2 then b2 = hi end
		end

		if b1 == nil or b2 == nil then return x end

		local a1, a2 = x.Min, x.Max
		local min, max = bounds[ctype][1], bounds[ctype][2]

		if op == "<" then
			if b2 == min then return nil end

			if b2 - 1 < a2 then a2 = b2 - 1 end
		elseif op == "<=" then
			if b2 < a2 then a2 = b2 end
		elseif op == ">" then
			if b1 == max then return nil end

			if b1 + 1 > a1 then a1 = b1 + 1 end
		elseif op == ">=" then
			if b1 > a1 then a1 = b1 end
		elseif op == "==" then
			if b1 > a1 then a1 = b1 end

			if b2 < a2 then a2 = b2 end
		elseif op == "~=" then
			-- not one value, an end that is it is not in it
			if b1 == b2 then
				if a1 == a2 and a1 == b1 then return nil end

				if a1 == b1 then a1 = a1 + 1 elseif a2 == b1 then a2 = a2 - 1 end
			end
		end

		if a1 > a2 then return nil end

		if a1 == x.Min and a2 == x.Max then return x end

		return LIntegerOf(x.CType, a1, a2)
	end
end

function META.PrefixOperator(x--[[#: TInteger]], op--[[#: string]])
	if op == "not" then return False() end

	-- -ffi.new("uint8_t", 3) is -3LL
	if x.CType ~= "int64" and x.CType ~= "uint64" then x = LIntegerOf("int64", x.Min, x.Max) end

	local min, max = x.Min, x.Max

	if op == "-" then
		if x.Data ~= false then return LInteger(-x.Data) end

		-- -min is min, and -1ULL wraps to the largest
		if x.CType == "int64" and min == bounds.int64[1] or x.CType == "uint64" and min == 0 then
			return Integer(x.CType)
		end

		return LIntegerRange(-max, -min)
	end

	if op == "~" then return LIntegerRange(bit.bnot(max), bit.bnot(min)) end

	return x
end

-- what the bit library gives for values that are not all known: a uint64 when one of them is, or an int64, or a number.
-- One that can be of several of these can give each of them
local function BitResult(args--[[#: List<|TBaseType|>]])--[[#: TBaseType]]
	local can = {true, false, false}--[[# as List<|boolean|>]]

	for _, arg in ipairs(args) do
		local widest = {false, false, false}--[[# as List<|boolean|>]]

		for _, member in ipairs(arg.Type == "union" and arg:GetData() or {arg}) do
			local width = 1

			if member.Type == "integer" then width = member.CType == "uint64" and 3 or 2 end

			for i = 1, 3 do
				if can[i] then widest[math.max(i, width)] = true end
			end
		end

		can = widest
	end

	local out = {}--[[# as List<|TBaseType|>]]

	if can[1] then table.insert(out, Number()) end

	if can[2] then table.insert(out, Integer("int64")) end

	if can[3] then table.insert(out, Integer("uint64")) end

	return #out == 1 and assert(out[1]) or require("nattlua.types.union").Union(out)
end

return {
	TInteger = TInteger,
	BitResult = BitResult,
	Integer = Integer,
	LInteger = LInteger,
	LIntegerRange = LIntegerRange,
	LIntegerOf = LIntegerOf,
	CTypeOf = ctype_of,
	BinaryOperator = META.BinaryOperator,
	Compare = META.Compare,
	NarrowBy = META.NarrowBy,
	ConvertTo = META.ConvertTo,
	Fresh = Fresh,
}
