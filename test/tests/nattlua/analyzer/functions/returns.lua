local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

test("a function called with literal numbers returns their exact sum", function()
	local analyzer = analyze[[
        local function test(a,b,c)
            return a+b+c
        end
        local a = test(1,2,3)
    ]]
	equal(6, variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetData())
end)

test("the signature of an untyped function has the return types of all its calls", function()
	local analyzer = analyze[[
        local function test(a)
            return a
        end

        test(1)
        test("")
    ]]
	local func = variables.GetLocalOrGlobalValue(analyzer, LString("test"))
	equal("any", func:GetInputSignature():GetWithNumber(1).Type)
	local rets = func:GetOutputSignature()
	equal(true, rets:GetWithNumber(1):HasType("number"))
	equal(true, rets:GetWithNumber(1):HasType("string"))
end)

test("an untyped function returns what each call gives it, not what an earlier call did", function()
	local analyzer = analyze[[
        local function test(a)
            return a
        end

        test(1)

        local a = test(true)
    ]]
	local val = variables.GetLocalOrGlobalValue(analyzer, LString("a"))
	equal(true, val.Type == "symbol")
	equal(true, val:GetData())
end)

test("a returned number that is assigned to a local declared as string is an error", function()
	analyze(
		[[
        local function test(a)
            return a
        end

        local a: string = test(1)
    ]],
		"1{any}{mismatch}{any}string"
	)
end)

test("what a function called inside another one returns is not a return value of the outer one", function()
	local analyzer = analyze[[
        local function b()
            (function() return 888 end)()
            return 1337
        end

        local c = b()
    ]]
	local c = variables.GetLocalOrGlobalValue(analyzer, LString("c"))
	equal(1337, c:GetData())
end)

test("several values returned by a function in a field of a returned table can be assigned and returned again", function()
	local analyzer = analyze[[
        function f1()
            return { data = function () return 1, 2, 3 end }
        end

        function f2()
            local one, two, three
            local data = f1().data
            one, two, three = data()
            return one, two, three
        end

        local a,b,c = f2()
    ]]
	local a = variables.GetLocalOrGlobalValue(analyzer, LString("a"))
	local b = variables.GetLocalOrGlobalValue(analyzer, LString("b"))
	local c = variables.GetLocalOrGlobalValue(analyzer, LString("c"))
	equal(1, a:GetData())
	equal(2, b:GetData())
	equal(3, c:GetData())
end)

test("a function with typed parameters and no return type has the inferred number in its signature", function()
	analyze[[
		local function test(a:number,b: number)
			return a + b
		end

		test(1,1)

		attest.equal(test, nil as function=(_:number, _:number)>(number))
	]]
end)

-- TODO: looks off, the comments say that val is "" or 1, but the attest expects only 1
test("an earlier return in an uncertain branch is not in what a function called after it returns", function()
	analyze[[
		local a = function()
			if Any() then
				-- the return value here sneaks into val
				return ""
			end

			-- val is "" | 1
			local val = (function() return 1 end)()

			attest.equal(val, 1)

			return val
		end

		attest.equal(a(), _ as 1 | "")
	]]
end)

test("a function picked with and and or by an argument is the one that is returned", function()
	analyze[[
		local function foo()
			return "foo"
		end

		local function bar()
			return "bar"
		end

		local function genfunc(name)
			local f = name == "foo" and foo or bar
			return f
		end

		local f = genfunc("foo")
		attest.equal(f(), "foo")
	]]
end)

test("a field read with a string parameter gives any of the values or nil, the same in every call", function()
	analyze[[
		local type Token = {
			type = string,
			value = string,
		}

		local tbl = {
			foo = 1,
			bar = 2,
			faz = 3,
		}

		local function foo(arg: Token)
			return tbl[arg.value]
		end

		attest.equal(foo({value = "test", type = "lol"}), _ as 1|2|3|nil)
		attest.equal(foo({value = "test", type = "lol"}), _ as 1|2|3|nil)
	]]
end)

test("a function that only returns true in an uncertain branch returns true or nil", function()
	analyze[[
		local function test()
			if Any() then
				return true
			end
		end

		local x = test()
		attest.equal(x, _ as nil | true)
	]]
end)

