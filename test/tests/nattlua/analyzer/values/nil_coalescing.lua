test("nil ?? 42 is 42", function()
	analyze[[
		local x = nil ?? 42
		attest.equal(x, 42)
	]]
end)

test("false is not nil, so false ?? 42 is false", function()
	analyze[[
		local x = false ?? 42
		attest.equal(x, false)
	]]
end)

test("0 is not nil, so 0 ?? 42 is 0", function()
	analyze[[
		local x = 0 ?? 42
		attest.equal(x, 0)
	]]
end)

test("an empty string is not nil, so ?? gives the empty string", function()
	analyze[[
		local x = "" ?? 42
		attest.equal(x, "")
	]]
end)

test("true is not nil, so true ?? 42 is true", function()
	analyze[[
		local x = true ?? 42
		attest.equal(x, true)
	]]
end)

test("a ?? 10 of a number that can be nil is the number or 10", function()
	analyze[[
		local a: nil | number
		local b = a ?? 10
		attest.equal(b, _ as 10 | number)
	]]
end)

test("a ?? 10 of a number that can not be nil is the number", function()
	analyze[[
		local a: number
		local b = a ?? 10
		attest.equal(b, a)
	]]
end)

test("a ?? b ?? 42 is 42 when both a and b are nil", function()
	analyze[[
		local a = nil
		local b = nil
		local c = a ?? b ?? 42
		attest.equal(c, 42)
	]]
end)

test("?? between two calls gives what the second returns when the first returns nil", function()
	analyze[[
		local function getNil() return nil end
		local function getVal() return 42 end
		-- When left is certainly nil, result is right side
		attest.equal(getNil() ?? getVal(), 42)
	]]
end)

test("what a ?? 10 gives is not nil inside of an if on it", function()
	analyze[[
		local a: nil | number
		local b = a ?? 10

		attest.expect_diagnostic("warning", "if condition is always true")
		if b then
			-- b should be narrowed to number here
			attest.equal(b, _ as 10 | number)
		end
	]]
end)

test("a ?? b can only be nil when b can", function()
	analyze[[
		local a: nil | 1
		local b: nil | 2
		attest.equal(a ?? b, _ as 1 | 2 | nil)
		attest.equal(a ?? b ?? 3, _ as 1 | 2 | 3)

		local c: false | nil | 1
		attest.equal(c ?? 2, _ as 1 | 2 | false)
	]]
end)
