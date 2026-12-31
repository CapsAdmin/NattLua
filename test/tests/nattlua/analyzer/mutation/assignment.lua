local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

test("several variables are given values at once, also by varargs and by calls that give several", function()
	analyze[[
		local   a,b,c = 1,2,3
				d,e,f = 4,5,6

		attest.equal(a, 1)
		attest.equal(b, 2)
		attest.equal(c, 3)

		attest.equal(d, 4)
		attest.equal(e, 5)
		attest.equal(f, 6)

		local   vararg_1 = ... as any
				vararg_2 = ... as any

		attest.equal(vararg_1, _ as any)
		attest.equal(vararg_2, _ as any)

		local function test(...)
			return a,b,c, ...
		end

		A, B, C, D = test(), 4

		attest.equal(A, 1)
		attest.equal(B, 4)
		attest.equal<|typeof C, nil|>
		attest.equal<|typeof D, nil|>

		local z,x,y,æ,ø,å = test(4,5,6)
		local novalue

		attest.equal(z, 1)
		attest.equal(x, 2)
		attest.equal(y, 3)
		attest.equal(æ, 4)
		attest.equal(ø, 5)
		attest.equal(å, 6)

		A, B, C, D = nil, nil, nil, nil
	]]
end)

test("a table without a field that its declared type has is an error", function()
	analyze(
		[[
	    local type Foo = {
	        a = 1,
	        b = 2,
	    }

	    local a: Foo = { a = 1 }    
	]],
		" {mismatch} "
	)
end)

test("a value of a unique type is not of another unique type with the same fields", function()
	analyze(
		[[
	    local type Person = unique {
	        id = number,
	        name = string,
	    }

	    local type Pet = unique {
	        id = number,
	        name = string,
	    }

	    local dog: Pet = {
	        id = 1,
	        name = "pete"
	    }

	    local human: Person = {
	        id = 6,
	        name = "persinger"
	    }

	    local c: Pet = human    
	]],
		"is not the same unique type as"
	)
end)

test("unique of what is not a table is an error", function()
	analyze([[
		local type test = unique 1
	]], "must be a table")
end)

test("a const local has its value", function()
	analyze[[
		local <const> a = 1
		attest.equal(a, 1)
	]]
end)

test("assigning to a const local is an error", function()
	analyze([[
		local <const> a = 1
		a = 2
	]], "cannot assign to const variable")
end)

test("ref can be the name of a local", function()
	analyze[[
		local ref = 1
		attest.equal(ref, 1)
	]]
end)

test("a ref local can be assigned to", function()
	analyze[[
		local ref a = 1
		a = 2
		attest.equal(a, 2)
	]]
end)

test("a literal local has its value", function()
	analyze[[
		local literal a = 1
		attest.equal(a, 1)
	]]
end)

test("runtime reassignment", function()
	local v = variables.GetLocalOrGlobalValue(analyze[[
        local a = 1
        do
            a = 2
        end
    ]], LString("a"))
	equal(v:GetData(), 2)
	local v = variables.GetLocalOrGlobalValue(analyze[[
        local a = 1
        if true then
            a = 2
        end
    ]], LString("a"))
	equal(v:GetData(), 2)
end)

test("assigning to a local with const after its name is an error", function()
	analyze([[
		local x <const> = 1
		x = 2
	]], "cannot assign to const variable")
end)

test("a failing call as the key of an index assignment reports the error", function()
	analyze(
		[[
	    -- a failing call as the key of an index assignment should report the error
	    local t = {}
	    local f = nil
	    t[f()] = 1
	]],
		"{cannot_be_called}"
	)
end)

test("a variable without a type is not declared as the class of the instance it was given", function()
	analyze[[
		local META = {}
		META.__index = META
		local type A = {@Name = "A", @MetaTable = META, kind = "a"}
		local type B = {@Name = "B", @MetaTable = META, kind = "b"}
		type META.@SelfArgument = A | B
		function META.NewA(): A return setmetatable({kind = "a"}, META) end
		function META.NewB(): B return setmetatable({kind = "b"}, META) end
		function META:Method() end

		local x = META.NewA()
		x:Method()
		x = META.NewB()
		local y

		if math.random() > 0.5 then y = META.NewA() else y = META.NewB() end
	]]
end)

test("assigning a string to a local that is declared as a number is an error", function()
	analyze(
		[[
	    local x: number = 1
	    x = "a"
	]],
		"string {mismatch} number"
	)
end)

test("assigning a string to a parameter that is declared as a number is an error", function()
	analyze(
		[[
	    local function f(p: number)
	        p = "b"
	    end
	]],
		"string {mismatch} number"
	)
end)

test("a value of a declared type that is narrower than the local it is assigned to is still of its own type", function()
	analyze[[
		local type Type = {typename = string | nil}
		local type TupleTableType = Type & {types = {[number] = Type | nil} | nil}

		local function f(x: TupleTableType)
			local t: Type | nil
			t = x
			attest.equal(t.types, _ as {[number] = Type | nil} | nil)
			local y: Type = x
			attest.equal(y.types, _ as {[number] = Type | nil} | nil)
			t.types = {}
		end
	]]
end)

test("a variable can be given anything that it is declared as, also when its first value has a type of its own", function()
	analyze[[
		local type A = {Type = "a"}
		local type B = {Type = "b"}
		local a: function=()>(A)
		local b: function=()>(B)

		local x: A | B = a()
		x = b()
		attest.superset_of(x.Type, "b")

		local y: any = a()
		y = b()
		attest.equal(y.Type, "b")
	]]
end)

