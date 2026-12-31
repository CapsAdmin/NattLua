local shared = require("nattlua.types.shared")

test("a tuple type as the arguments and returns of a function type is the same as writing out its values", function()
	analyze[[
		local type mytuple = (string, number, boolean)
		local type lol = function=(mytuple)>(mytuple)

		attest.equal(lol, _ as function=(string, number, boolean)>(string, number, boolean))
	]]
end)

test(".. of two tuple types is a tuple with the values of both", function()
	analyze[[
		local type A = (1,2)
		local type B = (3,4)
		local type C = A .. B
		attest.equal<|C, (1,2,3,4)|>
	]]
end)

-- test for most edge cases regarding the tuple unpack mess
-- TODO: looks off, many unrelated checks in one test, func is never used, and the comments in a say that the returned string sneaks into val while val is attested to be only 1
test("calls, returns and ... used in many ways in one program give their values and not tuples", function()
	analyze[[
		local function test() return function(num: ref number) return 1336 + num end end

		attest.equal(test()(1), 1337)
		local a = test()(1)
		attest.equal(a, 1337)

		for i = 1, test()(1) - 1336 do
			attest.equal(i, 1)
		end

		local a,b,c = (function() return 1,2,3 end)()

		attest.equal(a, 1)
		attest.equal(b, 2)
		attest.equal(c, 3)

		local x = (function() if math.random() > 0.5 then return 1 end return 2 end)()

		attest.equal(x, _ as 1 | 2)

		local function lol()
			if math.random() > 0.5 then
				return 1
			end
		end

		local x = lol()

		attest.equal<|x, 1 | nil|>

		local function func(): number, number
			if math.random() > 0.5 then
				return 1, 2
			end

			return 3, 2
		end

		local foo: function=()>((true, 1) | (false, string, 2))
		local x,y,z = foo()
		attest.equal(x, _ as boolean)
		attest.equal(y, _ as 1 | string)
		attest.equal(z, _ as 2 | nil)

		local function foo()
			return 2,true, 1
		end

		foo()

		attest.equal<|unpack<|ReturnType<|foo|>|>, (2,true,1)|>

		local function test333()
			if math.random() > 0.5 then
				return 1, 2
			end
			return 1, (function() return 2 end)()
		end

		test333()

		attest.equal<|unpack<|ReturnType<|test333|>|>, (1, 2)|>

		local a = function()
			if math.random() > 0.5 then
				-- the return value here sneaks into val
				return ""
			end

			-- val is "" | 1
			local val = (function() return 1 end)()

			attest.equal(val, 1)

			return val
		end

		attest.equal(a(), _ as 1 | "")

		local analyzer function Union(...: ...any)
			return types.Union({...})
		end

		local function Extract<|a: any, b: any|>
			local out = Union<||>
			for aval in UnionValues(a) do
				for bval in UnionValues(b) do
					if aval subsetof bval then
						out = out | aval
					end
				end
			end

			return out
		end

		attest.equal<|Extract<|1337 | 231 | "deadbeef", number|>, 1337 | 231|>

		local analyzer function foo()
			return 1
		end

		local a = {
			foo = foo()
		}

		§assert(env.runtime.a:Get(types.LString("foo")).Type ~= "tuple")

		local function prefix (w1: ref string, w2: ref string)
			return w1 .. ' ' .. w2
		end

		local w1,w2 = "foo", "bar"
		local statetab = {["foo bar"] = 1337}

		local test = statetab[prefix(w1, w2)]
		attest.equal(test, 1337)

		attest.equal({(_ as any)()}, _ as {[1 .. inf] = any})
		attest.equal({(_ as any)(), 1}, _ as {any, 1})

		local tbl = {...}
		attest.equal(tbl[1], _ as any)
		attest.equal(tbl[2], _ as any)
		attest.equal(tbl[100], _ as any)

		;(function(...)
			local tbl = {...}
			attest.equal(tbl[1], 1)
			attest.equal(tbl[2], 2)
			attest.equal(tbl[100], _ as nil) -- or nil?
		end)(1,2)
	]]
end)

test("a tuple type is equal to one with the same values, also with one value and with none", function()
	analyze[[
		local type a = (3, 4, 5)
		attest.equal<|a, (3,4,5)|>

		local type a = (5,)
		attest.equal<|a, (5,)|>

		local type a = ()
		attest.equal<|a, ()|>
	]]
end)

