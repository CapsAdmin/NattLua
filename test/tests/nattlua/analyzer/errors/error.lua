test("type_error called at runtime reports the message it is given", function()
	analyze([[type_error("hey over here")]], "hey over here")
end)

test("what is after a loop is analyzed when the loop calls a function that always throws in a branch", function()
	local d = diagnose_one[=[
		local function fatal(msg: string)--[[#: nil]]
			error(msg)
		end

		local function f(t: List<|{kind = string}|>)
			for _, x in ipairs(t) do
				if x.kind == "a" then
				else
					fatal("unknown kind")
				end
			end

			local bad: number = "a"
		end
	]=]
	equal(d.msg, phrased("string {mismatch} number"))
	equal(d.text, "\"a\"")
end)

test("a function that can return and throws if it does not is not a function that always throws", function()
	local d = diagnose_one[=[
		local function cast(v: any)
			if v == 1 then return "a" end

			error("not a one")
		end

		local function one(v: any)
			local r = cast(v)
			return r
		end

		local y: nil = one(1)
	]=]
	equal(d.msg, phrased("\"a\" {mismatch} nil"))
	equal(d.text, "one(1)")

	-- what is after the call in a loop is still run
	local d = diagnose_one[=[
		local function cast(v: any)
			if v == 1 then return "a" end

			error("not a one")
		end

		local function all(list: List<|any|>)
			local out = {}

			for i, v in ipairs(list) do
				out[i] = cast(v)
			end

			return out
		end

		local x: nil = all({1, 2})
	]=]
	equal(d.text, "all({1, 2})")
end)

test("error accepts any value, and no value at all", function()
	analyze[[
		local function a() if _ as boolean then error({code = 1}) end end
		local function b() if _ as boolean then error() end end
		local function c() if _ as boolean then error(nil) end end
		local function d() if _ as boolean then error(setmetatable({}, {__tostring = function() return "x" end}), 0) end end
	]]
end)

test("a boolean is true after an if not on it that throws, also when it is returned", function()
	analyze[[
		local function foo()
			local x = _ as boolean
			if not x then
				error("!")
			end
			return x
		end

		local y = foo()
		attest.equal(y, true)
	]]
end)

test("an if not on the result of tonumber that calls a function that always throws leaves a number after it", function()
	analyze[[
		local function throw()
			error("lol")
		end

		local x = tonumber(_ as string)
		attest.equal(x, _ as nil | number)
		if not x then
			throw()
		end
		attest.equal(x, _ as number)
	]]
end)

test("a byte that is only there some of the times is there after an if that throws when it is not", function()
	analyze[[
		local x = ("lol"):byte(1,1 as 1 | 0)
		if not x then
			error("lol")
		end

		attest.equal(x, 108)
	]]
end)

test("a function that throws when tonumber gives nil returns a number", function()
	analyze[[
		local function foo(input)
			local x = tonumber(input)
			if not x then
				error("!")
			end
			return x
		end

		local y = foo(_ as string)
		attest.equal<|y, number|>
	]]
end)

test("an optional literal is not nil after an if not on it that throws", function()
	analyze[[
		local a: 1 | nil

		if not a then
			error("!")
		end

		attest.equal(a, 1)
	]]
end)

test("a branch that throws does not change a variable that it does not mention", function()
	analyze[[
		local a = true

		if Any() then
			error("!")
		end

		attest.equal(a, true)
	]]
end)

-- TODO: might be a duplicate of "a function that returns in a branch and throws at its end gives only the declared number"
-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a function without a return type can return in a branch and throw at its end", function()
	analyze[[
		local function foo()
			local x = math.random() > 0.5
			if x then
				return 1
			end

			error("nope")
		end
	]]
end)

-- TODO: might be a duplicate of "a function that ends with a call that always throws does not miss a return for its declared return type"
-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a function without a return type can return in a branch and call one that always throws at its end", function()
	analyze[[
		local function throw()
			error("nope")
		end

		local function foo()
			local x = math.random() > 0.5
			if x then
				return 1
			end

			throw()
		end
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a function that ends with a call that always throws does not miss a return for its declared return type", function()
	analyze[[
		local function throw()
			error("nope")
		end

		local function foo(): number
			local x = math.random() > 0.5
			if x then
				return 1
			end

			throw()
		end
	]]
end)

test("a function that returns in a branch and throws at its end gives only the declared number", function()
	analyze[[
		local function foo(): number
			local x = math.random() > 0.5
			if x then
				return 1
			end

			error("nope")
		end

		local x = foo()

		attest.equal(x, _ as number)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a function that throws in a branch and returns after it fits its declared return type", function()
	analyze[[
		local function foo(): number
			local x = math.random() > 0.5
			if x then
				error("nope")
			end

			return 1
		end
	]]
end)

test("a function that calls one that always throws in a branch gives only the declared number", function()
	analyze[[
		local function throw()
			error("nope")
		end

		local function foo(): number
			local x = math.random() > 0.5
			if x then
				throw()
			end

			return 1
		end

		attest.equal(foo(), _ as number)
	]]
end)

test("a return after a call that throws two functions down is not one of the values that are returned", function()
	analyze[[
		local function throw()
			error("!")
		end

		do
			local function bar()
				throw()
			end

			local function foo()
				bar()
			end

			local function test()
				if Any() then return 1 end
				foo()
				return 2
			end

			attest.equal(test(), 1)
		end
	]]
end)

test("a function from a table that throws some of the times gives only what it returns", function()
	analyze[[
		local map = {
			--foo = function(x: nil | number) if math.random() > 0.5 then throw() end return 1 end,
			bar = function()
				if math.random() > 0.5 then
					error("!")
				end
				return 2
			end,
		}

		local function main()
			local x = map[_ as string]
			if x then
				local val = x()
				--attest.equal(x, _ as function=()>())
				return val
			end
			error("nope")
		end

		attest.equal(main(), 2)
	]]
end)

test("what comes after a branch that throws or returns is not certain to be reached, also in the caller", function()
	analyze[[
		local function codepoint_to_utf8(n: number): ref string
			--§assert(control_flow.IsDefinetlyReachable(analyzer))
			-- if called from parse_unicode_escape then it's not nessecearily reachable here

			if math.random() > 0.5 then
				§assert(not control_flow.IsDefinetlyReachable(analyzer))
				return "foo"
			end
			§assert(not control_flow.IsDefinetlyReachable(analyzer))
			error("no!")
		end


		local function parse_unicode_escape(s: string): ref string
			§assert(control_flow.IsDefinetlyReachable(analyzer))
			local n1 = 1 as nil | number
			§assert(control_flow.IsDefinetlyReachable(analyzer))
			if not n1 then
				error("failed to parse unicode escape")
			end
			§assert(not control_flow.IsDefinetlyReachable(analyzer))
			local x = codepoint_to_utf8(n1)
			§assert(not control_flow.IsDefinetlyReachable(analyzer))
			attest.equal(x, "foo")
			return x
		end

		local x = parse_unicode_escape("lol")
		attest.equal(x, "foo")
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a function from a table that returns two values or throws in a do block fits the declared return types", function()
	analyze[[
		local map = {
			foo = function()
				if math.random() > 0.5 then
					return "str", 1
				end
				do
					error("lol")
				end
			end,
		}

		local function parse(): string, number
			local f = map[_ as string]
			if f then
				local x,y = f()
				return x,y
			end
			error("lol")
		end

		parse()
	]]
end)

test("two ifs that each throw for one literal leave only the last one", function()
	analyze[[
		local function foo()
			local x = _ as 1 | 2 | 3

			if x == 1 then
				error("nope")
			end

			if x == 2 then
				error("nope")
			end

			attest.equal(x, 3)
		end
	]]
end)

test("x or error() is x without false", function()
	analyze[[
		local m = function()
			return _ as false | 1
		end
		local x = m() or error("never")
		local y = x + 1
		attest.equal(y, 2)
	]]
end)

test("a function that is called on the right side of an or throws when it does, whatever the left side is", function()
	analyze[[
		local function get(t: Map<|string, string|>, key: string): string
			local value = t[key]
			if not value then error("no value") end
			attest.equal(value, _ as string)
			return value
		end

		local x = (_ as string | nil) or get({} as Map<|string, string|>, _ as string)
		attest.equal(x, _ as string)
	]]
end)

test("x or a call that always throws is x without nil, also when x is given it in a function", function()
	analyze[[
		local function fail() error("always") end

		local x = (_ as string | nil) or fail()
		attest.equal(x, _ as string)
		local function f(y: string | nil)
			y = y or fail()
			return y
		end
		attest.equal(f(_ as string | nil), _ as string)
	]]
end)

test("a call that always throws in a branch does not make the function throw when the branch is not run", function()
	analyze[[
		local function fail() error("always") end

		local function f(y: string | nil)
			if not y then fail() end
			return y
		end
		attest.equal(f(_ as string | nil), _ as string)
	]]
end)

test("a function that always throws is not reported when nothing calls it", function()
	analyze[[
		local M = {}
		function M.fatal(msg: string)
			error(msg, 2)
		end
		function M.missing()
			error("not implemented")
		end
		return M
	]]
end)

test("a call of a function that always throws with a message that is not known is reported", function()
	analyze(
		[[
	    local function fatal(msg: string)
	        error(msg, 2)
	    end
	    fatal(_ as string)
	]],
		"error thrown from expression"
	)
end)
