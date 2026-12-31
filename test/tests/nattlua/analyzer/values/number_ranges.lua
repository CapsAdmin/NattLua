local LString = require("nattlua.types.string").LString
local variables = require("nattlua.analyzer.base.variables")

test("5 fits the range 1..10 and 15 does not", function()
	equal(
		variables.FindLocalUpvalue(analyze("local a: 1 .. 10 = 5"), LString("a")):GetDeclaredContract():GetMax(),
		10
	)
	analyze("local a: 1 .. 10 = 15", "15 {mismatch} 1..10")
end)

test("5 fits the range 1..inf and -15 does not", function()
	equal(
		variables.FindLocalUpvalue(analyze("local a: 1 .. inf = 5"), LString("a")):GetDeclaredContract():GetMax(),
		math.huge
	)
	analyze("local a: 1 .. inf = -15", "-15 {mismatch} 1..inf")
end)

test("-5 fits the range -inf..0 and 15 does not", function()
	equal(
		variables.FindLocalUpvalue(analyze("local a: -inf .. 0 = -5"), LString("a")):GetDeclaredContract():GetMax(),
		0
	)
	analyze("local a: -inf .. 0 = 15", "15 {mismatch} %-inf..0")
end)

test("nan does not fit the range -inf..inf", function()
	equal(
		variables.FindLocalUpvalue(analyze("local a: -inf .. inf = -5"), LString("a")):GetDeclaredContract():GetMax(),
		math.huge
	)
	analyze("local a: -inf .. inf = 0/0", "nan {mismatch} %-inf..inf")
end)

test("nan fits -inf..inf or nan, which is a union", function()
	local contract = variables.FindLocalUpvalue(analyze("local a: -inf .. inf | nan = 0/0"), LString("a")):GetDeclaredContract()
	equal(tostring(contract), "-inf..inf | nan")
end)

test("a local declared as a range has the range as its type in the typesystem, not the literal it is given", function()
	analyze[[
		local x: 1..inf = 2
		attest.equal<|x, 1..inf|>
	]]
end)

test("a literal plus a range moves both ends of the range", function()
	analyze[[
		local a = _ as 1 .. 2
		attest.equal(5 + a, _ as 6 .. 7)
	]]
end)

test("the length of a string % 3 + 1 is a range from 1 to 4", function()
	analyze[[
		local data = _ as string
		local x = #data % 3 + 1
		-- #data is a real number below the largest string luajit can have, so it can be 3
		attest.equal(x, _ as 1..4)
	]]
end)

test("the prefix operators - and ~ turn a range around, and + leaves it as it is", function()
	analyze[[
		local x = _ as 2 .. 5
		attest.equal(-x, _ as -5 .. -2)
		attest.equal(~x, _ as -6 .. -3)
		attest.equal(+x, _ as 2 .. 5)
	]]
end)

test("minus a range from 0 to inf is the range from -inf to 0", function()
	analyze[[
		local x = _ as 0 .. inf
		attest.equal(-x, _ as -inf .. 0)
	]]
end)

test("% on a range that is open below is any number, as -inf % 64 is nan", function()
	analyze[[
		local function f(decimal: number)
			if decimal <= 0xFFFF then
				local mod = decimal % 64
				-- -inf % 64 is nan
				attest.equal(mod, _ as number)
				local char = string.char(128 + mod)
			end
		end
	]]
end)

test("subtracting from a range or a range from a literal gives the range of the differences", function()
	analyze[[
		local x = _ as 1 .. 3
		attest.equal(10 - x, _ as 7 .. 9)
		attest.equal(x - 10, _ as -9 .. -7)
	]]
end)

test("a range that ends at the largest number is written with max", function()
	analyze[[
		local x = _ as 0.1 .. max
		attest.equal<|tostring(x), "0.1..max"|>
	]]
end)

test("a range that ends at inf times 0 can be nan, but a length is never inf", function()
	analyze[[
		local x = _ as 0 .. inf
		attest.equal(x * 0, _ as 0 | nan)
		local s = _ as string
		attest.equal(#s, _ as 0 .. 0x7fffff00)
		attest.equal(#s * 0, 0)
		attest.equal(#s - #s, _ as -0x7fffff00 .. 0x7fffff00)
		local n = _ as 1 .. max
		attest.equal(n + n, _ as 2 .. inf)
	]]
end)

test("^, %, xor and or on a range give a range that has every result, though they are not monotonic", function()
	analyze[[
		local x = _ as -2 .. 2
		attest.equal(x ^ 2, _ as 0 .. 4)
		local y = _ as 0 .. 1000
		attest.equal(y % 64, _ as 0 .. 64)
		local a = _ as 1 .. 4
		attest.equal(a ~ a, _ as 0 .. 7)
		attest.equal(a | 8, _ as 0 .. 15)
	]]
end)

-- 0<..<5 is a range without its ends, written with the double next to an end that is next to a shorter number
test("0<..<5 is a range without its ends, and an end is written with the digits it needs", function()
	analyze[[
		local x: 0<..<5 = 4.5
		attest.equal<|tostring(0<..<5), "0<..<5"|>
		attest.equal<|tostring(-inf..<0), "-inf..<0"|>
		attest.equal<|tostring(0.1 .. 0.30000000000000004), "0.1..0.30000000000000004"|>
	]]
end)

test("0 does not fit the range 0<..1, which is without its start", function()
	analyze([[local x: 0<..1 = 0]], "0 {mismatch} 0<..1")
end)

test("a range from 1 to below 1 has no numbers in it and is an error", function()
	analyze([[local x = _ as 1..<1]], "has no numbers in it")
end)

test("the type function of a range is number", function()
	analyze[[
		local x: 1 .. 10
		attest.equal(type(x), "number")

		local function f(x: 1 .. 10 | string)
			attest.equal(type(x), _ as "number" | "string")
			if type(x) == "number" then attest.equal(x, _ as 1 .. 10) else attest.equal(x, _ as string) end
		end
	]]
end)
