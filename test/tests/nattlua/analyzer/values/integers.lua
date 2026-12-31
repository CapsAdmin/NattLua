if not jit then return end

test("42LL and 42ULL are integers, cdata that are not numbers, and have types and ranges of their own", function()
	analyze[[
		local a = 42LL
		attest.equal(a, 42LL)
		attest.equal(type(a), "cdata")
		attest.equal<|tostring(42ULL), "42ULL"|>
		attest.equal<|tostring(int64_t), "int64_t"|>
		attest.equal<|tostring(uint64_t), "uint64_t"|>
		attest.equal<|tostring(0LL .. 10LL), "0LL..10LL"|>
		attest.equal<|0LL..<10LL, 0LL .. 9LL|>
		attest.equal<|0LL<..10LL, 1LL .. 10LL|>
		local b: int64_t = 5LL
		attest.equal(b, _ as int64_t)
		local c: 0LL .. 10LL = 3LL
	]]
end)

test("an integer does not fit a number", function()
	analyze([[local x: number = 1LL]], "1LL does not match number")
end)

test("an unsigned integer does not fit int64_t", function()
	analyze([[local x: int64_t = 1ULL]], "does not match int64_t")
end)

test("an integer outside of a range of integers does not fit it", function()
	analyze([[local x: 0LL .. 10LL = 11LL]], "11LL does not match 0LL..10LL")
end)

test("a range of integers from 1 to below 1 has nothing in it and is an error", function()
	analyze([[local x = _ as 1LL..<1LL]], "has no integers in it")
end)

test("arithmetic and comparisons of integer literals are what luajit gives", function()
	analyze[[
		attest.equal(42LL + 1, 43LL)
		attest.equal(42LL + 1ULL, 43ULL)
		-- the number is cut to an integer first
		attest.equal(1LL + 0.5, 1LL)
		-- division cuts toward 0, the remainder has the sign of what is divided
		attest.equal(-7LL / 2, -3LL)
		attest.equal(-7LL % 3, -1LL)
		attest.equal(0x7fffffffffffffffLL + 1, 0x8000000000000000LL)
		attest.equal(5ULL - 6, 0xffffffffffffffffULL)
		attest.equal(-(42LL), -42LL)
		attest.equal(42LL == 42, true)
		attest.equal(1LL == 1.5, true)
		attest.equal(-1LL < 0ULL, false)
		attest.equal(42LL == "42", false)
	]]
end)

test("arithmetic on an integer that is not a literal gives every integer of its type", function()
	analyze[[
		local b = _ as int64_t
		attest.equal(b * 2, _ as int64_t)
		attest.equal(b + 1ULL, _ as uint64_t)
		attest.equal(-b, _ as int64_t)
		attest.equal(b == 1, _ as boolean)
		attest.equal(not b, false)
		-- a number that does not fit in it is converted differently on each platform
		attest.equal(1LL + 2^63, _ as int64_t)
	]]
end)

test("the bit library works in 64 bits with an integer, and is a function of numbers too", function()
	analyze[[
		attest.equal(bit.band(1LL, 3), 1LL)
		attest.equal(bit.lshift(10LL, 2), 40LL)
		attest.equal(bit.lshift(10, 2LL), 40)
		attest.equal(bit.band(0xff, 0x0f), 15)
		local f: function=(number, number)>(number) = bit.band
		local g: nil | function=(number, number)>(number) = bit.bor
	]]
end)

-- TODO: looks off, the comment says that x % 0 is the smallest int64 too, but only x / 0 is checked
test("arithmetic on a range of integers gives the range of the results, or the whole type when one can wrap", function()
	analyze[[
		local a = _ as 0LL .. 10LL
		local b = _ as 1LL .. 3LL
		attest.equal(a + b, _ as 1LL .. 13LL)
		attest.equal(a - b, _ as -3LL .. 9LL)
		attest.equal(a * b, _ as 0LL .. 30LL)
		attest.equal(a / b, _ as 0LL .. 10LL)
		attest.equal(a % b, _ as 0LL .. 2LL)
		attest.equal(a ^ 2, _ as 0LL .. 100LL)
		attest.equal(-a, _ as -10LL .. 0LL)
		attest.equal(a + 0.5, _ as 0LL .. 10LL)
		attest.equal(a + (_ as 1 .. 2), _ as 1LL .. 12LL)
		-- x / 0 and x % 0 are the smallest int64
		attest.equal(a / (_ as 0LL .. 2LL), _ as 0LL .. 10LL | 0x8000000000000000LL)
		attest.equal((_ as 0x7ffffffffffffff0LL .. 0x7fffffffffffffffLL) + 1, _ as int64_t)
		local u = _ as 0ULL .. 10ULL
		attest.equal(a + u, _ as 0ULL .. 20ULL)
		attest.equal(u - 1, _ as uint64_t)
		attest.equal(-u, _ as uint64_t)
	]]
end)

