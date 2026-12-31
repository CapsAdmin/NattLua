analyze[[
        -- pairs on literal table
        local tbl = {1,2,3}
        local key_sum = 0
        local val_sum = 0

        for key, val in pairs(tbl) do
            key_sum = key_sum + key
            val_sum = val_sum + val
        end
        
        attest.equal(key_sum, 6)
        attest.equal(val_sum, 6)
    ]]
--[=[
analyze[[
    -- ipairs on non literal table
    local tbl = {1,2,3} as {[number] = number}
    local key_sum = 0
    local val_sum = 0

    for key, val in ipairs(tbl) do
        key_sum = key_sum + key
        val_sum = val_sum + val

        attest.equal(key, _ as number)
        attest.equal(val, _ as number)
    end
    
    attest.equal(key_sum, _ as number | 0)
    attest.equal(val_sum, _ as number | 0)
]]
]=]
analyze[[
    -- pairs on non literal table

    local tbl:{[number] = number} = {1,2,3}
    
    for key, val in pairs(tbl) do
        attest.equal(key, _ as number)
        attest.equal(val, _ as number)
    end
]]
analyze[[
        -- pairs on any should at least make k,v any
        local key, val

        for k,v in pairs(Any()) do
            key = k
            val = v
        end

        attest.equal(key, _ as any | nil)
        attest.equal(val, _ as any | nil)
    ]]
analyze[[
    local x = 0
    for i = 1, 10 do
        x = x + i
    end
    attest.equal(x, 55)
]]
analyze[[
    local x = 0
    for i = 1, 10 do
        x = x + i
        if i == 4 then
            break
        end
    end
    attest.equal(x, 10)
]]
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
analyze[[
    local t = {foo = true}
    for k,v in pairs(t) do
        attest.equal(k, _ as "foo")
        attest.equal(v, _ as true)
    end
]]
analyze[[
local vr = nil
local type i = 1

for p in string.gmatch(_ as string, ".") do
	if p == "n" then
		if i == 1 then
			attest.equal(vr, _ as nil)
		elseif i == 2 then
			attest.equal(vr, _ as "s" | nil)
		end
	elseif p == "F" then
		vr = "s"
	end

	type i = i + 1
end
attest.equal<|i, 3|>
]]
analyze[[
local vr = nil
local type i = 1

for p, v in pairs(_ as {[string] = number}) do
	if p == "n" then
		if i == 1 then
			attest.equal(vr, _ as nil)
		elseif i == 2 then
			attest.equal(vr, _ as "s" | nil)
		end
	elseif p == "F" then
		vr = "s"
	end

	type i = i + 1
end

attest.equal<|i, 3|>
]]
analyze[[
local vr = nil
local type i = 1

for p, v in ipairs(_ as {[number] = number}) do
	if p == "n" then
		if i == 1 then
			attest.equal(vr, _ as nil)
		elseif i == 2 then
			attest.equal(vr, _ as "s" | nil)
		end
	elseif p == "F" then
		vr = "s"
	end

	type i = i + 1
end

attest.equal<|i, 3|>
]]
analyze[[
local x = 1

for i = 1, 10 do
	if _ as boolean then break end

	for i = 1, 2 do
		x = x + 1
	end
end

attest.equal(x, _ as number)
]]
analyze[[
local x = 1

repeat
	x = x + 1
until x > 3

attest.equal(x, 4)
]]
analyze[[
    -- a counter in a loop where we don't know when the iterator ends can be any number
    local n = 0

    for _ in string.gmatch(_ as string, "%d+") do
        n = n + 1
    end

    attest.equal(n ~= 4, _ as boolean)
]]
analyze[[
    local n = 0

    for i, v in ipairs(_ as {[number] = number}) do
        n = n + 1
    end

    attest.equal(n ~= 4, _ as boolean)
]]

-- what is known about the other values of a call when one of them is checked, in every pass of a
-- loop that can break
analyze[[
    for i = 1, 5 do
        local key, val = debug.getlocal(1, 1)
        if not key then break end
        attest.equal(key, _ as string)
        attest.equal(val, _ as any)
    end
]]
analyze[[
    for i = 1, math.huge do
        local key, val = debug.getlocal(1, i)
        if not key then break end
        attest.equal(val, _ as any)
    end
]]

