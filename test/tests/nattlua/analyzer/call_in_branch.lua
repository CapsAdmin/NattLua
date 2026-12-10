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
