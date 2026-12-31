test("the right side of x == 1 or f(x) sees x without 1", function()
	analyze[[
		local function test(LOL)
			attest.equal(LOL, "str")
		end

		local x: 1 | "str"
		if x == 1 or test(x) then

		end
	]]
end)

test("the right side of x ~= 1 or f(x) sees x as 1", function()
	analyze[[
		local function test(LOL)
			attest.equal(LOL, 1)
		end

		local x: 1 | "str"
		if x ~= 1 or test(x) then

		end
	]]
end)

test("the value of x ~= 1 or f(x) is true or what f returns for 1", function()
	analyze[[
		local function test(LOL)
			return LOL
		end

		local x: 1 | "str"
		local y = x ~= 1 or test(x)

		attest.equal<|y, 1 | true|>
	]]
end)

test("a field is true in a call on the right side of an and that checks it first, and in the body after that call", function()
	analyze[[
		local function test(x: ref any)
			attest.equal(x, true)
			return true
		end

		local function foo(x: {foo = boolean | nil})
			if x.foo and test(x.foo) then
				attest.equal(x.foo, true)
			end
		end
	]]
end)

test("a type check and a field that is always truthy leave only the other type in the else", function()
	analyze[[
		local type AddressInfo = {
			addrinfo = 1337
		}
		local function connect(host: string | AddressInfo)
			if type(host) == "table" and host.addrinfo then
			else
				attest.equal(host, _ as string)
			end
		end
	]]
end)

-- TODO: might be a duplicate of "if A elseif B elseif C, the ones before are false and the ones after are not known" in boolean_algebra.lua
test("each elseif on another boolean knows that the ones before it are false and nothing of the ones after it", function()
	analyze[[
		local A = _ as true | false
		local B = _ as true | false
		local C = _ as true | false

		if A then
			attest.equal(A, true)
			attest.equal(B, _ as true | false)
			attest.equal(C, _ as true | false)
		elseif B then
			attest.equal(A, false)
			attest.equal(B, true)
			attest.equal(C, _ as true | false)
		elseif C then
			attest.equal(A, false)
			attest.equal(B, false)
			attest.equal(C, true)
		end
	]]
end)

test("an or inside the right side of an and still sees what the left side narrowed", function()
	analyze[[
		local path = _ as string | nil

		if path and (path:find("a") or path:find("b")) then
			attest.equal(path, _ as string)
		end

		local found = path and (path:find("a") or path:find("b"))
	]]
end)

test("the left side of an and is called before the right side", function()
	analyze[[
		local res = 0
		local a = function(x)
			if res == 0 then
				attest.equal(x, 1)
			elseif res == 1 then
				attest.equal(x, 2)
			end
			res = x
			return true
		end
		local b = a(1) and a(2)
	]]
end)

-- TODO: looks off, an attest that fails is not noticed, as TEST_DISABLE_ERROR_PRINT also keeps errors from failing the test. It holds without it too
test("an and with a left side that is false or a table is false or the right side", function()
	_G.TEST_DISABLE_ERROR_PRINT = true
	analyze[[
        local a: false | {foo = true}
        
        -- if left side is false or something, return a union of the left and right side
        local b = a and a.foo

        attest.equal(b, _ as false | true)
    ]]
	_G.TEST_DISABLE_ERROR_PRINT = false
end)

test("the right side of an and is not analyzed when the left side is false", function()
	analyze[[
		local a = function(arg)
			attest.equal(arg, 1)
			return false
		end

		-- if left side of 'and' is false, don't analyze the right side
		local b = a(1) and a(2)
	]]
end)

test("the right side of an or is not analyzed when the left side is true", function()
	analyze[[
		local a = function(arg)
			attest.equal(arg, 1)
			return 1337
		end

		-- if left side of 'or' is true, don't analyze the right side
		local b = a(1) or a(2)
		attest.equal(b, 1337)
	]]
end)

