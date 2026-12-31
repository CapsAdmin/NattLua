local variables = require("nattlua.analyzer.base.variables")

test("z = x + y follows what the if says of x, and is what it was after the if", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		if x == 1 then
			attest.equal(z, _ as 2 | 3)
		end

		attest.equal(z, _ as 2 | 3 | 4)
	]])
end)

test("z = x - y follows x", function()
	analyze([[
		local x: 3 | 4
		local y: 1 | 2
		local z = x - y

		if x == 3 then
			attest.equal(z, _ as 1 | 2)
		end
	]])
end)

test("z = x * y follows x", function()
	analyze([[
		local x: 1 | 2
		local y: 2 | 3
		local z = x * y

		if x == 1 then
			attest.equal(z, _ as 2 | 3)
		end
	]])
end)

-- TODO: might be a duplicate of "z = x + y follows what the if says of x, and is what it was after the if"
test("what an if says of z = x + y does not hold after it", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		if x == 1 then
			attest.equal(z, _ as 2 | 3)
		end

		attest.equal(z, _ as 2 | 3 | 4)
	]])
end)

-- TODO: might be a duplicate of "locals made with +, -, * and / all follow x"
test("locals made with + and - both follow x", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local a = x + y
		local b = x - y

		if x == 1 then
			attest.equal(a, _ as 2 | 3)
			attest.equal(b, _ as -1 | 0)
		end
	]])
end)

test("z = x + y is only the sums of equal values when x == y", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		if x == y then
			attest.equal(z, _ as 2 | 4)
		end
	]])
end)

test("nested ifs on x and on y narrow z = x + y one after the other", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2 | 3
		local z = x + y

		if x == 1 then
			attest.equal(z, _ as 2 | 3 | 4)

			if y == 2 then
				attest.equal(z, 3)
			end
		end
	]])
end)

-- TODO: might be a duplicate of "z = x + y follows what the if says of x, and is what it was after the if"
test("z = x + y follows x in the if", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		if x == 1 then
			attest.equal(z, _ as 2 | 3)
		end
	]])
end)

test("z = x + y of parameters follows x in the if, and is what it was after it", function()
	analyze([[
		local function test(x: 1 | 2, y: 1 | 2)
			local z = x + y

			if x == 1 then
				attest.equal(z, _ as 2 | 3)
			end

			attest.equal(z, _ as 2 | 3 | 4)
		end

		test(1, 2)
		test(2, 1)
	]])
end)

test("each of several ifs on x narrows z = x + y on its own", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2
		local z = x + y

		if x == 1 then
			attest.equal(z, _ as 2 | 3)
		end

		if x == 2 then
			attest.equal(z, _ as 3 | 4)
		end

		if x == 3 then
			attest.equal(z, _ as 4 | 5)
		end
	]])
end)

test("z = x / y follows x", function()
	analyze([[
		local x: 2 | 4
		local y: 1 | 2
		local z = x / y

		if x == 2 then
			attest.equal(z, _ as 1 | 2)
		end
	]])
end)

test("z = x + y is a single sum when both x and y are compared with a literal", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		if x == 1 and y == 1 then
			attest.equal(z, 2)
		end
	]])
end)

-- TODO: might be a duplicate of "a chain of three locals made from each other follows x"
test("z = x + y follows x when another local is made from it", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local a = x + y
		local b = a + 1

		if x == 1 then
			attest.equal(a, _ as 2 | 3)
		end
	]])
end)

test("z = x + y follows x in a numeric for loop", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		for i = 1, 10 do
			if x == 1 then
				attest.equal(z, _ as 2 | 3)
			end
		end
	]])
end)

-- TODO: might be a duplicate of "z = x + y follows what the if says of x, and is what it was after the if"
test("z = x + y follows x when each is one of two values", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		if x == 1 then
			attest.equal(z, _ as 2 | 3)
		end
	]])
end)

test("z = x + y of parameters follows x after an if on x that returns", function()
	analyze([[
		local function test(x: 1 | 2, y: 1 | 2)
			local z = x + y

			if x == 1 then
				return z
			end

			-- x is 2 after early return, so z = 2 + (1|2) = 3 | 4
			attest.equal(z, _ as 3 | 4)
		end

		test(1, 2)
		test(2, 1)
	]])
end)

test("z = x + y is a single value when x is compared with a literal and y is known", function()
	analyze([[
		local x: 1 | 2
		local y = 3
		local z = x + y

		if x == 1 then
			attest.equal(z, 4)
		end
	]])
end)

test("locals made with +, -, * and / all follow x", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local a = x + y
		local b = x - y
		local c = x * y
		local d = x / y

		if x == 1 then
			attest.equal(a, _ as 2 | 3)
			attest.equal(b, _ as -1 | 0)
			attest.equal(c, _ as 1 | 2)
			attest.equal(d, _ as 0.5 | 1)
		end
	]])
