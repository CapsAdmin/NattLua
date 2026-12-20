if not jit then return end

-- 42LL and 42ULL are integers, cdata that are not numbers
analyze[[
    local a = 42LL
    attest.equal(a, 42LL)
    attest.equal(type(a), "cdata")
    attest.equal<|tostring(42ULL), "42ULL"|>
    attest.equal<|tostring(int64_t), "int64_t"|>
    attest.equal<|tostring(uint64_t), "uint64_t"|>
    attest.equal<|tostring(0LL .. 10LL), "0LL..10LL"|>
    attest.equal<|0LL..<10LL, 0LL .. 9LL|>
    attest.equal<|0LL<..10LL, 1LL .. 10LL|>
    local b: int64_t = 5LL
    attest.equal(b, _ as int64_t)
    local c: 0LL .. 10LL = 3LL
]]
analyze([[local x: number = 1LL]], "1LL does not match number")
analyze([[local x: int64_t = 1ULL]], "does not match int64_t")
analyze([[local x: 0LL .. 10LL = 11LL]], "11LL does not match 0LL..10LL")
analyze([[local x = _ as 1LL..<1LL]], "has no integers in it")

-- arithmetic of literals is what luajit gives
analyze[[
    attest.equal(42LL + 1, 43LL)
    attest.equal(42LL + 1ULL, 43ULL)
    -- the number is cut to an integer first
    attest.equal(1LL + 0.5, 1LL)
    -- division cuts toward 0, the remainder has the sign of what is divided
    attest.equal(-7LL / 2, -3LL)
    attest.equal(-7LL % 3, -1LL)
    attest.equal(0x7fffffffffffffffLL + 1, 0x8000000000000000LL)
    attest.equal(5ULL - 6, 0xffffffffffffffffULL)
    attest.equal(-(42LL), -42LL)
    attest.equal(42LL == 42, true)
    attest.equal(1LL == 1.5, true)
    attest.equal(-1LL < 0ULL, false)
    attest.equal(42LL == "42", false)
]]

-- what is not a literal is every integer of its type
analyze[[
    local b = _ as int64_t
    attest.equal(b * 2, _ as int64_t)
    attest.equal(b + 1ULL, _ as uint64_t)
    attest.equal(-b, _ as int64_t)
    attest.equal(b == 1, _ as boolean)
    attest.equal(not b, false)
    -- a number that does not fit in it is converted differently on each platform
    attest.equal(1LL + 2^63, _ as int64_t)
]]

-- the bit library works in 64 bits with an integer, and is a function of numbers too
analyze[[
    attest.equal(bit.band(1LL, 3), 1LL)
    attest.equal(bit.lshift(10LL, 2), 40LL)
    attest.equal(bit.lshift(10, 2LL), 40)
    attest.equal(bit.band(0xff, 0x0f), 15)
    local f: function=(number, number)>(number) = bit.band
    local g: nil | function=(number, number)>(number) = bit.bor
]]
