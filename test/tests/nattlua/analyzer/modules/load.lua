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

test("an error in a file that is loaded by a file that is loaded is reported in that file", function()
	analyze(
		[[
		loadfile("test/tests/nattlua/analyzer/file_importing/deep_error/main.nlua")()
	]],
		"file_that_errors.nlua.+finally the error!"
	)
end)

test("an error in a file that is loaded by a file that is loaded says which files it went through", function()
	pending(
		[[
		loadfile("test/tests/nattlua/analyzer/file_importing/deep_error/main.nlua")()
	]],
		function(err)
			for _, name in ipairs({"main.nlua:3", "foo.lua:", "file_that_errors.nlua:19"}) do
				assert(err:find(name, nil, true), name)
			end
		end
	)
end)

test("loadfile of a file whose modules change the tables of each other gives the exact number it returns", function()
	analyze([[
		attest.equal(loadfile("test/tests/nattlua/analyzer/file_importing/complex/main.nlua")(1), 14)
	]])
end)
