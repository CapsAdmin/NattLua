local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

test("declaring a function in a field that the type of the table does not have is an error", function()
	analyze(
		[[
	    local type contract = {}
	    type contract.test = function=(number)>(string)

	    local lib = {} as contract

	    function lib.unknown() 

	    end
	]],
		"{no_key} \"unknown\""
	)
end)

test("a function that is assigned to a declared field is an error when it returns another type than declared", function()
	analyze(
		[[
	    local type contract = {}
	    type contract.test = function=(number)>(string)

	    local lib = {} as contract

	    function lib.test(lol)
	        return 1,2,3
	    end
	]],
		"return #1: 1 {mismatch} string"
	)
end)

test("an untyped parameter of a function that is assigned to a declared field has the type declared there", function()
	analyze[[
		local type contract = {}
		type contract.test = function=(number)>(string)

		local lib = {} as contract

		function lib.test(lol)
			attest.equal(lol, _ as number)
			return "test"
		end
	]]
end)

test("fields that are added to a type with string keys have their own type, other keys what the string key gives", function()
	analyze[[
		local META = {} as {[string] = any}
		META.__index = META

		type META.i = number
		type META.code = string

		attest.equal(META.i, _ as number)
		attest.equal(META.code, _ as string)
		attest.equal(META.codeawdawd, _ as any)
	]]
end)

test("named fields next to a string key in a type have their own type, other keys what the string key gives", function()
	analyze[[
		local META = {} as {[string] = any, i = number, code = string}
		META.__index = META

		attest.equal(META.i, _ as number)
		attest.equal(META.code, _ as string)
		attest.equal(META.codeawdawd, _ as any)
	]]
end)

test("a field that is declared as any can be left out", function()
	analyze[[
		local type Node = {
			type = any,
			kind = any,
		}
		local x: Node = {
			type = "lol",
		-- but no kind!
		}
	]]
end)

test("what is written to a field is widened to the contract, as it is for a local with a contract", function()
	analyze[[
		local t: {a = nil | number} = {}
		t.a = 1
		attest.equal(t.a, _ as number)
		local t2: {k = "a" | "b"} = {k = "a"}
		t2.k = "b"
		attest.equal(t2.k, "b")
	]]
end)

test("local b: T = a is the table that a is, seen through T", function()
	analyze[[
		local a = {x = 1}
		local b: {x = number} = a
		attest.equal(b.x, _ as number)
		b.x = 2
		attest.equal(a.x, 2)
		attest.equal(b.x, _ as number)
	]]
end)

test("assigning a table to a local that already has a declared type makes it the same table, writes reach both", function()
	analyze[[
		local a = {x = 1}
		local b: {x = number} = {x = 0}
		b = a
		b.x = 4
		attest.equal(a.x, 4)
	]]
end)

-- a new table gets the contract itself, nothing else has it
test("a field of a new table with a declared type is the literal it was given", function()
	analyze[[
		local c: {x = number} = {x = 1}
		attest.equal(c.x, 1)
	]]
end)

test("what is assigned to a variable that was narrowed is checked against what it was declared as", function()
	analyze([[
		local function f(x: number | {a = number})
			if type(x) == "number" then x = "str" end
		end
		f(1)
	]], "string {mismatch}")
end)

test("a local declared as number or nil can not be assigned a string in an if that it is not nil in", function()
	analyze([[
		local y: number | nil = _ as number | nil
		if y then y = "bad" end
	]], "string {mismatch}")
end)

test("any assigned to a variable with a type is a value of that type", function()
	analyze[[
		local function get(): any return 1 end
		local function f(x: number | string)
			x = get()
			attest.equal(x, _ as number | string)
		end
		f(1)
		local y: number = get()
		attest.equal(y, _ as number)
	]]
end)

test("a table that is assigned to what is declared as a union of tables follows the one of them it is", function()
	analyze[[
		local type A = {Type = "a", fa = number}
		local type B = {Type = "b", fb = number}

		local function reassign(x: A | B, y: A)
			x = y
			attest.equal(x.Type, "a")
		end

		local function declare(y: A)
			local z: A | B = y
			attest.equal(z.Type, "a")
		end
	]]
end)

test("writing to a field of a value that a function returns does not change the declared type of the field", function()
	analyze[[
		-- a field of a value a function returns is a value of the field's type, writing to it does not change the type
		local type Rec = {[number] = Rec | nil, child = Rec | nil, flag = boolean | nil}
		local function make(): Rec | nil return {} end
		local function f()
			local x = make()
			if x and x.child then x.child.flag = true end
			if x and x[1] then x[1].flag = true end
		end
		f()
		attest.equal<|Rec.flag, boolean | nil|>
	]]
end)

test("writing to a field whose type was declared before what it is does not change that type", function()
	analyze[[
		local type Operator = deferred
		local type Node = {}
		type Node.op = Operator | nil
		type Operator = {arity = integer | nil}

		local function convert(node: Node)
			local op = node.op

			if op then
				op.arity = 2
				attest.equal<|Operator.arity, integer | nil|>
			end
		end
	]]
end)

test("a write is to a key that the contract has, a key that is wider is not one of them", function()
	analyze(
		[[
	    -- a write is to a key that the contract has, a key that is wider is not one of them
	    local type Name = "a" | "b"
	    local m: Map<|Name, number|> = {}
	    m[_ as Name] = 1
	    m.a = 2
	    local rec: {x = number, y = number} = {x = 1, y = 2}
	    rec[_ as "x" | "y"] = 3
	    m[_ as string] = 1
	]],
		"has no key string"
	)
end)

test("writing with any number as the key is an error when the keys are a range, a smaller range is allowed", function()
	analyze(
		[[
	    local r: {[1 .. 4] = number | nil} = {}
	    r[_ as 1 .. 3] = 1
	    r[_ as number] = 1
	]],
		"has no key number"
	)
end)

test("a local declared as a literal without a value is literal, and one declared as number is not", function()
	local analyzer = analyze[[
        local a: 1
        local b: number
    ]]
	equal(true, variables.GetLocalOrGlobalValue(analyzer, LString("a")):IsLiteral())
	equal(false, variables.GetLocalOrGlobalValue(analyzer, LString("b")):IsLiteral())
end)

test("a local declared as number or string can be given a number", function()
	analyze[[
		local a: number | string = 1
	]]
end)

test("an untyped function that is assigned to a field declared as a function type has that type", function()
	analyze[[
		type lib = {}
		type lib.myfunc = function=(number, string)>(boolean)

		local lib = {} as lib

		function lib.myfunc(a, b)
			return true
		end

		attest.equal(lib.myfunc, _ as function=(number, string)>(boolean))
		type lib = nil
	]]
end)

test("a local declared as nil without a value is nil", function()
	analyze[[
		local val: nil
		attest.equal(val, nil)
	]]
end)

test("a function that is assigned to a declared field is an error when a parameter is another type than declared", function()
	local d = diagnose_one[[
	    local type contract = {}
	    type contract.test = function=(number)>(string)

	    local lib = {} as contract

	    function lib.test(lol: string)
	        return ""
	    end
	]]
	equal(d.msg, phrased("argument #1: number {mismatch} string"))
end)
