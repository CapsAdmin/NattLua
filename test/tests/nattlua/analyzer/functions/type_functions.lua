-- TODO: looks off, nothing is ever put in pool, so at runtime tk is nil and tk.foo throws
test("return_type of a ref parameter gives the declared type that the given function returns", function()
	analyze[[
		local type Type = "foo" | "bar"
		local type Object = {
			foo = Type,
			--[1337] = 1, TODO, this should error
		}

		local table_pool = function(alloc: ref (function=()>({[string] = any})))
			local pool = {} as {[number] = return_type<|alloc|>[1]}
			return function()
				return pool[1]
			end
		end

		local tk = table_pool(function() return { foo = "foo" } as Object end)()
		tk.foo = "bar"
		attest.equal<|tk.foo, Type|>
	]]
end)

test("an analyzer function gives the literals its body returns, and its type is the signature it is declared with", function()
	analyze[[
		local analyzer function foo(n: number): number, string
			return types.LNumber(1337), types.LString("foo")
		end

		local x,y = foo(1)
		attest.equal(x, 1337)
		attest.equal(y, "foo")

		attest.equal<|foo, function=(number)>(number, string)|>
	]]
end)

test("an analyzer function that is given nil for a number is an error, and the call still gives the return type", function()
	analyze[[
		local analyzer function f(x: number)
			return types.Number()
		end

		attest.expect_diagnostic<|"error", "nil {mismatch} number"|>
		local x = f(nil)
		attest.equal(x, _ as number)
	]]
end)

