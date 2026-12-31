test("debug.setfenv gives a function globals of its own, which debug.getfenv gives back", function()
	analyze[[
		local func = function()
			attest.equal(foo, 1337)
		end

		debug.setfenv(func, {
			foo = 1337
		})

		func()

		attest.equal(debug.getfenv(func).foo, 1337)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("the argument of getfenv is a function or a stack level", function()
	analyze[[
		local func = function() end
		local env = getfenv(1)
		local env2 = getfenv(func)
		setfenv(func, getfenv(1))
	]]
end)
