local variables = require("nattlua.analyzer.base.variables")

test("a stored == comparison narrows the variable it compared in the if and in the else", function()
	analyze[[
		local a = _  as 1 | 2
		local b = a == 1

		if b then attest.equal(a, 1) else attest.equal(a, 2) end
	]]
end)

test("a stored ~= comparison narrows the variable it compared in the if and in the else", function()
	analyze[[
		local a = _  as 1 | 2
		local b = a ~= 1

		if b then attest.equal(a, 2) else attest.equal(a, 1) end
	]]
end)

test("a stored type check with == narrows the variable it checked in the if and in the else", function()
	analyze[[
		local x: 1 | "1"
		local y = type(x) == "number"
		if y then
			attest.equal(x, 1)
		else
			attest.equal(x, "1")
		end
	]]
end)

test("a stored type check with ~= narrows the variable it checked in the if and in the else", function()
	analyze[[
		local x: 1 | "1"
		local y = type(x) ~= "number"
		if y then
			attest.equal(x, "1")
		else
			attest.equal(x, 1)
		end
	]]
end)

test("a stored type check narrows when the name of the type is in a local too", function()
	analyze[[
		local x: 1 | "1"
		local t = "number"
		local y = type(x) ~= t
		if y then
			attest.equal(x, "1")
		else
			attest.equal(x, 1)
		end
	]]
end)

test("a stored and of two nil checks narrows both variables", function()
	analyze([[
		local x = 1 as number | nil
		local y = 2 as number | nil
		local check = (x ~= nil) and (y ~= nil)
		if check then
			attest.equal(x, 1 as number)
			attest.equal(y, 2 as number)
			local sum: number = x + y
		end
	]])
end)

test("a local that is given a field is narrowed by its own truthiness", function()
	analyze[[
		local t = {foo = 1 as number | nil}
		local val = t.foo
		if val then
			attest.equal(val, 1 as number)
		end
	]]
end)

test("a stored nil check of a field narrows the field", function()
	analyze[[
		local t = {x = 1 as number | nil}
		local check = t.x ~= nil
		if check then
			attest.equal(t.x, 1 as number)
		end
	]]
end)

-- TODO: might be a duplicate of "a stored condition narrows in every if that uses it"
test("a stored x ~= nil narrows x", function()
	analyze[[
		local x = 1 as number | nil
		local check = x ~= nil
		if check then
			attest.equal(x, 1 as number)
		end
	]]
end)

test("a stored x == nil that is negated in the if narrows x to not nil", function()
	analyze[[
		local x = 1 as number | nil
		local check = x == nil
		if not check then
			attest.equal(x, 1 as number)
		end
	]]
end)

-- TODO: might be a duplicate of "a condition on an alias narrows the alias, the original is unchanged after the if"
test("a local that is given a variable is narrowed by its own truthiness", function()
	analyze[[
		local x = 1 as number | nil
		local check = x
		if check then
			attest.equal(check, 1 as number)
		end
	]]
end)

-- TODO: might be a duplicate of "a stored and of two nil checks narrows both variables"
test("a stored and of two nil checks narrows variables of different types", function()
	analyze[[
		local a = 1 as number | nil
		local b = 1 as string | nil
		local check = (a ~= nil) and (b ~= nil)
		if check then
			attest.equal(a, 1 as number)
			attest.equal(b, 1 as string)
		end
	]]
end)

-- TODO: looks off, a number is cast to types that it is not
test("a stored and of three nil checks narrows all three variables", function()
	analyze[[
		local a = 1 as number | nil
		local b = 1 as string | nil
		local c = 1 as boolean | nil
		local check = (a ~= nil) and (b ~= nil) and (c ~= nil)
		if check then
			attest.equal(a, 1 as number)
			attest.equal(b, 1 as string)
			attest.equal(c, 1 as boolean)
		end
	]]
end)

test("a condition on an alias narrows the alias, the original is unchanged after the if", function()
	analyze[[
		local x: number | nil
		local val = x
		if val then
			attest.equal(val, _ as number)
		end
		attest.equal(x, _ as number | nil)
	]]
end)

test("a stored x == nil narrows x to nil", function()
	analyze[[
		local x: number | nil
		local is_nil = x == nil
		if is_nil then
			attest.equal(x, nil)
		end
	]]
end)

-- TODO: might be a duplicate of "a stored nil check of a field narrows the field"
test("a stored t.x ~= nil narrows t.x", function()
	analyze[[
		local t = {x = 1 as number | nil}
		local check = t.x ~= nil
		if check then
			attest.equal(t.x, 1 as number)
		end
	]]
end)

test("a condition on a local that was given a field narrows the field", function()
	analyze[[
		local t = {foo = 1 as number | nil}
		local val = t.foo
		if val then
			attest.equal(t.foo, 1 as number)
		end
	]]
end)

