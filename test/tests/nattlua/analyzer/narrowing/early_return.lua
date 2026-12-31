test("a boolean is false after an if on it that returns", function()
	analyze[[
		local x: true | false

		if x then return end

		attest.equal(x, false)
	]]
end)

test("a boolean is true after an if not on it that returns", function()
	analyze[[
		local x: true | false

		if not x then return end

		attest.equal(x, true)
	]]
end)

test("an optional literal is not nil after an if not on it that returns", function()
	analyze([[
		local a: nil | 1
		if not a then return end
		attest.equal(a, 1)
	]])
end)

test("an optional literal is nil after an if on it that returns", function()
	analyze([[
		local a: nil | 1
		if a then return end
		attest.equal(a, nil)
	]])
end)

test("what an if that returns rules out is still ruled out in nested do blocks", function()
	analyze[[
		local x: nil | true

		if not x then
			return
		end

		do
			do
				attest.equal(x, true)
			end
		end
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("the result of tonumber can be added to in a certain if after returning when it is nil", function()
	analyze[[
		local function parse_unicode_escape(s: string)
			local n = tonumber(s:sub(1, 1))

			if not n then
				return
			end

			if true then
				return n + 1
			end
		end
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a local copy of a value made after returning when it is nil is not nil either", function()
	analyze[[
		local function parse_unicode_escape(s: string)
			local n = tonumber(s:sub(1, 1))

			if not n then
				return
			end

			if true then
				local a = n
				return a + 1
			end
		end
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a value stays narrowed by its own return after a return and an if on another value", function()
	analyze[[
		do
			local s: string
			local _1337_false: false | 1337
			local _7777_false: false | 7777

			if not _1337_false then
				return
			end

			if not _7777_false then
				return
			end

			if _7777_false then
				return _1337_false - 1
			end
		end
	]]
end)

test("a variable set to true in an uncertain branch is true after returning when it is not", function()
	analyze[[
		local foo = false

		if Any() then
			foo = true
		end
		if not foo then
			return
		end

		attest.equal(foo, true)
	]]
end)

test("what is written after an assert in a block is certain after the block", function()
	analyze[[
		local x = 1

		do
			assert(math.random() > 0.5)

			x = 2
		end

		attest.equal(x, 2)
	]]
end)

test("several ifs that return narrow a number one after the other until no value is left and the code after is not run", function()
	analyze[[
		local x = _ as 1 | 2 | 3
		if x == 1 then return end
		attest.equal(x, _ as 2 | 3)
		if x ~= 3 then return end
		attest.equal(x, _ as 3)
		if x == 3 then return end
		error("dead code")
	]]
end)

test("code after an if and else that both return is not run", function()
	analyze[[
		local x = _ as 1 | 2

		if x == 1 then
			attest.equal(x, 1)
			return
		else
			attest.equal(x, 2)
			return
		end

		error("shouldn't happen")
	]]
end)

test("a function that returns only some of the times gives nil or its value after an if that may have returned", function()
	analyze[[
		local function last_error()
			if math.random() > 0.5 then return "hello" end
		end

		if math.random() > 0.5 then return end

		local str = last_error()
		attest.equal(str, _  as nil | "hello")
	]]
end)

test("a field is not nil after an if that returns when it is nil", function()
	analyze[[
		do
			local x: {foo = nil | true}

			if x.foo == nil then
			return
			end

			attest.equal(x.foo, true)
		end
	]]
end)

test("a variable written in a branch is nil after a nested if that returns when it is set, and after the outer if", function()
	analyze[[
		local path

		if _ as boolean then
			path = _ as nil | string

			if path then
				attest.equal(path, _ as string)
				return
			end

			attest.equal(path, _ as nil)
		end

		attest.equal(path, _ as nil)
	]]
end)

test("a variable is nil after an if that breaks when it is set, and nil or set after the loop", function()
	analyze[[
		local path

		while _ as boolean do
			path = _ as nil | string

			if path then
				attest.equal(path, _ as string)
				break
			end

			attest.equal(path, _ as nil)
		end

		attest.equal(path, _ as nil | string)
	]]
end)

test("a variable is nil after an if that breaks when it is set, and nil or set after each of two nested loops", function()
	analyze[[
		local x

		while _ as boolean do
			while _ as boolean do
				x = _ as string

				if x then
					attest.equal(x, _ as string)

					break
				end

				attest.equal(x, _ as nil)
			end

			attest.equal(x, _ as nil | string)

			if x then
				attest.equal(x, _ as string)

				break
			end

			attest.equal(x, _ as nil)
		end

		attest.equal(x, _ as nil | string)
	]]
end)

test("a field is not nil after an if that returns when it is not there", function()
	analyze[[
		local t: {foo = nil | number}
		if not t.foo then return end
		attest.equal(t.foo, _ as number)
	]]
end)

-- TODO: might be a duplicate of "a field is not nil after an if that returns when it is not there"
test("a field is its literal after an if not that returns", function()
	analyze[[
		local t: {foo = nil | 1}
		if not t.foo then return end
		attest.equal(t.foo, 1)
	]]
end)

test("a field is nil after an if not not that returns", function()
	analyze[[
		local t: {foo = nil | 1}
		if not not t.foo then return end
		attest.equal(t.foo, nil)
	]]
end)

-- when a condition with an and is false only one of its parts has to be, so after an early return
-- on it nothing is known of the parts
test("nothing is known of the parts of an and after an early return on it", function()
	analyze[[
		local function f(ok: boolean, y: boolean)
			if not ok and y then return 1 end

			attest.equal(ok, _ as boolean)

			if not ok then return 2 end

			attest.equal(ok, true)
			return 3
		end
	]]
end)

test("nothing is known of a variable after an early return on an and of it and a method call", function()
	analyze[[
		local function f(ok: boolean, a: {IsCalled = function=(self)>(boolean)})
			if not ok and not a:IsCalled() then return 1 end

			attest.equal(ok, _ as boolean)
		end
	]]
end)

test("what a branch that returned wrote is not what comes after it in the function", function()
	analyze[[
		local function f(c: boolean)
			local d: number | nil = 1

			if c then
				d = nil
				return
			end

			attest.equal(d, _ as number)
		end
	]]
end)

test("what a branch that broke out of a loop wrote is not what comes after it in the loop", function()
	analyze[[
		local function f(list: List<|number|>)
			for _, v in ipairs(list) do
				local d: number | nil = 1

				if v > 1 then
					d = nil
					break
				end

				attest.equal(d, _ as number)
			end
		end
	]]
end)

test("if a and not b returns, then b is there when a is", function()
	analyze[[
		local function f(a: nil | number, b: nil | number)
			if a and not b then return nil end

			if a then attest.equal(b, _ as number) end
		end
	]]
end)

test("if a and not a.x returns, then a.x is there when a is", function()
	analyze[[
		local function f(addr: nil | {x = nil | number})
			if addr and not addr.x then return nil end

			if addr then attest.equal(addr.x, _ as number) end
		end
	]]
end)

test("if a and not b returns and then not a returns, b is there", function()
	analyze[[
		local function f(a: nil | number, b: nil | number)
			if a and not b then return nil end

			if not a then return nil end

			attest.equal(b, _ as number)
		end
	]]
end)

test("if a and b returns, then b is not there when a is", function()
	analyze[[
		local function f(a: nil | number, b: nil | number)
			if a and b then return nil end

			if a then attest.equal(b, _ as nil) end
		end
	]]
end)

test("if a and not b returns, neither is known on its own after it", function()
	analyze[[
		local function f(a: nil | number, b: nil | number)
			if a and not b then return nil end

			attest.equal(b, _ as nil | number)
			attest.equal(a, _ as nil | number)
		end
	]]
end)

test("if a and not b returns, a is not known when b is there", function()
	analyze[[
		local function f(a: nil | number, b: nil | number)
			if a and not b then return nil end

			if b then attest.equal(a, _ as nil | number) end
		end
	]]
end)

-- what was written is not what the implication was about
test("if a and not b returns, what is written to b after it is what b is when a is there", function()
	analyze[[
		local function f(a: nil | number, b: nil | number)
			if a and not b then return nil end

			b = nil

			if a then attest.equal(b, _ as nil) end
		end
	]]
end)

test("after an if whose branch returns, what holds is what the condition says when it is false", function()
	analyze[[
		local function f(x: string | nil)
			if not x then return end

			attest.equal(x, _ as string)
		end
	]]
end)

test("after a branch of x ~= y returns x is y", function()
	analyze[[
		local x = _ as 1 | 2 | 3
		if x == 1 then return end
		attest.equal(x, _ as 2 | 3)
		if x ~= 3 then return end
		attest.equal(x, _ as 3)
	]]
end)

test("after an if on a and not b returns, b is known to be there when a is", function()
	analyze[[
		local function f(a: nil | number, b: nil | number)
			if a and not b then return nil end

			if a then attest.equal(b, _ as number) end
		end
	]]
end)

test("after an if whose branch returns a field is what the condition says when it is false", function()
	analyze[[
		local function f(t: {foo = nil | number})
			if not t.foo then return end

			attest.equal(t.foo, _ as number)
		end
	]]
end)

test("a union of a literal and string is still all of it after an if on it and another variable returns", function()
	analyze[[
		-- a value that can be any of several narrower ones is all of them, in whichever order they are
		local type S = {is = function=(self, string)>(boolean), name = function=(self)>(string)}
		local function empty_or(self: S, q: boolean, scope: "local" | "global")
			local word = q and "" or self:name()
			if word == "macroexp" and scope == "local" then return nil end
			if scope == "global" then attest.equal(word, _ as string | "") end
		end
		local function empty_or_after(self: S, q: boolean, scope: "local" | "global")
			local word = q and self:name() or ""
			if word == "macroexp" and scope == "local" then return nil end
			if scope == "global" then attest.equal(word, _ as string | "") end
		end
		local function declared(word: "" | string, scope: "local" | "global")
			if word == "macroexp" and scope == "local" then return nil end
			if scope == "global" then attest.equal(word, _ as string | "") end
		end
	]]
end)

test("x == 1 takes 1 out of x after an if that returns", function()
	analyze([[
		local function test()
			local x: 1 | 2 | 3

			if x == 1 then return end

			attest.equal(x, _ as 2 | 3)
		end
	]])
end)

-- TODO: might be a duplicate of "x == 1 takes 1 out of x after an if that returns"
test("x == 1 takes 1 out of x after an if that returns a value", function()
	analyze([[
		local function test()
			local x: 1 | 2 | 3

			if x == 1 then
				return "one"
			end

			attest.equal(x, _ as 2 | 3)
		end
	]])
end)

test("two ifs that each return for one literal leave only the last one", function()
	analyze([[
		local function test()
			local x: 1 | 2 | 3

			if x == 1 then return "one" end
			if x == 2 then return "two" end

			attest.equal(x, 3)
		end
	]])
end)

test("nothing is known of i or j after an if on i > 0 and j > 0 that returns", function()
	analyze[[
		local function g(i: number, j: number)
			if i > 0 and j > 0 then return 1 end

			attest.equal(i, _ as number)
			attest.equal(j, _ as number)
		end
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("j can still be positive after an if on i > 0 and j > 0 that returns", function()
	analyze[[
		local function g(i: number, j: number)
			if i > 0 and j > 0 then return 1 end

			-- j can still be positive when i is not
			if j >= 1 then return 2 end
		end
	]]
end)

test("what is known after an if that throws is known where the if is, and not in the other branches of the if that it is in", function()
	analyze[[
		local function f(val: boolean | number | cdata, c: boolean)
			if c then
				if type(val) ~= "number" then error("not a number") end

				attest.equal(val, _ as number)
			else
				attest.equal(val, _ as boolean | number | cdata)
			end
		end
	]]
end)

test("what is known after an if on a literal that throws is not known in the else or after the outer if", function()
	analyze[[
		local function f(val: number | string, c: boolean)
			if c then
				if val == "a" then error("a") end
			else
				attest.equal(val, _ as number | string)
			end

			attest.equal(val, _ as number | string)
		end
	]]
end)

test("a return in an else leaves the function only when the branches before it do too", function()
	analyze[[
		local function test(x: "a" | "b" | "c")
			local f

			if x == "a" then f = 1 else return "left" end

			return f
		end

		attest.equal(test(_ as "a" | "b" | "c"), _ as 1 | "left")
	]]
end)

test("if not a or a.x ~= y returns, a is not nil after it, and neither when the condition has a.x == y", function()
	local diagnostics = diagnose[=[
		local function f(previous: {path = string | nil, data = List<|number|>} | nil, p: string)
			if not previous or previous.path ~= p then return 1 end

			local d = previous.data
		end

		local function g(previous: {path = string | nil, data = List<|number|>} | nil)
			if not previous or previous.path ~= "a" then return 1 end

			local d = previous.data
		end

		local function h(previous: {path = string | nil, data = List<|number|>} | nil, p: string)
			if not previous or previous.path == p then return 1 end

			local d = previous.data
		end
	]=]
	equal(#diagnostics, 0)
end)

test("what an early return says in a block is not said to the other branch or to the code after the block", function()
	local diagnostics = diagnose[=[
		local function f(a: boolean | nil, b: boolean)
			if b then
				if a then return 1 end

				return 2
			else
				if a then return 3 end

				return 4
			end
		end

		local function g(a: boolean | nil, b: boolean)
			if b then
				if a then return 1 end

				return 2
			end

			if a then return 3 end

			return 4
		end
	]=]
	equal(#diagnostics, 0)

	local d = diagnose_one[=[
		local function f(a: 1 | nil, b: boolean)
			if b then
				if not a then return end
			end

			local c: 1 = a
		end
	]=]
	equal(d.text, "a")
end)

test("what an early return says of a field is not said outside of the block it is in", function()
	local diagnostics = diagnose[=[
		local function f(t: {x = 1 | nil}, b: boolean)
			if b then
				if t.x then return 1 end

				return 2
			else
				if t.x then return 3 end

				return 4
			end
		end
	]=]
	equal(#diagnostics, 0)

	local d = diagnose_one[=[
		local function f(t: {x = 1 | nil}, b: boolean)
			if b then
				if not t.x then return end

				local c: 1 = t.x
			end

			local d: 1 = t.x
		end
	]=]
	equal(d.text, "t.x")
	equal(d.line, 8)
end)

test("what an early return says is still said to the code after it in the block it is in", function()
	local diagnostics = diagnose[=[
		local function f(a: 1 | nil)
			if not a then return end

			local c: 1 = a
		end

		local function g(a: 1 | nil, b: boolean)
			if b then
				if not a then return end

				local c: 1 = a
			end
		end
	]=]
	equal(#diagnostics, 0)
end)

test("a value is not nil after an if when every branch returns or assigns to it if it is nil", function()
	local diagnostics = diagnose[=[
		local function get(): number | nil
			return math.random() > 0.5 and 1 or nil
		end

		local function both_return(c: boolean)
			local obj = get()

			if c then
				if not obj then return 0 end
			else
				if not obj then return 1 end
			end

			return obj + 1
		end

		local function one_returns_one_assigns(c: boolean)
			local obj = get()

			if c then
				if not obj then return 0 end
			else
				if not obj then obj = 7 end
			end

			return obj + 1
		end

		local function nested_assignment(c: boolean)
			local obj = get()

			if c then
				if not obj then obj = get() end

				if not obj then return 0 end
			else
				if not obj then obj = get() end

				if not obj then return 1 end
			end

			return obj + 1
		end
	]=]
	equal(#diagnostics, 0)

	-- when only one of the branches says it is not nil, it can be
	local d = diagnose_one[=[
		local function get(): number | nil
			return math.random() > 0.5 and 1 or nil
		end

		local function f(c: boolean)
			local obj = get()

			if c then
				if not obj then return 0 end
			end

			return obj + 1
		end
	]=]
	equal(d.text, "obj + 1")
end)

-- TODO: might be a duplicate of "a field is its literal after an if not that returns"
test("an optional field is the literal 1 after an if not on it that returns", function()
	analyze[[
		local x: {foo = nil | 1}

		if not x.foo then return end
		attest.equal(x.foo, _ as 1)
	]]
end)

-- TODO: might be a duplicate of "a field is not nil after an if that returns when it is nil"
test("an optional literal field is the literal after an if that returns when it is == nil", function()
	analyze[[
		local x: {foo = nil | 1}

		if x.foo == nil then return end
		attest.equal(x.foo, 1)
	]]
end)

test("an optional literal field is nil after an if that returns when it is ~= nil", function()
	analyze[[
		local x: {foo = nil | 1}

		if x.foo ~= nil then return end
		attest.equal(x.foo, nil)
	]]
end)

-- TODO: might be a duplicate of "an optional literal field is the literal after an if that returns when it is == nil"
test("an optional true field is true after an if that returns when it is == nil", function()
	analyze[[
		local x: {foo = nil | true}

		if x.foo == nil then
		return
		end

		attest.equal(x.foo, true)
	]]
end)

-- TODO: might be a duplicate of "an optional literal field is nil after an if that returns when it is ~= nil"
test("an optional true field is nil after an if that returns when it is ~= nil", function()
	analyze[[
		local x: {foo = nil | true}

		if x.foo ~= nil then
			return
		end

		attest.equal(x.foo, nil)
	]]
end)

-- TODO: might be a duplicate of "an optional field is the literal 1 after an if not on it that returns"
test("an optional true field is true after an if not on it that returns", function()
	analyze[[
		local x: {foo = nil | true}

		if not x.foo then
		return
		end

		attest.equal(x.foo, true)
	]]
end)

test("an optional true field is nil after an if on it that returns", function()
	analyze[[
		local x: {foo = nil | true}

		if x.foo then
			return
		end

		attest.equal(x.foo, nil)
	]]
end)
