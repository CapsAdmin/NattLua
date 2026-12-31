local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString
local check = function(analyzer, to)
	equal(
		to:gsub("%s+", " "),
		tostring(variables.GetLocalOrGlobalValue(analyzer, LString("a"))):gsub("%s+", " "),
		2
	)
end

test("a field declared as boolean has the value it was given in the constructor", function()
	local analyzer = analyze[[
        local tbl: {foo = boolean} = {foo = true}
    ]]
	equal(
		true,
		variables.GetLocalOrGlobalValue(analyzer, LString("tbl")):Get(LString("foo")):GetData()
	)
end)

test("a field declared as a literal can not be given another literal in the constructor", function()
	local analyzer = analyze(
		[[
            local tbl: {foo = 1} = {foo = 2}
        ]],
		"2 {mismatch} 1"
	)
end)

test("a declared field can not be assigned a value that its type does not allow, also when it is a nested table", function()
	local analyzer = analyze(
		[[
            local tbl: {foo = 1} = {foo = 1}
            tbl.foo = 2
        ]],
		"2 {mismatch} 1"
	)
	local v = variables.GetLocalOrGlobalValue(analyzer, LString("tbl"))
	analyze(
		[[
            local tbl: {foo = {number, number}} = {foo = {1,1}}
            tbl.foo = {66,66}
            tbl.foo = {1,true}
        ]],
		"{any}true {mismatch}{any}number"
	)
end)

test("a field declared as true can be assigned true again", function()
	analyze([[
        local tbl: {foo = true} = {foo = true}
        tbl.foo = true
    ]])
end)

test("an item of a nested list declared as booleans can be assigned false when it was given true", function()
	analyze([[
        local tbl: {loadings = List<|boolean|>} = {
            loadings = {true},
        }

        tbl.loadings[1] = false
        attest.equal(tbl.loadings[1], false)
    ]])
end)

test("a field of a nested table declared as boolean can be assigned false when it was given true", function()
	analyze([[
        local tbl: {inner = {flag = boolean}} = {
            inner = {flag = true},
        }

        tbl.inner.flag = false
        attest.equal(tbl.inner.flag, false)
    ]])
end)

test("reading a field that is not in the declared type is an error", function()
	analyze(
		[[
        local tbl: {foo = true} = {foo = true}
        local a = tbl.bar
    ]],
		"{no_key} \"bar\""
	)
end)

test("a map from strings to any or nil can be given named fields of any type", function()
	analyze([[
        local a: {[string] = any | nil} = {} -- can assign a string to anything, (most common usage)
        a.lol = "aaa"
        a.lol2 = 2
        a.lol3 = {}
    ]])
end)

test("a table declared as an empty table can not be given a field", function()
	analyze([[
        local a: {} = {}
        a.lol = true
    ]], "{no_key}{any}lol")
end)

test("a map from strings to strings can not be written to with a number as the key", function()
	analyze(
		[[
        local a: {[string] = string | nil} = {}
        a.lol = "a"
        a[1] = "a"
    ]],
		"{any}{mismatch}{any}string"
	)
end)

test("an item of a list declared with a literal for each item can not be assigned another value", function()
	analyze(
		[[
        local tbl: {1,true,3} = {1, true, 3}
        tbl[2] = false
    ]],
		"false{any}{mismatch}{any}true"
	)
end)

test("an empty table cast to a map has what the map says for any string, and other keys are an error", function()
	analyze[[
        local tbl = {} as {[string] = 1}
        attest.equal(tbl.foo, 1)
    ]]
	analyze(
		[[
        local tbl = {} as {[string] = 1}
        attest.equal(tbl[true], nil)
    ]],
		"{no_key} true"
	)
end)

test("a field declared as a literal or nil is what was last assigned to it, and what is declared before that", function()
	analyze[[
		local type T = {Foo = "something" | nil, Bar = "definetly"}

		local a = {} as T
		attest.equal<|a.Foo, nil | "something"|>

		a.Foo = nil
		attest.equal(a.Foo, nil)

		a.Foo = "something"
		attest.equal(a.Foo, "something")


		a.Foo = _ as "something" | nil
		attest.equal<|a.Foo, "something" | nil|>

		attest.equal<|a.Bar, "definetly"|>
	]]
end)

test("a condition on a field that is not in the type the table was cast to is an error", function()
	analyze(
		[[
	    local META = {} as {Test = function=(self)>(nil)}

	    function META:Test()

	    end

	    if not META["Foo"] then

	    end
	]],
		"{no_key} \"Foo\""
	)
end)

test("a string key in the constructor of a table declared with the keys 1 .. inf is an error", function()
	analyze(
		[[
	    local RED = 1
	    local BLUE = 2
	    local GREEN: string
	    local x: {[1 .. inf] = number} = {
	        [RED] = 2,
	        [BLUE] = 3,
	        [GREEN] = 4,
	    }
	]],
		"{the_key} string {key_not_allowed}"
	)
end)

