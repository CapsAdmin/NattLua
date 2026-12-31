local LString = require("nattlua.types.string").LString
local variables = require("nattlua.analyzer.base.variables")

test("a type function can return several values, which are assigned to several locals", function()
	local analyzer = analyze([[
            -- should return a tuple with types
            local type test = function()
                return 1,2,3
            end

            local a,b,c = test()
        ]])
	equal(1, variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetData())
	equal(2, variables.GetLocalOrGlobalValue(analyzer, LString("b")):GetData())
	equal(3, variables.GetLocalOrGlobalValue(analyzer, LString("c")):GetData())
end)

-- TODO: looks off, the expected error is only "test", which is also the name of the function in the code that every error message shows, so any other error matches it too
test("a call of error in a type function is reported", function()
	analyze(
		-- should be able to error
		[[
	        local type test = function()
	            error("test")
	        end

	        test()
	    ]],
		"test"
	)
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a type function with untyped ... that returns nothing can be given its own result", function()
	analyze[[
		local type test = function(...) end
		local a = {}
		a[1] = true
		a[2] = false
		test(test(a))
	]]
end)

test("a type function called with < and > in runtime code gives both of the arguments that it returns", function()
	analyze[[
		local function foo<|a: any, b: any|>
			return a, b
		end

		local x, y = foo<|1, 2|>
		attest.equal(x, 1)
		attest.equal(y, 2)
	]]
end)

test("a list given to a List parameter keeps its literal values when it is given on to another type function", function()
	analyze[[
		local function bar<|foo: List<|number|>|>
			attest.equal(foo, {1, 2, 3})
		end

		local function test<|foo: List<|number|>|>
			bar(foo)
		end

		test<|{1, 2, 3}|>
	]]
end)

test("calling an undefined generic in a type expression is an error", function()
	analyze(
		[[
	    -- calling an undefined generic in a type expression should report it
	    local x = 1 as UNDEFINED<||>
	]],
		"type \"UNDEFINED\" {not_defined}"
	)
end)

test("calling an undefined generic with an argument in a cast of a call is an error", function()
	analyze(
		[[
	    local function f() end
	    local x = f() as UNDEFINED<|1|>
	]],
		"type \"UNDEFINED\" {not_defined}"
	)
end)

test("a type function that calls itself with what it is called with is what that call returns", function()
	analyze[[
		local function Tree<|X: any|> return {item = X, [number] = Tree<|X|>} end
		local t = _ as Tree<|number|>
		attest.equal(t[1].item, _ as number)
		attest.equal(t[1][1][1].item, _ as number)
	]]
end)

test("a type function that calls itself in a union with nil has the same type in the field once nil is checked", function()
	analyze[[
		local function Node<|T: any|> return {value = T, next = Node<|T|> | nil} end
		local n = _ as Node<|string|>
		local next = n.next
		if next then attest.equal(next.value, _ as string) end
	]]
end)

test("a type function that calls itself with other arguments is called again", function()
	analyze[[
		local function Pair<|A: any, B: any|> return {a = A, b = B, swapped = Pair<|B, A|>} end
		local p = _ as Pair<|number, string|>
		attest.equal(p.swapped.a, _ as string)
		attest.equal(p.swapped.swapped.a, _ as number)
	]]
end)

test("a type function that calls itself with a lower number stops at the condition that returns something else", function()
	analyze[[
		local function Count<|n: number|>
			if n == 0 then return "done" end
			return Count<|n - 1|>
		end
		attest.equal<|Count<|3|>, "done"|>
	]]
end)

test("type functions can refer to each other when one of them is declared as deferred first", function()
	analyze[[
		local type Visitor = deferred
		local function Callbacks<|S: any, T: any|> return {after = function=(S, T)>(T), visitor = Visitor<|S, T|> | nil} end
		type Visitor = function<|S: any, T: any|> return {cbs = Callbacks<|S, T|>} end
		local v = _ as Visitor<|string, number|>
		attest.equal(v.cbs.after("a", 1), _ as number)
		local inner = v.cbs.visitor
		if inner then attest.equal(inner.cbs.after("a", 1), _ as number) end
	]]
end)

test("several values can be given to any and to a union of type functions, and are an error for a table and a number", function()
	local two = "local function two<||> return 1, 2 end\n"
	analyze(two .. [[
		local type T = any
		local type x = T<|two<||>|>
		attest.equal(x, _ as any)
	]])
	analyze(two .. [[
		local function first<|a: any|> return a end
		local function second<|a: any, b: any|> return b end
		local type T = first | second
		attest.equal(T<|two<||>|>, first<|two<||>|>)
	]])
	analyze(two .. "local type x = {a = 1}<|two<||>|>", "has no key __call")
	analyze(two .. "local type T = {a = 1} local type x = T<|two<||>|>", "has no key __call")
	analyze(two .. "local type T = 5 local type x = T<|two<||>|>", "5 cannot be called")
end)

test("a type from outside is the same in a type function that is called in a table", function()
	analyze[[
		local type IToken = {type = string}

		local analyzer function test(x: any) end

		local analyzer function lol(x: any) end

		local function Token<||>
			local x = IToken
			attest.equal<|x, {type = string}|>
			attest.equal<|IToken, {type = string}|>
		end

		test<|{Token<||>}|>
	]]
end)

test("a function declared as a local type that calls error reports it when it is called at runtime", function()
	analyze(
		[[
	    local type should_error = function()
	        error("the error")
	    end

	    should_error()
	]],
		"the error"
	)
end)

test("the code after a call to a function that has a type function in its return type is analyzed", function()
	local d = diagnose_one[=[
		local type function Wrapper<|T: any|>
			return {value = T}
		end

		local function ok(value: number): Wrapper<|number|>
			return {value = value}
		end

		local r = ok(42)
		local y: string = 2
	]=]
	equal(d.text, "2")
end)