test("comparisons of integer ranges are known when they do not overlap, after the sides are converted", function()
	analyze[[
		local a = _ as 0LL .. 10LL
		attest.equal(a < 11, true)
		attest.equal(a >= 0, true)
		attest.equal(a == 20LL, false)
		attest.equal(a < (_ as 1LL .. 3LL), _ as boolean)
		-- 10.5 is 10LL
		attest.equal(a < 10.5, _ as boolean)
		-- -1 is the largest uint64
		attest.equal((_ as 0ULL .. 10ULL) < -1, true)
	]]
end)

test("a comparison narrows an integer by a step of one, after the other side is converted", function()
	analyze[[
		local x = _ as 0LL .. 10LL
		if x < 5LL then attest.equal(x, _ as 0LL .. 4LL) else attest.equal(x, _ as 5LL .. 10LL) end
		-- 4.5 is 4LL
		if x <= 4.5 then attest.equal(x, _ as 0LL .. 4LL) else attest.equal(x, _ as 5LL .. 10LL) end
		if x == 5 then attest.equal(x, 5LL) else attest.equal(x, _ as 0LL .. 10LL) end
		if x ~= 0LL then attest.equal(x, _ as 1LL .. 10LL) end
		local b = _ as int64_t
		if b > 0 and b < 10 then attest.equal(b, _ as 1LL .. 9LL) end
		local y = _ as 5LL .. 20LL
		if x < y then
			attest.equal(x, _ as 0LL .. 10LL)
		else
			attest.equal(x, _ as 5LL .. 10LL)
			attest.equal(y, _ as 5LL .. 10LL)
		end
		if x == y then attest.equal(x, _ as 5LL .. 10LL) end
	]]
end)

test("comparing with an integer narrows a union of integers or of a string and an integer, but not any number", function()
	analyze[[
		local u = _ as 1LL | 2LL | 3LL
		if u == 2 then attest.equal(u, 2LL) else attest.equal(u, _ as 1LL | 3LL) end
		if u > 1 then attest.equal(u, _ as 2LL | 3LL) end
		-- a number can be 5LL as 5 and 5.5, it is not narrowed
		local n = _ as number
		if n == 5LL then attest.equal(n, _ as number) end
		-- an integer is never a string
		local s = _ as string | 1LL
		if s == 1LL then attest.equal(s, 1LL) else attest.equal(s, _ as string) end
	]]
end)

test("ranges of integers that overlap or are next to each other are one range", function()
	analyze[[
		attest.equal<|0LL .. 4LL | 5LL .. 10LL, 0LL .. 10LL|>
		local b = _ as int64_t
		local r
		if b < 0 then r = b else r = b end
		attest.equal(r, _ as int64_t)
	]]
end)

-- a box of an integer type is an integer, a box of a type narrower than 64 bits is written like the call that makes it
test("a box of an integer type is an integer, and arithmetic on a box of any other number type is of int64", function()
	analyze[[
		local ffi = require("ffi")
		attest.equal(ffi.new("int64_t", 5), 5LL)
		attest.equal(ffi.new("int64_t"), 0LL)
		attest.equal(ffi.cast("uint64_t", -1), 0xffffffffffffffffULL)
		attest.equal(ffi.typeof("uint64_t")(9), 9ULL)
		local y = ffi.new("uint8_t", 300)
		attest.equal(tostring(y), _ as string)
		attest.equal(tonumber(y), 44)
		-- arithmetic and comparisons of any box are of int64
		attest.equal(y + 1, 45LL)
		attest.equal(-y, -44LL)
		attest.equal(y < 50, true)
		attest.equal(ffi.new("double", 3.5) + 1, 4LL)
		attest.equal(ffi.new("int", 3) * 2, 6LL)
		attest.equal(-ffi.new("double", 3.5), -3LL)
		attest.equal(bit.band(y, 1), 0LL)
		local i: int64_t = y
	]]
end)

test("a 64 bit field or return is an integer, and what is written to a field is converted like luajit does", function()
	analyze[[
		local ffi = require("ffi")
		ffi.cdef("typedef struct { int64_t a; uint64_t b; uint8_t u; int32_t i; double d; } S; int64_t get64(int64_t x); double getd(double d);")
		local s = ffi.new("S")
		attest.equal(s.a, _ as int64_t)
		attest.equal(s.b, _ as uint64_t)
		attest.equal(s.d, _ as number)
		s.a = 5
		attest.equal(s.a, 5LL)
		s.b = -1
		attest.equal(s.b, 0xffffffffffffffffULL)
		s.u = 300LL
		attest.equal(s.u, 44)
		s.i = 0xffffffffffLL
		attest.equal(s.i, -1)
		s.a = 0xffffffffffffffffULL
		attest.equal(s.a, -1LL)
		attest.equal(ffi.C.get64(5), _ as int64_t)
		attest.equal(ffi.C.getd(5LL), _ as number)
		attest.equal(tonumber(ffi.C.get64(5)), _ as -9223372036854775808 .. 9223372036854775807)
	]]
end)

