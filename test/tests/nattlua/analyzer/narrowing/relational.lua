local variables = require("nattlua.analyzer.base.variables")

test("x < y takes the highest value out of x and the lowest out of y", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2 | 3

		if x < y then
			attest.equal(x, _ as 1 | 2)
			attest.equal(y, _ as 2 | 3)
		end
	]])
end)

test("x > y takes the lowest value out of x and the highest out of y", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2 | 3

		if x > y then
			attest.equal(x, _ as 2 | 3)
			attest.equal(y, _ as 1 | 2)
		end
	]])
end)

test("x <= y of the same values leaves both as they were", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2 | 3

		if x <= y then
			attest.equal(x, _ as 1 | 2 | 3)
			attest.equal(y, _ as 1 | 2 | 3)
		end
	]])
end)

test("x < 4 leaves the values below 4", function()
	analyze([[
		local x: 1 | 2 | 3 | 4 | 5

		if x < 4 then
			attest.equal(x, _ as 1 | 2 | 3)
		end
	]])
end)

test("x > 2 leaves the values above 2", function()
	analyze([[
		local x: 1 | 2 | 3 | 4 | 5

		if x > 2 then
			attest.equal(x, _ as 3 | 4 | 5)
		end
	]])
end)

test("x >= 3 leaves 3 and the values above it", function()
	analyze([[
		local x: 1 | 2 | 3 | 4

		if x >= 3 then
			attest.equal(x, _ as 3 | 4)
		end
	]])
end)

test("what x < 3 says of x does not hold after the if", function()
	analyze([[
		local x: 1 | 2 | 3

		if x < 3 then
			attest.equal(x, _ as 1 | 2)
		end

		attest.equal(x, _ as 1 | 2 | 3)
	]])
end)

test("x >= y of two ranges leaves where they overlap in both", function()
	analyze([[
		local x: 0 .. 10
		local y: 5 .. 15
		if x >= y then
			attest.equal(x, _ as 5 .. 10)
			attest.equal(y, _ as 5 .. 10)
		end
	]])
end)

test("x < y and x > y of two ranges cut x at the highest and at the lowest that y can be", function()
	analyze([[
		-- Range narrowing with <, x is below the largest y can be (10 < 11)
		local x: 0 .. 10
		local y: 5 .. 15
		if x < y then
			attest.equal(x, _ as 0 .. 10)
		end
		local a: 0 .. 20
		local b: 5 .. 15
		if a < b then
			attest.equal(a, _ as 0..<15)
		end
		if a > b then
			attest.equal(a, _ as 5<..20)
			attest.equal(b, _ as 5 .. 15)
		end
	]])
end)

test("x >= 5 leaves the part of a range from 5", function()
	analyze([[
		local x: 0 .. 10
		if x >= 5 then
			attest.equal(x, _ as 5 .. 10)
		end
	]])
end)

test("x < 5 leaves the part of a range below 5, without 5", function()
	analyze([[
		local x: 0 .. 10
		if x < 5 then
			attest.equal(x, _ as 0..<5)
		end
	]])
end)

test("x >= 0 makes any number a range from 0 to inf", function()
	analyze([[
		local x: number
		if x >= 0 then
			attest.equal(x, _ as 0 .. inf)
		end
	]])
end)

test("n > 1 and n < 15 is the range between them, and what is outside of it or nan in the else", function()
	analyze[[
		local n = _ as number

		if n > 1 and n < 15 then
			attest.equal(n, _ as 1<..<15)
		else
			attest.equal(n, _ as -inf..1 | 15..inf | nan)
		end
	]]
end)

test("n > 1 splits a range into the part above 1 and the rest in the else", function()
	analyze[[
		local n = _  as 0 .. 5
		if n > 1 then attest.equal(n, _  as 1<..5) else attest.equal(n, _  as 0 .. 1) end
	]]
end)

test("comparing a range with a number is only known when all of the range is on one side of it", function()
	analyze[[
		local n = _ as 0 .. 1

		attest.equal(n > 1, false)
		attest.equal(n > 0.5, _ as boolean)
		attest.equal(n >= 1, _ as boolean)
		attest.equal(n <= 0, _ as boolean)
		attest.equal(n < 0, false)

		local n2 = _ as 0.5 .. 1.5

		attest.equal(n2 + n, _ as 0.5 .. 2.5)
	]]
end)

test("x >= 0 and x <= 10 makes any number the range from 0 to 10", function()
	analyze[[
		local x: number

		if x >= 0 and x <= 10 then
			attest.equal<|x, 0 .. 10|>
		end
	]]
end)

