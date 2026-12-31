test("a number can not be called", function()
	analyze([[local a = 1 a()]], "1 {cannot_be_called}")
end)

test("a number can not be indexed", function()
	analyze([[local a = 1; a = a.lol]], "{cannot_index} 1 with \"lol\"")
end)

test("a number and a boolean can not be added", function()
	analyze([[local a = 1 + true]], "1 %+ .-true is not a valid binary operation")
end)

test("the prefix operator - on a variable gives the negative number", function()
	analyze([[
		local a = 1
		a = -a
		attest.equal(a, -1)
	]])
end)

-- TODO: might be a duplicate of "the prefix operator + can be on both sides of the operator +"
test("the prefix operator + on a literal gives the literal", function()
	analyze([[
		local a = +1
		attest.equal(a, 1)
	]])
end)

test("the prefix operator + can be on both sides of the operator +", function()
	analyze([[
		local a = +1 + +2
		attest.equal(a, 3)
	]])
end)

-- TODO: might be a duplicate of "x++ is x + 1 and not x + x"
test("1++ on a literal is 2", function()
	analyze([[
		local a = 1++
		attest.equal(a, 2)
	]])
end)

test("the prefix operator - on a call that returns a union gives the negative of each number", function()
	analyze[[
		local function f() return _ as 1 | 2 end
		attest.equal(-f(), _ as -1 | -2)
	]]
end)

test("not on a call that returns a number or nil is true or false", function()
	analyze[[
		local function f() return _ as 1 | nil end
		attest.equal(not f(), _ as boolean)
	]]
end)

test("the literals of two unions are combined with each other, but not when that is too many", function()
	analyze[[
		local letters: "a" | "b" | "c" | "d" | "e" | "f" | "g" | "h" | "i" | "j" | "k" | "l" | "m" | "n" | "o" | "p" | "q"
		local pair = letters .. letters
		attest.equal(pair .. letters, _ as string)
		local digit: 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9
		attest.equal(digit + digit, _ as 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 | 13 | 14 | 15 | 16 | 17 | 18)
	]]
end)

test("x++ is x + 1 and not x + x", function()
	analyze[[
		local x = 3
		attest.equal(x++, 4)
	]]
end)

-- TODO: looks off, 2 * 2 and 2 + 2 are both 4, so it can not tell which operator was used
test("x *= 2 assigns the product to a variable", function()
	analyze[[
		local x = 2
		x *= 2
		attest.equal(x, 4)
	]]
end)

test("t.field += 5 assigns the sum to a field", function()
	analyze[[
		local t = {field = 10}
		t.field += 5
		attest.equal(t.field, 15)
	]]
end)

test("t.inner.value -= 25 assigns the difference to a field of a table in a table", function()
	analyze[[
		local t = {inner = {value = 100}}
		t.inner.value -= 25
		attest.equal(t.inner.value, 75)
	]]
end)

-- an operation that is not valid is reported at what is assigned
-- TODO: looks off, the comment says where the error is reported, but the position is not checked
test("a compound assignment to a local that is not a valid operation is reported", function()
	analyze("local a = 1 a += {}", "1 %+ { } is not a valid binary operation")
end)

test("a compound assignment to a global that is not a valid operation is reported", function()
	analyze("a = 1 a += {}", "1 %+ { } is not a valid binary operation")
end)

test("a compound assignment to an element of a list in a field that is not a valid operation is reported", function()
	analyze("local t = {a = {1}} local i = 1 t.a[i] += {}", "1 %+ { } is not a valid binary operation")
end)

-- TODO: looks off, the expected error is only two letters, which many other errors have in them too
test("a compound assignment calls the metamethod of its operator, and the error that it throws is reported", function()
	analyze([[
		local mt = {__add = function(a: any, b: any) error("no", 2) end}
		local a = setmetatable({}, mt)
		a += 1
	]], "no")
end)

test("- of two literals is their difference", function()
	analyze("attest.equal(1-1, 0)")
end)

test("+ of two literals is their sum", function()
	analyze("attest.equal(1+1, 2)")
end)

test("* of two literals is their product", function()
	analyze("attest.equal(2*3, 6)")
end)

test("^ of two literals is the power", function()
	analyze("attest.equal(2^3, 8)")
end)

test("% of a literal and itself is 0", function()
	analyze("attest.equal(3%3, 0)")
end)

test("* of a negative and a positive literal is negative", function()
	analyze("attest.equal(-1*2, -2)")
end)

test("/ of two literals can be a fraction", function()
	analyze("attest.equal(1/2, 0.5)")
end)

test("a pipe between two numbers in runtime code is a bitwise or", function()
	analyze("attest.equal(0b10 | 0b01, 0b11)")
end)

test("& between two numbers in runtime code is a bitwise and", function()
	analyze("attest.equal(0b10 & 0b10, 0b10)")
end)

--R"attest.equal(0b10 >> 1, 0b01)"
--R"attest.equal(0b01 << 1, 0b10)"
--R"attest.equal(~0b01, -2)"
test(".. of two literal strings is the literal of both", function()
	analyze("attest.equal('a'..'b', 'ab')")
end)

test(".. of three literal strings is the literal of all of them", function()
	analyze("attest.equal('a'..'b'..'c', 'abc')")
end)

test(".. of a literal number and an empty string is the number as a string", function()
	analyze("attest.equal(1 .. '', nil as '1')")
end)

test(".. of literal strings and numbers has the numbers as they are written", function()
	analyze("attest.equal('ab'..(1)..'cd'..(1.5), 'ab1cd1.5')")
end)
