test("a counter in a while loop is any number", function()
	analyze[[
		local a = 0
		while _ as boolean do
			a = a + 1
		end
		attest.equal(a, _ as number | 0)
	]]
end)

test("a counter in a while loop that is left at a number that is not known is any number", function()
	analyze[[
		local i = 1 as number
		local o = 1

		while true do
			o = o + 1
			i = i + 1
			if i >= 10 then break end
		end

		attest.equal(o, _ as 2 | number) -- it is incremented in a loop that goes around a number of times that is not known
	]]
end)

test("a counter in a gmatch loop is any number", function()
	analyze[[
		local n = 0

		for _ in string.gmatch(_ as string, "%d+") do
			n = n + 1
		end

		attest.equal(n ~= 4, _ as boolean)
	]]
end)

test("a counter in an ipairs loop is any number", function()
	analyze[[
		local n = 0

		for i, v in ipairs(_ as {[number] = number}) do
			n = n + 1
		end

		attest.equal(n ~= 4, _ as boolean)
	]]
end)

test("a counter that is only added to some of the times is any number", function()
	analyze[[
		local MANY = 100
		local function f(t: Map<|string, number|>)
			local count = 0

			for _, d in pairs(t) do
				if d == 0 then count = count + 1 end
			end

			attest.superset_of(count, _ as number)
			if count > MANY then return true end
			return false
		end
		attest.equal(f(_ as Map<|string, number|>), _ as boolean)
	]]
end)

test("a counter in a loop inside of one that can break is any number", function()
	analyze[[
		local x = 1

		for i = 1, 10 do
			if _ as boolean then break end

			for i = 1, 2 do
				x = x + 1
			end
		end

		attest.equal(x, _ as 1 | number)
	]]
end)

test("a loop is analyzed again with what it wrote", function()
	equal(#diagnose[[
    -- a loop that runs any number of times is not only its first time around, a counter is not 0 the next times
    local function get(): number return math.random(20) end
    local function f(n: number)
        local i = 0
        while i < n do
            if get() < 16 then
                i = i + 1
            else
                if i == 0 then return "first" end
                i = i + 2
            end
        end
    end
    f(_ as number)

    local function g(ops: {[number] = number}, n: number)
        local position = 0
        local t = {}

        for i = 1, n do
            local op = ops[i]

            if op == 1 then
                position = position + op
            elseif op == 2 then
                if not t[position] then
                    t[position] = op
                else
                    t[position] = t[position] + op
                end
            end
        end
    end
    g({1, 2, 3}, 3)
]], 0)
end)

test("a variable is widened, but not to more than it is declared as, and not when it is made in the loop", function()
	analyze[[
		local type Kind = "a" | "b" | "c"

		while math.random() > 0.5 do
			local k: Kind = "a"

			if math.random() > 0.5 then k = "b" end

			attest.equal(k, _ as "a" | "b")
		end

		local k: Kind = "a"

		while math.random() > 0.5 do
			if math.random() > 0.5 then k = "b" end
		end

		attest.equal(k, _ as Kind)
	]]
end)

test("narrowing a field is not a write that is widened", function()
	analyze[[
		local type Entry = {name = string, type = "file" | "directory"}

		local function each(entries: {[number] = Entry})
			for _, entry in pairs(entries) do
				if entry.type == "directory" then attest.equal(entry.type, _ as "directory") end
			end
		end

		local function loop(entry: Entry)
			while math.random() > 0.5 do
				if entry.type == "directory" then attest.equal(entry.type, _ as "directory") end
			end
		end
	]]
end)

test("a table that is made in the loop has the fields it is made with after it", function()
	analyze[[
		local function f(a: number, list: List<|number|>)
			local t = {node = 0}

			while math.random() > 0.5 do
				t = {node = a}
			end

			local x = t.node
			attest.equal(x, _ as 0 | number)

			for _, n in ipairs(list) do
				t = {node = n}
			end

			local y = t.node
			attest.equal(y, _ as 0 | number)
		end
	]]
end)

