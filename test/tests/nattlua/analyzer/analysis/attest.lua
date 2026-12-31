test("attest.equal of two different numbers is an error that says both", function()
	analyze("attest.equal(1, 2)", "expected.-2 got 1")
end)

test("attest.equal of a union and one of its members is an error", function()
	analyze("attest.equal(nil as 1|2, 1)", "expected.-1")
end)

test("attest.equal of two different types in the typesystem is an error that says both", function()
	analyze("attest.equal<|string, number|>", "expected number got string")
end)

test("an analyzer statement that calls error is reported with the source of the statement", function()
	analyze([[
		local a
		local b
		§error("LOL")
		local c
	]], [[§error%("LOL"%)]])
end)

test("print is the program's own and prints nothing while analyzing, attest.print prints what a value is there", function()
	local written = {}
	local write = io.write
	io.write = function(...)
		for _, v in ipairs({...}) do
			table.insert(written, tostring(v))
		end
	end
	local ok, err = pcall(
		analyze,
		[[
		local t = {} as {f = nil | number}
		print(t.f)

		if t.f then attest.print(t.f) end
	]]
	)
	io.write = write
	assert(ok, err)
	local out = table.concat(written)
	assert(out:find("number", 1, true), out)
	assert(not out:find("nil", 1, true), out)
end)

test("attest.print_runtime makes print and io.write of the program print while analyzing, in that analysis only", function()
	local written = {}
	local write = io.write
	io.write = function(...)
		for _, v in ipairs({...}) do
			table.insert(written, tostring(v))
		end
	end
	local ok, err = pcall(function()
		analyze[[
			attest.print_runtime<|true|>
			print("from print")
			io.write("from io.write")
		]]
		analyze[[
			print("not printed")
		]]
	end)
	io.write = write
	assert(ok, err)
	local out = table.concat(written)
	assert(out:find("from print", 1, true), out)
	assert(out:find("from io.write", 1, true), out)
	assert(not out:find("not printed", 1, true), out)
end)

test("what was expected is not reported again when the same code reports it twice", function()
	analyze[[
		local t = {}
		attest.expect_diagnostic<|"error", "{cannot_be_called}"|>
		t:Missing()
	]]
end)