test("writing to a field that is not in the type of a nested table is an error", function()
	analyze(
		[[
	    local t = {} as {
	        foo = {foo = string}    
	    }
	    t.foo["test"] = true
	]],
		"{no_key} \"test\""
	)
end)

test("writing to a field that is not in the type the table was cast to is an error", function()
	analyze(
		[[
	    local t = {} as {
	        foo = {foo = string}    
	    }
	    t.bar = 1
	]],
		"{no_key} \"bar\""
	)
end)

test("a nested table with a string key in its type can be given a field that is not named there", function()
	analyze([[
		local t = {} as {
			foo = {foo = string, [string] = string | nil}
		}
		t.foo["test"] = "bar"
	]])
end)

test("writing to a field declared as Table does not change what Table is", function()
	analyze[[
		local type T = {
			foo = Table,
		}

		local x = {} as T

		x.foo.lol = true

		attest.equal(Table, _ as {[any] = any} )
	]]
end)

test("writing with a key of any to a field declared as Table in a callback does not change what Table is", function()
	analyze[[
		local luadata = {}

		local type Context = {
			done = Table
		}
		function luadata.SetModifier(type: string, callback: function=(any, Context)>(nil), func: nil, func_name: nil)

		end

		luadata.SetModifier("table", function(tbl, context)
			context.done[tbl] = true

			attest.equal(Table, _ as {[any] = any})
		end)
	]]
end)

-- TODO: looks off, it is pending without a reason
test("a function in a table that is declared with string keys is the declared function type", function()
	pending[[
		local operators: {[string] = function=(number, number)>(number)} = {
			["+"] = function(l, r)
				return l + r
			end,
			["-"] = function(l, r)
				return l - r
			end,
		}

		attest.equal<|operators["-"], function=(number, number)>(number)|>

		§assert_diagnostic_count(analyzer)
	]]
end)

test("writing a key that the type a table is cast to does not have is an error and does not change the type", function()
	analyze[[
		local type Lol = {}
		local function CreateLol()
			return { } as Lol
		end

		local type T = {
			foo = true,
		}
		local function lol()

			return CreateLol() as T
		end

		local x = lol()

		attest.expect_diagnostic("error", "{no_key}{any}bar")
		x.bar = false

		attest.equal(x, _ as {
			foo = true,
		})
		attest.equal(Lol, {})
		attest.equal(T, {foo = true})
	]]
end)

