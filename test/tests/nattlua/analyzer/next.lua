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