test("the values of a call that gives one of several tuples start where the call is", function()
	analyze[[
		local function f(): (1, 2) | ("a", "b")
			return _ as (1, 2) | ("a", "b")
		end

		local x, a, b = true, f()
		attest.equal(x, true)
		attest.equal(a, _ as 1 | "a")
		attest.equal(b, _ as 2 | "b")
		local c, d = f(), f()
		attest.equal(c, _ as 1 | "a")
		attest.equal(d, _ as 1 | "a")
	]]
end)

-- TODO: looks off, a and b are only compared with each other, not with a type
test("two calls of a method of any or a table give the same type", function()
	analyze[[
		local function f(m: any | {F = function=(number)>(string)})
			local a, b = m.F(1), m.F(2)
			attest.equal(a, b)
		end
	]]
end)

-- TODO: might be a duplicate of "a local has the literal it was declared with inside a do block"
test("a local has the literal it was declared with", function()
	analyze[[
		local x = 1
		attest.equal<|x, 1|>
	]]
end)

test("a local has the literal it was declared with inside a do block", function()
	analyze[[
		local x = 1
		do
			attest.equal<|x, 1|>
		end
	]]
end)

test("a local has only the last literal assigned to it", function()
	analyze[[
		local x = 1
		x = 2
		attest.equal<|x, 2|>
	]]
end)

test("what is written to a variable declared without a value is not written to what it is declared as", function()
	analyze[[
		local type A = {a = number}
		local m: A | {b = number}
		m.x = 1
		attest.equal<|A, {a = number}|>
	]]
end)

test("any assigned to a variable that can be any stays what it is, it is not all of what the variable can be", function()
	analyze[[
		local function f(config: nil | any)
			config = config or {}
			local x = config.file_path
		end
	]]
end)

test("a field written in the branches of type checks of an any is one of the written values or the first one", function()
	analyze[[
		local function foo(x: any)
			local y = {foo = 0}

			if type(x) == "string" then
				y.foo = 1
			elseif type(x) == "number" then
				y.foo = 2
			elseif type(x) ~= "table" then
				y.foo = 3
			end

			return y
		end

		§analysis.AnalyzeUnreachableCode(analyzer)

		attest.equal(return_type<|foo|>[1], {foo = _ as 0 | 1 | 2 | 3})
	]]
end)

test("calls in the keys on the left of an assignment run before the calls on the right, each side in order", function()
	analyze[[
		local a = {}

		local i = 0
		local function test(n)
			i = i + 1

			if i ~= n then
				type_error("wrong")
			end

			return n
		end

		-- test should be executed in the numeric order

		a[test(1)], a[test(2)], a[test(3)] = test(4), test(5), test(6)
	]]
end)


-- TODO: might be a duplicate of "a local in a do block is in the scope of the block, and does not change one of the same name outside of it" in scopes.lua
test("a local that is given a number is a number after the analysis", function()
	local v = variables.GetLocalOrGlobalValue(analyze("local a = 1"), LString("a"))
	equal(true, v.Type == "number")
end)

test("a local and a table field without a declared type are the literal they are given", function()
	analyze([[
        local a = 1
        local t = {k = 1}
        local b = t.k

        attest.literal<|a|>
        attest.literal<|b|>
    ]])
end)

test("locals, globals and fields have what was assigned, nil when there are fewer values, and a key uses the old value", function()
	-- assignment
	analyze[[
        local a
        attest.equal(a, nil)
    ]]
	analyze[[
        local a: boolean
        attest.equal(a, _ as boolean)
    ]]
	analyze[[
        a = nil
        -- todo, if any calls don't happen here then it's probably nil?
        attest.equal<|typeof a, _ as nil|>
    ]]
	analyze[[
        local a = {}
        a[5] = 5
        attest.equal(a[5], 5)
    ]]
	analyze[[
        local a, b, c
        a, b, c = 0, 1
        attest.equal(a, 0)
        attest.equal(b, 1)
        attest.equal(c, nil)
        a, b = a+1, b+1, a+b
        attest.equal(a, 1)
        attest.equal(b, 2)
        a, b, c = 0
        attest.equal(a, 0)
        attest.equal(b, nil)
        attest.equal(c, nil)
    ]]
	analyze[[
        a, b, c = 0, 1
        attest.equal(a, 0)
        attest.equal(b, 1)
        attest.equal<|typeof c, nil|>
        a, b = a+1, b+1, a+b
        attest.equal(a, 1)
        attest.equal(b, 2)
        a, b, c = 0
        attest.equal(a, 0)
        attest.equal<|typeof b, nil|>
        attest.equal<|typeof c, nil|>
    ]]
	analyze[[
        local a = {}
        local i = 3

        i, a[i] = i+1, 20

        attest.equal(i, 4)
        attest.equal(a[3], 20)
    ]]
	analyze[[
        a = {}
        i = 3
        i, a[i] = i+1, 20
        attest.equal(i, 4)
        attest.equal(a[3], 20)
    ]]
end)

-- TODO: might be a duplicate of "a local has the literal it was declared with"
test("a local given a number is the literal number", function()
	analyze[[
		local a = 1
		attest.equal(a, nil as 1)
	]]
end)

test("a local given an empty string is the literal empty string", function()
	analyze[[
		local a = ""
		attest.equal(a, nil as "")
	]]
end)

test("a local declared without a value is the literal that is assigned to it later", function()
	analyze[[
		local a
		a = 1
		attest.equal(a, 1)
	]]
end)
