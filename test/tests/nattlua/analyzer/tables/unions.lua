test("a variable declared as a list or an empty table is the empty table it was assigned, and keeps its declared type", function()
	analyze[[
		local list: {[number] = any} | {}
		list = {}
		attest.equal(list, _ as {})
		attest.equal<|list, {[number] = any} | {}|>
	]]
end)

test("a field that all tables in a union have is any of their values", function()
	analyze[[
		local tbl = _ as {foo = true} | {foo = false}
		attest.equal<|tbl.foo, true | false|>
	]]
end)

test("a field that only some of the types of a union have is nil in the others, which is still reported", function()
	analyze[[
		local type A = {kind = "a", x = number}
		local type B = {kind = "b", y = string}
		local function dot(o: A | B)
			attest.expect_diagnostic("error", "{no_key}")
			local x = o.x
			attest.equal(x, _ as number | nil)
		end
		local function by_key(o: A | B)
			attest.expect_diagnostic("error", "{no_key}")
			local x = o["x"]
			attest.equal(x, _ as number | nil)
		end
		local function text(o: A | string)
			attest.expect_diagnostic("error", "{no_key}")
			local x = o.x
			attest.equal(x, _ as number | nil)
		end
		local function told_apart(o: A | B)
			if o.kind == "a" then attest.equal(o.x, _ as number) end
		end
	]]
end)

test("indexing a nil stops the program, it does not give nil", function()
	analyze[[
		local type A = {kind = "a", x = number}
		local function nilable(o: A | nil)
			attest.expect_diagnostic("error", "cannot index nil")
			local x = o.x
			attest.equal(x, _ as number)
		end
	]]
end)

test("a list has no named fields, one that something else in the union has tells them apart and is not reported", function()
	analyze[[
		local type A = {kind = "a", x = number}
		local type B = {kind = "b", y = string}
		local type L = List<|A | string|>
		local function dot(o: L | A)
			attest.equal(o.x, _ as number | nil)
			attest.equal(o["x"], _ as number | nil)
		end
		local function by_condition(o: L | A)
			if o.kind then
				attest.equal(o, _ as A)
				return
			end
			attest.equal(o, _ as L)
		end
		local type Nested = {[number] = string | A | self}
		local function nested(o: string | A | Nested)
			if type(o) ~= "table" or o.kind then return end
			attest.equal(o, _ as Nested)
		end
		-- the ones that are not lists are reported as before
		local function other(o: L | A | B)
			attest.expect_diagnostic("error", "{no_key}")
			local x = o.x
			attest.equal(x, _ as number | nil)
		end
	]]
end)

test("a field that none of the types of a union have is reported", function()
	analyze[[
		local type A = {kind = "a", x = number}
		local function lists(o: List<|number|> | List<|string|>)
			attest.expect_diagnostic("error", "{no_key}")
			attest.expect_diagnostic("error", "{no_key}")
			local x = o.x
		end
		local function misspelled(o: List<|A|> | A)
			attest.expect_diagnostic("error", "{no_key}")
			attest.expect_diagnostic("error", "{no_key}")
			local x = o.knd
		end
		local function by_key(o: List<|A|> | A)
			attest.expect_diagnostic("error", "{no_key}")
			attest.expect_diagnostic("error", "{no_key}")
			local x = o["knd"]
		end
	]]
end)

test("calling a method that a list in a union does not have stops the program", function()
	analyze[[
		local type A = {Get = function=(self)>(number)}
		local function method(o: List<|string|> | A)
			attest.expect_diagnostic("error", "{no_key}")
			o:Get()
		end
	]]
end)

test("a field of a union of tables is any of the values it has in them", function()
	analyze[[
		--union.foo
		local a = _ as {foo = true} | {foo = false}

		attest.equal(a.foo, _ as true | false)
	]]
end)

test("a field of a union of table types that is a union itself in one of them is one flat union", function()
	analyze[[
		--union.foo = bar
		local type a = { foo = 4 } | { foo = 1|2 } | { foo = 3 }
		attest.equal<|a.foo, 1 | 2 | 3 | 4|>
	]]
end)

test("a field that only one of the tables in a union has can be nil, and an if on it leaves its value", function()
	analyze[[
		local function test(x: {}  | {foo = nil | 1})
			attest.equal(x.foo, _ as nil | 1)
			if x.foo then
				attest.equal(x.foo, 1)
			end
		end

		test({})
	]]
end)

test("indexing a union of tables with number keys gives the values of all of them", function()
	analyze[[
		local shapes = _ as {[number] = 1} | {[number] = 2} | {[number] = 3}
		attest.equal(shapes[0], _ as 1|2|3)
	]]
end)

test("indexing a union of tables and false is an error about the false", function()
	analyze(
		[[
	    local shapes = _ as {[number] = 1} | {[number] = 2} | {[number] = 3}| false
	    local x = shapes[0]
	]],
		"{cannot_index} false with 0"
	)
end)

test("writing a field to a local declared as nil or a table is an error when it has no value", function()
	analyze([[
		local a: nil | {}
		a.foo = true
	]], "{cannot_index} nil with \"foo\"")
end)

test("reading a field of a local declared as nil or a table is an error about the nil", function()
	analyze(
		[[
	    local b: nil | {foo = true}
	    local c = b.foo
	]],
		"{cannot_index} nil with \"foo\""
	)
end)

test("indexing a union of a table type with number keys and an empty table type gives only the value of the first", function()
	analyze[[
		local type tbl = {[number] = string} | {}
		attest.equal<|tbl[1], string|>
	]]
end)

test("a method of a union of tables can give nothing or any number of values, an expression is the first of each", function()
	analyze[[
		local A = {a = 1}
		function A:GetData() end
		local B = {b = 1}
		function B:GetData() return (_ as any)() end
		local o = math.random() > 0.5 and A or B
		attest.equal((o:GetData()), _ as any | nil)
	]]
end)

test("a method that is called on a union of tables gives what the method of each table returns", function()
	analyze[[
		local A = {}
		function A:GetData() return 1 end
		local B = {}
		function B:GetData() return "b" end
		local x = _ as boolean and A or B
		attest.equal(x:GetData(), _ as 1 | "b")
	]]
end)

test("a value that is a table with number keys or an empty one can give nil", function()
	pending[[
		local x = _ as {[number] = string} | {}
		attest.equal(x[1], _ as nil | string)
	]]
end)