test("x >= 0 and x or nil is the values from 0 or nil", function()
	analyze[[
		local x: -1 | 0 | 1 | 2 | 3
		local y = x >= 0 and x or nil
		attest.equal(y, _ as 0 | 1 | 2 | 3 | nil)

		local y = x >= 0 and x >= 1 and x or nil
		attest.equal(y, _ as 1 | 2 | 3 | nil)
	]]
end)

test("x >= 5 leaves the part of a range below 5 after an if that returns", function()
	analyze([[
		local function test()
			local x: 0 .. 10

			if x >= 5 then return end

			attest.equal(x, _ as 0..<5)
		end
	]])
end)

test("x < 3 leaves the part of a range from 3 after an if that returns", function()
	analyze([[
		local function test()
			local x: 0 .. 10

			if x < 3 then return end

			attest.equal(x, _ as 3 .. 10)
		end
	]])
end)

test("x >= 4 leaves the values below 4 after an if that returns", function()
	analyze([[
		local function test()
			local x: 1 | 2 | 3 | 4 | 5

			if x >= 4 then return end

			attest.equal(x, _ as 1 | 2 | 3)
		end
	]])
end)

test("x > 7 leaves the part of a range up to 7 after an if that returns", function()
	analyze([[
			local function test()
				local x: 0 .. 10

		if x > 7 then return end

				attest.equal(x, _ as 0 .. 7)
			end
	]])
end)

test("a while loop on x < 10 that breaks keeps every value of x and of z = x + y", function()
	analyze([[
		local x: 1 | 2 | 3 | 4 | 5
		local y: 1 | 2 | 3 | 4 | 5
		local z = x + y

		attest.expect_diagnostic("warning", "while loop only executed once")
		while x < 10 do
			-- z should still compute with full domains, not empty
			attest.equal(z, _ as 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10)
			break
		end

		-- x should retain its original domain after the loop
		attest.equal(x, _ as 1 | 2 | 3 | 4 | 5)
	]])
end)

test("a while loop on x < 10 that goes around several times keeps every value of x", function()
	analyze([[
		local x: 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9
		local count = 0

		while x < 10 do
			count = count + 1
			if count > 3 then break end
		end

		-- x should still have valid domain
		attest.equal(x, _ as 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9)
	]])
end)

test("a repeat loop until x < 10 keeps every value of x and of z = x + y", function()
	analyze([[
		local x: 1 | 2 | 3 | 4 | 5
		local y: 1 | 2 | 3 | 4 | 5
		local z = x + y

		attest.expect_diagnostic("warning", "loop expression is always true")
		repeat
			attest.equal(z, _ as 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10)
		until x < 10

		attest.equal(x, _ as 1 | 2 | 3 | 4 | 5)
	]])
end)

test("a while loop on x < 20 keeps the range that x is", function()
	analyze([[
		local x: 0 .. 10
		local y: 0 .. 10
		local z = x + y

		attest.expect_diagnostic("warning", "while loop only executed once")
		while x < 20 do
			break
		end

		-- x should still be a valid range
		attest.equal(x, _ as 0 .. 10)
	]])
end)

test("nested while loops on different variables keep every value of both", function()
	analyze([[
		local outer: 1 | 2 | 3
		local inner: 1 | 2 | 3

		attest.expect_diagnostic("warning", "while loop only executed once")
		while outer < 10 do
			attest.expect_diagnostic("warning", "while loop only executed once")
			while inner < 10 do
				break
			end
			attest.equal(inner, _ as 1 | 2 | 3)
			break
		end

		attest.equal(outer, _ as 1 | 2 | 3)
	]])
end)

test("x == 5 in an if on x >= 0 makes any number 5", function()
	analyze([[
		local x: number

		if x >= 0 then
			attest.equal(x, _ as 0 .. math.huge)

			-- Equality narrowing on the range works inside the same block
			if x == 5 then
				attest.equal(x, 5)
			end
		end
	]])
end)

test("any number is any number again after an if on x >= 0", function()
	analyze([[
		local x: number

		if x >= 0 then
			attest.equal(x, _ as 0 .. math.huge)
		end

		-- After block, x widens back to number
		attest.equal(x, _ as number)
	]])
end)

test("a counter is compared with a random number up to a count that is not known", function()
	analyze([[
		-- removing a range from a literal number domain should not crash
		local function count(tbl)
			local i = 0

			for _ in pairs(tbl) do
				i = i + 1
			end

			return i
		end

		local function random(tbl)
			local key = math.random(1, count(tbl))
			local i = 1

			for _, v in pairs(tbl) do
				if i == key then return v end
			end
		end
	]])
end)

