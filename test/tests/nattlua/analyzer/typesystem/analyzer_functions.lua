-- TODO: looks off, only that a is not nil is checked, not what a, b, c and d are or how many times the function is called
test("the first argument is there in every call of an analyzer function that is given unions with literals and any", function()
	analyze[[
		local analyzer function F(a: string, b: string, c: nil | number, d: false | nil | true)
			assert(a ~= nil)
		end


		F(_ as "1976-W01-1 12:12:12.123" | string, _ as any, _ as 24 | number)
	]]
end)

test("an analyzer function is called for each member of a union when its parameter is number, and once when it is any", function()
	_G.test_var = 0
	analyze[[
        
        local analyzer function test(foo: number)
            -- when defined as number the function should be called twice for each number in the union
            
            _G.test_var = _G.test_var + 1
        end
        
        test(_ as 1 | 2)
    ]]
	assert(_G.test_var == 2)
	_G.test_var = 0
	analyze[[
        
        local analyzer function test(foo: any)
            -- when defined as anything, or no type it should just pass the union directly

            _G.test_var = _G.test_var + 1
        end
        
        test(_ as 1 | 2)
    ]]
	assert(_G.test_var == 1)
	_G.test_var = 0
	analyze[[
        
        local analyzer function test(foo: number | nil)
            -- if the only type added to the union is nil it should still be called twice
            _G.test_var = _G.test_var + 1
        end
        
        test(_ as 1 | 2)
    ]]
	assert(_G.test_var == 2)
	_G.test_var = nil
end)

test("the scope of an analyzer function is the one it was made in and not the one it is called in", function()
	analyze[[
		local type lol = 2

		local analyzer function test()
			assert(env.typesystem.lol:GetData() == 2)
		end

		do
			local type lol = 1
			test()
		end
	]]
end)

test("three unions given to the ... of an analyzer function are three arguments", function()
	analyze[[
		local analyzer function test(...: ...any)
			assert(select("#", ...) == 3)
		end
			local x = _ as nil | true
			local y = _ as nil | true
			local z = _ as nil | true

			test(x, y, z)
	]]
end)

test("a call that returns ...any gives an analyzer function one any and nothing for the arguments after it", function()
	analyze[[
		local analyzer function test(...: ...any)
			local a,b,c = ...
			assert(a.Type == "any")
			assert(not b)
			assert(not c)
		end

		local type F = function=()>(...any)

		test(F())
	]]
end)

test("leaving out an argument of an analyzer function that is declared as string is an error", function()
	analyze[[
		local analyzer function test(str: string, pattern: string) end

		attest.expect_diagnostic("error", "index 2 {does_not_exist}")
		test("foo")
	]]
end)

test("what an analyzer function gives that has no type is an error that says what it is", function()
	analyze(
		[[
	    analyzer function weird()
	        return io.stdout
	    end

	    local x = weird()
	]],
		"NYI userdata"
	)
end)

test("an analyzer function can merge the function types in a union to one with the arguments and returns of all", function()
	analyze([[
		local analyzer function test(a: any, b: any)
			local arg = types.Tuple()
			local ret = types.Tuple()

			for _, func in ipairs(a:GetData()) do
				if func.Type ~= "function" then return false end

				arg:Merge(func:GetInputSignature())
				ret:Merge(func:GetOutputSignature())
			end

			local f = types.Function(arg, ret)

			assert(shared.Equal(f, b))
		end
		local type A = function=(string)>(number)
		local type B = function=(number)>(boolean)
		local type C = function=(number | string)>(boolean | number)

		test<|A|B, C|>
	]])
end)

test("an analyzer function that is given unions returns what it gives for each member, also when one is a range", function()
	analyze[[
		local analyzer function test(x: number, b: boolean, x2: number)

			return x:IsLiteral() and math.abs(x:GetData()) or types.Number(), not b, x2:IsLiteral() and math.abs(x2:GetData()) or types.Number()
		end

		local x = _ as 1337 | 666 | (-10 .. -5)
		local a, b, c = test(x, true, _ as x)
		attest.equal(a, _ as 10 | 1337 | 5 | 666 | number)
		attest.equal(b, false)
		attest.equal(c, a)
	]]
end)

