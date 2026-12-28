local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

do -- number range
	assert(
		variables.FindLocalUpvalue(analyze("local a: 1 .. 10 = 5"), LString("a")):GetDeclaredContract():GetMax()
	)
	analyze("local a: 1 .. 10 = 15", "15 {mismatch} 1..10")
end

do -- number range 0 .. inf
	assert(
		variables.FindLocalUpvalue(analyze("local a: 1 .. inf = 5"), LString("a")):GetDeclaredContract():GetMax()
	)
	analyze("local a: 1 .. inf = -15", "-15 {mismatch} 1..inf")
end

do -- number range -inf .. 0
	assert(
		variables.FindLocalUpvalue(analyze("local a: -inf .. 0 = -5"), LString("a")):GetDeclaredContract():GetMax()
	)
	analyze("local a: -inf .. 0 = 15", "15 {mismatch} %-inf..0")
end

do -- number range -inf .. inf
	assert(
		variables.FindLocalUpvalue(analyze("local a: -inf .. inf = -5"), LString("a")):GetDeclaredContract():GetMax()
	)
	analyze("local a: -inf .. inf = 0/0", "nan {mismatch} %-inf..inf")
end

do -- number range -inf .. inf | nan
	assert(variables.FindLocalUpvalue(analyze("local a: -inf .. inf | nan = 0/0"), LString("a")):GetDeclaredContract().Type == "union")
end

do -- cannot not be called
	analyze([[local a = 1 a()]], "1 {cannot_be_called}")
end

do -- cannot be indexed
	analyze([[local a = 1; a = a.lol]], "{cannot_index} 1 with \"lol\"")
end

do -- cannot be added to another type
	analyze([[local a = 1 + true]], "1 %+ .-true is not a valid binary operation")
end

analyze([[
        local a = 1 + (_ as number)

        attest.equal(a, _ as number)
    ]])
analyze([[
        local function isNaN (x)
            return (x ~= x)
        end

        assert(isNaN(0/0))
        assert(not isNaN(1/0))
    ]])

if false then
	analyze[[
        local foo = ((500 // 2) + 3) // 2 // 3 // 3
        local bar = 5
        attest.equal(foo, 14)
        attest.equal(bar, 5)
    ]]
end

analyze[[
    local x: 1..inf = 2
    attest.equal<|x, 1..inf|>
]]
analyze[[
    local a = _ as 1 .. 2
    attest.equal(5 + a, _ as 6 .. 7)
]]
analyze[[
local n = _ as number

if n > 0 then
	attest.equal(n, _ as 0<..inf)

	if n < 10 then attest.equal(n, _ as 0<..<10) end
end
]]
analyze[[
local data = _ as string
local x = #data % 3 + 1
-- #data is a real number below the largest string luajit can have, so it can be 3
attest.equal(x, _ as 1..4)
]]

-- the prefix operators of a range
analyze[[
    local x = _ as 2 .. 5
    attest.equal(-x, _ as -5 .. -2)
    attest.equal(~x, _ as -6 .. -3)
    attest.equal(+x, _ as 2 .. 5)
]]
analyze[[
    local x = _ as 0 .. inf
    attest.equal(-x, _ as -inf .. 0)
]]

-- arithmetic on a range that is open ended
analyze[[
    local function f(decimal: number)
        if decimal <= 0xFFFF then
            local mod = decimal % 64
            -- -inf % 64 is nan
            attest.equal(mod, _ as number)
            local char = string.char(128 + mod)
        end
    end
]]
analyze[[
    local x = _ as 1 .. 3
    attest.equal(10 - x, _ as 7 .. 9)
    attest.equal(x - 10, _ as -9 .. -7)
]]

-- every digit of a literal counts, 0.1 + 0.2 is not 0.3
analyze[[
    local a = 0.1 + 0.2
    attest.equal(a == 0.3, false)
    attest.equal(a, 0.30000000000000004)
    attest.equal(max, 1.7976931348623157e308)
    attest.equal(max == 1.7976931348623155e308, false)
    attest.equal(max * 2, math.huge)
]]
analyze[[
    local x = _ as 0.1 .. max
    attest.equal<|tostring(x), "0.1..max"|>
]]

-- a range that ends at inf has inf in it, and 0 * inf is nan, but a length is never inf
analyze[[
    local x = _ as 0 .. inf
    attest.equal(x * 0, _ as 0 | nan)
    local s = _ as string
    attest.equal(#s, _ as 0 .. 0x7fffff00)
    attest.equal(#s * 0, 0)
    attest.equal(#s - #s, _ as -0x7fffff00 .. 0x7fffff00)
    local n = _ as 1 .. max
    attest.equal(n + n, _ as 2 .. inf)
]]

-- the operators that are not monotonic
analyze[[
    local x = _ as -2 .. 2
    attest.equal(x ^ 2, _ as 0 .. 4)
    local y = _ as 0 .. 1000
    attest.equal(y % 64, _ as 0 .. 64)
    local a = _ as 1 .. 4
    attest.equal(a ~ a, _ as 0 .. 7)
    attest.equal(a | 8, _ as 0 .. 15)
]]

-- a comparison with nan is false, so nan is in the false branch of one with a number that is not known
analyze[[
    local x = _ as number
    if x >= 0 then attest.equal(x, _ as 0 .. inf) else attest.equal(x, _ as -inf..<0 | nan) end
    -- nan is neither, so this is not always true
    if x < 0 or x >= 0 then else attest.equal(x, _ as nan) end
    if x ~= x then attest.equal(x, _ as nan) else attest.equal(x, _ as -inf .. inf) end
    local y = _ as number
    -- when y is nan x can be anything
    if x < y then else attest.equal(x, _ as number) end
    local r = _ as 0 .. 10
    if r > 3 then else attest.equal(r, _ as 0 .. 3) end
]]

-- 0<..<5 is a range without its ends, written with the double next to an end that is next to a shorter number
analyze[[
    local x: 0<..<5 = 4.5
    attest.equal<|tostring(0<..<5), "0<..<5"|>
    attest.equal<|tostring(-inf..<0), "-inf..<0"|>
    attest.equal<|tostring(0.1 .. 0.30000000000000004), "0.1..0.30000000000000004"|>
]]
analyze([[local x: 0<..1 = 0]], "{mismatch}")
analyze([[local x = _ as 1..<1]], "has no numbers in it")

-- x < 5 is x <= the double below 5
analyze[[
    local n = _ as number
    if n > 0 and n < 1 then attest.equal(n, _ as 0<..<1) end
    if n < 5 then if n > 4 then attest.equal(n, _ as 4<..<5) end end
    local r = _ as 0 .. 10
    if r < 3.5 then attest.equal(r, _ as 0..<3.5) else attest.equal(r, _ as 3.5 .. 10) end
    local u = _ as 1 .. 2 | 5 .. 6
    if u > 1.5 then attest.equal(u, _ as 1.5<..2 | 5 .. 6) end
]]

-- digits in a base are a number that is never inf
analyze[[
	local x = assert(tonumber(_ as string, 16))
	attest.equal(x, _ as -max .. max)
	local y = assert(tonumber(_ as string))
	attest.equal(y, _ as number)
]]