test("n > 1 and n < 15 leaves what is outside of them or nan after an if that returns", function()
	analyze[[
		local function f(n: number)
			if n > 1 and n < 15 then return end

			attest.equal(n, _ as -inf..1 | 15..inf | nan)
		end
	]]
end)

test("n > 1 and n < 15 and then n > 100 that both return leave out what is above 100 too", function()
	analyze[[
		local function f(n: number)
			if n > 1 and n < 15 then return 1 end

			if n > 100 then return end

			attest.equal(n, _ as -inf..1 | 15..100 | nan)
		end
	]]
end)

test("the values that a function of a union is declared to give stay together", function()
	analyze[[
		local a = function(x: any): (boolean, ...any)
			return _ as boolean, _ as any
		end
		local b = _ as function=(x: any)>((true, number) | (false, string))
		local either = _ as boolean and a or b
		local ok, res = either(1)
		attest.equal(ok, _ as boolean)

		if ok then
			attest.equal(res, _ as any | number)
		else
			attest.equal(res, _ as any | string)
		end
	]]
end)

-- a function of a union that was called before gives what it is known to give, it is not a call in itself
test("the values that a function of a union gives stay together when each function was called before", function()
	analyze[[
		local a = function(x: number)
			if _ as boolean then return true, 1 end

			return false, "a"
		end
		local b = function(x: number)
			if _ as boolean then return true, 2 end

			return false, "b"
		end
		a(1)
		b(1)
		local either = _ as boolean and a or b

		for _ = 1, 2 do
			local ok, res = either(1)
			attest.equal(ok, _ as boolean)

			if ok then
				attest.equal(res, _ as 1 | 2)
			else
				attest.equal(res, _ as "a" | "b")
			end
		end
	]]
end)

test("n > 0 leaves any number above 0 without 0, and n < 10 inside of it cuts it below 10", function()
	analyze[[
		local n = _ as number

		if n > 0 then
			attest.equal(n, _ as 0<..inf)

			if n < 10 then attest.equal(n, _ as 0<..<10) end
		end
	]]
end)

-- a comparison with nan is false, so nan is in the false branch of one with a number that is not known
test("a comparison with nan is false, so any number can be nan in the else", function()
	analyze[[
		local x = _ as number
		if x >= 0 then attest.equal(x, _ as 0 .. inf) else attest.equal(x, _ as -inf..<0 | nan) end
		-- nan is neither, so this is not always true
		if x < 0 or x >= 0 then else attest.equal(x, _ as nan) end
		if x ~= x then attest.equal(x, _ as nan) else attest.equal(x, _ as -inf .. inf) end
		local y = _ as number
		-- when y is nan x can be anything
		if x < y then else attest.equal(x, _ as number) end
		local r = _ as 0 .. 10
		if r > 3 then else attest.equal(r, _ as 0 .. 3) end
	]]
end)

-- x < 5 is x <= the double below 5
test("x < 5 and x > 4 leave the numbers between them without 4 and 5, also in ranges and unions of ranges", function()
	analyze[[
		local n = _ as number
		if n > 0 and n < 1 then attest.equal(n, _ as 0<..<1) end
		if n < 5 then if n > 4 then attest.equal(n, _ as 4<..<5) end end
		local r = _ as 0 .. 10
		if r < 3.5 then attest.equal(r, _ as 0..<3.5) else attest.equal(r, _ as 3.5 .. 10) end
		local u = _ as 1 .. 2 | 5 .. 6
		if u > 1.5 then attest.equal(u, _ as 1.5<..2 | 5 .. 6) end
	]]
end)

test("an unknown number of i - 1 is written with what it is of", function()
	analyze[=[
		local analyzer function text(x: any)
			return types.LString(tostring(x))
		end
		local function f(i: number, r: 0 .. inf, u: 1 | number)
			attest.equal(text(i - 1), "number --[[i - 1]]")
			attest.equal(text(-1 + i), "number --[[i - 1]]")
			attest.equal(text(u - 1), "(0 | number) --[[u - 1]]")
			attest.equal(text(i * 2), "number")
			local d = i - 1
			attest.equal(text(d), "number")
			local t = {}
			t[i - 1] = true
			attest.equal(text(t), "{ [number --[[i - 1]]] = true }")
			local t2 = {}
			t2[r + 2] = true
			attest.equal(text(t2), "{ [2..inf --[[r + 2]]] = true }")
		end
	]=]
end)