test("the base types can be declared with symbols, ranges and patterns, and an analyzer function that adds to a union", function()
	analyze[[
        local type Symbol = analyzer function(T: string)
            return types.Symbol((loadstring or load)("return " .. T:GetData())(), true)
        end
        
        -- primitive types
        local type Nil = Symbol("nil")
        local type True = Symbol("true")
        local type False = Symbol("false")
        local type Boolean = True | False
        local type Number = -inf .. inf | nan
        local type String = $".-"
        
        -- the any type is all types, but we need to add function and table later
        local type Any = Number | Boolean | String | Nil
        local type Function = function=(...Any)>(...Any)
        local type Table = {[Any] = Any}
        
        local analyzer function AddToUnion(union: any, what: any)
            -- this modifies the existing type rather than creating a new one
            union:AddType(what)
        end
        AddToUnion<|Any, Table|>
        AddToUnion<|Any, Function|>

        -- if the union sorting algorithm changes, we probably need to change this
        local analyzer function check()
            local a = tostring(env.typesystem.Any)
            local b = "$\".-\" | -inf..inf | false | function=((current_union,)*inf,)>((current_union,)*inf,) | nan | nil | true | { [current_union] = current_union }"
            if a ~= b then
                print(a)
                print(b)
                error("signatures dont' match!")
            end
        end
        check<||>
        

        local str: String = "asdasdawd"
        local b: Boolean = true
        local b: Boolean = false

        local tbl: Table = {
            foo1 = true,
            bar = false,
            asdf = "asdf",
            --[{foo2 = "bar"}] = "aaaaa",
            --[{foo3 = "bar"}] = {[{1}] = {}},
        }

        local type Foo = Symbol("asdf")
        attest.equal<|Foo == "asdf", false|>
    ]]
end)

test("an analyzer function that returns nothing is nil in a comparison", function()
	analyze[[
		local analyzer function nothing()
			return -- return nothing, not even nil
		end

		-- when using in a comparison, the empty tuple should become a nil value instead
		local a = nothing() == nil

		attest.equal(a, true)
	]]
end)

test("an analyzer function that returns a string is an error when it is declared to return a number", function()
	analyze(
		[[
	    local analyzer function test(foo: number): number
	        return "foo"
	    end

	    local x = test(1)
	]],
		[["foo"{any}{mismatch}{any}number]]
	)
end)

test("an analyzer function that returns more values than it is declared to is an error", function()
	analyze(
		[[
	    local analyzer function test(foo: number): number
	        return 1, 2
	    end

	    local x = test(1)
	]],
		[[index 2 {does_not_exist}]]
	)
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("an analyzer function without a declared return type can return more values than are used", function()
	analyze[[
		local analyzer function test(foo: number)
			return 1, 2
		end

		local x = test(1)
	]]
end)

test("a lua table that an analyzer function returns is a table with its literal values", function()
	analyze[[
		local analyzer function test()
			return {1, 2, 3}
		end

		attest.equal(test()[2], 2)
	]]
end)

test("an analyzer function can look up another one by its name and call its Lua function", function()
	analyze[[
		local type a = analyzer function()
			_G.LOL = true
		end

		local type b = analyzer function()
			_G.LOL = nil
			local t = variables.GetLocalOrGlobalValue(analyzer, types.LString("a"))
			local func = t:GetAnalyzerFunction()
			func()
			if not _G.LOL then
				error("test fail")
			end
			_G.LOL = nil
		end

		local a = b()
	]]
	assert(_G.LOL == nil)
end)

test("an analyzer function can look up a local type of where it is called by its name", function()
	analyze[[
		local type test = analyzer function(name: string)
			 return variables.GetLocalOrGlobalValue(analyzer, name)
		end
		local type lol = {}
		attest.equal(test("lol"), lol)
	]]
end)
