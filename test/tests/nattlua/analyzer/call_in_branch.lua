-- what a function that is called does is done where it is called, which can be in a branch of an if
analyze[[
    local t = {i = 1}
    local function set7() t.i = 7 end

    if math.random() > 0.5 then set7() end

    attest.equal(t.i, _ as 1 | 7)
]]
analyze[[
    local t = {i = 1}
    local function set7() t.i = 7 end

    set7()

    attest.equal(t.i, 7)
]]
analyze[[
    local t = {i = 1}
    local function set7() t.i = 7 end

    if math.random() > 0.5 then
        set7()
    else
        attest.equal(t.i, 1)
    end
]]
analyze[[
    local t = {i = 1}
    local function set7()
        t.i = 7
        attest.equal(t.i, 7)
    end

    if math.random() > 0.5 then set7() end
]]
analyze[[
    local x = 1
    local function set7() x = 7 end

    if math.random() > 0.5 then set7() end

    attest.equal(x, _ as 1 | 7)
]]
analyze[[
    -- a __newindex that sets the field is the same
    local m = setmetatable({}, {__newindex = function(self, k, v) rawset(self, k, v) end})
    m.i = 5

    if math.random() > 0.5 then m.i = 7 end

    attest.equal(m.i, _ as 5 | 7)
]]
analyze[[
    local t = {i = 1}
    local function set7()
        if math.random() > 0.5 then t.i = 7 end
    end

    set7()

    attest.equal(t.i, _ as 1 | 7)
]]
analyze[[
    local t = {i = 1}
    local function set7() t.i = 7 end

    if math.random() > 0.5 then
        set7()
        t.i = 8
    end

    attest.equal(t.i, _ as 1 | 8)
]]
analyze[[
    local t = {i = 1}
    local function set7() t.i = 7 end
    local function outer() set7() end

    if math.random() > 0.5 then outer() end

    attest.equal(t.i, _ as 1 | 7)
]]
analyze[[
    -- a function that reads it is called in the other branch
    local t = {i = 1}
    local function set7() t.i = 7 end
    local function get() return t.i end

    if math.random() > 0.5 then
        set7()
        attest.equal(get(), 7)
    else
        attest.equal(get(), 1)
    end

    attest.equal(get(), _ as 1 | 7)
]]
analyze[[
    -- the if in the next iteration of a loop is run again, what its branch wrote the last time is seen
    local t = {x = 0}

    for i = 1, 3 do
        if math.random() > 0.5 then
            if i == 1 then attest.equal(t.x, 0) end
            if i == 2 then attest.equal(t.x, _ as 0 | 1) end
            if i == 3 then attest.equal(t.x, _ as 0 | 1 | 2) end
            t.x = i
        end
    end

    attest.equal(t.x, _ as 0 | 1 | 2 | 3)
]]
analyze[[
    local t = {x = 0}

    for i = 1, 2 do
        if i == 2 then
            attest.equal(t.x, 1)
        else
            t.x = 1
        end
    end
]]
analyze[[
    -- a call after another one in the same branch replaces what it wrote
    local id = 0
    local function next_id() id = id + 1 end

    if math.random() > 0.5 then
        next_id()
        next_id()
    else
        next_id()
    end

    -- both branches call it, what was written before the if is not what it is after it
    attest.equal(id, _ as 1 | 2)
]]
analyze[[
    -- a value that is any is not replaced by what is written in a branch
    local t = {x = _ as any}

    if math.random() > 0.5 then t.x = nil end

    attest.equal(t.x, _ as any | nil)
]]
analyze[[
    -- a value that is written in a branch, and that the value before it has, does not replace it
    local t = {i = _ as number}

    if math.random() > 0.5 then t.i = 5 end

    attest.equal(t.i, _ as number | 5)
]]
analyze[[
    -- a function without a return that is called in a branch that might not be run still returns nothing
    local str: string
    local x: boolean

    if x then
        local count = 0
        str:gsub("a", function(s) count = count + 1 end)
        local function f() local y = 1 end
        attest.equal(f(), nil)
    end
]]
