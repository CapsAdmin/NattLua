-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("typed varargs can be given on to a function with untyped varargs", function()
	analyze[[
		local aaa = function(...) end
		function foo(...: ...number)
			aaa(...)
		end
	]]
end)

test("varargs given on to an analyzer function are the literals of the call, in order", function()
	analyze[[
		local analyzer function test2(a: any, ...: ...any)
			local b,c,d = ...
			assert(a:GetData() == "1")
			assert(b:GetData() == 2)
			assert(c:GetData() == 3)
			assert(d:GetData() == 4)
		end

		local function test(a, ...)
			test2(a, ...)
		end

		test("1",2,3,4)
	]]
end)

test("parameters that get the varargs of a function given to any are any", function()
	analyze[[
		local function foo(a,b,c,d)
			attest.equal(a, 1)
			attest.equal(b, 2)
			attest.equal(c, _ as any)
			attest.equal(d, _ as any)
		end

		Any()(function(...)
			foo(1,2,...)
		end)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a function that only has ... can be called with a table", function()
	analyze[[
		local function test(...)

		end

		test({})
	]]
end)

test("... can be assigned to locals, and calls of the function can be its own arguments", function()
	analyze[[
		local function test(...)
			local a,b,c = ...
			return a+b+c
		end
		attest.equal(test(test(1,2,3), test(1,2,3), test(1,2,3)), 18)
	]]
end)

-- TODO: might be a duplicate of "... returned after variables from outside gives its values after them"
test("... returned after literals gives its values after them", function()
	analyze[[
		local function test(...)
			return 1,2,...
		end

		local a,b,c = test(3)

		attest.equal(a,1)
		attest.equal(b,2)
		attest.equal(c,3)
	]]
end)

-- TODO: might be a duplicate of "calls, returns and ... used in many ways in one program give their values and not tuples" in tuples.lua
test("a table made of ... has its values in order inside the function", function()
	analyze[[
		local function test(...)
			local a = {...}
			attest.equal(a[1], 1)
			attest.equal(a[2], 2)
			attest.equal(a[3], 3)
		end

		test(1,2,3)
	]]
end)

test("values read from a table made of ... can be returned", function()
	analyze[[
		local function test(...)
			local a = {...}
			return a[1], a[2], a[3]
		end

		local a,b,c = test(10,20,30)
		attest.equal(a, 10)
		attest.equal(b, 20)
		attest.equal(c, 30)
	]]
end)

test("the values of ... outside of any function are any", function()
	analyze[[
		local a,b,c = ...
		attest.equal(a, _ as any)
		attest.equal(b, _ as any)
		attest.equal(c, _ as any)
	]]
end)

-- TODO: might be a duplicate of "calls, returns and ... used in many ways in one program give their values and not tuples" in tuples.lua
test("a table made of ... outside of any function has any at every index", function()
	analyze[[
		local tbl = {...}
		attest.equal(tbl[1], _ as any)
		attest.equal(tbl[2], _ as any)
		attest.equal(tbl[100], _ as any)
	]]
end)

test("a table made of ... in a function that nothing calls has any at every index", function()
	analyze[[
		local function foo(...)
			local tbl = {...}
			attest.equal(tbl[1], _ as any)
			attest.equal(tbl[2], _ as any)
			attest.equal(tbl[100], _ as any)
		end
	]]
end)

-- TODO: might be a duplicate of "calls, returns and ... used in many ways in one program give their values and not tuples" in tuples.lua
test("a table made of ... has the values of the call and nil after them", function()
	analyze[[
		;(function(...)
			local tbl = {...}
			attest.equal(tbl[1], 1)
			attest.equal(tbl[2], 2)
			attest.equal(tbl[100], _ as nil) -- or nil?
		end)(1,2)
	]]
end)

test("parentheses around a call that returns ... give only its first value", function()
	analyze[[
		--parenthesis around varargs should only return the first value in the tuple
		local function s(...) return ... end
		local a,b,c = (s(1, 2, 3))
		attest.equal(a, 1)
		attest.equal(b, nil)
		attest.equal(c, nil)
	]]
end)

test("... given on to another function is the values it was called with", function()
	analyze[[
		--analyzer function varargs
		local lol = function(...)
			local a,b,c = ...
			attest.equal(a, 1)
			attest.equal(b, 2)
			attest.equal(c, 3)
		end

		local function lol2(...)
			lol(...)
		end

		lol2(1,2,3)
	]]
end)

test("a function type that returns ...any gives any for every value, also as the arguments of a call", function()
	analyze[[
		local type lol = function=()>(...any)

		local a,b,c = lol()

		attest.equal(a, _ as any)
		attest.equal(b, _ as any)
		attest.equal(c, _ as any)

		local type test = analyzer function(a,b,c)
			assert(a.Type == "any")
			assert(b.Type == "any")
			assert(c.Type == "any")
		end

		test(lol())
	]]
end)

-- TODO: might be a duplicate of "a function type that returns 1 and ...any gives any after the 1, and only the 1 when it is not the last value"
test("... after a parameter is the values that come after the first", function()
	analyze[[
		local function resume(a, ...)
			local a, b, c = a, ...
			attest.equal(a, _ as 1)
			attest.equal(b, _ as 2)
			attest.equal(c, _ as 3)
		end

		resume(1, 2, 3)
	]]
end)

test("a function type that returns 1 and ...any gives any after the 1, and only the 1 when it is not the last value", function()
	analyze[[
		local type lol = function=()>(1,...any)

		local a,b,c,d = lol()
		attest.equal(a, 1)
		attest.equal(b, _ as any)
		attest.equal(c, _ as any)
		attest.equal(d, _ as any)


		local a,b,c,d = lol(), 2,3,4

		attest.equal(a,1)
		attest.equal(b,2)
		attest.equal(c,3)
		attest.equal(d,4)


		local function foo(a, ...)
			local a, b, c = a, ...
			attest.equal(a, 1)
			attest.equal(b, 2)
			attest.equal(c, 3)
		end

		foo(1, 2, 3)

		local type test = analyzer function(a,b,c,...)
			assert(a:GetData() == 1)
			assert(b.Type == "any")
			assert(c.Type == "any")
		end

		test(lol())

		local type test = analyzer function(a,b,c,...)
			assert(a:GetData() == 1)
			assert(b:GetData() == 2)
			assert(c:GetData() == 3)
			assert(... == nil)
		end

		test(lol(),2,3)
	]]
end)

test("the ... of a function is not mixed up with the ...any that a function type called in it returns", function()
	analyze[[
		local function foo(...)

			-- make sure var args don't leak onto return type var args

			local type lol = function=()>(...any)
			local a,b,c = lol()
			attest.equal(a, _ as any)
			attest.equal(b, _ as any)
			attest.equal(c, _ as any)
		end

		foo(1,2,3)
	]]
end)

test("a local assigned from ... after its last value is nil", function()
	analyze[[
		;(function(...)
			local a,b,c,d = ...
			attest.equal(a, _ as 1)
			attest.equal(b, _ as 2)
			attest.equal(c, _ as 3)
			attest.equal(d, nil)
		end)(1,2,3)
	]]
end)

test("each value given to a typed ... is checked, and is the declared type in the body", function()
	analyze(
		[[
	    ;(function(...: ...number) 
	        local x,y,w,h,z,lol = ...
	        attest.equal(x, _ as number)
	        attest.equal(y, _ as number)
	        attest.equal(w, _ as number)
	        attest.equal(h, _ as number)
	        attest.equal(z, _ as number)
	        attest.equal(select("#", ...), 5)
	        attest.equal(lol, nil)
	    end)(1,2,"foo",4,5)
	]],
		"foo{any}{mismatch}{any}number"
	)
end)

test("... returned after variables from outside gives its values after them", function()
	analyze[[
		local a,b,c = 1,2,3
		local function test(...)
			return a,b,c, ...
		end
		local z,x,y,æ,ø,å = test(4,5,6)

		attest.equal(z, 1)
		attest.equal(x, 2)
		attest.equal(y, 3)
		attest.equal(æ, 4)
		attest.equal(ø, 5)
		attest.equal(å, 6)
	]]
end)

test("values given on from a ... of any fit any parameter, whatever the call has", function()
	analyze[[
		local function bar(a: string, b: number)

		end

		local function foo(a: string, ...: ...any)
			bar(a, ...)
		end

		foo("hello", {1,2,3})
		foo("hello", "foo")
		foo("hello", 1)
		foo("hello", function() end)
	]]
end)

test("a ... typed as a repeated number is number at every position", function()
	analyze[[
		local function foo(a: number, ...: (number,)*inf)
			local x,y,z = ...
			attest.equal(a, _ as number)
			attest.equal(x, _ as number)
			attest.equal(y, _ as number)
			attest.equal(z, _ as number)
		end
	]]
end)

test("a ... typed as a repeated number and string alternates between them", function()
	analyze[[
		local function foo(a: number, ...: (number,string)*inf)
			local b,x,y,z = ...
			attest.equal(a, _ as number)
			attest.equal(b, _ as number)
			attest.equal(x, _ as string)
			attest.equal(y, _ as number)
			attest.equal(z, _ as string)
		end
	]]
end)

test("a ...string parameter of a function type is a tuple of string repeated without end", function()
	analyze[[
		local type F = function=(foo: number, ...: ...string)>(nil)
		attest.equal<|select_type<|2, argument_type<|F, 2|>[1]|>, ((string,)*inf,)|>
	]]
end)

test("a (string,)*inf parameter of a function type is a tuple of string repeated without end", function()
	analyze[[
		local type F = function=(foo: number, ...: (string,)*inf)>(nil)
		attest.equal<|select_type<|2, argument_type<|F, 2|>[1]|>, ((string,)*inf,)|>
	]]
end)

test("a ...string parameter is kept in a function type that is the parameter of a function", function()
	analyze[[
		local function foo(a: string, b: function=(number, ...: ...string)>(nil))

		end

		attest.equal<|select_type<|2, argument_type<|argument_type<|foo, 2|>[1], 2|>[1]|>, ((string,)*inf,)|>
	]]
end)

test("a (string,)*inf parameter is kept in a function type that is the parameter of a function", function()
	analyze[[
		local function foo(a: string, b: function=(number, ...: (string,)*inf)>(nil))

		end
		attest.equal<|select_type<|2, argument_type<|argument_type<|foo, 2|>[1], 2|>[1]|>, ((string,)*inf,)|>
	]]
end)

test("a ref ... given on to a function argument is the values of the call there", function()
	analyze[[
		local type F = function=(foo: number, ...: (any,)*inf)>(nil)

		local function foo(a: string, func: ref F, ...: ref ...any)
			local a,b,c,d,e = ...
			attest.equal(a, 1)
			attest.equal(b, 2)
			attest.equal(c, 3)
			attest.equal(d, 4)
			attest.equal(e, nil)

			func(...)
		end

		foo("hello", function(a,b,c,d,e)
			attest.equal(a, 1)
			attest.equal(b, 2)
			attest.equal(c, 3)
			attest.equal(d, 4)
			attest.equal(e, nil)
		end,1,2,3,4)
	]]
end)

-- select only needs to know which value to give, what the values are does not matter
test("select with a known index gives any from a ... of any", function()
	analyze[[
		local function f(...: ...any)
			local a = select(1, ...)
			local b = select(2, ...)
			attest.equal(a, _ as any)
			attest.equal(b, _ as any)
		end
	]]
end)

test("select with a known index gives the type of the value at that index", function()
	analyze[[
		local a = select(2, 1, _ as number, "a")
		attest.equal(a, _ as number)
	]]
end)

test("select gives a cdata value as it is", function()
	analyze[[
		local ffi = require("ffi")
		local function f(c: cdata)
			local first = select(1, c, 1)
			attest.equal(first, _ as cdata)
		end
	]]
end)

test("select with # gives how many values there are, whatever their types are", function()
	analyze[[
		local x = select("#", _ as number, _ as string)
		attest.equal(x, 2)
	]]
end)

test("how many values ... has is only known when the function is called", function()
	analyze[[
		local function any_number(...: ...number)
			attest.equal(select("#", ...), _ as number)
		end
		local function at_least_one(a: number, ...: ...number)
			attest.equal(select("#", a, ...), _ as number)
		end
		local function none(...)
			attest.equal(select("#", ...), 0)
		end
		none()
	]]
end)

test("values of ... that a loop with select inserts in a list are the element type of the list or nil", function()
	analyze[[
		local function init(...: ...number)
			local args = {} as List<|number|>
			for i = 1, select("#", ...) do
				table.insert(args, (select(i, ...)))
			end
			attest.equal(args[1], _ as nil | number)
		end
	]]
end)

test("a loop up to the number of values in ... has its body analyzed when nothing calls the function", function()
	analyze(
		[[
	    local function f(...: ...number)
	        for i = 1, select("#", ...) do
	            local x = 1 + {}
	        end
	    end
	]],
		"not a valid binary operation"
	)
end)

-- TODO: looks off, the result could be 1, 2, 3 or nil instead of any, as all the values are known
test("select with an index that is any number gives any", function()
	analyze[[
		local function f(index: number)
			local x = select(index, 1, 2, 3)
			attest.equal(x, _ as any)
		end
	]]
end)

test("... passed on to an analyzer function is what ... holds from where it is", function()
	analyze[[
		local function f(code: string, ...: ...{[any] = any})
			return load(code, "x", "t", ...)
		end
	]]
end)

test("... passed on to an analyzer function is an error when its type does not fit the parameter there", function()
	analyze(
		[[
	    local function f(code: string, ...: ...number)
	        return load(code, "x", "t", ...)
	    end
	]],
		"number does not match"
	)
end)

test("varargs given on after two values are those values and then any number of any", function()
	analyze[[
		local function foo(...)
			attest.equal<|..., (1,2,((any,)*inf,))|>
		end

		local function bar(...)
			foo(1,2,...)
		end
	]]
end)

test("a ... of numbers fits a parameter that can be nil, and is an error for a parameter that is a string", function()
	equal(#diagnose[[
		local function f(a: number, b: number | nil) end
		local function g(...: ...number)
			f(1, ...)
		end
	]], 0)

	local d = diagnose_one[[
		local function f(a: number, b: string) end
		local function g(...: ...number)
			f(1, ...)
		end
	]]
	-- g is analyzed when nothing else called it, which is a deferred call
	equal(d.msg:find(phrased("{argument 2} number {mismatch} string"), nil, true) ~= nil, true)
	equal(d.text, "...")
end)

