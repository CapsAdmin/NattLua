-- if start then → stop should be number
analyze[[
    local str = _ as string
    local start, stop = str:find(_ as string)
    attest.equal(start, _ as nil | number)
    attest.equal(stop, _ as nil | number)
    if start then
        attest.equal(start, _ as number)
        attest.equal(stop, _ as number)
    end
]]
-- else branch: if not start → stop should be nil
analyze[[
    local str = _ as string
    local start, stop = str:find(_ as string)
    if start then
        attest.equal(stop, _ as number)
    else
        attest.equal(start, _ as nil)
        attest.equal(stop, _ as nil)
    end
]]
-- checking stop instead of start also narrows start
analyze[[
    local str = _ as string
    local start, stop = str:find(_ as string)
    if stop then
        attest.equal(start, _ as number)
        attest.equal(stop, _ as number)
    end
]]
-- user-defined function returning union of tuples
analyze[[
    local function foo()
        return _ as (number, string) | (nil, nil)
    end
    local a, b = foo()
    attest.equal(a, _ as nil | number)
    attest.equal(b, _ as nil | string)
    if a then
        attest.equal(a, _ as number)
        attest.equal(b, _ as string)
    end
]]
-- three-element tuple entanglement
analyze[[
    local function foo()
        return _ as (true, number, string) | (false, nil, nil)
    end
    local ok, num, str = foo()
    if ok then
        attest.equal(num, _ as number)
        attest.equal(str, _ as string)
    else
        attest.equal(num, _ as nil)
        attest.equal(str, _ as nil)
    end
]]
-- pcall with uncertain error should return union-of-tuples and entangle
analyze[[
    local ok, err = pcall(function()
        if math.random() > 0.5 then error("!") end
        return 1337
    end)
    attest.equal(ok, _ as false | true)
    attest.equal(err, _ as 1337 | string)
    if ok then
        attest.equal(ok, _ as true)
        attest.equal(err, _ as 1337)
    else
        attest.equal(ok, _ as false)
        attest.equal(err, _ as string)
    end
]]
analyze[[
    -- values assigned together in branches still tell each other apart after the branches are joined
    local function f(): (true, nil) | (false, string) return _ as any end
    local function g(): true return true end
    local function h(x: boolean)
        local ok, err

        if x then
            ok, err = f()
        else
            ok, err = g()
        end

        if not ok then
            attest.equal(err, _ as string)
        else
            attest.equal(err, nil)
        end
    end
]]
analyze[[
    -- what they were before the branch that assigned them is not from the tuple
    local function f(): (true, nil) | (false, string) return _ as any end
    local function h(x: boolean)
        local a, b

        if x then a, b = f() end

        if not a then attest.equal(b, _ as string | nil) end
    end
]]
analyze[[
    -- a, b = x, y is a tuple of its own
    local function k(): (number, nil) | (nil, string) return _ as any end
    local function h(x: boolean)
        local n, err

        if x then
            n, err = k()
        else
            n, err = 1, nil
        end

        if not n then attest.equal(err, _ as string) end
    end
]]
analyze[[
    -- a variable that a branch does not assign is not known together with one that it does
    local function k(): (number, nil) | (nil, string) return _ as any end
    local function h(x: boolean)
        local n, err = k()

        if x then n = 1 end

        if not n then attest.equal(err, _ as string | nil) end
    end
]]
analyze[[
    -- a local that a branch assigns again from another tuple
    local function find(k: string): ({k = string}, nil) | (false, string) return _ as any end
    local function f(x: boolean): ({k = string}, nil) | (false, string)
        local res, err = find("a")

        if not res and x then res, err = find("b") end

        if not res then return res, err end

        return res
    end
    local function g(x: boolean)
        local res, err = find("a")

        if x then res = false end

        -- res was changed alone, err is not what res says
        if not res then attest.equal(err, _ as string | nil) end
    end
]]
analyze[[
    -- a, b = x, y with each of them one of several values says nothing of them together, and what was known of a
    -- before a condition on b is still known
    local function f(l: {u = {} | false}, r: {u = {} | false})
        local a, b = l.u, r.u

        if a and not b then attest.equal(a, _ as {}) end
    end
]]
analyze[[
    local function f(): (true, nil) | (false, string) return _ as any end
    local function h(x: string | nil)
        local ok, err = f()

        if x and not ok then
            attest.equal(err, _ as string)
            attest.equal(x, _ as string)
        end
    end
]]
