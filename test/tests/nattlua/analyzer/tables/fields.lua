local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

test("a field is what was last assigned to it", function()
	local analyzer = analyze[[
        local tbl = {}
        tbl.foo = true
        tbl.foo = false
    ]]
	local tbl = variables.GetLocalOrGlobalValue(analyzer, LString("tbl"))
	equal(false, tbl:Get(LString("foo")):GetData())
	local analyzer = analyze[[
        local tbl = {foo = true}
        tbl.foo = false
    ]]
	local tbl = variables.GetLocalOrGlobalValue(analyzer, LString("tbl"))
	equal(false, tbl:Get(LString("foo")):GetData())
end)

test("reading a field that is not there is nil when the table has no declared type", function()
	local analyzer = analyze([[
        local tbl = {foo = true}
        local a = tbl.bar
    ]])
	equal("symbol", variables.GetLocalOrGlobalValue(analyzer, LString("a")).Type)
	equal(nil, variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetData())
end)

test("destructuring nil is an error", function()
	analyze(
		[[
        local {a,b} = nil
    ]],
		"expected a table on the right hand side, got"
	)
end)

-- TODO: looks off, it checks that there is one diagnostic but not which one
test("a condition on a field that is not there reports one diagnostic when the table has no declared type", function()
	analyze[[
		local META = {}

		function META:Test()

		end

		if not META["Foo"] then

		end

		§assert_diagnostic_count(analyzer, 1)
	]]
end)

-- TODO: looks off, it never runs, and tbl in the function is a global as the local is declared after it
test("a function that is assigned to a field gets the table with its fields as self", function()
	if false then
		analyze[[
	        local function tbl_get_foo(self)
	            attest.equal(self.foo, 1337)
	            return tbl.foo
	        end

	        local tbl = {}
	        tbl.foo = 1337
	        tbl.get_foo = tbl_get_foo
	    ]]
	end
end)

test("a function that sets each of its arguments as a key in a loop with select returns all of those keys", function()
	analyze[[
		local function create_set(...)
			local res = {}
			for i = 1, select("#", ...) do
				res[ select(i, ...) ] = true
			end
			return res
		end

		local space_chars   = create_set(" ", "\t", "\r", "\n")
		attest.equal(space_chars, {
			[" "] = true,
			["\t"] = true,
			["\r"] = true,
			["\n"] = true,
		})
	]]
end)

test("destructuring the result of a call that fails reports the error of the call", function()
	analyze(
		[[
	    -- destructuring the result of a call that fails should report the error
	    local f = nil
	    local {a} = f()
	]],
		"{cannot_be_called}"
	)
end)

test("a field of what a call returns can be assigned", function()
	analyze[[
		local function get(): {x = number}
			return {x = 1}
		end

		get().x = 2
	]]
end)

test("a field of what a call returns can be assigned when it returns any", function()
	analyze[[
		local function get(): any
			return 1
		end

		get().x = true
	]]
end)

test("a field of what a function in a table returns can be assigned", function()
	analyze[[
		local t = {get = function() return {} as {x = number} end}

		t.get().x = 1
	]]
end)

test("assigning a value of the wrong type to a field of what a call returns is an error", function()
	analyze(
		[[
	    local t = {get = function() return {} as {x = number} end}

	    t.get().x = "a"
	]],
		"\"a\" {mismatch} number"
	)
end)

test("a field that is written to an empty table is the value that was written", function()
	analyze[[
		local t = {}
		t.a = 1
		attest.equal(t.a, 1)
	]]
end)

test("what is written with a variable that is one known string is found as a field", function()
	analyze[[
		local k = "a" as "a"
		local t = {}
		t[k] = 1
		attest.equal(t.a, 1)
	]]
end)

test("a known index of a list can be written to and read back", function()
	analyze[[
		local x = {1, 2, 3}
		x[2] = 10

		attest.equal(x[2], 10)
	]]
end)

test("a method can be declared on a table that is nested in other tables", function()
	analyze[[
		local Foo = {Bar = {foo = {bar={test={}}}}}

		function Foo.Bar.foo.bar.test:init() end

		attest.superset_of(Foo.Bar.foo.bar.test.init, _ as function=(...any)>(...any))
	]]
end)

test("defining a method on any is allowed, and on a number or a union with one it is an error and not a crash", function()
	analyze[[
		local x = _ as any
		function x:Foo() end
	]]
	analyze(
		[[
		local x = 5
		function x:Foo() end
	]],
		"{cannot_index} 5 with \"Foo\""
	)
	analyze(
		[[
		local x = _ as {} | number
		function x:Foo() end
	]],
		"{cannot_index} number with \"Foo\""
	)
end)

-- TODO: might be a duplicate of "a method of a table nested in a local can return a field of the nested table"
-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a method can be declared on a table in a table", function()
	analyze[[
		local Foo = {Bar = {}}

		function Foo.Bar:init() end
	]]
end)

test("self in a method of a table nested in a global is the nested table", function()
	analyze[[
		a = {b = {c = {d = {lol = true}}}}
		function a.b.c.d:e()
			attest.equal(self.lol, true)
		end
		a.b.c.d:e()
		a = nil
	]]
end)

test("a method of a table nested in a local can return a field of the nested table", function()
	analyze[[
		local a = {b = {c = {d = {lol = true}}}}
		function a.b.c.d:e()
			return self.lol
		end
		attest.equal(a.b.c.d:e(), true)
	]]
end)

test("destructuring a name that an empty table does not have gives nil", function()
	analyze[[
		local {Foo} = {}
		attest.equal(Foo, nil)
	]]
end)

test("destructuring a name that an empty table type does not have is an error", function()
	analyze([[
		local type {Foo} = {}
	]], "Foo {does_not_exist}")
end)

test("a field that is set to nil after the constructor gave it a value is nil", function()
	analyze[[
		local a = {a = 1}
		a.a = nil
		attest.equal(a.a, nil)
	]]
end)

-- TODO: might be a duplicate of "a field that is written to an empty table is the value that was written"
test("a named field assigned to an empty table is the literal number", function()
	analyze[[
		local a = {}
		a.a = 1
		attest.equal(a.a, nil as 1)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a field that is a table two levels down can be given a number", function()
	analyze[[
		local a = {b = {c = {}}}
		a.b.c = 1
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("several fields can be given a type each in one assignment", function()
	analyze[[
		local a = {}
		a.b: boolean, a.c: number = Any() as any, Any() as any
	]]
end)

-- TODO: looks off, def is compared with itself, which can not fail, so what it is is not checked
test("a table can be assigned to a local and destructured into others at once", function()
	analyze[[
		local def,{a,b,c} = {a=1,b=2,c=3}
		attest.equal(a, 1)
		attest.equal(b, 2)
		attest.equal(c, 3)
		attest.equal(def, def)
	]]
end)

-- TODO: looks off, the line with the TODO can be used now, the field is an empty table after it
test("what is written with a variable that is one string can be read with the same variable", function()
	analyze[[
		  local tbl = {}
		  local test = "asdawd"
		--  tbl[test] = tbl[test] or {} TODO
		  tbl[test] = "1"
		  attest.equal(tbl[test], nil as "1")
	]]
end)

test("a table can be assigned to a global and destructured into other globals at once", function()
	analyze[[
		tbl, {a,b} = {a=1,b=2}

		attest.equal(tbl.a, nil as 1)
		attest.equal(tbl.b, nil as 2)
		attest.equal(a, nil as 1)
		attest.equal(b, nil as 2)
	]]
end)
