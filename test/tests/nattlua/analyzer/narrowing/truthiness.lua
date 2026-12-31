local variables = require("nattlua.analyzer.base.variables")

-- TODO: might be a duplicate of "an optional literal stays narrowed in and between nested ifs on the same variable"
test("an optional literal is not nil inside an if on it and optional again after it", function()
	analyze([[
		local a: nil | 1

		if a then
			attest.equal(a, _ as 1)
		end

		attest.equal(a, _ as 1 | nil)
	]])
end)

test("an optional literal is the literal in the if, nil in the else and optional again after it", function()
	analyze([[
		local a: nil | 1

		if a then
			attest.equal(a, _ as 1)
		else
			attest.equal(a, _ as nil)
		end

		attest.equal(a, _ as 1 | nil)
	]])
end)

test("an optional literal is nil inside an if not on it and optional again after it", function()
	analyze([[
		local a: nil | 1

		if not a then
			attest.equal(a, _ as nil)
		end

		attest.equal(a, _ as 1 | nil)
	]])
end)

-- TODO: might be a duplicate of "a boolean is narrowed by x and not x, and a nested if that contradicts it is not reached"
test("not on a boolean makes it false in the if and true in the else", function()
	analyze[[
		local a: true | false

		if not a then
			attest.equal(a, false)
		else
			attest.equal(a, true)
		end
	]]
end)

test("a boolean is narrowed by x and not x, and a nested if that contradicts it is not reached", function()
	analyze[[
		local a: true | false

		if a then
			attest.equal(a, true)
		else
			attest.equal(a, false)
		end

		if not a then
			attest.equal(a, false)
		else
			attest.equal(a, true)
		end

		if not a then
			if a then
				attest.equal("this should never be reached")
			end
		else
			if a then
				attest.equal(a, true)
			else
				attest.equal("unreachable code!!")
			end
		end
	]]
end)

test("an optional literal stays narrowed in and between nested ifs on the same variable", function()
	analyze[[
		local a: nil | 1

		if a then
			attest.equal(a, _ as 1)
			if a then
				if a then
					attest.equal(a, _ as 1)
				end
				attest.equal(a, _ as 1)
			end
		end

		attest.equal(a, _ as 1 | nil)
	]]
end)

test("a union of many types is split into its truthy members in the if and false and nil in the else", function()
	analyze[[
		local a: true | false | number | "foo" | "bar" | nil | 1

		if a then
			attest.equal(a, _ as true | number | "foo" | "bar" | 1)
		else
			attest.equal(a, _ as false | nil)
		end

		if not a then
			attest.equal(a, _ as false | nil)
		end

		if a == "foo" then
			attest.equal(a, "foo")
		end
	]]
end)

test("a boolean is true in an if of it, false in an if of not it, and still both in an if of either", function()
	analyze[[
		local a: boolean

		if not a or a then attest.equal(a, _  as boolean) end

		if not a then attest.equal(a, false) end

		if a then attest.equal(a, true) end
	]]
end)

-- TODO: might be a duplicate of a test without a name in expressions.lua
test("not not x narrows x to what is true, and only inside the if", function()
	analyze[[
		local a: nil | 1

		if not not a then
			attest.equal(a, 1)
		end

		attest.equal(a, _ as 1 | nil)
	]]
end)

test("ifs on different variables after each other do not interfere, and both can be nil after them", function()
	analyze[[
		local x: number | nil
		local y: string | nil
		if x then
			attest.equal(x, _ as number)
		end
		if y then
			attest.equal(y, _ as string)
		end
		attest.equal(x, _ as number | nil)
		attest.equal(y, _ as string | nil)
	]]
end)

-- TODO: might be a duplicate of "not not x narrows x to what is true, and only inside the if"
test("not not x narrows x to a number", function()
	analyze[[
		local x: number | nil
		if not not x then
			attest.equal(x, _ as number)
		end
	]]
end)

test("not not not x narrows the same as not x", function()
	analyze[[
		local x: number | nil
		if not not not x then
			attest.equal(x, nil)
		end
	]]
end)

test("not not not not x narrows the same as x", function()
	analyze[[
		local x: number | nil
		if not not not not x then
			attest.equal(x, _ as number)
		end
	]]
end)

test("narrowing by truthiness in a branch where the variable was compared with another variable", function()
	analyze[[
		local function f(x: string | nil, y: string | nil)
			if x == y then
				if x then attest.equal(x, _ as string) end
				if y then attest.equal(y, _ as string) end
			end
		end
	]]
end)

test("a value read from a list is narrowed by truthiness after it was compared with one from another list", function()
	analyze[[
		local function f(a: {[number] = string}, b: {[number] = string}, i: number, j: number)
			local x = a[i]
			local y = b[j]

			if x == y then
				if x then local s: string = x end
			end
		end
	]]
end)

test("a variable is narrowed by its truthiness and by a literal", function()
	analyze[[
		local function f(s: false | string)
			if s == "x" then
				attest.equal(s, _ as "x")
			elseif s then
				attest.equal(s, _ as string)
			else
				attest.equal(s, _ as false)
			end
		end
	]]
end)

test("what is not false is any without false, which is not the same as false or any", function()
	analyze[[
		local function f(x: false | any)
			if not x then return end

			attest.equal(x, _ as any)
		end
	]]
end)

test("a pointer that is == nil is NULL, and one that is ~= nil is not", function()
	analyze[[
		local ffi = require("ffi")
		local p = ffi.new<|"struct {int x;} *"|>

		if p == nil then
			attest.expect_diagnostic<|"error", "attempt to index null cdata"|>
			local x = p.x
		else
			local x = p.x
		end
	]]
end)

test("a cdata is true also when it is NULL, and its lua type is cdata", function()
	analyze[[
		local ffi = require("ffi")

		local function f(x: nil | ffi.new<|"struct {int x;} *"|>, y: number | ffi.new<|"int[1]"|>)
			if not x then return end

			attest.equal(x, _ as ffi.new<|"struct {int x;} *"|>)

			if type(y) == "cdata" then attest.equal(y, _ as ffi.new<|"int[1]"|>) end
		end
	]]
end)

test("a global the program sets is narrowed like a variable", function()
	analyze[[
		SOME_GLOBAL = _ as nil | {inner = nil | {x = number}}

		local function f()
			if SOME_GLOBAL and SOME_GLOBAL.inner then attest.equal(SOME_GLOBAL.inner.x, _ as number) end

			if not SOME_GLOBAL then return end

			attest.equal(SOME_GLOBAL, _ as {inner = nil | {x = number}})
		end
	]]
end)