end)

-- TODO: might be a duplicate of "a chain of three locals made from each other follows x"
test("z = x + y follows x when a chain of locals is made from it", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local a = x + y
		local b = a + 1
		local c = b + 1

		if x == 1 then
			attest.equal(a, _ as 2 | 3)
		end
	]])
end)

-- TODO: might be a duplicate of "nested ifs on x and on y narrow z = x + y one after the other"
test("z = x + y of three values follows x", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2 | 3
		local z = x + y

		if x == 1 then
			attest.equal(z, _ as 2 | 3 | 4)
		end
	]])
end)

test("z = x + y follows x also after x and y were used in an and/or expression", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		local result = x == 1 and (y == 1 and 1 or 2) or 3

		if x == 1 then
			attest.equal(z, _ as 2 | 3)
		end
	]])
end)

test("a function that returns z = x + y gives what follows x where it is called", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		local fn = function()
			return z
		end

		if x == 1 then
			attest.equal(fn(), _ as 2 | 3)
		end
	]])
end)

-- TODO: might be a duplicate of "z = x + y follows x in each of several do blocks in the if"
test("z = x + y follows x in do blocks in the if", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		if x == 1 then
			do
				do
					attest.equal(z, _ as 2 | 3)
				end
			end
		end
	]])
end)

test("z = x + y follows x in a generic for loop", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		for _, v in ipairs({1}) do
			if x == 1 then
				attest.equal(z, _ as 2 | 3)
			end
		end
	]])
end)

test("z = x + y follows x after an if on x ~= 1 that returns", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		if x ~= 1 then
			return
		end

		attest.equal(z, _ as 2 | 3)
	]])
end)

test("z = x + y follows x when the comparison is stored in a local", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y
		local is_one = x == 1

		if is_one then
			attest.equal(z, _ as 2 | 3)
		end
	]])
end)

test("a function that returns z = x + y from both sides of an if on x gives every sum", function()
	analyze([[
		local function test(x: 1 | 2, y: 1 | 2)
			local z = x + y

			if x == 1 then
				return z, true
			end

			return z, false
		end

		local r, flag = test(1, 2)
		attest.equal(r, _ as 2 | 3 | 4)
	]])
end)

test("a local made in two steps from x and y follows x through both", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2

		local step1 = x + 1
		local step2 = step1 + y
		local step3 = step2 * 2

		if x == 1 then
			-- step1 = x + 1 with x=1 gives 2
			attest.equal(step1, 2)
			-- step2 = step1 + y with step1=2, y=1|2 gives 3|4
			attest.equal(step2, _ as 3 | 4)
		end
	]])
end)

test("x + y follows x == y, and adding z to it in another local gives every sum with z", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z: 1 | 2
		local sum_xy = x + y
		local sum_all = sum_xy + z

		if x == y then
			attest.equal(sum_xy, _ as 2 | 4)
			-- sum_all inline computation doesn't use constraint store correlation
			attest.equal(sum_all, _ as 3 | 4 | 5 | 6)
		end
	]])
end)

test("x - y and a local made by taking 1 from it follow x == y", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local diff = x - y
		local result = diff - 1

		if x == y then
			attest.equal(diff, 0)
			-- result = diff - 1 with diff=0 gives -1
			attest.equal(result, -1)
		end
	]])
end)

test("x * y and a local made by doubling it follow x == y", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local prod = x * y
		local result = prod * 2

		if x == y then
			attest.equal(prod, _ as 1 | 4)
			-- result = prod * 2 with prod=1|4 gives 2|8
			attest.equal(result, _ as 2 | 8)
		end
	]])
end)

test("a chain of three locals made from each other follows x", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local a = x + y
		local b = a + 1
		local c = b + 1

		if x == 1 then
			-- a = x + y with x=1, y=1|2 gives 2|3
			attest.equal(a, _ as 2 | 3)
			-- b = a + 1 with a=2|3 gives 3|4
			attest.equal(b, _ as 3 | 4)
			-- c = b + 1 with b=3|4 gives 4|5
			attest.equal(c, _ as 4 | 5)
		end
	]])
end)

test("the sum of x + y and x - y follows x == y", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local a = x + y
		local b = x - y
		local c = a + b

		if x == y then
			attest.equal(a, _ as 2 | 4)
			attest.equal(b, 0)
			attest.equal(c, _ as 2 | 4)
		end
	]])
end)

test("z = x + y follows x when it is compared with the middle one of its values", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2 | 3
		local z = x + y

		if x == 2 then
			attest.equal(z, _ as 3 | 4 | 5)
		end
	]])
end)

