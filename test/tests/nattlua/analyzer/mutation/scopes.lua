local environment = require("nattlua.analyzer.base.environment")
local scopes = require("nattlua.analyzer.base.scopes")
local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

test("a field that is set in a do block in the else is set in that branch", function()
	analyze[[
		local t = {}

		if _ as boolean then
			t.f = 1
		else
			do
				t.f = 2
			end
		end

		attest.equal(t.f, _ as 1 | 2)
	]]
end)

test("a variable that is set in a do block in the else is set in that branch", function()
	analyze[[
		local x

		if _ as boolean then
			x = 1
		else
			do
				x = 2
			end
		end

		attest.equal(x, _ as 1 | 2)
	]]
end)

test("a variable that is set in a do block in the if is set in that branch", function()
	analyze[[
		local x

		if _ as boolean then
			do
				x = 1
			end
		else
			x = 2
		end

		attest.equal(x, _ as 1 | 2)
	]]
end)

test("a variable that is set in nested do blocks in the else is set in that branch", function()
	analyze[[
		local x

		if _ as boolean then
			x = 1
		else
			do
				do
					x = 2
				end
			end
		end

		attest.equal(x, _ as 1 | 2)
	]]
end)

test("a variable that is set in a do block in an if without an else is the old or the new value", function()
	analyze[[
		local x = 1

		if _ as boolean then
			do
				x = 2
			end
		end

		attest.equal(x, _ as 1 | 2)
	]]
end)

test("a do block always runs, a variable that is set in it is the new value after it", function()
	analyze[[
		local x = 1

		do
			x = 2
		end

		attest.equal(x, 2)
	]]
end)

test("what a do block sets is seen in the next do block", function()
	analyze[[
		local lol
		do
			lol = 1
		end

		do
			attest.equal(lol, 1)
		end
	]]
end)

test("a function sees the variable that was there when it was made and not a later one of the same name", function()
	analyze([[
		local foo = 1337

		local function test()
			attest.equal(foo, 1337)
		end

		local foo = 666
	]])
end)

test("a function sees in a branch the variable that was there when it was made", function()
	analyze[[
		local foo = 1337

		local function test()
			if math.random() > 0.5 then
				attest.equal(foo, 1337)
			end
		end

		local foo = 666
	]]
end)

test("a variable that other functions add to is any number in a function that is not called", function()
	analyze[[
		local x = 0

		local function lol()
			attest.equal(x, _ as number)
		end

		local function foo()
			x = x + 1
		end

		local function bar()
			x = x + 1
		end
	]]
end)

test("a function made in a do block sees the table that was there and not a later one of the same name", function()
	analyze[[
		local x = {foo = true}
		local lol
		do
			function lol()
				attest.equal<|x, {foo = true}|>
			end
		end

		local x = {foo = false}
		attest.equal<|x, {foo = false}|>
		lol()
	]]
end)

-- a function that nothing calls can run after any other, so a variable that they assign to is not what it was last
-- given, whichever of them is first in the code
test("a variable that functions assign to is anything they give it in a function that nothing calls", function()
	analyze[[
		local on, depth, name, cur, lim, typed, max = false, 0, "a", nil, nil, 1, 10
		local declared: 1 | 2 = 1
		local obj = {x = 1}
		local shadow = 1
		local m = {}
		function m.set(x: string)
			on = true
			depth = depth + 1
			name = "b"
			cur = x:upper()
			lim = 5
			declared = 2
			obj = {x = 2}
			local shadow = 2
			shadow = 3
		end
		function m.get()
			attest.equal(on, _ as boolean)
			attest.equal(depth, _ as number)
			attest.equal(name, _ as string)
			attest.equal(cur, _ as nil | string)
			attest.equal(lim, _ as nil | number)
			attest.equal(declared, _ as 1 | 2)
			attest.equal(obj.x, _ as 1 | 2)
			attest.equal(shadow, 1)
			attest.equal(max, 10)
			on = true
			attest.equal(on, true)
			if depth == 0 then attest.equal(depth, 0) end
		end
		attest.equal(on, false)
		return m
	]]
end)

test("a local of a function that returned functions assign to is anything they give it in another one", function()
	analyze[[
		local function make()
			local open = false
			local count = 0
			return {
				toggle = function() open = not open count = count + 1 end,
				is_open = function() attest.equal(open, _ as boolean) attest.equal(count, _ as number) end,
			}
		end
		return make
	]]
end)

test("a local without a value that functions assign to can be nil or what they give it in another one", function()
	analyze[[
		local m = {}
		local cur, x
		function m.get() attest.equal(cur, _ as nil | string) end
		function m.lazy() if not cur then cur = ("a"):upper() end return cur end
		function m.nested() return function() x = 1 end end
		function m.getx() if x then attest.equal(x, _ as number) end end
		return m
	]]
end)

test("a variable that a called function assigns to is known after the call", function()
	analyze[[
		local on = false
		local function set() on = true end
		local function get() return on end
		attest.equal(get(), false)
		set()
		attest.equal(get(), true)
		for i = 1, 2 do local x = 1; x = 2 end
		return get
	]]
end)

test("a function that nothing calls is analyzed past an if on a variable that another function sets, in either order", function()
	for _, code in ipairs({
		"function m.set() on = true end function m.get() if on then local x: number = 'analyzed' end end",
		"function m.get() if on then local x: number = 'analyzed' end end function m.set() on = true end",
	}) do
		analyze("local on = false local m = {} " .. code, "analyzed.-does not match.-number")
	end
end)

test("a local in a do block is in the scope of the block, and does not change one of the same name outside of it", function()
	local analyzer = analyze("do local a = 1 end")
	equal(false, (environment.GetDefaultEnvironment(analyzer, "runtime"):Get(LString("a"))))
	equal(
		1,
		scopes.GetScope(analyzer):GetChildren()[1]:GetUpvalues("runtime")[1]:GetValue():GetData()
	)
	local v = variables.GetLocalOrGlobalValue(analyze[[
        local a = 1
        do
            local a = 2
        end
    ]], LString("a"))
	equal(v:GetData(), 1)
end)

test("a parameter named like the table that its method is in is what the call gives it, scopes do not leak", function()
	local analyzer = analyze[[
        local a = {}
        function a:test(a, b)
            return nil, a+b
        end
        local _, a = a:test(1, 2)
    ]]
	equal(3, variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetData())
end)

test("a called function can assign to a local outside of it, one that was given the old value keeps it", function()
	local analyzer = analyze[[
        local a = 1
        local c = a
        local function test()
            a = 2
        end
        test()
    ]]
	equal(2, variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetData())
	equal(1, variables.GetLocalOrGlobalValue(analyzer, LString("c")):GetData())
end)
