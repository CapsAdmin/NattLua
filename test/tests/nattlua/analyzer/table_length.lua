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