test("select with an index that is not known is not an error", function()
	local diagnostics = diagnose[[
		local function f(n: number, ...: ...any)
			return select(n, ...)
		end
	]]
	equal(#diagnostics, 0)
end)

test("a call returns the values of the if on its first argument, one of them made from the ... after it", function()
	analyze[[
		local function lol(a, ...)
			local lol,foo,bar = ...

			if a == 1 then return 1 end
			if a == 2 then return {} end
			if a == 3 then return "", foo+2,3 end
		end

		local a,b,c = lol(3,1,2,3)

		attest.equal(a, "")
		attest.equal(b, 4)
		attest.equal(c, 3)
	]]
end)

test("... of a function in a table can be assigned to locals and added up", function()
	analyze[[
		local a = {}
		function a.lol(...)
			local a,b,c = ...
			return a+b+c
		end
		attest.equal(a.lol(1,2,3), 6)
	]]
end)

test("... after a parameter can be assigned to locals and added to that parameter", function()
	analyze[[
		local a = {}
		function a.lol(foo, ...)
			local a,b,c = ...
			return a+b+c+foo
		end
		attest.equal(a.lol(10,1,2,3), 16)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("... can be on both sides of an operator", function()
	analyze[[
		local a = (function(...) return ...+... end)(10)
	]]
end)