test("a tuple type given twice to an analyzer function is two arguments that are whole tuples", function()
	analyze[[
		local analyzer function test(a: any, b: any)
			local tup = types.Tuple({types.LNumber(1),types.LNumber(2),types.LNumber(3)})
			assert(shared.Equal(a, tup))
			assert(shared.Equal(b, tup))
		end

		local type a = (1,2,3)

		test<|a,a|>
	]]
end)

test("a type function can take and return several tuples as whole tuples", function()
	analyze[[
		local function test2<|a: (number, number, number), b: (number, number, number)|>: ((number, number, number), (number, number, number))
			attest.equal<|a, (1,2,3)|>
			attest.equal<|b, (1,2,3)|>
			return a, b
		end

		local type a = (1,2,3)

		local type a, b = test2<|a,a|>
		attest.equal<|a, (1,2,3)|>
		attest.equal<|b, a|>
	]]
end)

test("argument_type and return_type give the declared parameters and return values of a function", function()
	analyze[[
		local function aaa(foo: string, bar: number, faz: boolean): (1,2,3)
			return 1,2,3
		end
		attest.equal<|unpack<|argument_type<|aaa|>|>, (string, number, boolean)|>
		attest.equal<|unpack<|return_type<|aaa|>|>, ((1, 2, 3),)|>
	]]
end)

-- TODO: looks off, what read(path).a gives is not checked, only that nothing is reported for it
test("indexing a call whose returns have different lengths indexes its first value, an error when that can be nil", function()
	analyze[[
        local function dec(str)
            if not str then return {a = 1}, "empty string" end
            return {a = 2}
        end

        local function read(path)
            return dec(path)
        end

        local function get(path)
            return read(path).a
        end
    ]]
	analyze(
		[[
        local function dec(str)
            if not str then return nil, "empty string" end
            return {}
        end

        local function read(path)
            return dec(path)
        end

        local function get(path, key, def)
            return read(path)[key] or def
        end
    ]],
		"{cannot_index} nil with any"
	)
end)

test("writing to a tuple with an index that is any number is an error", function()
	analyze(
		[[
	        local function f<|x: any, k: any|>
	            x[k] = 5
	            return x
	        end
	        local type x = f<|(1, 2), number|>
	    ]],
		"the index of a tuple must be a known number"
	)
end)

test("a union of tuples can be made into a tuple of unions", function()
	analyze[[
		local analyzer function normalize(obj: any)
			local temp = {}
			for i = 1, 10 do
				local v = obj:GetAtTupleIndex(i)

				if not v then break end

				temp[i] = v
			end

			return types.Tuple(temp)
		end

		attest.equal<|
			normalize<|(1, 2, 3, (nil, false, "foo") | 1337) | (nil, false, "bar")|>,
			(1 | nil, 2 | false, "bar" | 3, 1337 | nil, false | nil, "foo" | nil)
		|>
		attest.equal<|normalize<|((1, nil, 2))|>, (1, nil, 2)|>
		attest.equal<|normalize<|((1, number, 2) | (string,))|>, (1 | string, nil | number, 2 | nil)|>
		attest.equal<|normalize<|((1, 2) | (string,))|>, (1 | string, nil | 2)|>
		attest.equal<|normalize<|((1, 2) | string)|>, (1 | string, nil | 2)|>
		attest.equal<|normalize<|((1, 2) | (nil, nil))|>, (1 | nil, nil | 2)|>
		attest.equal<|normalize<|((1, 2, 3) | (nil, nil))|>, (1 | nil, nil | 2, 3 | nil)|>
		attest.equal<|normalize<|((1) | (2))|>, (1 | 2)|>
		attest.equal<|normalize<|((1) | ())|>, (1 | nil)|>
		attest.equal<|normalize<|(() | ())|>, ()|>
		attest.equal<|normalize<|(1 | (2) | (3))|>, (1 | 2 | 3)|>
		attest.equal<|normalize<|(1 | (2 | (3, 4)) | (3))|>, (1 | 2 | 3, nil | 4)|>
		attest.equal<|normalize<|()|>, ()|>
		attest.equal<|normalize<|((1, 2) * 2)|>, (1, 2, 1, 2)|>
		attest.equal<|normalize<|(1, 2, (number,) * 2)|>, (1, 2, number, number)|>
	]]
end)

test("a call in parentheses that gives one of several tuples is its first value", function()
	analyze[[
		local s = _ as string | "x"
		attest.equal((s:gsub("a", "b")), _ as string | "x")
	]]
end)