test("an or is the right side when a call on the left side gives false", function()
	analyze[[
		local a = function(arg)
			if arg == 1 then return false end
			return 1337
		end

		-- right side of or
		local b = a(1) or a(2)
		attest.equal(b, 1337)
	]]
end)

test("an or with a boolean on the left side is true or the right side", function()
	analyze[[
		local maybe: false | true
		local b = maybe or 1
		attest.equal(b, _ as true | 1)
	]]
end)

test("a boolean or itself is still true or false", function()
	analyze[[
		local maybe: false | true
		local b = maybe or maybe
		attest.equal(b, _ as true | false)
	]]
end)

test("an or of a boolean and a number that can be nil is true, the number or nil", function()
	analyze[[
		local maybe: false | true
		local maybe2: nil | 1337
		local b = maybe or maybe2
		attest.equal(b, _ as 1337 | nil | true)
	]]
end)

test("an or of a number that can be nil and a boolean is the number, true or false", function()
	analyze[[
		local maybe: false | true
		local maybe2: nil | 1337
		local b = maybe2 or maybe
		attest.equal(b, _ as 1337 | false | true)
	]]
end)

test("an arithmetic expression in the left side of or does not narrow what it is made of on the right side", function()
	analyze[[
		local function T(s: string, o: number): boolean return math.random() > 0.5 end
		local function F(offset: number | nil)
			offset = offset or 0
			return (T("{", offset + 0) and T("x", offset + 1)) or (T("y", offset + 0) and T(",", offset + 1))
		end
		F()
		F(1)
	]]
end)

test("a parameter that is given a default with or is not nil after it", function()
	analyze[[
		local function need(n: number) end
		local function F(offset: number | nil)
			offset = offset or 0
			need(offset)
		end
		F()
	]]
end)

test("what the right side of an and says of a variable is what it is when the and is true", function()
	analyze[[
		local function F(x: number | string | nil)
			if x and type(x) == "number" then attest.equal(x, _ as number) end
		end
		F(_ as number | string | nil)

		local function G(x: 1 | 2 | 3 | nil)
			if x and x == 1 then attest.equal(x, 1) end
		end
		G(_ as 1 | 2 | 3 | nil)

		local function H(x: 1 | 2 | 3)
			if x == 1 or x == 2 then attest.equal(x, _ as 1 | 2) end
		end
		H(_ as 1 | 2 | 3)

		local type A = {Type = "a", a = number}
		local type B = {Type = "b", b = string}
		local function I(x: A | B | nil)
			if x and x.Type == "a" then attest.equal(x.a, _ as number) end
		end
		I(_ as A | B | nil)
	]]
end)

test("what one side of an or says of a variable is not what it is when the other side is what is true", function()
	analyze[[
		local type A = {Type = "a"}
		local type B = {Type = "b"}
		local function f(l: A | B, r: A | B)
			if l.Type == "a" or r.Type == "a" then
				attest.equal(l, _ as A | B)
			else
				attest.equal(l, _ as B)
			end
		end
		f(_ as A | B, _ as A | B)
	]]
end)

test("an and gives the left side only when it is nil or false, so any and x is nil, false or x", function()
	analyze[[
		local a = _ as any
		local v = _ as {x = number}
		attest.equal(a and v, _ as nil | false | {x = number})
		attest.equal(a and 1, _ as nil | false | 1)
		attest.equal(a and a.b, _ as any)
		attest.equal(a or v, _ as any)
		local r = a and v

		if r then attest.equal(r, _ as {x = number}) end
	]]
end)