-- TODO: and/or in else branches of stored conditions
test("when a stored and is false nothing is known of its parts", function()
	pending[[
		local a: number | nil
		local b: string | nil
		local check = (a ~= nil) and (b ~= nil)
		if not check then
			-- at least one is nil, but we can't know which
			attest.equal(a, _ as number | nil)
			attest.equal(b, _ as string | nil)
		end
	]]
end)

test("a stored type(x) == 'number' narrows x", function()
	analyze[[
		local x: number | string
		local is_num = type(x) == "number"
		if is_num then
			attest.equal(x, _ as number)
		end
	]]
end)

test("a stored condition narrows in every if that uses it", function()
	analyze[[
		local x: number | nil
		local ok = x ~= nil
		if ok then
			attest.equal(x, _ as number)
		end
		-- later, same check reused
		if ok then
			attest.equal(x, _ as number)
		end
	]]
end)

test("not not not of a stored x ~= nil narrows x to nil", function()
	analyze[[
		local x: number | nil
		local check = x ~= nil
		if not not not check then
			attest.equal(x, nil)
		end
	]]
end)

test("what x or y says of x is not what a later value that x is part of says of it", function()
	analyze[[
		local function f(v: string | number | false, c: boolean)
			local val = v
			val = val or true
			local lens = c and val

			if not lens then
				attest.equal(val, _ as string | number | true)
			end
		end
	]]
end)

test("a local that was given a condition says what the condition says", function()
	analyze[[
		local function f(x: number | nil, t: {y = string | nil})
			local ok = x ~= nil and t.y ~= nil

			if ok then
				attest.equal(x, _ as number)
				attest.equal(t.y, _ as string)
			end

			if not ok then return end

			attest.equal(x, _ as number)
		end
	]]
end)

test("a local that was given a condition says nothing when what it is about is given another value", function()
	analyze[[
		local function f(x: number | nil, y: number | nil)
			local ok = x ~= nil
			x = y

			if ok then attest.equal(x, _ as number | nil) end
		end
	]]
end)

test("a local that was given a field narrows what the field is of", function()
	analyze[[
		local type A = {Type = "a", x = number}
		local type B = {Type = "b", y = string}
		local type C = {Type = "c", y = boolean}

		local function chain(node: A | B | C)
			local kind = node.Type

			if kind == "a" then
				attest.equal(node.x, _ as number)
			elseif kind == "b" then
				attest.equal(node.y, _ as string)
			else
				attest.equal(node.y, _ as boolean)
			end
		end

		local function either(node: A | B | C)
			local kind = node.Type

			if kind == "b" or kind == "c" then attest.equal(node.y, _ as string | boolean) end

			local copy = kind

			if copy ~= "a" then return end

			attest.equal(node.x, _ as number)
		end

		local function nested(t: {node = A | B})
			local kind = t.node.Type

			if kind == "a" and t.node.x > 1 then attest.equal(t.node.x, _ as 1<..inf) end
		end

		local function value(t: {x = number | string | nil})
			local x = t.x

			if type(x) == "number" then
				attest.equal(t.x, _ as number)
			elseif x ~= nil then
				attest.equal(t.x, _ as string)
			end
		end
	]]
end)

test("a local that is given a variable of the same name is of the variable before it", function()
	analyze[[
		local type A = {Type = "a", x = number}
		local type B = {Type = "b", x = string}

		local function f(node: A | B, x: number | nil)
			local before, y = node, x

			do
				local node, x = node, x ~= nil

				if node.Type == "a" then attest.equal(node.x, _ as number) end

				if x then
					attest.equal(x, _ as true)
					attest.equal(y, _ as number | nil)
				end

				local y = y ~= nil

				if y then attest.equal(y, _ as true) end
			end
		end

		local function same(x: number | nil)
			local x = x

			if x ~= nil then attest.equal(x, _ as number) end
		end
	]]
end)