-- an integer is a key of a table by identity, like a table: a literal is the object of its place in the code, an
-- operation makes a new one each time it runs
test("an integer is a key of a table by identity, so two equal literals are different keys", function()
	analyze[[
		local t = {}
		attest.expect_diagnostic<|"warning", "is a different key"|>
		t[1LL] = 1
		attest.expect_diagnostic<|"warning", "is a different key"|>
		t[1LL] = 2
		§assert(#variables.GetLocalOrGlobalValue(analyzer, types.LString("t")):GetData() == 2)
		local k = 5LL
		local u = {}
		attest.expect_diagnostic<|"warning", "is a different key"|>
		u[k] = 1
		attest.expect_diagnostic<|"warning", "is a different key"|>
		u[k] = 2
		attest.equal(u[k], 2)
		local a = 1LL
		local w = {}
		attest.expect_diagnostic<|"warning", "is a different key"|>
		w[a + 1] = 1
		attest.expect_diagnostic<|"warning", "is a different key"|>
		w[a + 1] = 2
		§assert(#variables.GetLocalOrGlobalValue(analyzer, types.LString("w")):GetData() == 2)
		local c = {}
		local function f(x: number)
			attest.expect_diagnostic<|"warning", "is a different key"|>
			c[7LL] = x
		end
		f(1)
		f(2)
		§assert(#variables.GetLocalOrGlobalValue(analyzer, types.LString("c")):GetData() == 1)
		local ffi = require("ffi")
		local b = {}
		attest.expect_diagnostic<|"warning", "is a different key"|>
		b[ffi.new("int64_t", 1)] = 1
		attest.expect_diagnostic<|"warning", "is a different key"|>
		b[ffi.new("int64_t", 1)] = 2
		§assert(#variables.GetLocalOrGlobalValue(analyzer, types.LString("b")):GetData() == 2)
	]]
end)

-- the lua library takes no integers, but string.format formats them as integers and %s
test("string.format, tostring and tonumber take an integer", function()
	analyze[[
		attest.equal(string.format("%d %x %s", 5LL, 255ULL, 5LL), "5 ff 5LL")
		attest.equal(tostring(5LL), "5LL")
		attest.equal(tonumber(9007199254740993LL), 9007199254740992)
	]]
end)

test("math.floor does not take an integer", function()
	analyze([[math.floor(5LL)]], "5LL does not match number")
end)

test("a string and an integer can not be concatenated", function()
	analyze([[local s = "a" .. 1LL]], "is not a valid binary operation")
end)

test("string.format does not take an integer for %f", function()
	analyze([[string.format("%f", 5LL)]], "number expected, got cdata")
end)

test("a bit operation on unknown values gives the widest type it is given, a shift the type of what is shifted", function()
	analyze[[
		local function f(n: number, a: int64_t, b: uint64_t, c: number | int64_t)
			attest.equal(bit.band(n, n), _ as number)
			attest.equal(bit.band(a, n), _ as int64_t)
			attest.equal(bit.band(a, 0xFF), _ as int64_t)
			attest.equal(bit.band(n, 0xFF), _ as 0..255)
			attest.equal(bit.bor(a, b), _ as uint64_t)
			attest.equal(bit.bxor(c, 1), _ as number | int64_t)
			attest.equal(bit.band(c, 1LL), _ as int64_t)
			attest.equal(bit.bnot(a), _ as int64_t)
			attest.equal(bit.bnot(b), _ as uint64_t)
			attest.equal(bit.lshift(n, a), _ as number)
			attest.equal(bit.rshift(a, 5), _ as int64_t)
			attest.equal(bit.rshift(n, 24), _ as 0..255)
			attest.equal(bit.bswap(b), _ as uint64_t)
		end
	]]
end)

test("table.insert adds an integer to a list like any other value", function()
	analyze[[
		local list = {}
		table.insert(list, 1LL)
		attest.equal(list[1], 1LL)
		local function f(typed: List<|int64_t|>, x: int64_t)
			table.insert(typed, x)
		end
	]]
end)

test("a number can not be inserted in a list of int64_t", function()
	analyze([[
		local typed: List<|int64_t|> = {}
		table.insert(typed, 1)
	]], "1 does not match")
end)