test("the right side of a and b or a is only reached when a is false if b is always true", function()
	analyze[[
		-- the right side of a and b or a is only reached when a is false if b is always true, whatever kind of expression it is
		local type R = {[number] = any}
		local declared: function=(string)>(R)
		local function plain(s: string): R return {s} end
		local function maybe(s: string | nil) return s end

		local function f(a: string | R, r: R)
			attest.equal(type(a) == "string" and declared(a) or a, _ as R)
			attest.equal(type(a) == "string" and plain(a) or a, _ as R)
			attest.equal(type(a) == "string" and r or a, _ as R)
			attest.equal(type(a) == "string" and {1} or a, _ as R | {1})
			attest.equal(type(a) == "string" and (a .. "a") or a, _ as R | string)
		end

		local function g(a: string | nil)
			attest.equal(a and maybe(a) or a, _ as string | nil)
			attest.superset_of(_ as number | nil, a and #a or a)
		end
	]]
end)

test("a or true and a or false narrows a to what is true, and only inside the if", function()
	analyze[[
		local a: nil | 1

		if a or true and a or false then
			attest.equal(a, _ as 1)
		end

		attest.equal(a, _ as 1 | nil)
	]]
end)

test("if x and y narrows both to not nil", function()
	analyze[[
		local x: number | nil
		local y: string | nil
		if x and y then
			attest.equal(x, _ as number)
			attest.equal(y, _ as string)
		end
	]]
end)

-- TODO: might be a duplicate of a test without a name in expressions.lua
test("if x == 1 or x == 2 narrows x to both, and to the rest in the else", function()
	analyze[[
		local x: 1 | 2 | 3
		if x == 1 or x == 2 then
			attest.equal(x, _ as 1 | 2)
		else
			attest.equal(x, _ as 3)
		end
	]]
end)

-- TODO: might be a duplicate of "a or true and a or false narrows a to what is true, and only inside the if"
test("a or true and a or false narrows a to 1, and only inside the if", function()
	analyze[[
		local a: nil | 1
		if a or true and a or false then
			attest.equal(a, _ as 1)
		end
		attest.equal(a, _ as 1 | nil)
	]]
end)

test("an and of two values that can be nil is nil or the right side", function()
	analyze[[
		local x: nil | number
		local y: nil | string
		local result = x and y
		attest.equal(result, _ as nil | string)
	]]
end)

test("an or with a left side that can be false is the left side without false, or the right side", function()
	analyze[[
		local x: false | number
		local result = x or "fallback"
		attest.equal(result, _ as number | "fallback")
	]]
end)

-- TODO: might be a duplicate of a test without a name in expressions.lua
test("an and of two numbers is the right side", function()
	analyze[[
		local a: 1, b: 2
		local result = a and b
		attest.equal(result, 2)
	]]
end)

test("an or with a variable that is false on the left side is the right side", function()
	analyze[[
		local a = false
		local result = a or 42
		attest.equal(result, 42)
	]]
end)

-- TODO: might be a duplicate of "an or with a variable that is false on the left side is the right side"
test("false or a number is the number", function()
	analyze[[
		local result = false or 42
		attest.equal(result, 42)
	]]
end)

-- TODO: might be a duplicate of "an and of two numbers is the right side"
test("true and a string is the string", function()
	analyze[[
		local result = true and "hello"
		attest.equal(result, "hello")
	]]
end)

test("nil and a string is nil", function()
	analyze[[
		local result = nil and "hello"
		attest.equal(result, nil)
	]]
end)

test("a chain of or is the last value when all before it are nil or false", function()
	analyze[[
		local a: nil | false
		local b: nil | false
		local c: number
		local result = a or b or c
		attest.equal(result, _ as number)
	]]
end)

-- nested not in or expression
test("(not a) or b is true or what b is", function()
	analyze[[
		local a: nil | 1
		local b: nil | 2
		local result = (not a) or b
		-- not a is true when a is nil, false when a is 1
		-- so result is: (a is nil) or (b when a is 1)
		attest.equal(result, _ as 2 | nil | true)
	]]
end)

test("nothing is known of the left side of an and in the else", function()
	analyze[[
		local function f(ok: boolean, y: boolean)
			if not ok and y then
				return 1
			else
				attest.equal(ok, _ as boolean)
			end
		end
	]]
end)

test("the right side of an and is analyzed knowing the left side is true, also when the and is negated", function()
	analyze[[
		local function f(info: {a = number} | nil, p: number)
			if not (info and info.a > p) then return 1 end

			return 2
		end

		local function g(info: {a = number} | nil, p: number)
			local ok = not (info and info.a > p)
			return ok
		end

		local function h(info: {a = number} | nil, p: number)
			for _ = 1, 10 do
				if not (info and info.a > p) then break end
			end
		end
	]]
end)

test("the right side of an or is analyzed knowing the left side is false, also when the or is negated", function()
	analyze[[
		local function f(a: string | nil, b: string | nil)
			local ok = not (a == nil or #a > 5)
			return ok
		end
	]]
end)

test("the condition of an elseif is only looked at when the ones before it were not true", function()
	analyze[[
		local function a(arg: {x = string} | nil)
			if not arg then
				return 2
			elseif arg.x == "table" then
				return 3
			end
		end
	]]
end)

test("an elseif after not arg can index arg, also when an and with not arg came before", function()
	analyze[[
		local function a(arg: {x = string} | nil, c: boolean)
			if not arg and c then
				return 1
			elseif not arg then
				return 2
			elseif arg.x == "table" then
				return 3
			elseif arg.x == "function" then
				return 4
			end
		end
	]]
end)

test("in a and (b or c), a is true in c and b is false in it", function()
	analyze[[
		local type A = {Type = "a", x = number}
		local type B = {Type = "b", y = string}

		local function f(raw: boolean, key: A | B)
			if not raw and (key.Type ~= "a" or attest.equal(key, _ as A)) then end
		end

		local function g(path: string | nil, key: A | B)
			if path and (key.Type ~= "a" or attest.equal(path, _ as string)) then end
		end
	]]
end)

test("a side of an or that is never true can't be what made it true", function()
	analyze[[
		local a: nil | 1

		if a or false then
			attest.equal(a, _ as 1)
		end
	]]
end)

test("and, or and not combine what their parts say", function()
	analyze[[
		local function f(a: nil | number, b: nil | string)
			if a and b then
				attest.equal(a, _ as number)
				attest.equal(b, _ as string)
			end

			if not (a or b) then
				attest.equal(a, nil)
				attest.equal(b, nil)
			end
		end
	]]
end)

test("what one part of an or says is not known when the other part is what is true", function()
	analyze[[
		local function f(a: "x" | "y", c: boolean)
			if a == "x" or c then attest.equal(a, _ as "x" | "y") end
		end
	]]
end)

-- TODO: might be a duplicate of "what one part of an or says is not known when the other part is what is true"
test("what one part of an or says does not hold in the branch", function()
	analyze[[
		local function f(a: "x" | "y", c: boolean)
			if a == "x" or c then
				attest.equal(a, _ as "x" | "y")
			end
		end
	]]
end)

test("a constant in a condition says the other part is what is true", function()
	analyze[[
		local a = _ as 1 | nil
		if a or true and a or false then
			attest.equal(a, _ as 1)
		end
	]]
end)

test("the right side of an and is refined by the left side being true, of an or by it being false", function()
	analyze[[
		local function f(s: false | string, x: nil | {foo = number})
			local a = s == "a" and attest.equal(s, "a")
			local b = not x or attest.equal(x.foo, _ as number)
		end
	]]
end)

-- TODO: might be a duplicate of "the right side of an and is refined by the left side being true, of an or by it being false"
test("the right side of an and sees what the refinements say of the left side", function()
	analyze[[
		local function f(s: false | string)
			local _ = s == "a" and attest.equal(s, _ as "a")
		end
	]]
end)

test("the last part of a and b or c is refined by a being false when b is always true", function()
	analyze[[
		local function f(level: 1 | 2)
			local info = level == 1 and (level + 10) or attest.equal(level, 2)
		end
	]]
end)

-- a field that is not declared is reported and is not known to be nil, what the rest of the condition says still holds
test("a field that is not declared is reported, and what the rest of the condition says still holds", function()
	analyze[[
		local type N = {name = string}
		local type A = {kind = "a", x = number}
		local type B = {kind = "b", x = string}
		local function plain(n: N, x: nil | number)
			attest.expect_diagnostic("error", "{no_key}")
			if n.flag and x then attest.equal(x, _ as number) end
		end
		local function told_apart(n: N, x: A | B)
			attest.expect_diagnostic("error", "{no_key}")
			if n.flag and x.kind == "a" then attest.equal(x.x, _ as number) end
		end
	]]
end)

test("x == 1 and y == 2 makes both the literal and x + y their sum", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2 | 3

		if x == 1 and y == 2 then
			attest.equal(x, 1)
			attest.equal(y, 2)
			attest.equal(x + y, 3)
		end
	]])
