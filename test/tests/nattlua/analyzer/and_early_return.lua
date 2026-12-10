-- if a and not b returns, then b is there when a is
analyze[[
    local function f(a: nil | number, b: nil | number)
        if a and not b then return nil end

        if a then attest.equal(b, _ as number) end
    end
]]
analyze[[
    local function f(addr: nil | {x = nil | number})
        if addr and not addr.x then return nil end

        if addr then attest.equal(addr.x, _ as number) end
    end
]]
analyze[[
    local function f(a: nil | number, b: nil | number)
        if a and not b then return nil end

        if not a then return nil end

        attest.equal(b, _ as number)
    end
]]
-- if a and b returns, then b is not there when a is
analyze[[
    local function f(a: nil | number, b: nil | number)
        if a and b then return nil end

        if a then attest.equal(b, _ as nil) end
    end
]]
-- what is not known is not
analyze[[
    local function f(a: nil | number, b: nil | number)
        if a and not b then return nil end

        attest.equal(b, _ as nil | number)
        attest.equal(a, _ as nil | number)
    end
]]
analyze[[
    local function f(a: nil | number, b: nil | number)
        if a and not b then return nil end

        if b then attest.equal(a, _ as nil | number) end
    end
]]
-- what was written is not what the implication was about
analyze[[
    local function f(a: nil | number, b: nil | number)
        if a and not b then return nil end

        b = nil

        if a then attest.equal(b, _ as nil) end
    end
]]
