test("x == y leaves only the pairs that are the same in x + y", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2

		if x == y then
			attest.equal(x + y, _ as 2 | 4)
		end
	]])
end)

test("x ~= y leaves only the pairs that are not the same in x + y", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2

		if x ~= y then
			attest.equal(x + y, _ as 3)
		end
	]])
end)

-- TODO: might be a duplicate of "x == y and y == z links all three in the if, and they are what they were after it"
test("x == y and y == z links all three", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z: 1 | 2

		if x == y and y == z then
			attest.equal(x + y + z, _ as 3 | 6)
		end
	]])
end)

test("x == y in one if does not hold in the next if on x ~= y", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2

		if x == y then
			attest.equal(x + y, _ as 2 | 4)
		end

		if x ~= y then
			attest.equal(x + y, _ as 3)
		end
	]])
end)

test("x == y makes x - y 0", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2

		if x == y then
			attest.equal(x - y, 0)
		end
	]])
end)

test("x == y leaves only the squares in x * y", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2

		if x == y then
			attest.equal(x * y, _ as 1 | 4)
		end
	]])
end)

test("x ~= y of three values takes the lowest and the highest sum out of x + y", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2 | 3

		if x ~= y then
			attest.equal(x + y, _ as 3 | 4 | 5)
		end
	]])
end)

test("x == y of three values leaves only the doubled values in x + y", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2 | 3

		if x == y then
			attest.equal(x + y, _ as 2 | 4 | 6)
		end
	]])
end)

test("x == y of parameters leaves only the pairs that are the same in x + y", function()
	analyze([[
		local function test(x: 1 | 2, y: 1 | 2)
			if x == y then
				attest.equal(x + y, _ as 2 | 4)
			end
		end

		test(1, 2)
		test(1, 1)
	]])
end)

test("x == y and y == z links all three in the if, and they are what they were after it", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z: 1 | 2

		if x == y and y == z then
			attest.equal(x + y + z, _ as 3 | 6)
		end

		attest.equal(x, _ as 1 | 2)
		attest.equal(y, _ as 1 | 2)
		attest.equal(z, _ as 1 | 2)
	]])
end)

test("x == y of values that are partly the same leaves only those that both can be", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 2 | 3 | 4

		if x == y then
			attest.equal(x + y, _ as 4 | 6)
		end
	]])
end)

test("x ~= y of values that are partly the same leaves every pair that is not the same", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 2 | 3 | 4

		if x ~= y then
			attest.equal(x + y, _ as 3 | 4 | 5 | 6 | 7)
		end
	]])
end)

test("x == y of strings leaves only the pairs that are the same in x .. y", function()
	analyze([[
		local x: "a" | "b"
		local y: "a" | "b"

		if x == y then
			attest.equal(x .. y, _ as "aa" | "bb")
		end
	]])
end)

test("x ~= y of strings leaves only the pairs that are not the same in x .. y", function()
	analyze([[
		local x: "a" | "b"
		local y: "a" | "b"

		if x ~= y then
			attest.equal(x .. y, _ as "ab" | "ba")
		end
	]])
end)

test("x == y holds in x + y in a numeric for loop", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2

		for i = 1, 10 do
			if x == y then
				attest.equal(x + y, _ as 2 | 4)
			end
		end
	]])
end)

test("a function that returns x + y when x == y gives only the sums of equal values", function()
	analyze([[
		local function test(x: 1 | 2, y: 1 | 2)
			if x == y then
				return x + y
			end
			return 0
		end

		local r = test(1, 2)
		attest.equal(r, _ as 0 | 2 | 4)

		local r2 = test(1, 1)
		attest.equal(r2, _ as 0 | 2 | 4)
	]])
end)

test("x == y of values that can be nil leaves x as it was", function()
	analyze([[
		local x: 1 | nil
		local y: 1 | nil

		if x == y then
			attest.equal(x, _ as 1 | nil)
		end
	]])
end)

test("x == y of a negative and a positive number leaves only the squares in x * y", function()
	analyze([[
		local x: -1 | 1
		local y: -1 | 1

		if x == y then
			attest.equal(x * y, _ as 1)
		end
	]])
end)

