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
    -- the standard library takes what lua takes
    local function f(s: string, n: number, co: thread, fn: function=()>(), v: any)
        attest.equal(table.concat({1, 2, "x"}, ","), "1,2,x")
        attest.equal(io.type(v), _ as "file" | "closed file" | nil)
        local file, err = io.write("x")
        attest.equal(file, _ as File | nil)
        attest.equal(err, _ as string | nil)
        attest.equal(os.date(), _ as string)
        attest.equal(os.date("*t"), _ as OsDateTable)
        attest.equal(os.time({year = 2020, month = 1, day = 1}), _ as number)
        local ok, msg = os.remove("x")
        attest.equal(msg, _ as string | nil)
        attest.equal(debug.setupvalue(fn, 1, 1), _ as string | nil)
        attest.equal(debug.traceback(co, "x", 1), _ as string)
        attest.equal(debug.getinfo(co, 1, "n"), _ as DebugGetInfo | nil)
        local name = debug.getlocal(1, -1)
        attest.equal(name, _ as string | nil)
        attest.equal(coroutine.status(co), _ as "running" | "suspended" | "normal" | "dead")
        attest.equal(collectgarbage("count"), _ as number)
        attest.equal(collectgarbage("step"), _ as boolean)
        local cp = utf8.codepoint(s, 1, 3)
        attest.equal(cp, _ as number)
        local len, invalid = utf8.len(s)
        attest.equal(len, _ as number | nil)
        attest.equal(invalid, _ as number | nil)
        attest.equal(utf8.offset(s, 1), _ as number | nil)

        for p, c in utf8.codes(s) do
            attest.equal(p, _ as number)
        end
    end
]]
analyze[[
    -- a negative position of string.byte counts from the end of a string that is not known
    local function f(s: string)
        local b = s:byte(1, -1)
        attest.equal(b, _ as 0 .. 255)
    end
]]
analyze[[
    -- what fails gives nil, the message and the error number
    local function f(path: string): (true, nil) | (nil, string)
        local file, err = io.open(path, "wb")
        if not file then return nil, err end
        attest.equal(err, nil)
        file:write("x")
        file:close()
        return true
    end
    assert(f("x"))
]]
analyze[[
    -- a mask that is not negative bounds what band gives, a shift right leaves 32 - n bits
    local bit = require("bit")
    local x = _ as number
    attest.equal(bit.band(x, 0xFF), _ as 0 .. 255)
    attest.equal(bit.band(0xFF, x, 0x0F), _ as 0 .. 15)
    attest.equal(bit.band(x, x), _ as number)
    attest.equal(bit.band(x, -1), _ as number)
    attest.equal(bit.band(x, _ as 0 .. 7), _ as 0 .. 7)
    attest.equal(bit.band(x, _ as 3 | 7), _ as 0 .. 7)
    attest.equal(bit.band(_ as 1 | 2, 3), _ as 1 | 2)
    attest.equal(bit.band(6, 3), 2)
    attest.equal(bit.rshift(x, 24), _ as 0 .. 255)
    attest.equal(bit.rshift(x, 0), _ as number)
    attest.equal(bit.rshift(256, 4), 16)
]]