end)

test("each elseif that compares both x and y gives x + y a single sum", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2 | 3

		if x == 1 and y == 1 then
			attest.equal(x + y, 2)
		elseif x == 2 and y == 2 then
			attest.equal(x + y, 4)
		elseif x == 3 and y == 3 then
			attest.equal(x + y, 6)
		end
	]])
end)

-- ============================================================
-- Phase 4: Disjunction Support (or / and / ??)
-- ============================================================
test("x == 1 or y == 2 leaves every sum of x and y that either of them allows", function()
	analyze([[
		-- Disjunction with or: x == 1 or y == 2, both branches possible
		-- The or handler integrates Fork/Merge into the constraint store.
		-- Truthy/falsy tracking narrows variables based on the union of both
		-- branches' conditions. For arithmetic involving different variables
		-- in each branch, this gives a valid (but not perfectly precise)
		-- over-approximation. Full branch-aware narrowing requires per-branch
		-- block analysis (future work).
		local x: 1 | 2
		local y: 1 | 2

		if x == 1 or y == 2 then
			-- x is anything when y == 2 is what is true, and y when x == 1 is: (1, 1), (1, 2) and (2, 2)
			attest.equal(x + y, _ as 2 | 3 | 4)
		end
	]])
end)

test("x == 1 and x == 2, which can not both be true, leaves x as it was", function()
	analyze([[
		local x: 1 | 2 | 3

		if x == 1 and x == 2 then
			-- Fork/merge for and: variables retain original domains in over-approximation
			attest.equal(x, _ as 1 | 2 | 3)
		end
	]])
end)