test("a chain of locals made from four variables follows x == y and z == w in the first and gives every sum after that", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z: 1 | 2
		local w: 1 | 2

		local a = x + y
		local b = a + z
		local c = b + w

		if x == y and z == w then
			attest.equal(a, _ as 2 | 4)
			attest.equal(b, _ as 3 | 4 | 5 | 6)
			attest.equal(c, _ as 4 | 5 | 6 | 7 | 8)
		end
	]])
end)

test("x / y and a local made by adding 1 to it follow x", function()
	analyze([[
		local x: 2 | 4
		local y: 1 | 2
		local a = x / y
		local b = a + 1

		if x == 2 then
			-- a = x / y with x=2, y=1|2 gives 1|2
			attest.equal(a, _ as 1 | 2)
			-- b = a + 1 with a=1|2 gives 2|3
			attest.equal(b, _ as 2 | 3)
		end
	]])
end)

test("z = x + y is only the sum of values that are not equal when x ~= y", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		if x ~= y then
			-- z = x + y with x~=y: only (1+2) and (2+1) = 3
			attest.equal(z, 3)
		end
	]])
end)

test("z = x + y follows x in each of several do blocks in the if", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		if x == 1 then
			do
				attest.equal(z, _ as 2 | 3)
				do
					attest.equal(z, _ as 2 | 3)
				end
			end
		end
	]])
end)

test("a chain of locals made from parameters follows x", function()
	analyze([[
		local function test(x: 1 | 2, y: 1 | 2)
			local a = x + y
			local b = a * 2
			local c = b + 1

			if x == 1 then
				-- a = x + y with x=1, y=1|2 gives 2|3
				attest.equal(a, _ as 2 | 3)
				-- b = a * 2 with a=2|3 gives 4|6
				attest.equal(b, _ as 4 | 6)
				-- c = b + 1 with b=4|6 gives 5|7
				attest.equal(c, _ as 5 | 7)
			end
		end

		test(1, 2)
		test(2, 1)
	]])
end)

test("the sum of x + y and z + w follows x == y and z == w", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z: 1 | 2
		local w: 1 | 2
		local sum1 = x + y
		local sum2 = z + w
		local total = sum1 + sum2

		if x == y and z == w then
			attest.equal(sum1, _ as 2 | 4)
			attest.equal(sum2, _ as 2 | 4)
			attest.equal(total, _ as 4 | 6 | 8)
		end
	]])
end)

test("z = x + 10 is what x is on either side of an or", function()
	analyze([[
		local x: 1 | 2
		local z = x + 10

		if x == 1 or x == 2 then
			-- Both branches narrow x, so z should reflect both
			attest.equal(z, _ as 11 | 12)
		end
	]])
end)

test("sum = a + b leaves out the pair that neither side of an or on a and b allows", function()
	analyze([[
		local a: 10 | 20
		local b: 1 | 2
		local sum = a + b

		if a == 10 or b == 2 then
			-- a is 10, or a is 20 and b is 2
			attest.equal(sum, _ as 11 | 12 | 22)
		end
	]])
end)

-- TODO: might be a duplicate of "z = x + y of parameters follows x after an if on x that returns"
test("z = x + y follows x after an if on x that returns nothing", function()
	analyze([[
		local function test()
			local x: 1 | 2
			local y: 1 | 2
			local z = x + y

			if x == 1 then return end

			-- x is 2, so z = 2 + (1|2) = 3 | 4
			attest.equal(z, _ as 3 | 4)
		end
	]])
end)

test("z = x + y of three values follows the two that are left of x after an if that returns", function()
	analyze([[
		local function test()
			local x: 1 | 2 | 3
			local y: 10 | 20
			local z = x + y

			if x == 1 then return end

			-- x is 2 | 3, so z = (2|3) + (10|20) = 12 | 13 | 22 | 23
			attest.equal(z, _ as 12 | 13 | 22 | 23)
		end
	]])
end)

test("z = x - y follows x after an if on x that returns", function()
	analyze([[
		local function test()
			local x: 1 | 2 | 3
			local y: 1 | 2
			local z = x - y

			if x == 1 then return end

			-- x is 2 | 3, so z = (2|3) - (1|2) = 0 | 1 | 2
			attest.equal(z, _ as 0 | 1 | 2)
		end
	]])
end)

test("z = x * y follows x after an if on x that returns", function()
	analyze([[
		local function test()
			local x: 1 | 2
			local y: 1 | 2
			local z = x * y

			if x == 1 then return end

			-- x is 2, so z = 2 * (1|2) = 2 | 4
			attest.equal(z, _ as 2 | 4)
		end
	]])
end)

test("a function that returns an outer z = x + y on both sides of an if on x gives every sum", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		local function foo()
			if x == 1 then return z end
			-- x is 2 in this branch, so z = 2 + (1|2) = 3 | 4
			return z
		end

		local result = foo()
		attest.equal(result, _ as 2 | 3 | 4)
	]])
end)

