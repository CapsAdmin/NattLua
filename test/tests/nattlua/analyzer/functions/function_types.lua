test("calling a union of functions gives what the one that takes those arguments returns", function()
	analyze[[
        local type test = function=(boolean, boolean)>(number) | function=(boolean)>(string)

        local a = test(true, true)
        local b = test(true)

        attest.equal(a, _ as number)
        attest.equal(b, _ as string)
    ]]
end)

test("a function type can return the same table type twice", function()
	analyze[[
		do
			type x = boolean | number
		end

		local type c = x
		local a: c
		local type b = {foo = a as any}
		local c: function=(a: number, w:number)>(b, b)

		attest.equal(
			c,
			nil as function=(number, number)>({foo = any}, {foo = any})
		)

		type x = nil
	]]
end)

test("the name of an argument in a function type can be used as its return types", function()
	analyze[[
		local x: function=(a: number)>(a, a)
		attest.equal(x, _ as function=(number)>(number, number))
	]]
end)

test("names of arguments and returns do not matter when function types are compared", function()
	analyze[[
		type lol = function =(foo: string, number)>(bar: string, string)

		attest.equal(lol, _ as function =(string, number)>(string, string))

		type lol = nil
	]]
end)

-- because the value is any, and thus potentially nil, this effectively means that the table is empty
-- this makes {[777] = 777} assignable to {}. this follows the same logic as tables with optional keys
test("a function that returns a table with a number key does not fit one that returns a table with string keys", function()
	analyze(
		[[
	    local table_pool = function(alloc: (function=()>({[string] = number})))
	        local pool = {} as {[number] = return_type<|alloc|>[1]}
	        return function()
	            return pool[1]
	        end
	    end

	    table_pool(function() return { [777] = 777 } end)()
	]],
		"return #1: { %[777%] = 777 } {mismatch} { %[string%] = number }"
	)
end)

test("the unpacked Parameters of a function type give a function type that is equal to it", function()
	analyze[[
		local func: function=(number, string)>(nil)
		local x: function=(unpack<|Parameters<|func|>|>)>(nil)
		attest.equal(x, func)
	]]
end)

test("a function can not be given to a field whose function type has another type for one of its parameters", function()
	analyze(
		[[
	    -- a function that says what it takes keeps it when it is given to a field of a function type, and is checked
	    local function two(a: number, b: string): number | nil return nil end
	    local x: {after = function=(number, number, boolean)>(number | nil)} = {after = two}
	]],
		"field \"after\" {mismatch}"
	)
end)

test("a function can not be given to a field whose function type has fewer arguments than it needs", function()
	analyze(
		[[
	    local function two(a: number, b: string): number | nil return nil end
	    local x: {after = function=(number)>(number | nil)} = {after = two}
	]],
		"field \"after\" {mismatch}"
	)
end)

test("a function that takes fewer parameters ignores the rest of the arguments that a function type gives it", function()
	analyze[[
		local type CB = function=(number, string, boolean)>(number | nil)
		local function two(a: number, b: string): number | nil return nil end
		local function none(): number | nil return nil end
		local x: CB = two
		local y: {after = CB} = {after = two}
		local z: {after = CB} = {after = none}
	]]
end)

test("a union of functions is a set of overloads, the first that takes the arguments is called", function()
	analyze[[
		local f = _ as function=(number)>(1) | function=(string)>(2)
		attest.equal(f(1), 1)
		attest.equal(f("a"), 2)
		-- an argument that is a union is each of its members, which each take their overload
		attest.equal(f(_ as number | string), _ as 1 | 2)
		local g = _ as function=(1)>(2) | function=(number)>(1)
		attest.equal(g(1), 2)
		attest.equal(g(5), 1)
	]]
end)

test("calling a union of functions with an argument that none of them takes is an error", function()
	analyze([[
		local f = _ as function=(number)>(1) | function=(string)>(2)
		f(true)
	]], "no overload takes")
end)

test("calling a union of functions with a union is an error when none of them takes one of its members", function()
	analyze([[
		local f = _ as function=(number)>(1) | function=(string)>(2)
		f(_ as number | boolean)
	]], "no overload takes")
end)

test("analyzer functions are overloads too, they check the arguments against their signature", function()
	analyze[[
		local analyzer function a(x: number): number return 1 end
		local analyzer function b(x: string): string return "s" end
		local type f = a | b
		attest.equal(f(1), 1)
		attest.equal(f("x"), "s")
		attest.equal(f(_ as 1 | "x"), _ as 1 | "s")
	]]
end)

test("a set of overloads is a function of a type when one of its overloads is", function()
	analyze[[
		local f = _ as function=(number)>(number) | function=(string)>(string)
		local function g(cb: function=(number)>(number)) end
		g(f)
		local function h(cb: nil | function=(string)>(string)) end
		h(f)
	]]
end)