test("x == 1 or x == 2 narrows x to both in the if, and x is what it was after it", function()
	analyze([[
		local x: 1 | 2 | 3

		if x == 1 or x == 2 then
			-- Inside the or, x is narrowed in each branch
			attest.equal(x, _ as 1 | 2)
		end

		-- After the or, x should be back to full domain
		attest.equal(x, _ as 1 | 2 | 3)
	]])
end)

test("x ~= 1 or y ~= 3 leaves every pair but the one that is neither in x + y", function()
	analyze([[
		local x: 1 | 2 | 3
		local y: 1 | 2 | 3

		if x ~= 1 or y ~= 3 then
			-- only x == 1 and y == 3 together is not this, every other pair is
			attest.equal(x + y, _ as 2 | 3 | 4 | 5 | 6)
		end
	]])
end)

test("true or x == 1 says nothing of x", function()
	analyze([[
		local x: 1 | 2

		if true or x == 1 then
			-- Left side is certainly true, right side is short-circuited
			attest.equal(x, _ as 1 | 2)
		end
	]])
end)

test("nothing is known of i or j in the else of i > 0 and j > 0", function()
	analyze[[
		local function g(i: number, j: number)
			if i > 0 and j > 0 then
				return 1
			else
				attest.equal(i, _ as number)
				attest.equal(j, _ as number)
			end
		end
	]]
end)

test("what the right side of an and says of i and j does not hold after the if", function()
	analyze[[
		local function g(i: number, j: number)
			if i > 0 and j > 0 then local a = 1 end

			attest.equal(i, _ as number)
			attest.equal(j, _ as number)
		end
	]]
end)

test("a method called on a union on both sides of an or is not a condition on the union", function()
	analyze[[
		local function f(k: "A" | "B")
			if k:lower() == "a" or k:lower() == "b" then return 1 end

			return 2
		end
	]]
end)