test("a local that was given a field says nothing when it or what the field is of is given another value", function()
	analyze[[
		local type A = {Type = "a"}
		local type B = {Type = "b"}

		local function table_written(node: A | B, other: A | B)
			local kind = node.Type
			node = other

			if kind == "a" then attest.equal(node.Type, _ as "a" | "b") end
		end

		local function local_written(node: A | B, other: "a" | "b")
			local kind = node.Type
			kind = other

			if kind == "a" then attest.equal(node.Type, _ as "a" | "b") end
		end

		local function field_written(t: ref {x = nil | number}, other: nil | number)
			local x = t.x
			t.x = other

			if x then attest.equal(t.x, _ as nil | number) end
		end

		local function written_by_call(node: A | B, other: A | B)
			local kind = node.Type
			local function set() node = other end
			set()

			if kind == "a" then attest.equal(node.Type, _ as "a" | "b") end
		end

		local function local_written_by_call(node: A | B, other: "a" | "b")
			local kind = node.Type
			local function set() kind = other end
			set()

			if kind == "a" then attest.equal(node.Type, _ as "a" | "b") end
		end

		local function maybe_written(node: A | B, other: A | B, maybe: boolean)
			local kind = node.Type

			if maybe then node = other end

			if kind == "a" then attest.equal(node.Type, _ as "a" | "b") end
		end

		local function written_in_loop(node: A | B, list: List<|A | B|>)
			local kind = node.Type
			local seen = nil

			for _, other in ipairs(list) do
				if kind == "a" then seen = node.Type end

				node = other
			end

			-- the first time it is "a", the other times it is of what was in the list
			attest.equal(seen, _ as nil | "a" | "b")
		end
	]]
end)

test("the variables given what a call gives, when it is one of several tuples, are what one of the tuples has", function()
	analyze[[
		local function foo(): (number, string) | (nil, nil) return _ as any end

		local function f()
			local a, b = foo()

			if a then attest.equal(b, _ as string) end
		end
	]]
end)

test("what the branches of an if that do not return know of variables together is what one of them has after it", function()
	analyze[[
		local function f(): (true, nil) | (false, string) return _ as any end

		local function g(): true return true end

		local function h(x: boolean, y: boolean)
			local ok, err

			if x then ok, err = f() else ok, err = g() end

			if not ok then attest.equal(err, _ as string) end

			local a, b = f()

			-- without an else, what was known before the if and what the condition says
			if y and a then a, b = g() end

			if not a then attest.equal(b, _ as string) end
		end
	]]
end)

test("a local given arithmetic of constants is what it is of the constants they are narrowed to", function()
	analyze[[
		local function f(x: 1 | 2, y: 1 | 2)
			local z = x + y

			if x == 1 then attest.equal(z, _ as 2 | 3) end

			if x ~= 1 then return end

			attest.equal(z, _ as 2 | 3)
		end
	]]
end)

test("both sides of an and narrow the locals that were given sums of the variables they compare", function()
	analyze[[
		local x: 1 | 2
		local y: 1 | 2
		local z: 1 | 2
		local w: 1 | 2
		local a = x + y
		local b = z + w

		if x == y and z == w then
			attest.equal(a, _ as 2 | 4)
			attest.equal(b, _ as 2 | 4)
		end
	]]
end)

test("a value that is nil or any and known to be the any of a tuple is the any", function()
	analyze[[
		local function get(): (string, any) | (nil, nil) return _ as any end

		local function f()
			local key, val = get()

			if not key then return end

			attest.equal(val, _ as any)
		end
	]]
end)

test("a field or a variable given a value that facts are known of is that value in them", function()
	analyze[[
		local function f(x: 1 | 2, y: 1 | 2)
			local z = x + y
			local t = {sum = z, inner = {sum = z}}
			local w = z

			if x == 1 then
				attest.equal(t.sum, _ as 2 | 3)
				attest.equal(t.inner.sum, _ as 2 | 3)
				attest.equal(w, _ as 2 | 3)
			end
		end
	]]
end)

test("arithmetic of ranges is worked out of what they are narrowed to", function()
	analyze[[
		local function f(x: 0 .. 10, y: 0 .. 10)
			local z = x + y
			local b = z + 1

			if x == 5 then
				attest.equal(z, _ as 5 .. 15)
				attest.equal(b, _ as 6 .. 16)
			end
		end
	]]
end)

test("the values of a call that gives one of several tuples are known together also when one of them ends in ...any", function()
	analyze[[
		local function load(f: function=(...any)>(...any))
			local ok, res = pcall(f)

			if not ok then error(res) end

			attest.equal(res, _ as any)
		end
	]]
end)

test("the start that string.find gives being true says that stop is a number", function()
	analyze[[
		local str = _ as string
		local start, stop = str:find(_ as string)
		attest.equal(start, _ as nil | number)
		attest.equal(stop, _ as nil | number)
		if start then
			attest.equal(start, _ as number)
			attest.equal(stop, _ as number)
		end
	]]
end)

test("the start that string.find gives being nil says that stop is nil in the else", function()
	analyze[[
		local str = _ as string
		local start, stop = str:find(_ as string)
		if start then
			attest.equal(stop, _ as number)
		else
			attest.equal(start, _ as nil)
			attest.equal(stop, _ as nil)
		end
	]]
end)

test("checking stop instead of start also narrows start", function()
	analyze[[
		local str = _ as string
		local start, stop = str:find(_ as string)
		if stop then
			attest.equal(start, _ as number)
			attest.equal(stop, _ as number)
		end
	]]
end)

