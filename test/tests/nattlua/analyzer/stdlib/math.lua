test("math.floor of a literal number is a literal number", function()
	analyze[[
		attest.equal(math.floor(1.5), 1)
	]]
end)

test("math.min and math.max of ref parameters clamp a literal number to a literal", function()
	analyze[[
		local function clamp(n: ref number, low: ref number, high: ref number)
			return math.min(math.max(n, low), high)
		end

		attest.equal(clamp(5, 7, 10), 7)
		attest.equal(clamp(15, 7, 10), 10)
	]]
end)

test("math.random with two literal numbers gives the range between them", function()
	analyze[[
		local range = math.random(1, 5)
		attest.equal(range, _  as 1 .. 5)
	]]
end)

test("a shift right by 28 of a number made from four bytes is known to be at most 15", function()
	analyze[[
		local pos = _ as number
		local b0, b1, b2, b3 = string.byte(_ as string, pos + 1, pos + 4)
		local op = bit.bor(bit.lshift(b3, 24), bit.lshift(b2, 16), bit.lshift(b1, 8), b0)
		local cond = bit.rshift(op, 28)
		-- a shift right by 28 leaves 4 bits
		attest.equal(cond <= 15, true)
	]]
end)

test("bit.tohex of a union of numbers and a string of a number gives the hex digits of each", function()
	analyze[[
		attest.equal(bit.tohex(_ as 1 | 2 | 3 | "4", 2), _ as "01" | "02" | "03" | "04")
	]]
end)

-- TODO: looks off, the result has string in it, which already covers the literals next to it
test("bit.tohex of a number or a range gives the literals of the number and the ends of the range, or any string", function()
	analyze[[
		attest.equal(bit.tohex(_ as -65536 | 0 .. 255), _ as  "00000000" | "000000ff" | "ffff0000" | string)
	]]
end)

test("math.type takes any value, what is not a number is nil", function()
	analyze[[
		local function f(k: number | string, s: string)
			attest.equal(math.type(k), _ as "float" | "integer" | nil)
			attest.equal(math.type(s), nil)
		end
	]]
end)

test("a mask that is not negative bounds what bit.band gives, and a shift right by n leaves 32 - n bits", function()
	analyze[[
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
end)
