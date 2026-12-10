-- the length of a table that was added to where it is not known if it was, is not the length it has if it was
analyze[[
    local function f(n: number)
        local out = {}

        for i = 1, n do
            table.insert(out, i)
        end

        attest.equal(#out == 0, _ as boolean)
    end
]]
analyze[[
    local function f(list: List<|number|>)
        local out = {}

        for _, v in ipairs(list) do
            out[#out + 1] = v
        end

        attest.equal(#out == 0, _ as boolean)
    end
]]
analyze[[
    local out = {}

    if _ as boolean then
        table.insert(out, 1)
    end

    attest.equal(#out, _ as 0 .. 1)
]]
-- what is certain is
analyze[[
    local out = {}
    table.insert(out, 1)
    table.insert(out, 2)
    attest.equal(#out, 2)
]]
analyze[[
    local out = {}
    table.insert(out, 1)

    if _ as boolean then
        table.insert(out, 2)
    end

    attest.equal(#out, _ as 1 .. 2)
]]

-- what is added with a key that is one of several, like the length that is not known, is added to one of them
analyze[[
    local function f(c: boolean, d: boolean)
        local out = {}

        if c then table.insert(out, 1) end

        if d then table.insert(out, 2) end

        attest.equal(#out, _ as 0 .. 2)
    end
]]
analyze[[
    local function f(c: boolean)
        local out = {}

        if c then table.insert(out, 1) end

        if c then table.insert(out, 2) end

        attest.equal(#out == 0, _ as boolean)
    end
]]
analyze[[
    local function f(list: List<|"a" | "b"|>)
        local out = {}

        for _, k in ipairs(list) do
            if k ~= "a" then table.insert(out, k) end
        end

        attest.equal(#out == 0, _ as boolean)
    end
]]
-- what is certain is
analyze[[
    local function f(c: boolean)
        local out = {}
        table.insert(out, 1)

        if c then table.insert(out, 2) end

        attest.equal(#out, _ as 1 .. 2)
    end
]]
