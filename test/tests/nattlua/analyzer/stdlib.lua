-- the types of the lua standard library should accept what lua accepts
analyze[[
    -- level 0 is getinfo itself
    local info = debug.getinfo(0)
    local info2 = debug.getinfo(1, "S")
    local name = debug.getlocal(0, 1)
    debug.setlocal(0, 1, 1)
]]
analyze[[
    -- table.copy makes a table of its own with what the table has
    local copy = require("table.copy")
    local t = {1, 2, "a"}
    local c = copy(t)
    attest.equal(c, _ as {1, 2, "a"})
    c[1] = 5
    attest.equal(t[1], 1)
    attest.equal(copy(_ as {[number] = string}), _ as {[number] = string})
    attest.equal(copy(_ as any), _ as any)
    attest.equal(copy(_ as {1} | {2}), _ as {1} | {2})
]]
analyze[[
    -- a read of a file that fails returns nil, the message and the error number
    local fd = assert(io.open("x", "rb"))
    local code, err, errno = fd:read("*a")
    attest.equal(err, _ as string | nil)
    attest.equal(errno, _ as number | nil)
]]
analyze[[
    -- math.type takes any value, what is not a number is nil
    local function f(k: number | string, s: string)
        attest.equal(math.type(k), _ as "float" | "integer" | nil)
        attest.equal(math.type(s), nil)
    end
]]
analyze[[
    -- a negative position of string.byte counts from the end of a string that is not known
    local function f(s: string)
        local b = s:byte(1, -1)
        attest.equal(b, _ as 0 .. 255)
    end
]]
