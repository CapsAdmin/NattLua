-- what next gives of a table that is added to where it is not known if it was, can be nothing
analyze[[
    local function f(n: number)
        local t = {}

        if n > 1 then t.a = true end

        attest.equal(next(t) ~= nil, _ as boolean)
    end
]]
-- what is certain is
analyze[[
    local t = {a = 1}
    attest.equal(next(t) ~= nil, true)
]]
analyze[[
    local function f(n: number)
        local t = {}
        t.a = true

        if n > 1 then t.b = true end

        attest.equal(next(t) ~= nil, true)
    end
]]
analyze[[
    local t = {}
    attest.equal(next(t) == nil, true)
]]

-- a table that has keys that are not known can be empty
analyze[[
    local function f(k: string, c: boolean)
        local t = {}

        if c then t[k] = true end

        attest.equal(next(t) ~= nil, _ as boolean)
    end
]]
analyze[[
    local function f(list: List<|"a" | "b"|>)
        local t = {}

        for _, k in ipairs(list) do
            t[k] = true
        end

        attest.equal(next(t) ~= nil, _ as boolean)
    end
]]
analyze[[
    local function f(map: {[string] = number})
        attest.equal(next(map) == nil, _ as boolean)
    end
]]
analyze[[
    local function f(list: List<|number|>)
        attest.equal(next(list) == nil, _ as boolean)
    end
]]
-- what is looped over is not nil
analyze[[
    local function f(map: {[string] = number})
        for k, v in pairs(map) do
            attest.equal(k, _ as string)
            attest.equal(v, _ as number)
        end
    end
]]
analyze[[
    local function f(list: List<|string|>)
        for i, v in ipairs(list) do
            attest.equal(i, _ as number)
            attest.equal(v, _ as string)
        end
    end
]]
