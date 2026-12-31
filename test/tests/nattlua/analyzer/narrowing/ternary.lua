test("a condition that is true gives the middle", function()
	analyze[[
		local x = true ? 1 : 'hello'
		attest.equal(x, 1)
	]]
end)

test("a condition that is false gives the right side", function()
	analyze[[
		local x = false ? 1 : 'hello'
		attest.equal(x, "hello")
	]]
end)

-- TODO: might be a duplicate of "a condition that is true gives the middle"
test("a condition that is true gives the middle when both sides are numbers", function()
	analyze[[
		local x = true ? 1 : 2
		attest.equal(x, 1)
	]]
end)

test("a condition that is true gives the middle also when the middle is false", function()
	analyze[[
		local x = true ? false : 42
		attest.equal(x, false)
	]]
end)

test("a condition that is true gives the middle also when the middle is nil", function()
	analyze[[
		local x = true ? nil : 42
		attest.equal(x, nil)
	]]
end)

test("a condition that is true gives the middle also when the middle is 0", function()
	analyze[[
		local x = true ? 0 : 42
		attest.equal(x, 0)
	]]
end)

test("a nested ternary is right associative, so the first condition that is true gives its middle", function()
	analyze[[
		local a, b, c, d, e = true, 'B', false, 'D', 'E'
		local x = a ? b : c ? d : e
		attest.equal(x, 'B')
	]]
end)

test("a nested ternary gives the last value when all conditions are false", function()
	analyze[[
		local a, b, c, d, e = false, 'B', false, 'D', 'E'
		local x = a ? b : c ? d : e
		attest.equal(x, 'E')
	]]
end)

test("a condition that is not known gives either side", function()
	analyze[[
		local flag: boolean
		local x = flag ? 1 : 2
		attest.equal(x, _ as 1 | 2)
	]]
end)

test("a field that only one table of a union has can be nil in the middle", function()
	analyze[[
		local t: {a = 1} | {b = 2}
		local x = true ? t.a : t.b
		attest.equal(x, _ as 1 | nil)
	]]
end)

-- a method call is not allowed in the middle, the : is the one of the ternary
test("a call after the : is the right side of the ternary and not a method call on the middle", function()
	analyze[[
		local function format(...) return 1 end
		local k = 0
		local x = true ? "NULL" : format("a", k)
		attest.equal(x, "NULL")
	]]
end)

-- the middle of a ternary is not the middle in parenthesis, a table or a function
test("a ternary in parenthesis can be the middle of another ternary", function()
	analyze[[
		local a, b = true, false
		local t = {Text = a ? (b ? "U" : "M") : (a ? "M" : "A")}
		attest.equal(t.Text, "M")
	]]
end)
