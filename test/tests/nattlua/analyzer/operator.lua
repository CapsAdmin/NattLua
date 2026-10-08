analyze([[
        local a = 1
        a = -a
        attest.equal(a, -1)
    ]])
analyze([[
    local a = +1
    attest.equal(a, 1)
]])
analyze([[
    local a = +1 + +2
    attest.equal(a, 3)
]])
analyze([[
        local a = 1++
        attest.equal(a, 2)
    ]])
analyze[[
    -- prefix operators applied to the result of a call that returns a union
    local function f() return _ as 1 | 2 end
    attest.equal(-f(), _ as -1 | -2)
]]
analyze[[
    local function f() return _ as 1 | nil end
    attest.equal(not f(), _ as boolean)
]]
