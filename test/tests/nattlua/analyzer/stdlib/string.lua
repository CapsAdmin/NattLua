test("string.sub on a union of strings or with a union of positions gives every possible part", function()
	analyze[[
		local lol: "foo" | "bar"

		attest.equal(lol:sub(1,1), _ as "f" | "b")
		attest.equal(lol:sub(_ as 2 | 3), _ as "ar" | "o" | "oo" | "r")
	]]
end)

-- TODO: looks off, type_error is only reached when a string is wrong, so it also passes when the body of the loop is never run
test("a loop over gmatch of a literal string gives the literal parts", function()
	analyze[[
		for str in ("lol1\nlol2\nlol3\n"):gmatch("(.-)\n") do
			if str ~= "lol1" and str ~= "lol2" and str ~= "lol3" then
				type_error(str)
			end
		end
	]]
end)

test("string.gsub of literal strings gives the new string and the number of replacements", function()
	analyze[[
		local str, count = string.gsub("hello there!", "hello", "hi")
		attest.equal<|str, "hi there!"|>
		attest.equal<|count, 1|>
	]]
end)

test("string.gsub calls the function with each match, which can be added to a string outside of it", function()
	analyze[[
		local str = "";
		("hello world"):gsub(".", function(c: ref string)
			str = str .. c
		end)
		attest.equal(str, "hello world")
	]]
end)

test("lower on a ref string parameter gives the literal string in lower case", function()
	analyze[[
		local function test(a: ref string)
			return a:lower()
		end

		local str = test("Foo")
		attest.equal(str, "foo")
	]]
end)

-- TODO: looks off, each value can also be nil, string.byte gives nothing for positions that are outside of the string
test("string.byte with positions that are not known gives any number of bytes from 0 to 255", function()
	analyze[[
		local a,b,c,d =  string.byte(_ as string, _ as number, _ as number)

		attest.equal<|a, 0..255|>
		attest.equal<|b, 0..255|>
		attest.equal<|c, 0..255|>
		attest.equal<|d, 0..255|>
	]]
end)

test("string.byte of a literal string gives the bytes at the positions, and nil after them", function()
	analyze[[
		local a,b,c,d =  string.byte("foo", 1, 2)
		attest.equal(a, 102)
		attest.equal(b, 111)
		attest.equal(c, nil)
	]]
end)

-- TODO: looks off, a and b can also be nil, string.byte gives nothing for positions that are outside of the string
test("string.byte of any string with literal positions gives as many bytes as there are positions, and nil after them", function()
	analyze[[
		local a,b,c,d =  string.byte(_ as string, 1, 2)
		attest.equal(a, _ as 0..255)
		attest.equal(b, _ as 0..255)
		attest.equal(c, nil)
		attest.equal(d, nil)
	]]
end)

-- TODO: might be a duplicate of "string.gsub with a function without parameters that returns a literal gives a literal string"
test("string.gsub with a function that takes the match and returns a literal gives a literal string", function()
	analyze[[
		local x = ("foo"):gsub("foo", function(x)
			return "bar"
		end)
		attest.equal(x, "bar")
	]]
end)

test("string.gsub with a function without parameters that returns a literal gives a literal string", function()
	analyze[[
		local x = ("foo"):gsub("foo", function()
			return "bar"
		end)
		attest.equal(x, "bar")
	]]
end)

test("string.len and the method len give the length of a string literal", function()
	analyze[[
		local a = "1234"
		attest.equal(string.len(a), 4)
		attest.equal(a:len(), 4)
	]]
end)

test("gsub with a pattern and a table that are made while running replaces the escapes of a string literal", function()
	analyze[=[
		local fixed = {
			"a", "b", "f", "n", "r", "t", "v", "\\", "\"", "'",
		}
		local pattern = "\\[" .. table.concat(fixed, "\\") .. "]"

		local map_double_quote = {[ [[\"]] ] = [["]]}
		local map_single_quote = {[ [[\']] ] = [[']]}

		for _, v in ipairs(fixed) do
			map_double_quote["\\" .. v] = load("return \"\\" .. v .. "\"")()
			map_single_quote["\\" .. v] = load("return \"\\" .. v .. "\"")()
		end

		local function reverse_escape_string(str, quote)
			if quote == "\"" then
				str = str:gsub(pattern, map_double_quote)
			elseif quote == "'" then
				str = str:gsub(pattern, map_single_quote)
			end
			return str
		end

		attest.equal(reverse_escape_string("hello\\nworld", "\""), "hello\nworld")
	]=]
end)

test("what string.match gives can be nil, so it can not be concatenated without a check", function()
	analyze(
		[[
	local x = string.match(_ as string, "^[^ \t\r\n%]},]*", _ as number) .. "'"
	]],
		"nil .. \"'\" is not a valid binary operation"
	)
end)

test("gsub with a function that returns any string gives any string", function()
	analyze([[
		   local x = "hello world"
		x = x:gsub(" ", function(s)
			return "_" as string
		end)
		attest.equal(x, _ as string)
	]])
end)

test("gsub on a string literal with a function that returns a literal gives the replaced string", function()
	analyze([[
		   local x = "hello world"
		x = x:gsub(" ", function(s)
			return "_"
		end)
		attest.equal(x, "hello_world")
	]])
end)

-- TODO: looks off, the string can be shorter than 2000 characters or empty, so both values can also be nil
test("string.byte can return 2000 values, more than a tuple can be built from one element at a time", function()
	analyze[[
		local s = _ as string
		local a = {s:byte(1, 2000)}
		attest.equal(a[1], _ as 0 .. 255)
		attest.equal(a[2000], _ as 0 .. 255)
	]]
end)

test("a string repeated an unknown number of times is any string", function()
	analyze[[
		local x = (" "):rep(#tostring(_ as string))
		attest.equal(x, _ as string | "")
	]]
end)

test("the captures of string.match on any string are strings once they are asserted", function()
	analyze[[
		local name, pat = string.match(_ as string, "^([a-z0-9]*)(.*)")
		assert(name)
		assert(pat)
		attest.equal(name, _ as string)
		attest.equal(pat, _ as string)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a method can be called on what gsub of any string gives", function()
	analyze[[
		(_ as string):gsub("^%s*", ""):reverse()
	]]
end)

test("string.match of a literal string gives the literal of each capture", function()
	analyze[[
		local a,b,c = string.match("1 2 3", "(%d) (%d) (%d)")
		attest.equal(a, nil as "1")
		attest.equal(b, nil as "2")
		attest.equal(c, nil as "3")
	]]
end)

-- TODO: looks off, string.byte gives nothing for an empty string, so b should also be able to be nil
test("a negative position of string.byte counts from the end of a string that is not known", function()
	analyze[[
		local function f(s: string)
			local b = s:byte(1, -1)
			attest.equal(b, _ as 0 .. 255)
		end
	]]
end)
