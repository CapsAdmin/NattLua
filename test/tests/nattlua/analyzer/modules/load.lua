test("load of a string literal analyzes the code in it and gives what it returns", function()
	analyze[[
		attest.equal(assert(load("attest.equal(1, 1) return 2"))(), 2)
	]]
end)

test("load of a string that is put together from a string and a number gives what the code returns", function()
	analyze[[
		attest.equal(assert(load("return " .. 2))(), 2)
	]]
end)

test("a file that calls what it loads with loadfile returns the exact sum of what they give", function()
	equal(
		8,
		assert(require("nattlua").File("test/tests/nattlua/analyzer/file_importing/test/main.nlua")):Analyze().AnalyzedResult:GetFirstValue():GetData()
	)
end)

--[=[
	run([[
    -- ERROR1
    loadfile("test/tests/nattlua/analyzer/file_importing/deep_error/main.nlua")()
]], function(err)
		for i = 1, 4 do
			assert(err:find("ERROR" .. i, nil, true), "cannot find stack trace " .. i)
		end
	end)
]=]
-- TODO: looks off, the test that is commented out above it, for the errors of files that load each other, has no reason to be disabled
test("loadfile of a file whose modules change the tables of each other gives the exact number it returns", function()
	analyze([[
		attest.equal(loadfile("test/tests/nattlua/analyzer/file_importing/complex/main.nlua")(1), 14)
	]])
end)
