-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("parameters declared as any can be given a number and a string", function()
	analyze([[
        local function test(b: any, a: any)

        end

        test(123, "a")
    ]])
end)

test("an argument that is not what its parameter is declared as is an error, for literal types and number", function()
	analyze(
		[[
        local function test(a: 1)

        end

        test(2)
    ]],
		"2 {mismatch} 1"
	)
	analyze(
		[[
        local function test(a: number)

        end

        test("a")
    ]],
		"\"a\"{any}{mismatch}{any}number"
	)
	analyze(
		[[
        local function test(a: number, b: 1)

        end

        test(5123, 2)
    ]],
		"2 {mismatch} 1"
	)
	analyze(
		[[
        local function test(b: 123, a: number)

        end

        test(123, "a")
    ]],
		"\"a\"{any}{mismatch}{any}number"
	)
end)

test("calling a union of functions and a number is an error", function()
	analyze(
		[[
        local type test = function=(boolean, boolean)>(number) | function=(boolean)>(string) | number

        test(true, true)
    ]],
		"union .- contains uncallable object number"
	)
end)

-- TODO: looks off, it is pending without a reason, and luajit gives another error, attempt to compare nil with number
test("pcall of a function that throws returns false and the error", function()
	pending("pcall", function()
		analyze[[
	        local ok, err = pcall(function()
	            local a, b = 10.5, nil
	            return a < b
	        end)

	        attest.equal(ok, _ as false)
	        attest.equal(err, _ as "not a valid binary operation")
	    ]]
	end)
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("an argument can be left out when its parameter can be nil", function()
	analyze[[
		local function foo(str: boolean | nil)

		end

		foo()
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("an empty table can be given to a parameter with a field that can be nil", function()
	analyze[[
		local function foo(x: { foo = nil | number })

		end

		foo({})
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("the last argument of a function type can be left out when it can be nil", function()
	analyze[[
		local type foo = (function=(
			boolean | nil,
			boolean | nil,
			string,
			number | nil
		)>(nil))

		foo(true, nil, "")
	]]
end)

-- TODO: looks off, the attest is on what foo returns, which is a string whatever it is given
test("a list item that is asserted can be given to a string parameter", function()
	analyze[[
		local foo = function(s: string)
			return "code" as string
		end

		(function(arg: List<|string|>)
			local code = foo(assert(arg[1]))
			attest.equal(code, _ as string)
		end)(arg)
	]]
end)

test("a table that is cast to a type can be given to a parameter of that type", function()
	analyze[[
		local type Instruction = {number, number}
		local type InstructionList = {[number] = Instruction}

		local tbl = {} as InstructionList

		local function foo(x: InstructionList)

		end

		foo(tbl)
	]]
end)

test("a list with a number in it can not be given to a parameter that is a list of strings", function()
	analyze(
		[[
	    local function foo(out: List<|string|>)
	    end

	    local x = {"", "b", 1}
	    foo(x)
	]],
		"1 {mismatch} nil | string"
	)
end)

-- TODO: looks off, the expected error is only "does not match", which other messages have in them too
test("a call with an argument of the wrong type still gives the declared return type", function()
	analyze[[
		local function foo(n: number): string
			return "hello"
		end

		attest.expect_diagnostic<|"error", "{mismatch}"|>
		local x = foo("hello")
		attest.equal(x, _ as string)
	]]
end)

test("calling what a table has at a key that is any string is an error, as it can be nil", function()
	analyze(
		[[
	local tbl = {}
	tbl.test = function()
		local f = tbl[_ as string]
		return f()
	end
	]],
		"contains uncallable object nil"
	)
end)

-- TODO: looks off, what the call returns is not checked
test("an or of two functions can be called directly", function()
	analyze[[
		(math.floor or math.ceil)(_ as number)
	]]
end)

test("a function type that is given nil for a number is an error, and the call still gives the return type", function()
	analyze[[
		local type f = function=(x: number)>(number)
		attest.expect_diagnostic<|"error", "nil {mismatch} number"|>
		local x = f(nil)
		attest.equal(x, _ as number)
	]]
end)

-- a ref argument is what it is given, which it is a subset of, also when it is a table that has a key that is a string and keys that are not
test("a table with a string key and a key that is any string can be given to a parameter that is ref any", function()
	analyze[[
		local t = {a = 1}
		t[_ as string] = "x"

		local function f(x: ref any) return x end

		f(t)
	]]
end)

test("a table with functions at a string key and at any string can be given to a ref any parameter twice", function()
	analyze[[
		local t = {a = function(x: number) return x end}
		t[_ as string] = function() return 1 end

		local function f(x: ref any) return x end

		f(t)
		f(t)
	]]
end)

test("a function that was analyzed already still checks what it is given", function()
	analyze[[
		local function G(n: number) end
		G(1)
		attest.expect_diagnostic("error", "{mismatch} number")
		G("bad")
	]]
end)

-- TODO: looks off, the expected error is only "does not match", which other messages have in them too
test("a field of a table argument is still checked in the calls after the first", function()
	analyze[[
		local function F(o: {foo = number}) end
		F({foo = 1})
		attest.expect_diagnostic("error", "{mismatch}")
		F({foo = "bad"})
	]]
end)

test("the results of two method calls are passed on as the arguments of a third", function()
	analyze[[
		local META = {}

		function META:Foo()
			return 1
		end

		function META:Bar()
			return 2
		end

		function META:Faz(a, b)
			return a, b
		end

		local a,b = META:Faz(META:Foo(), META:Bar())
		attest.equal(a, 1)
		attest.equal(b, 2)
	]]
end)

test("arguments can be left out when their parameters can be nil", function()
	local analyzer = analyze[[
        local function foo(a: number, b: string | nil, c: boolean | nil)
            return a, b, c
        end

        local r1, r2, r3 = foo(1)
        -- no error means success for the missing arguments
    ]]
end)

-- TODO: looks off, the pattern expected for bar matches any mismatch, it does not say that nil is given for a number
test("leaving out an argument is an error when its parameter can not be nil", function()
	local analyzer = analyze[[
        local function foo(a: number, b: number)
            return a, b
        end

        -- attest.expect_diagnostic uses string.find, so we can use patterns
        attest.expect_diagnostic("error", "nil {mismatch} number")
        foo(1)

        -- TODO: a second call of foo with the wrong arguments is not reported, only the first one is

        local function bar(a: number, b: number)
            return a, b
        end

        -- Example of using a pattern
        attest.expect_diagnostic("error", "{any}{mismatch}{any}")
        bar(1)
    ]]
end)

test("an argument can be left out when its parameter is any", function()
	local analyzer = analyze[[
        local function foo(a: any, b: any)
            return a, b
        end

        foo(1)
    ]]
end)

-- TODO: looks off, tbl is only a type, so at runtime it is nil and writing foo to it would throw
test("an argument that is not a key of the table in keysof is an error", function()
	analyze(
		[[
	    local type tbl = {}
	    tbl.foo = 1337
	    local function test(key: ref keysof<|tbl|>)
	        return tbl[key]
	    end
	    attest.equal(test("bar"), 1337)
	]],
		"bar{any}{mismatch}{any}foo"
	)
end)

test("an argument that can be nil is checked for what else it can be", function()
	analyze[[
		local function same(x: string | nil): string | nil
			return x
		end

		local declared: function=(number | nil)>(nil)
		attest.expect_diagnostic("error", "argument #1.-does not match")
		declared(_ as string | nil)
		declared(_ as number | nil)
		declared()
	]]
end)

test("calling a local that can be nil is an error, and still gives what the function returns", function()
	analyze[[
		local x = _ as nil | function=()>(1)
		attest.expect_diagnostic<|"error", "uncallable object nil"|>
		local res = x()
		attest.equal(res, 1)
	]]
end)

test("calling a field that can be nil is an error, and still gives what the function returns", function()
	analyze[[
		local x = _ as {foo = nil | function=()>(1)}
		attest.expect_diagnostic<|"error", "uncallable object nil"|>
		local res = x.foo()
		attest.equal(res, 1)
	]]
end)

test("calling a method that can be nil is an error, and still gives what the method returns", function()
	analyze[[
		local x = _ as {foo = nil | function=(self: self)>(1)}
		attest.expect_diagnostic<|"error", "uncallable object nil"|>
		local res = x:foo()
		attest.equal(res, 1)
	]]
end)

test("a function can read a field of a global table that it is given through a local", function()
	analyze[[
		b = {}
		b.lol = 1

		local a = b

		local function foo(tbal)
			return tbal.lol + 1
		end

		local c = foo(a)

		attest.equal(c, 2)
	]]
end)

test("a global function can be called with literals and gives their sum", function()
	analyze[[
		function foo(a, b) return a+b end

		local a = foo(1,2)

		attest.equal(a, 3)
	]]
end)

test("a function defined with : and called with : gets the arguments after self", function()
	analyze[[
		local a = {}
		function a:lol(a,b,c)
			return a+b+c
		end
		attest.equal(a:lol(1,2,3), 6)
	]]
end)

test("a function defined with . and called with : gets the table as its first argument", function()
	analyze[[
		local a = {}
		function a.lol(_, a,b,c)
			return a+b+c
		end
		attest.equal(a:lol(1,2,3), 6)
	]]
end)

test("a function defined with . and called with . gets only the arguments of the call", function()
	analyze[[
		local a = {}
		function a.lol(a,b,c)
			return a+b+c
		end
		attest.equal(a.lol(1,2,3), 6)
	]]
end)
