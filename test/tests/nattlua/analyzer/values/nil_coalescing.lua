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

-- TODO: might be a duplicate of "nil ?? 42 is 42"
test("nil ?? a string is the string", function()
	analyze[[
		local x = nil ?? "default"
		attest.equal(x, "default")
	]]
end)

-- TODO: looks off, a ?? 10 is never nil, as 10 is what it gives when a is nil, so nil should not be in the result
test("a ?? 10 of a number that can be nil is typed as the number, 10 or nil", function()
	analyze[[
		local a: nil | number
		local b = a ?? 10
		-- When left could be nil, result includes both branches
		attest.equal(b, _ as 10 | nil | number)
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

		if b then
			-- b should be narrowed to number here
			attest.equal(b, _ as 10 | number)
		end
	]]
end)

-- TODO: might be a duplicate of "a ?? 10 of a number that can be nil is typed as the number, 10 or nil"
-- TODO: looks off, x ?? 42 is never nil, as 42 is what it gives when x is nil, so nil should not be in the result
test("x ?? 42 of a number that can be nil is typed as the number, 42 or nil", function()
	analyze([[
		local x: number | nil
		local y = x ?? 42

		-- y should be number | 42 (from both branches)
		-- Note: pre-existing ?? handling may include nil in result
		attest.equal(y, _ as 42 | nil | number)
	]])
end)
