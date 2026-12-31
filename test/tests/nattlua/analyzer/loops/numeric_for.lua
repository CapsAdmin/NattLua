test("the loop variable is any of the numbers between the start and the limit", function()
	analyze[[
		for i = 1, 10000 do
			attest.equal(i, _ as 1 .. 10000)
		end
	]]
end)

-- TODO: might be a duplicate of the first check of "a loop up to a number that is not known might not run"
test("the loop variable goes up to max when the limit is any number", function()
	analyze[[
		for i = 1, _ as number do
			attest.equal(i, _ as 1..max)
		end
	]]
end)

test("the loop variable is between the start and the limit, whichever way it counts, and never reaches inf", function()
	analyze[[
		local n = _ as number
		for i = 10, n, -1 do attest.equal(i, _ as -max .. 10) end
		for i = 1, math.huge do attest.equal(i, _ as 1 .. max) end
		local m = _ as 1 .. 5
		for i = 1, m do attest.equal(i, _ as 1 .. 5) end
		for i = 1, 10, _ as number do attest.equal(i, _ as 1 .. 10) end
		for i = 1, n, _ as number do attest.equal(i, _ as -inf .. inf) end
	]]
end)

test("the loop variable goes up to the length of a string that is not known", function()
	analyze[[
		local type called = false

		for i = 1, #(_  as string) do
			attest.equal(i, _  as 1 .. 0x7fffff00)
			type called = true
		end

		attest.equal<|called, true|>
	]]
end)

test("a start that is any is not an error", function()
	analyze[[
		for i = _, 10 do
		end
	]]
end)

test("a limit that is any is not an error", function()
	analyze[[
		for i = 1, _ do
		end
	]]
end)

test("a step is not an error", function()
	analyze[[
		for i = 1, 10, 1 do
		end
	]]
end)

-- TODO: might be a duplicate of "what is made outside of the loop is the same each time around", which has this sum too
test("a loop with a known end is followed one time after the other", function()
	analyze[[
		local x = 0
		for i = 1, 10 do
			x = x + i
		end
		attest.equal(x, 55)
	]]
end)

-- TODO: looks off, the attest on i never runs, check is only set to true at the end of the last time around, and i would be one number there and not all of them
test("what is made outside of the loop is the same each time around", function()
	analyze[[
		local string_byte = string.byte
		local x = 0
		local check = false
		for i = 1, 10 do
			x = x + i
			attest.equal(string_byte, string.byte)

			if check then
				attest.equal(i, _ as 1 | 10 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9)
			end

			if i == 10 then
				check = true
			end
		end
		attest.equal(x,55)
	]]
end)

test("a value that can be nil is checked in each time around", function()
	analyze[[
		for i = 1, 3 do
			-- i is number if max is math.huge for example

			local x = ("lol"):byte(1,1 as 1 | 0) -- we do 1 | 0 because 0 will make :byte return nil and 108 (l)
			-- becomes number | nil
			--print(x, i)
			if not x then
				error("lol")
			end
			local y = x
			-- when ran as merged scope error("lol") doesn't return properly

			attest.equal(x, 108)
		end
	]]
end)

-- TODO: looks off, a could be 0 or 1 instead of any number, the loop writes nothing to it but the constant 1
test("a loop up to a number that is not known might not run", function()
	analyze[[
		--for i = 1, number is an uncertain scope
		local a = 0
		for i = 1, _ as number do
			attest.equal(i, _ as 1..max)
			a = 1
		end
		attest.equal(a, _ as 0 | number)
	]]
end)

test("a counter in a loop up to a number that is not known is any number", function()
	analyze[[
		local a = 0
		for i = 1, _ as number do
			a = a + 1
		end
		attest.equal(a, _ as number | 0)
	]]
end)

test("what the loop counts with is not a counter", function()
	analyze[[
		local function f(offset: 1 .. 10 | nil)
			local last = 0
			for level = offset or 0, 10 do
				if math.random() > 0.5 then break end
				last = level
			end
			attest.equal(last, _ as 0 | 1 .. 10)
		end
	]]
end)

-- TODO: looks off, a and b are 1 at runtime, and could be 0 or 1 instead of any number, as nothing but the constant 1 is written to them
test("conditions on the loop variable of a long loop are not known, whichever side it is on", function()
	analyze[[
		local a, b = 0, 0
		for i = 1, 8000 do
			if 5 == i then
				a = 1
			end
			if i == 5 then
				b = 1
			end
		end
		attest.equal(a, _ as number | 0)
		attest.equal(b, _ as number | 0)
	]]
end)

-- TODO: might be a duplicate of "a list that is written in a long loop and then at a known index can have either"
test("a list that is written with the loop variable has a value of any time around", function()
	analyze[[
		local tbl = {}

		for i = 1, 10000 do
			tbl[i] = i
		end

		attest.equal(tbl[20], _ as 1 .. 10000)
	]]
end)

-- TODO: looks off, tbl[20] can not be true, true is only written to tbl[50], and at runtime it is 2000
test("a list that is written in a long loop and then at a known index can have either", function()
	analyze[[
		local tbl = {}
		for i = 1, 10000 do
			tbl[i] = i*100
		end
		tbl[50] = true
		attest.equal(tbl[20], _ as (100..1000000) | true)
	]]
end)