test("a table that is made before the loop might not have what the loop writes to it", function()
	analyze[[
		local function f()
			local t = {}

			while math.random() > 0.5 do
				t.x = 1
			end

			local x = t.x
			attest.equal(x, _ as nil | number)
		end
	]]
end)

test("a list that is added to can be empty after the loop", function()
	analyze[[
		local t = {}

		while math.random() > 0.5 do
			table.insert(t, 1)
		end

		attest.equal(#t, _ as 0 .. 0x7ffffffc)
	]]
end)

test("a list that is added to has something in it when the body is run at least once", function()
	analyze[[
		local t = {}
		local i = 0

		while true do
			table.insert(t, 1)
			i = i + 1

			if math.random() > 0.5 then break end
		end

		attest.equal(#t, _ as 1 .. 0x7ffffffc)
		attest.equal(t[1], 1)
		attest.equal(i, _ as 1 | number)
	]]
end)

test("a variable that is assigned more times than are followed one by one is still what was assigned last", function()
	analyze[[
		local tokens = {}
		for i = 1, 100 do tokens[i] = "x" end
		tokens[101] = "$EOF$"
		local n = 0
		for _, v in ipairs(tokens) do n = n + 1 end
		attest.subset_of(101, n)
	]]
end)

test("the locals of the body are not there the next time around, where what they are made from is the outer variable", function()
	analyze[[
		local a = {x = {x = 1}}
		for i = 1, 2 do local a = a.x attest.equal(a.x, 1) end
		for i = 1, _ as number do local a = a.x attest.equal(a.x, 1) end
		while _ as boolean do local a = a.x attest.equal(a.x, 1) end
		repeat local a = a.x attest.equal(a.x, 1) until _ as boolean
		local n = 0
		while n < 2 do local a = a.x attest.equal(a.x, 1) n = n + 1 end

		while a.x do
			local a = {x = nil}
			if _ as boolean then break end
		end

		-- a function made in the loop has the one of the time it was made
		local functions = {}
		for i = 1, 3 do
			local value = i
			functions[i] = function() return value end
		end
		attest.equal(functions[1](), 1)
		attest.equal(functions[3](), 3)
	]]
end)

test("what is written in a while loop with a condition that is not known may not have been written", function()
	analyze[[
		local a = true

		while Any() do
			a = false
		end

		attest.equal(a, _ as true | false)
	]]
end)

test("a field that is assigned twice in the body is any number after the loop", function()
	local diagnostics = diagnose[[
		local t = {x = 0}
		for i = 1, _ as number do
			t.x = 1
			t.x = 2
		end
		attest.equal(t.x, _ as number)
	]]
	equal(#diagnostics, 0)
end)

test("a value that is only assigned in the else of an if in a loop is not the only value after the loop", function()
	local diagnostics = diagnose[=[
		local function f(items: List<|number|>, c: boolean)
			local ignored = false as boolean

			for _, item in ipairs(items) do
				if c then
					print(item)
				else
					ignored = true
				end
			end

			if not ignored then return 1 end
		end
	]=]
	equal(#diagnostics, 0)
end)

test("a value that is assigned in the then and in the else of an if in a loop is not only what it was before the loop", function()
	analyze[[
		local function f(items: List<|number|>, c: boolean)
			local x = 0

			for _, item in ipairs(items) do
				if c then
					x = 1
				else
					x = 2
				end
			end

			attest.subset_of(_ as 0 | 1 | 2, x)
		end
	]]
	local d = diagnose_one[=[
		local function f(items: List<|number|>, c: boolean)
			local x = 0

			for _, item in ipairs(items) do
				if c then
					x = 1
				else
					x = 2
				end
			end

			local y: 0 = x
		end
	]=]
	equal(d.text, "x")
end)

test("what a loop with a known count adds in a loop that runs any number of times is added any number of times", function()
	analyze[[
		local u = _ as function=()>(boolean)

		local x = 0
		local t = {n = 0}
		while u() do
			for i = 1, 2 do
				x = x + 1
				t.n = t.n + 1
			end
		end
		attest.equal(x, _ as 0 | number)
		attest.equal(t.n, _ as number)
	]]
end)
