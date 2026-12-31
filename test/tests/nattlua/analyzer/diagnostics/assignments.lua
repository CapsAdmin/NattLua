test("a table with a key that its declared type does not allow says which key, and the whole table is highlighted", function()
	local d = diagnose_one[[
		local type Foo = {a = number}
		local x: Foo = {a = 1, c = 2}
	]]
	equal(d.msg, phrased("{the_key} \"c\" {key_not_allowed} { [\"a\"] = number }"))
	equal(d.text, "{a = 1, c = 2}")
	equal(d.line, 2)

	local d = diagnose_one[[local a: {[1 .. inf] = any} = {[-1234] = 1}]]
	equal(d.msg, phrased("{the_key} -1234 {key_not_allowed} { [1..inf] = any }"))
	equal(d.text, "{[-1234] = 1}")
end)

test("a table with a name as a key that is assigned to a list type says which key is not allowed", function()
	local d = diagnose_one[[local a: {[number] = any} = {foo = 1}]]
	equal(
		d.msg,
		phrased("{ [\"foo\"] = 1 } {mismatch} { [number] = any } {because} {the_key} \"foo\" {key_not_allowed} { [number] = any }")
	)
	equal(d.text, "{foo = 1}")
end)

test("a table without a key that its declared type has says which key is missing", function()
	local d = diagnose_one[[
		local type Foo = {a = number, b = number}
		local x: Foo = {a = 1}
	]]
	equal(d.text, "{a = 1}")
	equal(d.msg:find(phrased("{mismatch}"), nil, true) ~= nil, true)
	equal(d.msg:find(phrased("{because} { [\"a\"] = number } {no_key} \"b\""), nil, true) ~= nil, true)
end)

test("an empty table without a key that its declared type has says which key is missing", function()
	local d = diagnose_one[[
		local type Foo = {a = number | nil, b = number}
		local x: Foo = {}
	]]
	equal(d.text, "{}")
	equal(d.msg:find(phrased("{because} { } {no_key} \"b\""), nil, true) ~= nil, true)
end)

test("value that does not fit its declared type is the one highlighted", function()
	local d = diagnose_one[[local y: number = "a"]]
	equal(d.msg, phrased("string {mismatch} number"))
	equal(d.text, "\"a\"")
	equal(d.column, 19)

	-- when the values are not one to one it falls back to the declaration
	local d = diagnose_one[[
		local function f() return 1, 2 end
		local a, b: string = f()
	]]
	equal(d.text, "b: string")
end)