-- TODO: might be a duplicate of "a call after an uncertain early return gives only what the function returns after assert of true"
-- TODO: looks off, fmt is never called, so the error in it has nothing to do with what node is
test("a function that asserts true before its return gives only what it returns", function()
	analyze[[
		local function fmt(str: string)
			if math.random() > 0.5 then
				error("!")
			end
		end

		local function StartNode()
			assert(true)
			return 1337
		end

		local function ResolvePath()
			local node = StartNode()
			attest.equal(node, 1337)
		end
	]]
end)

test("an assert that might throw before the return does not add nil to what a call gives", function()
	analyze[[
		local function foo()
			assert(math.random() > 0.5)
			return 1337
		end

		local function ReadIdentifier()
			if math.random() > 0.5 then return nil end
			local node = foo()

			attest.equal(node, 1337)
		end
	]]
end)

test("a call after an uncertain early return gives only what the function returns after assert of true", function()
	analyze[[
		local function foo()
			assert(true)
			return 1337
		end

		local function ReadIdentifier()
			if math.random() > 0.5 then return nil end
			local node = foo()

			attest.equal(node, 1337)
		end
	]]
end)

test("a key can be added to the table that a function without a declared return type returns", function()
	analyze[[
		local function make()
			return {x = 1}
		end
		local u = make()
		u.y = true
		attest.equal(u.y, true)
	]]
end)

-- TODO: might be a duplicate of "a call that returns values and an empty ... gives only its first value when it is not the last one assigned"
test("a call that is not the last value assigned gives only its first value", function()
	analyze[[
		local function test()
			return 1,2
		end

		local a,b,c = test(), 3
		attest.equal(a, 1)
		attest.equal(b, 3)
		attest.equal(c, nil)
	]]
end)

test("a call that returns values and an empty ... gives only its first value when it is not the last one assigned", function()
	analyze[[
		local function test(...)
			return 1,2,3, ...
		end

		local A, B, C, D = test(), 4

		attest.equal(A, 1)
		attest.equal(B, 4)
		attest.equal(C, nil)
		attest.equal(D, nil)
	]]
end)

test("a call of an any gives any for every value", function()
	analyze[[
		local a,b,c = Any()
		attest.equal(a, _ as any)
		attest.equal(b, _ as any)
		attest.equal(c, _ as any)
	]]
end)

test("a call of a function type that returns two unions gives each of them", function()
	analyze[[
		local foo: function=()>(true | false, string | nil)
		local ok, err = foo()
		attest.equal(ok, _ as true | false)
		attest.equal(err, _ as nil | string)
	]]
end)

-- TODO: looks off, what is attested are only the declared return types, so a wrong value of the right type would not be noticed
test("a call that is not the last value returned gives its first value, and ... too", function()
	analyze[[
		local function two(): string | nil, number | nil
			return "a", 1
		end

		local function f(): string | nil, number | nil
			return two(), 2
		end

		local function g(...: ...number): number, string
			return ..., "x"
		end

		attest.equal(f(), _ as string | nil)
		attest.equal(select(2, f()), _ as number | nil)
		attest.equal(select(2, g(1, 2)), _ as string)
	]]
end)

test("a call after the first gives what the first one returned, also the values at the end that can be nil", function()
	analyze[[
		local function optional(x: number)
			return 1, _ as nil | string, _ as any
		end

		for _ = 1, 2 do
			local a, b, c = optional(1)
			attest.equal(a, 1)
			attest.equal(b, _ as nil | string)
			attest.equal(c, _ as any)
		end

		local a, b, c = optional(1)
		attest.equal(a, 1)
		attest.equal(b, _ as nil | string)
		attest.equal(c, _ as any)
	]]
end)

