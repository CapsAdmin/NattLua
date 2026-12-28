analyze([[
        local a = 1
        a = -a
        attest.equal(a, -1)
    ]])
analyze([[
    local a = +1
    attest.equal(a, 1)
]])
analyze([[
    local a = +1 + +2
    attest.equal(a, 3)
]])
analyze([[
        local a = 1++
        attest.equal(a, 2)
    ]])
analyze[[
    -- prefix operators applied to the result of a call that returns a union
    local function f() return _ as 1 | 2 end
    attest.equal(-f(), _ as -1 | -2)
]]
analyze[[
    local function f() return _ as 1 | nil end
    attest.equal(not f(), _ as boolean)
]]

-- the literals of two large unions are not combined with each other, which is too many
analyze[[
	local letters: "a" | "b" | "c" | "d" | "e" | "f" | "g" | "h" | "i" | "j" | "k" | "l" | "m" | "n" | "o" | "p" | "q"
	local pair = letters .. letters
	attest.equal(pair .. letters, _ as string)
	local digit: 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9
	attest.equal(digit + digit, _ as 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 | 13 | 14 | 15 | 16 | 17 | 18)
]]
analyze[[
    -- x++ is x + 1 and not x + x
    local x = 3
    attest.equal(x++, 4)
]]