-- TODO: looks off, 2 | 3 is the number 3 in runtime code and not a union. With _ as 2 | 3 the analyzer also gives 3, but it can be nil
test("a limit that is one of several numbers writes up to the highest", function()
	analyze[[
		local tbl = {}
		for i = 1, 2 | 3 do
			tbl[i] = i
		end
		attest.equal(tbl[3], 3)
	]]
end)

test("not every index is written in a loop whose end is not known", function()
	analyze[[
		local function f(n: number, g: function=()>(string | nil))
			local out = {}
			for i = 1, math.min(n, 200) do
				local v = g()
				if not v then break end
				out[i] = v
			end
			attest.equal(out[2], _ as nil | string)
			attest.equal(out[1], _ as nil | string)
			return out
		end
		local function f2(n: number, a: boolean)
			local out = {}
			for i = 1, n do out[i] = "x" end
			attest.equal(out[2], _ as nil | "x")
			for i = 1, #out do attest.equal(out[i], _ as "x") end
		end
		local function f3()
			local out = {}
			for i = 1, 3 do out[i] = "x" end
			attest.equal(out[2], "x")
			attest.equal(out[4], nil)
		end
		local function f4(t: {[1 .. 3] = string})
			attest.equal(t[2], _ as string)
			local o = t
			attest.equal(o[2], _ as string)
		end
	]]
end)

test("a variable that a branch assigns more times than are followed one by one can still be what it was before it", function()
	analyze[[
		local x: string | number = "a"

		if math.random() > 0.5 then
			for i = 1, 120 do x = i end
		end

		attest.subset_of("a", x)
		attest.subset_of(120, x)
	]]
end)

-- TODO: looks off, it never runs, it is disabled with if false without a reason
test("the code that is emitted has the types of each time around", function()
	if false then
		local code = analyze([[
	        local x
	        for i = 1, 2 do -- i should be 1 | 2
	            x = i == 1 -- x should be true | false
	            local a = x -- x should be true | false 
	            -- because from the users point of view x is both x = 1 == 1 and x = 2 == 1 at the same time
	        end
	        -- x should be false, because i == 2 is the last statement
	        local b = x
	    ]]):Emit({type_annotations = true})
		assert(code:find("i--[[#:1 | 2]] = 1", nil, true) ~= nil)
		-- if the union sorting algorithm changes, we probably need to change this
		assert(code:find("local a--[[#:false | true]] = x", nil, true) ~= nil)
		assert(code:find("local b--[[#:false]] = x", nil, true) ~= nil)
	end
end)

-- TODO: looks off, test(20) is always true at runtime, as 5 is reached first
test("returns under conditions on the counter of a loop to a known limit are all possible results", function()
	analyze[[
		local function test(max)
			for i = 1, max do
				if i == 20 then
					return false
				end

				if i == 5 then
					return true
				end
			end
		end

		local a = test(20)
		attest.equal(a, _ as true | false)
	]]
end)

test("what is written in a numeric for loop with known limits is always written", function()
	analyze[[
		local a = true

		for i = 1, 10 do
			a = false
		end

		attest.equal(a, _ as false)
	]]
end)

test("what is written in a numeric for loop with a limit that is not known may not have been written", function()
	analyze[[
		local a = true

		for i = 1, _ as number do
			a = false
		end

		attest.equal(a, _ as true | false)
	]]
end)

test("what a branch wrote the times before is seen in it the next times around", function()
	analyze[[
		local t = {x = 0}

		for i = 1, 3 do
			if math.random() > 0.5 then
				if i == 1 then attest.equal(t.x, 0) end
				if i == 2 then attest.equal(t.x, _ as 0 | 1) end
				if i == 3 then attest.equal(t.x, _ as 0 | 1 | 2) end
				t.x = i
			end
		end

		attest.equal(t.x, _ as 0 | 1 | 2 | 3)
	]]
end)

test("what the else wrote the first time around is seen in the if the next time", function()
	analyze[[
		local t = {x = 0}

		for i = 1, 2 do
			if i == 2 then
				attest.equal(t.x, 1)
			else
				t.x = 1
			end
		end
	]]
end)

test("a condition on the loop variable is not constant when the limit is the length of any", function()
	local diagnostics = diagnose[[
		local function f(x: any)
			for i = 1, #x do
				if i > 1 then print(i) end
			end
		end
	]]
	equal(#diagnostics, 0)
end)

test("a step that is any is not an error", function()
	local diagnostics = diagnose[[
		local function f(step: any)
			for i = 1, 10, step do end
		end
	]]
	equal(#diagnostics, 0)
end)

-- TODO: looks off, that the loop variable is a number is not checked, it could be any and still fit n
test("a loop with a limit that is not a number still has a variable that is a number", function()
	local d = diagnose_one[[
		for i = 1, "x" do
			local n: number = i
		end
	]]
	equal(d.msg, "'for' limit must be a number, got \"x\"")
end)

test("a limit that a branch may have given another number is not an error", function()
	local diagnostics = diagnose[[
		local function f(a: number)
			local max = 0
			if a > 1 then max = a end
			for i = 1, max do end
		end
	]]
	equal(#diagnostics, 0)
end)
