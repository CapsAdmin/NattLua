test("assert of a comparison that is true with a message is not an error", function()
	analyze[[
		assert(1 == 1, "lol")
	]]
end)

test("an optional literal is not nil after an if not on it that asserts false", function()
	analyze[[
		local a: 1 | nil

		if not a then
			assert(false)
		end

		attest.equal(a, 1)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("an assert of a literal that can be nil is not reported", function()
	analyze[[
		local a = assert(_ as 1 | nil)
		--attest.equal(a, 1)
	]]
end)

test("assert of false without a message is an error that says assertion failed, and what is after it is not run", function()
	analyze[[
		attest.expect_diagnostic("error", "assertion failed!")
		local a = assert(false)
		error("NEVER")
	]]
end)

test("assert of false is an error with the message it is given, and what is after it is not run", function()
	analyze[[
		attest.expect_diagnostic("error", "hello")
		local a, b, c = assert(false, "hello", 3)
		error("NEVER")
	]]
end)

test("assert(false) that says that the code is not reached is not a warning, another value that is always false is", function()
	equal(#diagnose[[
		local a: 1 | nil
		if not a then assert(false) end
	]], 0)
	local diagnostics = diagnose[[
		local a: 1 | nil
		local b = nil
		if not a then assert(b) end
	]]
	equal(#diagnostics, 1)
	equal(diagnostics[1].msg, "redundant assertion")
end)