test("an if in a branch that might not be run, whose branches all return, only ends that branch", function()
	for _, body in ipairs({
		"if a then if b then return 1 else return 2 end end",
		"if a then do if b then return 1 else return 2 end end end",
		"if a then if b then return 1 else error('x') end end",
		"if a then if b then return 1 elseif c then return 2 else return 3 end end",
		"if a then if b then return 1 else if c then return 2 else return 3 end end end",
		"for i = 1, 10 do if a then if b then return 1 else return 2 end end end",
	}) do
		analyze(
			"local function f(a: boolean, b: boolean, c: boolean): number " .. body .. " return nil + 1 end",
			"nil %+ 1 is not a valid binary operation"
		)
	end
end)

test("when every way through the if returns, what is after it is not run", function()
	for _, body in ipairs({
		"if a then return 1 else if b then return 2 else return 3 end end",
		"if a then if b then return 1 else return 2 end else return 3 end",
		"if a then if b then return 1 else return 2 end else if c then return 3 else return 4 end end",
		"if a then do if b then return 1 else return 2 end end else return 3 end",
	}) do
		analyze(
			"local function f(a: boolean, b: boolean, c: boolean): number " .. body .. " return nil + 1 end"
		)
	end
end)

test("a call gives the literal sum that the function returns", function()
	local analyzer = analyze[[
        local function test()
            return 1+2+3
        end
        local a = test()
    ]]
	local v = variables.GetLocalOrGlobalValue(analyzer, LString("a"))
	equal(6, v:GetData())
end)

test("a call of a function that returns three values gives each of them to a local", function()
	local analyzer = analyze[[
        local function test()
            return 1,2,3
        end
        local a,b,c = test()
    ]]
	equal(1, variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetData())
	equal(2, variables.GetLocalOrGlobalValue(analyzer, LString("b")):GetData())
	equal(3, variables.GetLocalOrGlobalValue(analyzer, LString("c")):GetData())
end)

test("untyped functions that call each other in a function that nothing calls return the literal sum", function()
	analyze[[
		return function()

			local function foo(x)
				return x+3
			end

			local function bar(x)
				return foo(3)+x
			end

			local function faz(x)
				return bar(2)+x
			end

			attest.equal(faz(1), 9)
		end
	]]
end)

test("a function that returns its parameter gives the literal of the call, assigned in an if that runs", function()
	analyze[[
		local a = 1+2+3+4
		local b = nil

		local function foo(foo)
			return foo
		end

		if a then
			b = foo(a+10)
		end

		attest.equal(b, 20)
		attest.equal(a, 10)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a method that returns several sums can be assigned to several locals", function()
	analyze[[
		local META = {}
		META.__index = META

		function META:Test(a,b,c)
			return 1+c,2+b,3+a
		end

		local a,b,c = META:Test(1,2,3)
	]]
end)

test("a function that returns 1 or false gives 1 when it is called with true, which can be added to", function()
	analyze[[
		local function test(a)
			if a then
				return 1
			end

			return false
		end

		local res = test(true)

		if res then
			local a = 1 + res

			attest.equal(a, 2)
		end
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a function can return one value or three depending on its argument", function()
	analyze[[
		local a = function(b)
			if b then
				return true
			end
			return 1,2,3
		end

		a(false)
		a(true)
	]]
end)

test("a call gives what the else returns for its argument, not what an earlier call returned from the if", function()
	analyze[[
		function aaa(ok)
			if ok then
				return 2
			else
				return "hello"
			end
		end

		aaa(true)
		local ag = aaa(false)

		attest.equal(ag, "hello")
	]]
end)

test("a function that joins its untyped parameters with .. returns the literal string", function()
	analyze[[
		function prefix (w1, w2)
			return w1 .. ' ' .. w2
		end

		attest.equal(prefix("hello", "world"), "hello world")
	]]
end)

test("a literal string that a call returns can be the key of a table", function()
	analyze[[
		function prefix (w1, w2)
			return w1 .. ' ' .. w2
		end

		local w1,w2 = "foo", "bar"
		local statetab = {["foo bar"] = 1337}

		local test = statetab[prefix(w1, w2)]
		attest.equal(test, 1337)
	]]
end)

test("a method that returns nothing gives nil when it is assigned to a local", function()
	analyze[[
		local pl = {IsValid = function(self) end}
		local a = pl:IsValid()
		attest.equal(a, nil)
	]]
end)
