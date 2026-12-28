analyze[[
    local co = coroutine.create(function(a,b,c)
        attest.equal(a, 1)
        attest.equal(b, 2)
        attest.equal(c, 3)
    end)

    coroutine.resume(co,1,2,3)
]]
analyze[[
    local func = coroutine.wrap(function(a)
        attest.equal(a, 1)
    end)
    
    func(1)
]]
analyze[[
    -- what can be any can be a coroutine
    local co = _ as any | {}
    local ok, value = coroutine.resume(co)
    attest.equal(ok, _ as boolean)
    attest.equal(value, _ as any)
]]
analyze[[
    -- what a thread that is only declared as one gives is not known
    local function f(co: thread)
        local ok, value = coroutine.resume(co)
        attest.equal(ok, _ as boolean)
        attest.equal(value, _ as any)
    end
]]
analyze([[
    coroutine.resume({})
]], "is not a thread")
