analyze[[
    for i = 1, 10000 do
        attest.equal(i, _ as 1 .. 10000)
    end
]]
analyze[[
    for i = 1, _ as number do
        attest.equal(i, _ as 1..max)
    end
]]
analyze[[
    --for i = 1, number is an uncertain scope
    local a = 0
    for i = 1, _ as number do
        attest.equal(i, _ as 1..max)
        a = 1
    end
    attest.equal(a, _ as 0 | number)
]]
analyze[[
    local a = 0
    for i = 1, _ as number do
        a = a + 1
    end
    attest.equal(a, _ as number | 0)
]]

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
analyze[[
    local tbl = {}
    for i = 1, 10000 do
        tbl[i] = i*100
    end
    tbl[50] = true
    attest.equal(tbl[20], _ as (100..1000000) | true)
]]
analyze[[
    local tbl = {}
    for i = 1, 2 | 3 do
        tbl[i] = i
    end
    attest.equal(tbl[3], 3)
]]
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

    attest.equal(lol, _ as number)

]]
analyze[[
    for i = 1, 5 do
        local a = _ as nil | 1
        if not a then break end
        attest.equal(a, 1)
    end
]]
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
analyze[[
    for i = 1, 10 do
        local lol = {x = 0}
    
        if math.random() > 0.5 then break end
    
        lol.x = lol.x + 1
        attest.equal(lol.x, 1)
    end
]]
analyze[[
    local type called = false

    for i = 1, #(_  as string) do
        attest.equal(i, _  as 1 .. 0x7fffff00)
        type called = true
    end

    attest.equal<|called, true|>
]]
analyze[[
    for i = _, 10 do
    end
]]
analyze[[
    for i = 1, _ do
    end
]]
analyze[[
    for i = 1, 10, 1 do
    end
]]

-- the loop variable is between the start and the limit, whichever way it counts, and a step that is not huge never
-- reaches inf
analyze[[
    local n = _ as number
    for i = 10, n, -1 do attest.equal(i, _ as -max .. 10) end
    for i = 1, math.huge do attest.equal(i, _ as 1 .. max) end
    local m = _ as 1 .. 5
    for i = 1, m do attest.equal(i, _ as 1 .. 5) end
    for i = 1, 10, _ as number do attest.equal(i, _ as 1 .. 10) end
    for i = 1, n, _ as number do attest.equal(i, _ as -inf .. inf) end
]]
analyze[[
    -- not every index is written in a loop whose end is not known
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
