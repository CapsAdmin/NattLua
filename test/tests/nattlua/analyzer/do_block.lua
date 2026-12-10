-- a do block always runs, a value set in it is set in the branch of the if that it is in
analyze[[
    local t = {}

    if _ as boolean then
        t.f = 1
    else
        do
            t.f = 2
        end
    end

    attest.equal(t.f, _ as 1 | 2)
]]
analyze[[
    local x

    if _ as boolean then
        x = 1
    else
        do
            x = 2
        end
    end

    attest.equal(x, _ as 1 | 2)
]]
analyze[[
    local x

    if _ as boolean then
        do
            x = 1
        end
    else
        x = 2
    end

    attest.equal(x, _ as 1 | 2)
]]
analyze[[
    local x

    if _ as boolean then
        x = 1
    else
        do
            do
                x = 2
            end
        end
    end

    attest.equal(x, _ as 1 | 2)
]]
-- with no else the value from before is still a way to get past the if
analyze[[
    local x = 1

    if _ as boolean then
        do
            x = 2
        end
    end

    attest.equal(x, _ as 1 | 2)
]]
analyze[[
    local x = 1

    do
        x = 2
    end

    attest.equal(x, 2)
]]

-- an if in a branch of an if, when every way through the inner one gives the value, the value from before is not a way past it
analyze[[
    local x

    if _ as boolean then
        if _ as boolean then
            x = 1
        else
            x = 2
        end
    else
        x = 3
    end

    attest.equal(x, _ as 1 | 2 | 3)
]]
analyze[[
    local x

    if _ as boolean then
        if _ as boolean then
            x = 1
        elseif _ as boolean then
            x = 2
        else
            x = 4
        end
    else
        x = 3
    end

    attest.equal(x, _ as 1 | 2 | 3 | 4)
]]
analyze[[
    local t = {}

    if _ as boolean then
        if _ as boolean then
            t.f = 1
        else
            t.f = 2
        end
    else
        t.f = 3
    end

    attest.equal(t.f, _ as 1 | 2 | 3)
]]
analyze[[
    local x

    if _ as boolean then
        if _ as boolean then
            if _ as boolean then
                x = 1
            else
                x = 2
            end
        else
            x = 3
        end
    else
        x = 4
    end

    attest.equal(x, _ as 1 | 2 | 3 | 4)
]]
-- when it does not, it still is
analyze[[
    local x = 0

    if _ as boolean then
        if _ as boolean then
            x = 1
        end
    else
        x = 3
    end

    attest.equal(x, _ as 0 | 1 | 3)
]]
analyze[[
    local x = 0

    if _ as boolean then
        if _ as boolean then
            x = 1
        elseif _ as boolean then
            x = 2
        end
    else
        x = 3
    end

    attest.equal(x, _ as 0 | 1 | 2 | 3)
]]

-- a method called on a union is not a condition on the union
analyze[[
    local function f(k: "A" | "B")
        if k:lower() == "a" or k:lower() == "b" then return 1 end

        return 2
    end
]]
analyze[[
    local function f(k: "a" | "b")
        local y = (k:lower() == "a") or k
        attest.equal(y, _ as true | "a" | "b")
    end
]]
analyze[[
    local t = {a = 1, b = 2}

    local function f(k: keysof<|t|>)
        if k:lower() == "a" or k:lower() == "b" then return 1 end

        return 2
    end
]]

-- what a function narrowed of a value that it shares with others is not what the next function that is analyzed starts with
analyze[[
    local d = 0

    if _ as boolean then d = 16384 end

    local function a(flags: nil | number)
        flags = flags or d
        attest.equal(flags, _ as number | 0 | 16384)
    end

    local function b(flags: nil | number)
        flags = flags or d
        attest.equal(flags, _ as number | 0 | 16384)
    end
]]

-- what is set in an if in a branch is not what is known in the other branch of the if that it is in
analyze[[
    local function f(val: boolean | number, c: boolean, d: boolean)
        if c then
            if d then val = 1 else val = 2 end
        else
            attest.equal(val, _ as boolean | number)
        end
    end
]]
analyze[[
    local function f(val: boolean | number, c: boolean, d: boolean)
        if c then
            if d then val = 1 else val = 2 end
        else
            if d then
                attest.equal(val, _ as boolean | number)
            end
        end
    end
]]
analyze[[
    local function f(val: boolean | number, key: string)
        if key:lower() == "a" or key:lower() == "b" then
            if key == "x" then val = 1 else val = 2 end
        else
            attest.equal(val, _ as boolean | number)
        end
    end
]]

-- what a function that is called narrowed of a table is not what the caller narrowed of it, a field that was checked is still checked
analyze[[
    local meta = {}
    meta.__index = meta
    type meta.@SelfArgument = {a = nil | number, b = nil | number, @MetaTable = meta}

    function meta:check()
        if not self.b then return nil end

        return 1
    end

    function meta:f()
        if self.a then
            self:check()
            attest.equal(self.a, _ as number)
        end
    end
]]

-- what is left of a value after type(value) ~= "number" returns is the number, and not what it was not
analyze[[
    local function f(val: number | string)
        if type(val) ~= "number" then return nil end

        attest.equal(val, _ as number)
    end
]]
analyze[[
    local function f(val: number | boolean)
        if type(val) ~= "number" then return nil end

        attest.equal(val, _ as number)
    end
]]
analyze[[
    local function f(val: number | string)
        if type(val) ~= "number" then error("not a number") end

        attest.equal(val, _ as number)
    end
]]
analyze[[
    local function f(val: number | string)
        if type(val) ~= "number" then
            attest.equal(val, _ as string)
        else
            attest.equal(val, _ as number)
        end
    end
]]

-- a function that is called in a condition and checks a field of the table of the condition, does not take what the condition says of the table
analyze[[
    local meta = {}
    meta.__index = meta
    type meta.@SelfArgument = {a = nil | number, b = nil | number, @MetaTable = meta}

    function meta:check()
        if self.b then return 1 end

        return nil
    end

    function meta:f()
        if self.a and self:check() then
            attest.equal(self.a, _ as number)
        end
    end
]]
analyze[[
    local meta = {}
    meta.__index = meta
    type meta.@SelfArgument = {a = nil | number, b = nil | number, @MetaTable = meta}

    function meta:check()
        if not self.b then return nil end

        return 1
    end

    function meta:f()
        if self.a and self:check() then
            attest.equal(self.a, _ as number)
        end
    end
]]

-- what is known after an if that throws is known where the if is, and not in the other branches of the if that it is in
analyze[[
    local function f(val: boolean | number | cdata, c: boolean)
        if c then
            if type(val) ~= "number" then error("not a number") end

            attest.equal(val, _ as number)
        else
            attest.equal(val, _ as boolean | number | cdata)
        end
    end
]]
analyze[[
    local function f(val: number | string, c: boolean)
        if c then
            if val == "a" then error("a") end
        else
            attest.equal(val, _ as number | string)
        end

        attest.equal(val, _ as number | string)
    end
]]
analyze[[
    local function f(val: number | string)
        if type(val) == "string" then error("a string") end

        attest.equal(val, _ as number)
    end
]]
