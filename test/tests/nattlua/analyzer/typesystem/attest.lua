-- TODO: looks off, the expected error is only "lol", which is also in the line of code that every error message shows, so any other error there matches it too
test("attest.truthy of a false condition is an error with the message it is given", function()
	analyze([[
		attest.truthy(1 == 2, "lol")
	]], "lol")
end)

test("attest.pcall of a function with an attest that fails gives false and a string", function()
	analyze[[
		local ok, err = attest.pcall(function()
			attest.equal(1, 2)
			return 1
		end)

		attest.equal(ok, false)
		attest.superset_of(_ as string, err)
	]]
end)

test("attest.pcall of a function without errors gives true and what it returns", function()
	analyze[[
		local ok, val = attest.pcall(function() return 1 end)

		attest.equal(ok, true)
		attest.equal(val, 1)
	]]
end)

test("the condition that is expected is the one of the statement after it", function()
	local ok, err = pcall(
		analyze,
		[[
		if 1 then end
		attest.expect_diagnostic("warning", "if condition is always true")
		if math.random() > 0.5 then end
	]]
	)
	equal(ok, false)
	assert(err:find("expected to find diagnostic", nil, true), err)
end)

test("the warnings of a statement can be expected in any order", function()
	analyze[[
		local yes, no = true, false
		attest.expect_diagnostic("warning", "if condition is always false")
		attest.expect_diagnostic("warning", "else part of if condition is always true")
		if no then else end
		attest.expect_diagnostic("warning", "if condition is always true")
		if yes then end
	]]
end)

test("a diagnostic that is not expected fails the test", function()
	local function fails(code, msg)
		local ok, err = pcall(analyze, code)
		equal(ok, false)
		assert(err:find(msg, nil, true), err)
	end

	fails("if true then end", "warning on line 1: if condition is always true")
	fails([[
		attest.expect_diagnostic("warning", "if condition is always true")
		if true then end
		if false then end
	]], "warning on line 3: if condition is always false")
end)
