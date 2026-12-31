test("a string that matches a pattern fits the type of that pattern", function()
	analyze[[
		local a: $"FOO_.-" = "FOO_BAR"
	]]
end)

test("a string that does not match a pattern does not fit the type of that pattern", function()
	analyze([[
		local a: $"FOO_.-" = "lol"
	]], "cannot find .- in pattern")
end)

test("long strings of any level are the same string as a quoted one", function()
	analyze[===[
		local foo = [[foo]]
		local bar = [=[foo]=]
		local faz = [==[foo]==]

		attest.equal(foo, "foo")
		attest.equal(bar, "foo")
		attest.equal(faz, "foo")
	]===]
end)

test("an escaped backslash in a string is one character", function()
	analyze[[
		attest.equal(#"a\\b", 3)
		attest.equal("a\\nb", "a" .. "\\" .. "nb")
		attest.equal("\\\\", "\92\92")
	]]
end)

test("hex, decimal and unicode escapes are the characters they stand for", function()
	analyze[[
		attest.equal("\x41\x41\065", "AAA")
		attest.equal("\065\065\x41", "AAA")
		attest.equal("\032\032\x41", "  A")
		attest.equal("\32\32\65", "  A")
		attest.equal("\u{01F698}", "🚘")
		attest.equal("\xFF", "\xfF")
	]]
end)

test("a string that is not literal can not be given to a parameter that is declared as a pattern", function()
	analyze(
		[[
	    local function foo(s: $".*")
	        return s
	    end

	    foo(_ as string)    
	]],
		"string must be a string literal"
	)
end)