test("the values of a function that returns a union of tuples tell each other apart", function()
	analyze[[
		local function foo()
			return _ as (number, string) | (nil, nil)
		end
		local a, b = foo()
		attest.equal(a, _ as nil | number)
		attest.equal(b, _ as nil | string)
		if a then
			attest.equal(a, _ as number)
			attest.equal(b, _ as string)
		end
	]]
end)

test("the first of three values from a union of tuples tells what the other two are", function()
	analyze[[
		local function foo()
			return _ as (true, number, string) | (false, nil, nil)
		end
		local ok, num, str = foo()
		if ok then
			attest.equal(num, _ as number)
			attest.equal(str, _ as string)
		else
			attest.equal(num, _ as nil)
			attest.equal(str, _ as nil)
		end
	]]
end)

-- pcall with uncertain error should return union-of-tuples and entangle
test("what pcall gives first tells if the second is the returned value or the error", function()
	analyze[[
		local ok, err = pcall(function()
			if math.random() > 0.5 then error("!") end
			return 1337
		end)
		attest.equal(ok, _ as false | true)
		attest.equal(err, _ as 1337 | string)
		if ok then
			attest.equal(ok, _ as true)
			attest.equal(err, _ as 1337)
		else
			attest.equal(ok, _ as false)
			attest.equal(err, _ as string)
		end
	]]
end)

test("values assigned together in branches still tell each other apart after the branches are joined", function()
	analyze[[
		local function f(): (true, nil) | (false, string) return _ as any end
		local function g(): true return true end
		local function h(x: boolean)
			local ok, err

			if x then
				ok, err = f()
			else
				ok, err = g()
			end

			if not ok then
				attest.equal(err, _ as string)
			else
				attest.equal(err, nil)
			end
		end
	]]
end)

test("what two variables were before the branch that assigned them is not from the tuple", function()
	analyze[[
		local function f(): (true, nil) | (false, string) return _ as any end
		local function h(x: boolean)
			local a, b

			if x then a, b = f() end

			if not a then attest.equal(b, _ as string | nil) end
		end
	]]
end)

test("a, b = x, y in a branch is a tuple of its own", function()
	analyze[[
		local function k(): (number, nil) | (nil, string) return _ as any end
		local function h(x: boolean)
			local n, err

			if x then
				n, err = k()
			else
				n, err = 1, nil
			end

			if not n then attest.equal(err, _ as string) end
		end
	]]
end)

test("a variable that a branch does not assign is not known together with one that it does", function()
	analyze[[
		local function k(): (number, nil) | (nil, string) return _ as any end
		local function h(x: boolean)
			local n, err = k()

			if x then n = 1 end

			if not n then attest.equal(err, _ as string | nil) end
		end
	]]
end)

test("a pair assigned again from another tuple is known together, and not when one of them is changed alone", function()
	analyze[[
		-- a local that a branch assigns again from another tuple
		local function find(k: string): ({k = string}, nil) | (false, string) return _ as any end
		local function f(x: boolean): ({k = string}, nil) | (false, string)
			local res, err = find("a")

			if not res and x then res, err = find("b") end

			if not res then return res, err end

			return res
		end
		local function g(x: boolean)
			local res, err = find("a")

			if x then res = false end

			-- res was changed alone, err is not what res says
			if not res then attest.equal(err, _ as string | nil) end
		end
	]]
end)

test("a, b = x, y with each of them one of several values says nothing of them together", function()
	analyze[[
		-- a, b = x, y with each of them one of several values says nothing of them together, and what was known of a
		-- before a condition on b is still known
		local function f(l: {u = {} | false}, r: {u = {} | false})
			local a, b = l.u, r.u

			if a and not b then attest.equal(a, _ as {}) end
		end
	]]
end)

test("a value of a call narrows the other one in an and with a condition on something else", function()
	analyze[[
		local function f(): (true, nil) | (false, string) return _ as any end
		local function h(x: string | nil)
			local ok, err = f()

			if x and not ok then
				attest.equal(err, _ as string)
				attest.equal(x, _ as string)
			end
		end
	]]
end)

-- what an early return with a part that is not tracked says is nothing, the values of a tuple stay correlated
test("values of one call still belong together after an early return that also depends on another call", function()
	analyze[[
		local function inner(x: number): (true, nil) | (false, {[number] = string})
			if x > 1 then return true end
			return false, {"no"}
		end
		local function f(): boolean return math.random() > 0.5 end
		local function need(r: {[number] = string}) end

		local function A(x: number)
			local ok, reason = inner(x)
			if f() and not ok then return end
			if not ok then need(reason) end
		end
		A(_ as number)

		local function B(x: number)
			local ok, reason = inner(x)
			if not ok and f() then return end
			if not ok then need(reason) end
		end
		B(_ as number)
	]]
end)