-- what a loop is uncertain about is not so any more when the loop is over
analyze[[
    while _ as boolean do
        if _ as boolean then break end
    end

    §assert(not require("nattlua.analyzer.control_flow").IsInBreakUncertainty(analyzer))
]]

-- a repeat loop that is left the first time around is not an error
analyze[[
    repeat
        break
    until false
]]
analyze[[
    local function f()
        repeat
            return 1
        until false
    end

    local x = f()
]]
-- the code after a continue in a branch runs when the branch was not taken, and it is analyzed
analyze[[
    local function f(list: {[number] = number | string})
        for _, v in ipairs(list) do
            if type(v) ~= "number" then continue end
            attest.equal(v, _ as number)
            attest.expect_diagnostic("error", "{mismatch} string")
            local bad: string = 1
        end
    end
    f({1, "a"})
]]
-- goto to a label that ends the loop is a continue
analyze[[
    local function f(list: {[number] = number | string})
        for _, v in ipairs(list) do
            if type(v) ~= "number" then goto continue end
            attest.equal(v, _ as number)
            ::continue::
        end
    end
    f({1, "a"})
]]
analyze[[
	-- a loop that may have broken out does not make the loops of a function called in it uncertain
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
analyze[[
    -- the until condition of a repeat loop is after its body, it sees the locals of the body and says nothing of it
    local function f(x: number | nil, g: function=()>(number | nil))
        repeat
            attest.equal(x, _ as number | nil)
            x = g()
            local y = g()
        until y
    end
]]
analyze[[
    -- a table made in a loop that runs any number of times has the fields it is made with after the loop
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
analyze[[
    -- a table made before the loop might not have what the loop writes to it
    local function f()
        local t = {}

        while math.random() > 0.5 do
            t.x = 1
        end

        local x = t.x
        attest.equal(x, _ as nil | number)
    end
]]
analyze[[
    -- a variable that is assigned more times than are followed one by one is still what was assigned last
    local tokens = {}
    for i = 1, 100 do tokens[i] = "x" end
    tokens[101] = "$EOF$"
    local n = 0
    for _, v in ipairs(tokens) do n = n + 1 end
    attest.subset_of(101, n)
]]
analyze[[
    -- a variable that a branch assigns more times than are followed one by one can still be what it was before it
    local x: string | number = "a"

    if math.random() > 0.5 then
        for i = 1, 120 do x = i end
    end

    attest.subset_of("a", x)
    attest.subset_of(120, x)
]]

-- a break is done with when its loop is left, what is analyzed after it is not left by it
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
test("a loop that runs any number of times is analyzed again with what it wrote", function()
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
analyze[[
	-- narrowing a field in a loop that runs any number of times is not a write that is widened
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
analyze[[
	-- what is assigned in a loop that runs any number of times is widened, but not to more than the variable is
	-- declared as, and not for a variable that is made in the loop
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

-- what is written before a break is not what the value is the next time around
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

-- what is written to a value of a list or a map is not written to the type it is declared as
analyze[[
	local type Fact = {dead = boolean}
	local list: List<|Fact|> = {}
	local map: Map<|string, Fact|> = {}

	for _, fact in ipairs(list) do
		fact.dead = true
	end

	for _, fact in pairs(map) do
		fact.dead = true
	end

	local _, fact = next(map)

	if fact then fact.dead = true end

	local new: Fact = {dead = false}
	attest.equal<|Fact, {dead = boolean}|>
]]
analyze[[
    -- the breaks of a loop are done with when it is left, a loop after it is not left by them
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
analyze[[
    -- the locals of the body are not there the next time around, where what they are made from is the outer variable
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
analyze[[
    -- what is known after an if that broke out of the loop is not known after the loop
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
-- a counter that is only added to some of the times is any number after a loop that runs any number of times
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
-- what the loop counts with is not a counter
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