test("a type function called at runtime with nil for a number is an error, and the call still gives what it returns", function()
	analyze[[
		local function f<|x: number|>
			return number
		end

		attest.expect_diagnostic<|"error", "nil {mismatch} number"|>
		local x = f(nil)
		attest.equal(x, _ as number)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("an analyzer function takes an empty table as a list of any and a narrowed number as any type but nil", function()
	analyze[[
		local analyzer function test(tbl: List<|any|>, pos_val: AllTypesUnion ~ nil, val_: AllTypesUnion) -- as a side effect, this also tests if AllTypesUnion ~ nil creates a new AllTypesUnion and doesn't mutate it

		end

		local function SplitHeader(header: string, ...: ...string)
			header = header:gsub("/%*.-%*/", "")
			local found = {}

			for _, what in ipairs({...}) do
				local _, stop_pos = header:find(".-" .. what)

				if stop_pos then
					stop_pos = stop_pos - #what
					test(found, stop_pos)
				end
			end
		end
	]]
end)

test("an analyzer function can call a function that another one stored, with the ... it is given", function()
	analyze[[
		local analyzer function create(func: Function)
			local t = types.Table()
			t.func = func
			return t
		end

		local analyzer function call(obj: any, ...: ...any)
			call_operator.Call(analyzer, obj.func, types.Tuple({...}))
		end

		local co = create(function(a,b,c)
			attest.equal(a, 1)
			attest.equal(b, 2)
			attest.equal(c, 3)
		end)

		call(co,1,2,3)
	]]
end)

test("an argument left out for an any parameter of an analyzer function is any", function()
	analyze[[
		local analyzer function foo(a: any)
			assert(a.Type == "any")
		end

		foo()
	]]
end)

test("nil given to an any parameter of an analyzer function is nil", function()
	analyze[[
		local analyzer function foo(a: any)
			assert(a.Type == "symbol")
			assert(a:GetData() == nil)
		end

		foo(nil)
	]]
end)

test("a function that an analyzer function returns can be called right away", function()
	_G.LOL = nil
	analyze[[
        local analyzer function test()
            return function() _G.LOL = true end
        end
        
        -- make sure the tuple is unpacked, otherwise we get "cannot call tuple"
        test()()
    ]]
	assert(_G.LOL == true)
	_G.LOL = nil
end)

-- TODO: might be a duplicate of "calls, returns and ... used in many ways in one program give their values and not tuples" in tuples.lua
test("what an analyzer function returns is put in a table field as a value and not as a tuple", function()
	analyze[[
		local analyzer function foo()
			return 1
		end

		local a = {
			foo = foo()
		}

		§assert(env.runtime.a:Get(types.LString("foo")).Type ~= "tuple")
	]]
end)

test("an analyzer function can return several values", function()
	analyze[[
		local type test = analyzer function()
			return 11,22,33
		end

		local a,b,c = test()

		attest.equal(a, 11)
		attest.equal(b, 22)
		attest.equal(c, 33)
	]]
end)

test("an argument can be left out of a call to an analyzer function with untyped parameters", function()
	local analyzer = analyze[[
        local type foo = analyzer function(a, b)
            return a, b
        end

        foo(1)
    ]]
end)

test("function types stored by a type function are all joined when the parameter that picks one is not literal", function()
	analyze[=[
		local type declared = {}

		local events = {}

		local analyzer function FunctionFromTuples(arg: any, ret: any)
			if arg.Type ~= "tuple" then arg = types.Tuple({arg})  end -- TODO
			if ret.Type ~= "tuple" then ret = types.Tuple({ret})  end -- TODO
			return types.Function(arg, ret)
		end

		function events.Declare<|event_name: string, arguments: any, return_types: any|>
			declared[event_name] = FunctionFromTuples<|arguments, return_types|>
		end

		events.Declare<|"message", (string,), (boolean, string) | (number,)|>
		events.Declare<|"update", (number,), (boolean,)|>

		function events.AddListener(event_name: keysof<|declared|>, listener: declared[event_name])
			attest.equal(event_name, _ as "message" | "update")
			attest.equal(listener, _ as (function=(number | string)>((false | true | (false | true, string) | (number,)))))
		end

		events.AddListener("message", function(data)
			attest.equal(data, _ as number | string)
			return 1337
		end)
	]=]
end)

test("a ref parameter that is a literal name picks the one function type that was stored with that name", function()
	analyze[=[
		local type declared = {}

		local events = {}

		local analyzer function FunctionFromTuples(arg: any, ret: any)
			if arg.Type ~= "tuple" then arg = types.Tuple({arg})  end -- TODO
			if ret.Type ~= "tuple" then ret = types.Tuple({ret})  end -- TODO
			return types.Function(arg, ret)
		end

		function events.Declare<|event_name: string, arguments: any, return_types: any|>
			declared[event_name] = FunctionFromTuples<|arguments, return_types|>
		end

		events.Declare<|"message", (string,), (boolean, string) | (number,)|>
		events.Declare<|"update", (number,), (boolean,)|>

		function events.AddListener(event_name: ref (keysof<|declared|>), listener: declared[event_name])
			attest.equal(event_name, _ as "message")
			attest.equal(listener, _ as (function=(string)>((boolean, string) | (number,))))
		end

		events.AddListener("message", function(data) attest.equal(data, _ as string) return 1337 end)
	]=]
end)

test("a type function can return something else depending on whether its argument is a superset of a type", function()
	analyze[[
		local function TypeToString<|T: any|>
			if T supersetof number then
				return "number"
			end
			return "other"
		end

		local type a = TypeToString<|number|>
		attest.equal<|a, "number"|>

		local type b = TypeToString<|string|>
		attest.equal<|b, "other"|>
	]]
end)

test("a tuple that a type function returns is checked against the declared return type", function()
	analyze(
		[[
	    local function f<|a: any, b: any|>: ((number, number), (number, string))
	        return a, b
	    end

	    local type a, b = f<|("x", 2), (1, "y")|>
	]],
		"return #1: %(\"x\", 2%) does not match %(number, number%)"
	)
end)

test("a type function called at runtime with more arguments than it has parameters is an error", function()
	analyze([[
		local function read<|a: any|> end

		read(1, 2)
	]], "2 {mismatch}")
end)

test("a ... typed as number and not ...number in a type function only takes one argument in a runtime call", function()
	analyze(
		[[

		local function read<|...: number|>
			attest.equal(..., _ as (1, 2))
		end

		read(1, 2)
	]],
		"2 {does_not_exist}"
	)
end)

test("a ...number of a type function called at runtime is all the literals, and can be assigned to several locals", function()
	analyze[[
		local function read<|...: ...number|>
			local x, y = ...
			attest.equal(x, 1)
			attest.equal(y, 2)
			local z = ...
			attest.equal(z, _ as (1, 2))
		end

		read(1, 2)
	]]
end)

test("a type function called at runtime can go over its ... by index and return a type for each argument", function()
	analyze[[
		local function read<|...: ...$"%**[Lanl].*" | number|>
			local out = {}

			for i = 1, select("#", ...) do
				local v = ...[i]

				if type(v) == "number" then
					out[i] = number
				else
					out[i] = string
				end
			end

			return table.unpack(out)
		end

		local x, y, z, w = read("line", 1, 2, "all")
		attest.equal(x, _ as string)
		attest.equal(y, _ as number)
		attest.equal(z, _ as number)
		attest.equal(w, _ as string)
	]]
end)

test("a type function called at runtime can give its ... on to another type function that returns a type for each", function()
	analyze[[
			local function read2<|...: ...$"%**[Lanl].*" | number|>
			local out = {}

			for i = 1, select("#", ...) do
				local v = ...[i]

				if type(v) == "number" then
					out[i] = number
				else
					out[i] = string
				end
			end

			return table.unpack(out)
		end

		local function read<|...: ...any|>
			return read2<|...|>
		end

		local x, y, z, w = read("line", 1, 2, "all")
		attest.equal(x, _ as string)
		attest.equal(y, _ as number)
		attest.equal(z, _ as number)
		attest.equal(w, _ as string)
	]]
end)

-- TODO: looks off, the local type a is not used
test("an analyzer function that returns the types string and number gives any string and any number", function()
	analyze[[
		local a: string = "1"
		local type a = string | number | (boolean | string)

		local type type_func = analyzer function(a: any,b: any,c: any) return types.String(), types.Number() end
		local a, b = type_func(a,2,3)
		attest.equal(a, _ as string)
		attest.equal(b, _ as number)
	]]
end)

test("an analyzer function that returns its argument can be called in the type of a local", function()
	analyze[[
		local type lol = analyzer function(a: string) return a end
		local a: lol<|string|>
		attest.equal(a, _ as string)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("an analyzer function can be declared without being called", function()
	analyze[[
		local analyzer function identity(a: any)
			return a
		end
	]]
end)