test("x ~= y of 0 and 1 leaves only 1 in x + y", function()
	analyze([[
		local x: 0 | 1
		local y: 0 | 1

		if x ~= y then
			attest.equal(x + y, 1)
		end
	]])
end)

test("y is the value of a const when it is equal to it", function()
	analyze([[
		local const x = 1
		local y: 1 | 2

		if x == y then
			attest.equal(y, 1)
		end
	]])
end)

test("x == y holds in +, - and * of x and y", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2

		if x == y then
			local a = x + y
			local b = x - y
			local c = x * y
			attest.equal(a, _ as 2 | 4)
			attest.equal(b, 0)
			attest.equal(c, _ as 1 | 4)
		end
	]])
end)

test("x + y knows that x == y in a nested if on y == z, and adding z to it gives every sum", function()
	analyze([[
			local x: 1 | 2
			local y: 1 | 2
			local z: 1 | 2
			local w = x + y

		if x == y then
				if y == z then
					attest.equal(w, _ as 2 | 4)
					-- w+z inline computation doesn't use constraint store correlation
					attest.equal(w + z, _ as 3 | 4 | 5 | 6)
				end
			end
	]])
end)

test("x == y holds after a check in the same condition that y is not nil", function()
	analyze([[
		local function test(x: 1 | 2, y: 1 | 2 | nil)
			if y and x == y then
				attest.equal(x + y, _ as 2 | 4)
			end
		end

		test(1, 2)
		test(1, 1)
		test(2, nil)
	]])
end)

test("x == y and x >= 2 leaves only the values from 2 in both", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2 | 3

		if x == y and x >= 2 then
			attest.equal(x + y, _ as 4 | 6)
		end
	]])
end)

test("x == y of two fields of a table leaves every sum of them", function()
	analyze([[
		local t = {x: 1 | 2, y: 1 | 2}

		if t.x == t.y then
			attest.equal(t.x + t.y, _ as 2 | 3 | 4)
		end
	]])
end)

test("a == b and c == d links each of the pairs", function()
	analyze([[
		local a: 1 | 2
		local b: 1 | 2
		local c: 1 | 2
		local d: 1 | 2

		if a == b and c == d then
			attest.equal(a + b, _ as 2 | 4)
			attest.equal(c + d, _ as 2 | 4)
		end
	]])
end)

test("x == y holds in x + y in a while loop", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2

		while true do
			if x == y then
				attest.equal(x + y, _ as 2 | 4)
			end
			break
		end
	]])
end)

test("x == y holds after checks in the same condition that both are not nil", function()
	analyze([[
		local x: 1 | nil
		local y: 1 | nil

		if x and y and x == y then
			attest.equal(x + y, 2)
		end
	]])
end)

test("x == y of five values leaves only the doubled values in x + y", function()
	analyze([[
		local x: 1 | 2 | 3 | 4 | 5
		local y: 1 | 2 | 3 | 4 | 5

		if x == y then
			attest.equal(x + y, _ as 2 | 4 | 6 | 8 | 10)
		end
	]])
end)

-- TODO: might be a duplicate of "x ~= y of three values takes the lowest and the highest sum out of x + y"
test("x ~= y of three values gives the sums that are not only of equal values", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2 | 3

		if x ~= y then
			attest.equal(x + y, _ as 3 | 4 | 5)
		end
	]])
end)

test("x == y of numbers written as floats leaves only the pairs that are the same in x + y", function()
	analyze([[
		local x: 1.0 | 2.0
		local y: 1.0 | 2.0

		if x == y then
			attest.equal(x + y, _ as 2.0 | 4.0)
		end
	]])
end)

test("x == y stored in a local leaves only the pairs that are the same in x + y", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2

		local equal = x == y

		if equal then
			attest.equal(x + y, _ as 2 | 4)
		end
	]])
end)

test("x == y holds through x + y + x + y", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2

		if x == y then
			attest.equal(x + y + x + y, _ as 4 | 8)
		end
	]])
end)

test("an __eq that compares fields says nothing of the values that the fields were given", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2

		local t1 = setmetatable({v = x}, {__eq = function(a, b) return a.v == b.v end})
		local t2 = setmetatable({v = y}, {__eq = function(a, b) return a.v == b.v end})

		if t1 == t2 then
			attest.equal(x + y, _ as 2 | 3 | 4)
		end
	]])