test("an index that is not found in a declared map can be replaced by a number and written to the map", function()
	analyze([=[
		local type TProfile = {
			_strings = {[number] = string | nil},
			_string_lookup = {[string] = number | nil},
			_string_count = number,
			_strings_flushed = number,
		}

		local function intern(self, s)
			self = self--[[# as TProfile]]
			s = s--[[# as string | nil]]
			if not s then return -1 end

			local sl = self._string_lookup
			local idx = sl[s]

			if idx then return idx end

			idx = self._string_count
			self._string_count = self._string_count + 1
			self._strings[idx] = s
			sl[s] = idx
			return idx
		end
	]=])
end)

test("a table given where a table type is expected does not need the keys that can be nil, like one of any", function()
	analyze[[
		local function take(n: {a = number, b = any, c = nil | string}) end
		local t: {a = number} = {a = 1}
		take(t)
	]]
end)

test("a table that is there already may have more keys than the type it is assigned to", function()
	analyze[[
		local type Type = {typename = string}
		local type Record = Type & {declname = string}
		local r = _ as Record
		local t: Type = r
		local c: Type = {typename = "x", declname = "a"} as Record
		local d: Type = {typename = "x"}
		d = r
		attest.equal(t.typename, _ as string)
	]]
end)

test("assigning a new table with a key that the declared type does not have is an error", function()
	analyze(
		[[
	    local t: {typename = string} = {typename = "x"}
	    t = {typename = "x", typo = 1}
	]],
		"{the_key} \"typo\" {key_not_allowed}"
	)
end)

test("a field that can be nil does not have to be there, but is checked when it is", function()
	analyze(
		[[
	    -- a field that can be nil does not have to be there, but is checked when it is
	    local type N = {kind = string | nil}
	    local ok: N = {}
	    local ok2: N = {kind = "a"}
	    local bad: N = {kind = 1}
	]],
		"field \"kind\" does not match"
	)
end)

test("a field that can be nil is checked when the table is written as an argument", function()
	analyze(
		[[
	    local function f(n: {kind = string | nil}) end
	    f({kind = 1})
	]],
		"does not match"
	)
end)

test("an index whose value can be nil does not need entries, also in a table with fields", function()
	analyze[[
		local type Output = {[number] = string | nil, y = number | nil}
		local code: Output | nil
		code = {y = 1}
		local function f(o: Output) end
		f({y = 1})
	]]
end)

test("an index whose value can not be nil needs entries, also in a table with fields", function()
	analyze([[local bad: {[number] = string, y = number} = {y = 1}]], "has no key number")
end)

test("a table declared with number keys and any values takes a list and keeps the declared types", function()
	check(analyze[[local a: {[number] = any} = {[1] = 1}]], "{ [number] = number as any }")
end)

test("a named field is not allowed in a table declared with only number keys", function()
	analyze([[local a: {[number] = any} = {foo = 1}]], [[{the_key} "foo" {key_not_allowed}]])
end)

test("a table declared with keys from 1 to inf takes a key in the range", function()
	check(
		analyze[[local a: {[1 .. inf] = any} = {[1234] = 1}]],
		"{ [1234 as 1..inf] = number as any }"
	)
end)

test("a table declared with a key that is one of several strings takes one of them", function()
	check(
		analyze([[local a: {["a" | "b" | "c"] = 1 | 2 | 3} = {a = 2}]]),
		[[{ ["a" as "a" | "b" | "c"] = 2 as 1 | 2 | 3 }]]
	)
end)

test("a negative key is not allowed in a table declared with keys from 1 to inf", function()
	analyze([[local a: {[1 .. inf] = any} = {[-1234] = 1}]], [[{the_key} %-1234 {key_not_allowed}]])
end)

test("a table declared as a list of literal values has the first one at index 1", function()
	analyze[[
		local a: {1,2,3} = {1,2,3}
		attest.equal(a[1], 1)
	]]
end)

test("writing to a readonly field is an error", function()
	analyze(
		[[
	    local type Obj = {readonly Type = string}

	    local function f(o: Obj)
	        o.Type = "b"
	    end
	]],
		"cannot write to the readonly field"
	)
end)

test("every entry of a list is checked against the type of its items, not only the first one", function()
	analyze([[local x: List<|string | number|> = {"a", true}]], "{mismatch}")
end)

test("the first entry of a list is checked against the type of its items when a later one fits", function()
	analyze([[local x: List<|string | number|> = {true, "a"}]], "{mismatch}")
end)

test("every named field is checked against the value type of a table declared with string keys", function()
	analyze([[local x: {[string] = number} = {a = 1, b = 2, c = "x"}]], "{mismatch}")
end)

test("every field is checked against the value type of a table declared with a union of strings as the key", function()
	analyze([[local x: {["a" | "b"] = number} = {a = 1, b = "x"}]], "{mismatch}")
end)

test("every entry of a list that is written as an argument is checked, a table in it is an error in table.concat", function()
	analyze([[table.concat({"a", {}, 1})]], "{mismatch}")
end)

test("entries fit the type of the key they have, a named field its own type and a list of strings can have a nil", function()
	analyze[[
		local a: List<|string | number|> = {"a", 1, "b"}
		-- an entry that has a key of its own in the type is what that says
		local b: {[string] = number, name = string} = {x = 1, name = "a", y = 2}
		local c: {[number] = string, [string] = number} = {"a", "b", x = 1, y = 2}
		local d: List<|string|> = {"a", nil, "b"}
	]]
end)

test("a local declared as a table can start as an empty table when its field can be nil", function()
	analyze[[
		local x: { y = number | nil } = {}
	]]
end)

test("a local declared as a table can not start as an empty table when its field can not be nil", function()
	analyze([[
		local x: { y = number } = {}
	]], "{mismatch}")
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a table declared with a union of strings as the key and a union as the value can be given one of the keys", function()
	analyze[[
		local x: {["a" | "b" | "c"] = 1 | 2 | 3} = {a = 2}
	]]
end)

-- TODO: looks off, c and d are not used, what the fields of b give is not checked
test("a local declared as a table type with a table in it is a subset of that type", function()
	analyze[[
		local type foo = {
			a = number,
			b = {
				str = string,
			}
		}

		local b: foo = {a=1, b={str="lol"}}
		local c = b.a
		local d = b.b.str

		attest.subset_of(b, _ as foo)
	]]
end)

-- TODO: looks off, all of the code is commented out, so nothing is checked
test("a list of a union takes any of its types", function()
	analyze[[
		--  local a: (string|number)[] = {"", ""}
		--  a[1] = ""
		--  a[2] = 1
	]]
end)

test("a table cast to a type with the key true can be given the value that is declared for it", function()
	analyze[[
		local tbl = {} as {[true] = false}
		tbl[true] = false
		attest.equal(tbl[true], false)
	]]
end)

test("an empty table cast to a list of literals can be assigned those literals", function()
	analyze[[
		local tbl = {} as {1,true,3}
		tbl[1] = 1
		tbl[2] = true
	]]
end)

test("a list declared with a literal for each item can be assigned the same literals again", function()
	analyze[[
		local tbl: {1,true,3} = {1, true, 3}
		tbl[1] = 1
		tbl[2] = true
		tbl[3] = 3
	]]
end)
