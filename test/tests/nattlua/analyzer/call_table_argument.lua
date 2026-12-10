-- what is known of a table is still known after it is given to a function that only looks at it
analyze[[
    local function check(t: {a = nil | number}) return 1 end

    local function f(t: {a = nil | number})
        if t.a then
            check(t)
            attest.equal(t.a, _ as number)
        end
    end
]]
analyze[[
    local function check(t: {b = nil | number})
        if not t.b then return nil end

        return 1
    end

    local function f(t: {a = nil | number, b = nil | number})
        if t.a then
            check(t)
            attest.equal(t.a, _ as number)
        end
    end
]]
-- what the function writes is not known
analyze[[
    local function set(t: {a = nil | number}) t.a = 5 end

    local t: {a = nil | number} = {}
    t.a = 1
    set(t)
    attest.equal(t.a, _ as nil | number)
]]
analyze[[
    local function set(t: {a = nil | number}) t.a = nil end

    local function f(t: {a = nil | number})
        if t.a then
            set(t)
            attest.equal(t.a, _ as nil | number)
        end
    end
]]