test("a function that returns an outer z = x + y after an if on x that returns gives the sums of what is left of x", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		local function foo()
			if x == 1 then return end
			-- x is 2, so z = 2 + (1|2) = 3 | 4
			return z
		end

		local result = foo()
		attest.equal(result, _ as 3 | 4 | nil)
	]])
end)

test("a function that returns an outer z = x + y after two ifs on x that return gives the sums of the last value", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2
		local z = x + y

		local function foo()
			if x == 1 then return end
			if x == 2 then return end
			-- x is 3, so z = 3 + (1|2) = 4 | 5
			return z
		end

		local result = foo()
		attest.equal(result, _ as 4 | 5 | nil)
	]])
end)

test("a function that returns an outer z = x - y after an if on x that returns gives what is left", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x - y

		local function foo()
			if x == 1 then return end
			-- x is 2, so z = 2 - (1|2) = 0 | 1
			return z
		end

		local result = foo()
		attest.equal(result, _ as 0 | 1 | nil)
	]])
end)

test("a function that returns an outer z = x * y after an if on x that returns gives what is left", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x * y

		local function foo()
			if x == 1 then return end
			-- x is 2, so z = 2 * (1|2) = 2 | 4
			return z
		end

		local result = foo()
		attest.equal(result, _ as 2 | 4 | nil)
	]])
end)

test("z = x + y follows x in a while loop on x >= 0", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2 | 3
		local z = x + y

		while x >= 0 do
			if x == 1 then
				attest.equal(z, _ as 2 | 3 | 4)
			end
			break
		end
	]])
end)

test("z = x + y follows x in a repeat loop until x >= 0", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2 | 3
		local z = x + y

		repeat
			if x == 1 then
				attest.equal(z, _ as 2 | 3 | 4)
			end
		until x >= 0
	]])
end)

test("z = x + y of two ranges follows x == 5", function()
	analyze([[
		local x: 0 .. 10
		local y: 0 .. 10
		local z = x + y

		if x == 5 then
			attest.equal(z, _ as 5 .. 15)
		end
	]])
end)

test("z = x + y of two ranges follows x >= 3", function()
	analyze([[
		local x: 0 .. 10
		local y: 0 .. 10
		local z = x + y

		if x >= 3 then
			attest.equal(z, _ as 3 .. 20)
		end
	]])
end)

test("z = x - y of two ranges follows x == 5", function()
	analyze([[
		local x: 0 .. 10
		local y: 0 .. 10
		local z = x - y

		if x == 5 then
			attest.equal(z, _ as -5 .. 5)
		end
	]])
end)

test("z = x * y of two ranges follows x == 2", function()
	analyze([[
		local x: 1 .. 5
		local y: 1 .. 5
		local z = x * y

		if x == 2 then
			attest.equal(z, _ as 2 .. 10)
		end
	]])
end)

test("z = x + y of literals and a range follows x == 2", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 0 .. 10
		local z = x + y

		if x == 2 then
			attest.equal(z, _ as 2 .. 12)
		end
	]])
end)

test("z = x + y of two ranges follows x == 5 in a while loop", function()
	analyze([[
			local x: 0 .. 10
			local y: 0 .. 10
			local z = x + y

		while x < 20 do
				if x == 5 then
					attest.equal(z, _ as 5 .. 15)
				end
				break
			end
	]])
end)

test("z = x + y of any number and a range follows x == 5", function()
	analyze([[
		local x: number
		local y: 0 .. 10
		local z = x + y

		if x == 5 then
			attest.equal(z, _ as 5 .. 15)
		end
	]])
end)

test("z = x + y of any number and a range follows x >= 0", function()
	analyze([[
		local x: number
		local y: 1 .. 10
		local z = x + y

		if x >= 0 then
			attest.equal(z, _ as 1 .. math.huge)
		end
	]])
end)

test("z = x + y of any two numbers follows x >= 0 and y >= 0 in nested ifs", function()
	analyze([[
		local x: number
		local y: number
		local z = x + y

		if x >= 0 then
			if y >= 0 then
				attest.equal(z, _ as 0 .. math.huge)
			end
		end
	]])
end)

test("a quotient can be assigned to a field of any", function()
	analyze([[
		-- assigning a narrowable arithmetic result to a field of an untyped table should not crash
		local A = 2147483648
		local B = 64
		local C = A / B
		local t = _ as any
		t.X = C

		local function f(a)
			if a > 0 then end
		end
	]])
end)

test("assigning a quotient to a field of a table that can be nil is an error", function()
	analyze(
		[[
	    local A = 2147483648
	    local B = 64
	    local C = A / B
	    local t = _ as {X = number} | nil
	    t.X = C

	    local function f(a)
	        if a > 0 then end
	    end
	]],
		"{cannot_index} nil with \"X\""
	)
end)
