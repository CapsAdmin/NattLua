local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

test("a literal plus any number is any number", function()
	analyze([[
		local a = 1 + (_ as number)

		attest.equal(a, _ as number)
	]])
end)

test("nan is not equal to itself and inf is", function()
	analyze([[
		local function isNaN (x)
			return (x ~= x)
		end

		assert(isNaN(0/0))
		assert(not isNaN(1/0))
	]])
end)

-- TODO: looks off, it is disabled without a reason, though 14 is what the divisions give
test("integer division of literals rounds down at each step", function()
	if false then
		analyze[[
	        local foo = ((500 // 2) + 3) // 2 // 3 // 3
	        local bar = 5
	        attest.equal(foo, 14)
	        attest.equal(bar, 5)
	    ]]
	end
end)

test("every digit of a literal counts, so 0.1 + 0.2 is not 0.3", function()
	analyze[[
		local a = 0.1 + 0.2
		attest.equal(a == 0.3, false)
		attest.equal(a, 0.30000000000000004)
		attest.equal(max, 1.7976931348623157e308)
		attest.equal(max == 1.7976931348623155e308, false)
		attest.equal(max * 2, math.huge)
	]]
end)

test("1 + number = number", function()
	local analyzer = analyze[[
        local a: 1
        local b: number
        local c = a + b
    ]]
	local v = variables.GetLocalOrGlobalValue(analyzer, LString("c"))
	equal(true, v.Type == ("number"))
	equal(false, v:IsLiteral())
end)

test("1 + 2 = 3", function()
	local analyzer = analyze[[
        local a = 1
        local b = 2
        local c = a + b
    ]]
	local v = variables.GetLocalOrGlobalValue(analyzer, LString("c"))
	equal(true, v.Type == ("number"))
	equal(3, v:GetData())
end)

test("a number can be written in binary", function()
	analyze[[
		local num = 0b01 -- binary numbers
		attest.equal(num, 1)
	]]
end)

test("a local declared as nan is equal to what 0/0 gives", function()
	analyze[[
		local val: nan
		attest.equal(val, 0/0)
	]]
end)

--local numbers = {-1,-0.5,0,0.5,1,math.huge,0/0}
test("1 is the literal 1", function()
	analyze("attest.equal(1, 1)")
end)

test("-1 is the literal -1", function()
	analyze("attest.equal(-1, -1)")
end)

test("-0.5 is the literal -0.5", function()
	analyze("attest.equal(-0.5, -0.5)")
end)

test("0 is the literal 0", function()
	analyze("attest.equal(0, 0)")
end)

test("a number with an exponent is the number it stands for", function()
	analyze[[
		attest.equal(1e5, 100000)
		attest.equal(1e+5, 100000)
		attest.equal(1e-5, 0.00001)
	]]
end)

test("a hex number has a binary exponent after p, and e is a digit in it", function()
	analyze[[
		attest.equal(0xe+9, 23)
		attest.equal(0xep9, 7168)
		attest.equal(0xep+9, 7168)
		attest.equal(0xep-9, 0.02734375)
	]]
end)