test("a method called on a union on the left side of an or does not narrow it on the right side", function()
	analyze[[
		local function f(k: "a" | "b")
			local y = (k:lower() == "a") or k
			attest.equal(y, _ as true | "a" | "b")
		end
	]]
end)

test("a method called on keysof a table on both sides of an or is not a condition on it", function()
	analyze[[
		local t = {a = 1, b = 2}

		local function f(k: keysof<|t|>)
			if k:lower() == "a" or k:lower() == "b" then return 1 end

			return 2
		end
	]]
end)

test("a boolean field that can be nil is true on the right side of an and that checks it, and what it was after the if", function()
	analyze[[
		local function foo(x: {foo = boolean | nil})
			if x.foo and attest.equal(x.foo, true) then end
			attest.equal(x.foo, _ as boolean | nil)
		end
	]]
end)

test("the right side of not x and (always true) or c is only reached when x is not false", function()
	analyze[[
		local x = _ as false | 1
		-- the middle of a and b or c is true, or c is also run when a is true
		local y = not x and attest.equal(x, false) == false or attest.equal(x, 1)
	]]
end)

test("x == 1 and a or b sees x as 1 in a and as the other literal in b, and x is both after it", function()
	analyze[[
		local x = _ as 1 | 2
		local y = x == 1 and attest.equal(x, 1) or attest.equal(x, 2)
		attest.equal(x, _ as 1 | 2)
	]]
end)

test("a chain of x == 1 and a or x == 2 and b or false gives 1, 2 or false", function()
	analyze[[
		local x = _ as 1|2|3
		local y = x == 1 and attest.equal(x, 1) or x == 2 and attest.equal(x, 2) or false
		attest.equal(y, _ as 1|2|false)
	]]
end)

test("the right side of x == 1 or c sees the literals that are left of a union of three", function()
	analyze[[
		local x = _ as 1|2|3

		if x == 1 or attest.equal(x, _ as 2|3) then

		end
	]]
end)

-- TODO: might be a duplicate of "the right side of x ~= 1 or f(x) sees x as 1"
test("an attest on the right side of x ~= 1 or c sees x as 1", function()
	analyze[[
		local x: 1 | "str"
		if x ~= 1 or attest.equal(x, 1) then

		end
	]]
end)

-- TODO: might be a duplicate of "the right side of x == 1 or f(x) sees x without 1"
test("an attest on the right side of x == 1 or c sees x as the string that is left", function()
	analyze[[
		local x: 1 | "str"
		if x == 1 or attest.equal(x, "str") then

		end
	]]
end)

test("not of a local that is true gives the right side of an or", function()
	analyze[[
		local a = true
		local result = not a or 1
		attest.equal(result, 1)
	]]
end)

-- TODO: might be a duplicate of "the right side of an or is not analyzed when the left side is true"
test("the second call of f(1) or f(2) is not analyzed when the first gives a number", function()
	analyze[[
		local a = function(arg: ref any)
			attest.equal(arg, 1)
			return 1337
		end

		local b = a(1) or a(2)
		attest.equal(b, 1337)
	]]
end)

-- TODO: might be a duplicate of "an and of two numbers is the right side"
test("an and of two declared literals is the right side", function()
	analyze[[
		local a: 1, b: 2
		local result = a and b


		attest.equal(result, 2)
	]]
end)

test("the right side of true and x sees x as any number, also after an if not x that returns", function()
	analyze[[
		local x = _ as number
		if not x then return false end
		local x = true and attest.equal(x, _ as number)
	]]
end)

-- TODO: might be a duplicate of "an or of two comparisons narrows to both literals, and to the third in the else"
test("if x == 1 or x == 3 leaves out the literal between them", function()
	analyze[[
		local a: 1 | 2 | 3
		if a == 1 or a == 3 then
			attest.equal(a, _ as 1 | 3)
		end
	]]
end)

