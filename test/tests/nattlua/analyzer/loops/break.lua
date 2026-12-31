test("the code after a break that is certain is not analyzed", function()
	analyze[[
		local lol = 0

		for i = 1, 5 do
			if i == 3 then
				break
			end

			lol = lol + 1

			if i == 3 then
				attest.equal("should never reach")
			end
		end

		attest.equal(lol, 2)
	]]
end)

test("a counter is any number when it is not known when the loop breaks", function()
	analyze[[
		local x = 0
		for i = 1, 10 do
			x = x + i
			if i == Any() then
				break
			end
		end
		attest.equal(x, _ as number)
	]]
end)

test("a counter is any number when it is not known when the loop breaks, in ipairs", function()
	analyze[[
		local sum = 0

		for i, num in ipairs({10, 20}) do
			sum = sum + i + num
			if math.random() > 0.5 then
				break
			end
		end

		attest.equal(sum, _ as number)
	]]
end)

test("a counter is known in each time around before the loop breaks", function()
	analyze[[
		local lol = 0

		for i = 1, 10 do
			if math.random() > 0.5 then
				break
			end
			lol = lol + 1

			local function check<||>
				if i == 1 then
					attest.equal(lol, 1)
				elseif i == number then
					attest.equal(lol, number)
				end
			end

			check<||>
		end

		attest.equal(lol, _ as 0 | 1 | number)
	]]
end)

test("a local of the body is made again each time around, after a break that might happen", function()
	analyze[[
		for i = 1, 10 do
			local lol = 0
			if math.random() > 0.5 then
				break
			end
			lol = lol + 1
			attest.equal(lol, 1)
		end
	]]
end)

test("a field of a table of the body is made again each time around, after a break that might happen", function()
	analyze[[
		for i = 1, 10 do
			local lol = {x = 0}

			if math.random() > 0.5 then break end

			lol.x = lol.x + 1
			attest.equal(lol.x, 1)
		end
	]]
end)

test("a value is not nil after a break when it is", function()
	analyze[[
		for i = 1, 5 do
			local a = _ as nil | 1
			if not a then break end
			attest.equal(a, 1)
		end
	]]
end)

test("the other values of a call are known when one of them is checked, in a loop with a known end", function()
	analyze[[
		for i = 1, 5 do
			local key, val = debug.getlocal(1, 1)
			if not key then break end
			attest.equal(key, _ as string)
			attest.equal(val, _ as any)
		end
	]]
end)

test("the other values of a call are known when one of them is checked, in a loop without an end", function()
	analyze[[
		for i = 1, math.huge do
			local key, val = debug.getlocal(1, i)
			if not key then break end
			attest.equal(val, _ as any)
		end
	]]
end)

test("what is written before a break is not what the value is the next time around", function()
	analyze[[
		local maybe = function(): boolean return _ as boolean end
		local acc: false | List<|number|> = {}

		for _, x in ipairs({1, 2, 3}) do
			attest.equal(acc, _ as {})

			if maybe() then
				acc = false

				break
			end
		end

		attest.equal(acc, _ as false | {})
	]]
end)

test("a variable is what it was given before the break after the loop", function()
	analyze[[
		local function find_real_path_from_ld_script(err: string)
			local header = "/* GNU ld script"
			local path

			for _, _ in pairs(_ as {[string] = string}) do
				--for i = _ as number, _ as number do
				local line = _ as string
				path = line:match("GROUP %( (.-) ") or line:match("INPUT %( (.-) ")

				if path then break end
			end

			attest.equal(path, _ as nil | string)
			return path
		end
	]]
end)

-- TODO: looks off, the break in g can never happen, m.T is "table" where it is compared with "foo", so g only checks a loop without a break
test("what is known after an if that broke out of the loop is not known after the loop", function()
	analyze[[
		local function f(list: List<|{T = string, x = string | nil}|>)
			local kv
			for _, m in ipairs(list) do
				if m.T == "table" then
					kv = m.x
					if kv then break end
				end
			end
			attest.equal(kv, _ as nil | string)
		end
		local function g(list: List<|{T = string, x = string | nil}|>)
			local kv = 1 as 1 | string | nil
			for _, m in ipairs(list) do
				if m.T == "table" then
					kv = m.x
					if m.T == "foo" then break end
				end
			end
			attest.equal(kv, _ as 1 | nil | string)
		end
		local function h(list: List<|{T = string, x = string | nil}|>)
			local s = {kv = nil as nil | string}
			for _, m in ipairs(list) do
				if m.T == "table" then
					s.kv = m.x
					if s.kv then break end
				end
			end
			attest.equal(s.kv, _ as nil | string)
		end
		local function i(list: List<|{T = string, x = string | nil}|>)
			local kv
			for _, m in ipairs(list) do
				if m.T == "table" then
					kv = m.x
					if kv then goto continue end
					attest.equal(kv, nil)
				end
				::continue::
			end
			attest.equal(kv, _ as nil | string)
		end
		local function j(a: boolean, x: string | nil)
			local kv: string | nil = "a" as string
			while a do
				kv = x
				if not kv then break end
				attest.equal(kv, _ as string)
			end
			attest.equal(kv, _ as string | nil)
		end
	]]
end)

