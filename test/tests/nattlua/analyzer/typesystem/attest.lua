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