test("a set of overloads is not a function of a type when none of its overloads is", function()
	analyze([[
		local f = _ as function=(number)>(number) | function=(string)>(string)
		local function g(cb: function=(boolean)>(number)) end
		g(f)
	]], "argument #1: function=.-{mismatch} function=")
end)

test("an argument of a function type that is a cast has no name", function()
	analyze[[
		local f: function=({a = 1} as any, number)>(string)
		attest.equal(f("x", 1), _ as string)
	]]
end)

test("the argument after one that is a cast in a function type is checked against its own type", function()
	analyze(
		[[
		local f: function=({a = 1} as any, number)>(string)
		f("x", "y")
	]],
		"\"y\" does not match number"
	)
end)

test("function types with several parameters or returns in parentheses are compared like the ones without", function()
	for _, signature in ipairs({"number, string", "(number, string)"}) do
		analyze(
			"local f: function=()>(" .. signature .. ") = function(): number return 1 end",
			"%(number,%) {mismatch} {any}%(number, string%)"
		)
		analyze(
			"local f: function=(" .. signature .. ")>() = function(x: number, y: boolean) end",
			"%(number, false | true%) {mismatch} {any}%(number, string%)"
		)
		analyze("local f: function=()>(" .. signature .. ") = function(): " .. signature .. " return 1, 'x' end")
		-- a function that takes less ignores the rest
		analyze("local f: function=(" .. signature .. ")>() = function(x: number) end")
	end
end)

test("a function that returns more values than the function type has does not match it", function()
	analyze(
		"local f: function=()>(number) = function(): (number, string) return 1, 'x' end",
		"%(number, string%){any}{mismatch} %(number,%)"
	)
end)

test("untyped parameters of a function in a table are what a function type set on the table before says", function()
	analyze[[
		-- we need to say that lol has a contract so that we can mutate it
		local lol: {} = {}
		type lol.rofl = function=(number, string)>(string)

		function lol.rofl(a, b)
			attest.equal(a, _ as number)
			attest.equal(b, _ as string)
			return ""
		end
	]]
end)

test("untyped parameters of a function assigned to a local with a function type are what that type says", function()
	analyze[[
		local type signature = function=(string, boolean, number)>(string)
		local funca: signature = function(a, b, c)
			attest.equal(a, _ as string)
			attest.equal(b, _ as boolean)
			attest.equal(c, _ as number)
			return a
		end
	]]
end)

test("calling a union of function types gives the literal that the one that takes the arguments returns", function()
	analyze[[
		local type overloads = function=(number, string)>("ROFL") | function=(string, number)>("LOL")
		attest.equal(overloads(1, ""), "ROFL")
		attest.equal(overloads("", 1), "LOL")
	]]
end)

test("a call of a function type that returns ...Any gives the declared union for every value", function()
	analyze[[
		local type Boolean = true | false
		local type Number = -inf .. inf | nan
		local type String = $".*"
		local type Any = Number | Boolean | String | nil
		local type Table = {[exclude<|Any, nil|> | self] = Any | self}
		local type Function = function=(...Any)>(...Any)

		do
			-- At this point, Any does not include the Function and Table type.
			-- We work around this by mutating the type after its declaration

			local analyzer function extend_any(obj: any, func: any, tbl: any)
				obj:AddType(tbl)
				obj:AddType(func)
			end

			--extend_any<|Any, Function, Table|>
		end

		local a: Any
		local b: Boolean
		local a: String = "adawkd"

		local t: {
			[String] = Function,
		}

		local x,y,z = t.foo(a, b)

		attest.equal(x, _ as Any)
		attest.equal(y, _ as Any)
		attest.equal(z, _ as Any)
	]]
end)

test("a function can be declared by a local type of its name, and by another one after it is set to nil", function()
	analyze[[
		local type test = function=(a: number, b: string)>(1)

		function test(a, b)
			return 1
		end

		test(1, "")

		test = nil

		local type test = function=(boolean, boolean)>(number)

		local a = test(true, true)
		attest.equal(a, _ as number)
	]]
end)