test("a call of a function declared to return ErrorReturn gives the value or nil, and nil or a string", function()
	analyze[[
		local function test(): ErrorReturn<|{foo = number}|>
			if math.random() > 0.5 then return {foo = 2} end

			return nil, "uh oh"
		end

		local x, y = test()

		attest.equal(x, _ as nil | {foo = number})
		attest.equal(y, _ as nil | string)
	]]
end)

-- TODO: might be a duplicate of "calls, returns and ... used in many ways in one program give their values and not tuples"
test("each value of a call that returns one of several tuples is what any of them has there, or nil", function()
	analyze[[
		local foo: function=()>((true, 1) | (false, string, 2))
		local x,y,z = foo()
		attest.equal(x, _ as true | false)
		attest.equal(y, _ as 1 | string)
		attest.equal(z, _ as 2 | nil)
	]]
end)

test("a returned union of true and a tuple gives a union with nil for each value", function()
	analyze[[
		local function foo()
			return _ as true | (nil, string, number)
		end
		local x,y,z = foo()
		attest.equal(x, _ as true | nil)
		attest.equal(y, _ as string | nil)
		attest.equal(z, _ as number | nil)
	]]
end)

test("a tuple at the end of a tuple in a returned union is unpacked into the values after it", function()
	analyze[[
		local function foo()
			return _ as true | (nil, (string, number))
		end
		local x,y,z = foo()
		attest.equal(x, _ as true | nil)
		attest.equal(y, _ as string | nil)
		attest.equal(z, _ as number | nil)
	]]
end)

test("parentheses around a returned union of true and a tuple do not change its values", function()
	analyze[[
		local function foo()
			return _ as (true | (nil, string, number))
		end
		local x,y,z = foo()
		attest.equal(x, _ as true | nil)
		attest.equal(y, _ as string | nil)
		attest.equal(z, _ as number | nil)
	]]
end)

test("what was taken apart from a tuple union and returned as it was is the tuple union", function()
	analyze[[
		local function inner(x: number): (true, nil) | (false, {[number] = string})
			if x > 1 then return true end
			return false, {"no"}
		end
		local function outer(x: number): (true, nil) | (false, {[number] = string})
			local ok, err = inner(x)
			if ok and x > 2 then print(1) end
			return ok, err
		end
		local a, b = outer(_ as number)
		if not a then attest.equal(b, _ as {[number] = string}) end
	]]
end)

test("a call that returns a tuple union and is not the last argument passes its first value", function()
	analyze[[
		local function get(): (string, nil) | (false, number)
			return _ as any
		end
		local function f(s: number, a: string | false, b: number, c: number)
			attest.equal(a, _ as string | false)
		end
		f(1, get(), 2, 3)
	]]
end)

test("a call that returns a tuple union and is the last argument gives its values to the parameters from there", function()
	analyze[[
		local function get(): (number, nil) | (false, string)
			return _ as any
		end
		local function f(s: string, ok: number | false, err: string | nil) end
		f("a", get())
	]]
end)

test("a type of one name keeps the tuples of a union, so it can be a return type", function()
	analyze[[
		local type Result = (string, nil) | (nil, string)
		attest.equal<|Result, (string, nil) | (nil, string)|>

		local function f(x: number): Result
			if x > 1 then return nil, "err" end
			return "ok"
		end

		local a, b = f(_ as number)
		if not a then attest.equal(b, _ as string) end
	]]
end)

test("a type function can make a return type that is a union of two tuples, or of a value and a tuple", function()
	analyze[[
		local function BooleanResult<|success: any, error: any|>
			return (true, success) | (false, error)
		end

		local function ValueOrError<|value: any, error: any|>
			return value | (false, error)
		end

		local type testA = function=()>(BooleanResult<|number, string|>)
		local x, y = testA()
		attest.equal(x, true as boolean)
		attest.equal(y, 42 as number | string)
		local type testC = function=()>(ValueOrError<|number, string|>)
		local x, y = testC()
		attest.equal(x, 42 as number | false)
		attest.equal(y, "error" as string | nil)
	]]
end)

test("a local can be declared as a union of tuples", function()
	analyze[[
		local T: (boolean,) | (1|2,)
		attest.equal<|T, (boolean,) | (1|2,)|>
	]]
end)

test("a tuple type can have itself as a value, which is CurrentType, and its values can be read by index", function()
	analyze([[
		local type a = (1, 2, 3, 4)
		type a[4] = a
		attest.equal<|a, (1, 2, 3, CurrentType<|"tuple"|>)|>

		local type b = (1, 2, 3, 4)
		attest.equal<|b[4], 4|>
	]])
end)