test("(a == 1 or a == 3) and b narrows both a and b", function()
	analyze[[
		local a: 1 | 2 | 3 | nil
		local b: true | nil
		if (a == 1 or a == 3) and b then
			attest.equal(a, _ as 1 | 3)
			attest.equal(b, true)
		end
	]]
end)

test("if t and t.foo narrows a table that can be nil, so its field can be read", function()
	analyze[[
		local c: {foo = true } | nil

		if c and c.foo then
			attest.equal(c.foo, true)
		end
	]]
end)

-- TODO: might be a duplicate of "a or true and a or false narrows a to what is true, and only inside the if"
test("an optional literal is the literal in an if a or true and a or false, and optional again after it", function()
	analyze[[
		local a: nil | 1

		if a or true and a or false then
			attest.equal(a, _ as 1)
		end

		attest.equal(a, _ as 1 | nil)
	]]
end)

-- TODO: might be a duplicate of "if x == 1 or x == 2 narrows x to both, and to the rest in the else"
test("an or of two comparisons narrows to both literals, and to the third in the else", function()
	analyze[[
		local x: 1 | 2 | 3
		if x == 1 or x == 2 then
			attest.equal(x, _ as 1 | 2)
		else
			attest.equal(x, _ as 3)
		end
	]]
end)

test("if t.foo == 1 or t.foo == 2 narrows the field to both", function()
	analyze[[
		local x: {foo = 1 | 2 | 3}

		if x.foo == 1 or x.foo == 2 then
			attest.equal(x.foo, _ as 1 | 2)
		end
	]]
end)

test("each elseif with an or of two comparisons narrows to those two, and the else has what is left", function()
	analyze[[
		local x: 1 | 2 | 3 | 4 | 5 | 6 | 7

		if x == 1 or x == 2 then
			attest.equal(x, _ as 1 | 2)
		elseif x == 3 or x == 4 then
			attest.equal(x, _ as 3 | 4)
		else
			attest.equal(x, _ as 5 | 6 | 7)
		end
	]]
end)

test("each elseif with an or of two comparisons of a field narrows it to those two, and the else has what is left", function()
	analyze[[
		local x: {y = 1 | 2 | 3 | 4 | 5 | 6 | 7}

		if x.y == 1 or x.y == 2 then
			attest.equal(x.y, _ as 1 | 2)
		elseif x.y == 3 or x.y == 4 then
			attest.equal(x.y, _ as 3 | 4)
		else
			attest.equal(x.y, _ as 5 | 6 | 7)
		end
	]]
end)

test("t.x and f(t.x) or nil gives f a string and is a string or nil, for a field that can be nil", function()
	analyze[[
		local function foo(s: ref any)
			attest.equal(s, _ as string)
			return s
		end

		local function get_address_info(data: {socket_type = string | nil})
			attest.equal(data.socket_type, _ as string | nil)

			if data.socket_type then
				attest.equal(data.socket_type, _ as string)
			end

			local hints = {
				ai_socktype = data.socket_type and foo(data.socket_type) or nil,
			}

			attest.equal(hints.ai_socktype, _ as string | nil)
		end

		local info = {socket_type = "stream"}

		get_address_info(info)
	]]
end)

-- TODO: looks off, it passes when it is not pending, so there is no reason for it to be pending
test("a ~= nil and b == nil narrows both, and says nothing of either in the else", function()
	pending[[
		local a: nil | number
		local b: nil | number

		if a ~= nil and b == nil then
			attest.equal(a, _ as number)
			attest.equal(b, _ as nil)
		else
			attest.equal(a, _ as number | nil)
			attest.equal(b, _ as number | nil)
		end
	]]
end)

test("level == 1 and level + 10 or level adds only to the 1, and is 2 for the other", function()
	analyze[[
		local level = _ as 1 | 2
		local info = level == 1 and (level + 10) or level
		attest.equal(info, _ as 11|2)
	]]
end)

-- TODO: looks off, all of the code is commented out, so nothing is checked
test("a and a.b or 1 is 1 when a is nil", function()
	analyze[[
		-- local a = nil
		-- local b = a and a.b or 1
	]]
end)