test("the special field @CallCount of a function is how many times it was called, as a type", function()
	local diagnostics = diagnose[=[
		local function f() end
		local type before = f.@CallCount
		attest.equal(before, 0)
		f()
		local type after = f.@CallCount
		attest.equal(after, 1)
	]=]
	equal(#diagnostics, 0)
end)

test("a function without parameters and returns is equal to a function type without them", function()
	analyze[[
		local function test()

		end

		attest.equal(test, nil as function=()>())
	]]
end)

test("a call of a function type gives each of the values it is declared to return", function()
	analyze[[
		local type test = function=(a: number, b: string)>(boolean, number)

		local foo,bar = test(1, "")

		attest.equal(foo, nil as boolean)
		attest.equal(bar, nil as number)
	]]
end)

test("a function type in a table type can be called, also one that is added to the table type later", function()
	analyze[[
		local type lol = number

		local type math = {
			sin = function=(a: lol, b: string)>(lol),
			cos = function=(a: string)>(lol),
		}

		type math.lol = function=()>(lol)

		local a = math.sin(1, "")
		local b = math.lol()

		attest.equal(a, nil as number)
		attest.equal(b, nil as number)

		type math.lol = nil
	]]
end)

test("a union of functions in a field of a table type is called by how many arguments it is given", function()
	analyze[[
		local type foo = {
			bar = function=(a: boolean, b: number)>(true) | function=(a: number)>(false),
		}

		local a = foo.bar(true, 1)
		local b = foo.bar(1)

		attest.equal(a, nil as true)
		attest.equal(b, nil as false)
	]]
end)

test("a function type with a parameter that has no name can be called from a table type", function()
	analyze[[
		local type test = {
			sin = function=(number)>(number),
			cos = function=(number)>(number),
		}

		local a = test.sin(1)
	]]
end)

test("what a function without a return type returns is checked against the function type it is declared as", function()
	local cases = {
		"local f: function=(string)>(string) = function(a) return 1 end",
		"local f: function=(string)>(string) = function(a: string) return 1 end",
		"local t: {f = function=(string)>(string)} = {f = function(a) return 1 end}",
		"local t: {f = nil | function=(string)>(string)} = {f = function(a) return 1 end}",
	}

	for _, code in ipairs(cases) do
		local d = diagnose_one(code)
		equal(d.msg, phrased("return #1: 1 {mismatch} string"))
		equal(d.text, "1")
	end

	analyze([[local f: function=(string)>(string) = function(a) end]], "return #1: nil {mismatch} string")
	analyze[[local f: function=(string)>(nil | string) = function(a) end]]
end)

test("the untyped parameters of a function in a table are what the declared type of the table says", function()
	analyze[[
		local t: {f = nil | function=(string, number)>(string)} = {
			f = function(a, b)
				attest.equal(a, _ as string)
				attest.equal(b, _ as number)
				return a
			end,
		}
	]]
end)

test("what a function in a table in a table returns is checked against the type it is declared as", function()
	pending[[
		attest.expect_diagnostic("error", "return #1: 1 {mismatch} string")
		local t: {a = {f = function=(string)>(string)}} = {a = {f = function(a) return 1 end}}
	]]
end)

test("what a function that is returned from a function returns is checked against the return type", function()
	pending[[
		attest.expect_diagnostic("error", "return #1: 1 {mismatch} string")
		local function f(): function=(string)>(string) return function(a) return 1 end end
	]]
end)

test("a function that is written to a field that can be nil is typed by the function that the field is declared as", function()
	analyze[[
		local t: {f = nil | function=(string)>(string)} = {}
		t.f = function(a)
			attest.equal(a, _ as string)
			return a
		end
	]]
	analyze([[
		local t: {f = nil | function=(string)>(string)} = {}
		t.f = function(a) return 1 end
	]], "return #1: 1 {mismatch} string")
end)

test("a function that takes ... is not one with too many arguments for the field it is written to", function()
	analyze[[
		local t: {f = function=()>(number), g = nil | function=(number)>(number)} = {f = function() return 1 end}
		t.f = function(...) return 1 end
		t.g = function(a, ...) return 1 end
	]]
	analyze(
		[[
		local t: {g = nil | function=(number)>(number)} = {}
		t.g = function(a, b, ...) return 1 end
	]],
		"too many arguments"
	)
end)

test("a function whose type is known is compared with the type of the field it is written to, and not given it", function()
	for _, field in ipairs({"function=(string)>(number)", "nil | function=(string)>(number)"}) do
		local declared = "local t: {f = " .. field .. "} = {f = _ as function=(string)>(number)}\n"
		analyze(declared .. "t.f = _ as function=(string)>(number)")
		analyze(declared .. "t.f = _ as function=(string)>(string)", "{mismatch}")
		analyze(declared .. "t.f = function(a: string): string return a end", "{mismatch}")
		analyze(declared .. "t.f = function(a: number): number return a end", "string {mismatch} number")
	end
end)

test("what loadstring gives can be written to a field that is a function", function()
	analyze[[
		local t: {f = function=()>(number), g = nil | function=()>(number)} = {f = function() return 1 end}
		t.f = assert(loadstring("return 1"))
		t.g = assert(loadstring(_ as string))
	]]
end)