test("a break is not one of a function that is analyzed later", function()
	analyze[[
		local function test(): number
			local foo = 1
			return 1
		end

		for _, token in ipairs({1}) do
			break
		end

		-- make sure break does not leak onto deferred analysis of test()
	]]
end)

test("a break is done with when its loop is left", function()
	for _, loop in ipairs({
		"for _ = 1, n do if n > 1 then break end end",
		"for _ = 1, 10 do if n > 1 then break end end",
		"while n > 0 do if n > 1 then break end end",
		"for _, x in ipairs(list) do if x > 1 then break end end",
		"repeat if n > 1 then break end until n > 2",
		"while true do if n > 1 then break end for _ = 1, n do end end",
	}) do
		local analyzer = analyze([[
	        local function f(n: number, list: {[number] = number})
	            ]] .. loop .. [[
	        end
	    ]])
		assert(#analyzer.break_states == 0, loop .. ": a break is left")
		assert(#analyzer.outer_break_states == 0, loop .. ": an outer break is left")
	end
end)

-- TODO: looks off, cond is only declared and never given a value, so at runtime calling it in the first loop throws
test("a loop after one with breaks is not left by them", function()
	analyze[[
		local cond: function=()>(boolean)

		for i = 1, 5 do
			if cond() then break end
			if cond() then break end
			if cond() then break end
			if cond() then break end
		end

		local keys = {}
		for k, v in pairs({a = 1, b = 2, c = 3}) do keys[k] = v end
		attest.equal(keys, {a = 1, b = 2, c = 3})
	]]
end)

test("what a loop is uncertain about is not so any more when the loop is over", function()
	analyze[[
		while _ as boolean do
			if _ as boolean then break end
		end

		§assert(not require("nattlua.analyzer.control_flow").IsInBreakUncertainty(analyzer))
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a loop that may have broken out does not make the loops of a function called in it uncertain", function()
	analyze[[
		local function f(s: string) end
		local function build()
			local list = {"a", "b", "c"}

			for i = 1, #list do
				f(list[i])
			end
		end

		for k = 1, 10 do
			if _ as boolean then break end

			build()
		end
	]]
end)

-- TODO: looks off, the attest passes for any number and nothing checks that it runs, if the break was hidden the code after the loop would be skipped without a report
test("a loop in the body after a break that may happen does not hide that break from the loop it is in", function()
	local error_handling = require("nattlua.analyzer.base.error_handling")

	for _, inner in ipairs({
		"for _, x in ipairs(list) do end",
		"while n > i do n = n - 1 end",
		"repeat n = n - 1 until n < i",
		"for j = 1, n do end",
	}) do
		local analyzer = analyze([[
            local function read(tokens: {[number] = "a" | "$EOF$"}, list: {[number] = number}, n: number)
                local i = 1

                while true do
                    if tokens[i] == "$EOF$" then break end
                    ]] .. inner .. [[
                    i = i + 1
                end

                attest.subset_of(i, _ as number)
            end
        ]])
		local diagnostics = error_handling.GetDiagnostics(analyzer)
		assert(#diagnostics == 0, inner .. ": " .. tostring(diagnostics[1] and diagnostics[1].msg))
	end
end)

test("what is written before a break the first time around a loop with a step is certain", function()
	analyze[[
		local c = 0
		for i = 1, 10, 2 do
			attest.superset_of(nil as number, i)
			if i == 1 then
				c = 1
				break
			end
		end
		attest.equal(c, _ as 1)
	]]
end)

-- TODO: looks off, a is always 7777 after the loop, and 1337 or 7777 would be more precise than any number
test("a variable that is the limit of a loop and is written before a break in it is its first value or any number", function()
	analyze[[
		local a = 1337
		for i = 1, a do
			attest.equal(i, _ as 1..1337)
			if i == 15 then
				a = 7777
				break
			end
		end
		attest.equal(a, _ as number | 1337)
	]]
end)

test("a goto out of two loops ends both of them", function()
	analyze[[
		local x = 0

		for i = 1, 3 do
			for j = 1, 3 do
				x = x + 1

				if j == 2 then goto finish end
			end
		end

		x = 100
		::finish::
		attest.equal(x, 2)
	]]
end)

test("a loop that is always true can be left with a goto", function()
	analyze[[
		local function f()
			while true do
				if math.random() > 0.5 then goto left end
			end

			::left::
			return 1
		end

		attest.equal(f(), 1)
	]]
end)

test("what comes after a break that might be taken might not have run", function()
	analyze[[
		local x = 1

		for i = 1, 1 do
			if math.random() > 0.5 then break end

			x = 2
		end

		attest.equal(x, _ as 1 | 2)
	]]
end)

test("the condition of a repeat sees the locals after a break that might be taken", function()
	analyze[[
		repeat
			if math.random() > 0.5 then break end

			local done = true
		until done
	]]
end)

test("a break in a do in a branch might not be taken", function()
	analyze[[
		local u = _ as function=()>(boolean)

		local x = 0
		for i = 1, 3 do
			if u() then do break end end
			x = x + 2
		end
		attest.equal(x, _ as 0 | 2 | number)
	]]
end)
