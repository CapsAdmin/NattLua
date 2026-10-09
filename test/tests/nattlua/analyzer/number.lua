local LString = require("nattlua.types.string").LString

do -- number range
	assert(
		analyze("local a: 1 .. 10 = 5"):GetLocalOrGlobalValue(LString("a")):GetContract():GetMax()
	)
	analyze("local a: 1 .. 10 = 15", "15 is not a subset of 1..10")
end

do -- number range 0 .. inf
	assert(
		analyze("local a: 1 .. inf = 5"):GetLocalOrGlobalValue(LString("a")):GetContract():GetMax()
	)
	analyze("local a: 1 .. inf = -15", "-15 is not a subset of 1..inf")
end

do -- number range -inf .. 0
	assert(
		analyze("local a: -inf .. 0 = -5"):GetLocalOrGlobalValue(LString("a")):GetContract():GetMax()
	)
	analyze("local a: -inf .. 0 = 15", "15 is not a subset of %-inf..0")
end

do -- number range -inf .. inf
	assert(
		analyze("local a: -inf .. inf = -5"):GetLocalOrGlobalValue(LString("a")):GetContract():GetMax()
	)
	analyze("local a: -inf .. inf = 0/0", "nan is not a subset of %-inf..inf")
end

do -- number range -inf .. inf | nan
	assert(analyze("local a: -inf .. inf | nan = 0/0"):GetLocalOrGlobalValue(LString("a")):GetContract().Type == "union")
end

do -- cannot not be called
	analyze([[local a = 1 a()]], "1 cannot be called")
end

do -- cannot be indexed
	analyze([[local a = 1; a = a.lol]], "cannot index 1 with \"lol\"")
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
	attest.equal(n, _ as 1 .. inf)

	if n < 10 then attest.equal(n, _ as 1 .. 9) end
end
]]
analyze[[
local data = _ as string
local x = #data % 3 + 1
attest.equal(x, _ as 1..3)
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
            attest.equal(mod, _ as 0 .. 63)
            local char = string.char(128 + mod)
        end
    end
]]
analyze[[
    local x = _ as 1 .. 3
    attest.equal(10 - x, _ as 7 .. 9)
    attest.equal(x - 10, _ as -9 .. -7)
]]
