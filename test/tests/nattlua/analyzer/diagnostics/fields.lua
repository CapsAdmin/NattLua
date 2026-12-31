test("missing key does not list every key that was tried", function()
	local d = diagnose_one[[
		local tbl: {foo = true} = {foo = true}
		local a = tbl.bar
	]]
	equal(d.msg, phrased("{ [\"foo\"] = true } {no_key} \"bar\""))
	equal(d.text, "tbl.bar")
	equal(d.line, 2)

	-- the more keys the table has the less a list of them is worth
	local d = diagnose_one[[
		local tbl: {a = 1, b = 2, c = 3, d = 4, e = 5, f = 6} = {a = 1, b = 2, c = 3, d = 4, e = 5, f = 6}
		local x = tbl.missing
	]]
	equal(d.msg:find(phrased("{because}"), nil, true), nil)
	equal(d.text, "tbl.missing")
end)

test("writing to a key of a table that is declared as empty says that the table is empty", function()
	local d = diagnose_one[[
		local t = {}
		local x: {} = t
		x.foo = 1
	]]
	equal(d.msg, phrased("{ } {no_key} \"foo\" {because} the table is empty"))
	equal(d.text, "x.foo")
end)

test("writing to a name in a table with number keys says that the name does not match number", function()
	local d = diagnose_one[[
		local tbl: {[number] = string | nil} = {}
		tbl.foo = "bar"
	]]
	equal(d.msg:find(phrased("\"foo\" {mismatch} number"), nil, true) ~= nil, true)
end)

-- TODO: looks off, the wording of the message is written out instead of with a placeholder like {no_key} or {mismatch}
test("calling a method that does not exist reports only that it does not exist", function()
	local d = diagnose_one[[
		local type META = {}
		type META.__index = META
		type META.@Contract = META
		local type Obj = setmetatable<|{x = number}, META|>
		local o: Obj = {x = 1}
		o:Missing()
	]]
	equal(d.msg, "{ [\"x\"] = number } has no key \"Missing\"")
end)

test("indexing a nil says what is indexed and with what", function()
	local d = diagnose_one[[
		local a = nil
		local b = a.x
	]]
	equal(d.msg, phrased("{cannot_index} nil with \"x\""))
	equal(d.text, "a.x")
end)

test("assigning to a field of a nil says what is indexed and with what", function()
	local d = diagnose_one[[
		local a = {}
		a.b.c = 1
	]]
	equal(d.msg, phrased("{cannot_index} nil with \"c\""))
	equal(d.text, "a.b.c")
end)

test("a method that a string does not have is a key that is missing", function()
	local d = diagnose_one[[
		local s = "x"
		s:nope()
	]]
	equal(d.msg, phrased("\"x\" {no_key} \"nope\""))
	equal(d.text, "s:nope")
end)

test("a special field read at runtime is an error", function()
	local d = diagnose_one[=[
		local META = {}
		type META.@SelfArgument = {a = number}
		local self_type = META.@SelfArgument
	]=]
	equal(d.msg, "the special field \"@SelfArgument\" is only known to the typesystem, read it with local type")
end)

test("a special field that a function does not have, or that is not a type, is said to not exist", function()
	local d = diagnose_one[=[
		local function f() end
		local type scope = f.@Scope
	]=]
	equal(d.msg, phrased("the special field \"@Scope\" {does_not_exist}"))
	equal(d.text, "f.@Scope")

	local d = diagnose_one[=[
		local function f() end
		local type nope = f.@Nope
	]=]
	equal(d.msg, phrased("the special field \"@Nope\" {does_not_exist}"))
end)