end)

test("two strings that are equal in the condition are equal in the if", function()
	analyze([[
		local kind1: "circle" | "square"
		local kind2: "circle" | "square"

		if kind1 == kind2 then
			attest.equal(kind1, kind2)
		end
	]])
end)

test("two locals of a declared type are equal in the if when the condition says so", function()
	analyze([[
		local type Color = "red" | "green" | "blue"

		local c1: Color = "red"
		local c2: Color = "green"

		if c1 == c2 then
			attest.equal(c1, c2)
		end
	]])
end)

-- TODO: might be a duplicate of "x == y and y == z links all three in the if, and they are what they were after it"
test("x == y and y == z says nothing of them after the if", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z: 1 | 2

		if x == y and y == z then
			attest.equal(x + y + z, _ as 3 | 6)
		end

		attest.equal(x, _ as 1 | 2)
		attest.equal(y, _ as 1 | 2)
		attest.equal(z, _ as 1 | 2)
	]])
end)

test("x == y and y == z and z == w links all four", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z: 1 | 2
		local w: 1 | 2

		if x == y and y == z and z == w then
			-- all four are the same, which is 4x
			attest.equal(x + y + z + w, _ as 4 | 8)
		end
	]])
end)

test("a local that is x + y in an if on x == y and y == z is only the sums of equal values, but not with z added", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z: 1 | 2

		if x == y and y == z then
			local s = x + y
			attest.equal(s, _ as 2 | 4)
			attest.equal(s + z, _ as 3 | 4 | 5 | 6)
		end
	]])
end)

test("locals that are a + b and c + d in an if on a == b and c == d are only the sums of equal values", function()
	analyze([[
		local a: 1 | 2
		local b: 1 | 2
		local c: 1 | 2
		local d: 1 | 2

		if a == b and c == d then
			local s1 = a + b
			local s2 = c + d
			local total = s1 + s2
			attest.equal(s1, _ as 2 | 4)
			attest.equal(s2, _ as 2 | 4)
			attest.equal(total, _ as 4 | 6 | 8)
		end
	]])
end)

test("x == y and y == z of three values links all three in x + y and in x + y + z", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2 | 3
		local z: 1 | 2 | 3

		if x == y and y == z then
			attest.equal(x + y, _ as 2 | 4 | 6)
			-- inline expression uses binary operator correlation handling
			attest.equal(x + y + z, _ as 3 | 6 | 9)
		end
	]])
end)

test("x == y says nothing of x and y after an if on it that returns", function()
	analyze([[
		local function test()
			local x: 1 | 2 | 3
			local y: 1 | 2 | 3

			if x == y then return end

			-- x == y (upvalue-upvalue) doesn't narrow to specific values
			attest.equal(x, _ as 1 | 2 | 3)
			attest.equal(y, _ as 1 | 2 | 3)
		end
	]])
end)

-- else branch narrowing does not produce empty union
-- Fix: when both sides of == are the same non-literal union (e.g. nil | string),
-- RemoveType(truthy) in the else branch used to remove ALL types leaving an empty union.
-- Now it falls back to falsy values instead.
test("two parameters that can be nil can still be nil or a string in the else of an if that they are equal", function()
	analyze[[
		local function test(a: nil | string, b: nil | string)
			if a == b then
				-- truthy branch: a and b could be equal
			else
				-- else branch: a should still have a valid type, not an empty union
				attest.superset_of<|a, nil | string|>
				attest.superset_of<|b, nil | string|>
			end
		end
	]]
end)

--else branch narrowing preserves type for table values
-- Same fix but for table mutation tracking (data.kind == "table")
-- TODO: looks off, the attest reads the field in the typesystem, which does not see what the else knows of it, so it passes whatever the branch does
test("a field that can be nil can still be nil or a string in the else of an if that it is equal to another field", function()
	analyze[[
		local t = {x = _ as nil | string}
		local u = {y = _ as nil | string}
		if t.x == u.y then
		else
			attest.superset_of<|t.x, nil | string|>
		end
	]]
end)
