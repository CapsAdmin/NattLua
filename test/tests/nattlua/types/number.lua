local LNumberRange = require("nattlua.types.range").LNumberRange
local LNumber = require("nattlua.types.number").LNumber
local Number = require("nattlua.types.number").Number
local Any = require("nattlua.types.any").Any
local stringx = require("nattlua.other.string")
local shared = require("nattlua.types.shared")

test("a literal number should be contained within all numbers", function()
	assert(shared.IsSubsetOf(LNumber(42), Number()))
end)

test("all numbers should not be contained within a literal number", function()
	assert(not shared.IsSubsetOf(Number(), LNumber(42)))
end)

test("42 should be contained within any", function()
	assert(shared.IsSubsetOf(LNumber(42), Any()))
end)

test("any should be contained within 42", function()
	assert(shared.IsSubsetOf(Any(), LNumber(42)))
end)

test("42 should be contained within 32..52", function()
	assert(shared.IsSubsetOf(LNumber(42), LNumberRange(32, 52)))
end)

test("32..52 should not be contained within 42", function()
	assert(not shared.IsSubsetOf(LNumberRange(32, 52), LNumber(42)))
end)

test("a non-literal number should be contained within all numbers", function()
	assert(shared.IsSubsetOf(Number(), Number()))
end)

test("a literal number should not contain all numbers", function()
	assert(not shared.IsSubsetOf(Number(), LNumber(42)))
end)

test("two identical literal numbers should be subsets of each other", function()
	assert(shared.IsSubsetOf(LNumber(10), LNumber(10)))
end)

test("a number range should contain a literal number within its range", function()
	assert(shared.IsSubsetOf(LNumber(50), LNumberRange(0, 100)))
end)

test("a number range should not contain a literal number outside its range", function()
	assert(not shared.IsSubsetOf(LNumber(101), LNumberRange(0, 100)))
end)

test("a smaller range should be a subset of a larger range that contains it", function()
	assert(shared.IsSubsetOf(LNumberRange(25, 75), LNumberRange(0, 100)))
end)

test("a larger range should not be a subset of a smaller range contained within it", function()
	assert(not shared.IsSubsetOf(LNumberRange(0, 100), LNumberRange(25, 75)))
end)

test("a non-literal number should be a subset of any", function()
	assert(shared.IsSubsetOf(Number(), Any()))
end)

test("a literal number at the lower bound of a range should be a subset of that range", function()
	assert(shared.IsSubsetOf(LNumber(32), LNumberRange(32, 52)))
end)

test("a literal number at the upper bound of a range should be a subset of that range", function()
	assert(shared.IsSubsetOf(LNumber(52), LNumberRange(32, 52)))
end)

test("a literal number just outside the lower bound of a range should not be a subset of that range", function()
	assert(not shared.IsSubsetOf(LNumber(31), LNumberRange(32, 52)))
end)

test("a literal number just outside the upper bound of a range should not be a subset of that range", function()
	assert(not shared.IsSubsetOf(LNumber(53), LNumberRange(32, 52)))
end)

if false then
	test("LogicalComparison of two literal numbers should work correctly", function()
		equal(shared.LogicalComparison(LNumber(10), LNumber(5), ">"), true)
		equal(shared.LogicalComparison(LNumber(5), LNumber(10), "<"), true)
		equal(shared.LogicalComparison(LNumber(10), LNumber(10), "=="), true)
		equal(shared.LogicalComparison(LNumber(10), LNumber(5), "<="), false)
	end)

	test("LogicalComparison of a literal number and a number range should work correctly", function()
		equal(shared.LogicalComparison(LNumber(20), LNumberRange(0, 10), ">"), true)
		equal(shared.LogicalComparison(LNumber(5), LNumberRange(0, 10), "<"), nil) -- Indeterminate
		equal(shared.LogicalComparison(LNumber(15), LNumberRange(0, 10), "=="), false)
	end)

	test("Zero should be handled correctly in ranges and comparisons", function()
		assert(shared.LogicalComparison(LNumber(0), LNumber(1), "<") == true)
		assert(shared.LogicalComparison(LNumber(0), LNumber(-1), ">") == true)
	end)

	test("Zero should be handled correctly in ranges and comparisons", function()
		assert(shared.LogicalComparison(LNumber(0), LNumber(1), "<") == true)
		assert(shared.LogicalComparison(LNumber(0), LNumber(-1), ">") == true)
	end)
end

test("BinaryOperator should work correctly for literal numbers", function()
	equal(LNumber(5):BinaryOperator(LNumber(3), "+"):GetData(), 8)
	equal(LNumber(10):BinaryOperator(LNumber(2), "*"):GetData(), 20)
	equal(LNumber(15):BinaryOperator(LNumber(3), "/"):GetData(), 5)
end)

test("PrefixOperator should work correctly for literal numbers", function()
	equal(LNumber(5):PrefixOperator("-"):GetData(), -5)
	equal(LNumber(5):PrefixOperator("~"):GetData(), -6) -- Bitwise NOT
end)

test("Overlapping ranges should not be subsets of each other", function()
	assert(not shared.IsSubsetOf(LNumberRange(0, 50), LNumberRange(25, 75)))
	assert(not shared.IsSubsetOf(LNumberRange(25, 75), LNumberRange(0, 50)))
end)

test("A range should be a subset of itself", function()
	local range = LNumberRange(10, 20)
	assert(shared.IsSubsetOf(range, range))
end)

test("An open-ended range should contain all numbers above its lower bound", function()
	local openRange = LNumberRange(100, math.huge)
	assert(shared.IsSubsetOf(LNumber(1000), openRange))
	assert(not shared.IsSubsetOf(LNumber(99), openRange))
end)

test("Negative numbers should work correctly in ranges", function()
	local negativeRange = LNumberRange(-50, -10)
	assert(shared.IsSubsetOf(LNumber(-30), negativeRange))
	assert(not shared.IsSubsetOf(LNumber(-60), negativeRange))
	assert(not shared.IsSubsetOf(LNumber(0), negativeRange))
end)

test("Zero should be handled correctly in ranges and comparisons", function()
	assert(shared.IsSubsetOf(LNumber(0), LNumberRange(-10, 10)))
end)

test("Non-integer numbers should work correctly", function()
	assert(shared.IsSubsetOf(LNumber(3.14), LNumberRange(3, 4)))
	assert(LNumber(2.5):BinaryOperator(LNumber(1.5), "+"):GetData() == 4)
end)

-- Helper function to check if two ranges are equal
local function rangesEqual(range1, range2)
	local a, b = range1:UnpackRange()
	local c, d = range2:UnpackRange()
	local a_is_nan = a ~= a and c ~= c
	local b_is_nan = b ~= b and c ~= c

	if a == c and b == d then return true end

	return a_is_nan and b_is_nan
end

-- Addition tests
test("Adding two number ranges", function()
	local range1 = LNumberRange(1, 5)
	local range2 = LNumberRange(10, 20)
	local result = range1:BinaryOperator(range2, "+")
	assert(rangesEqual(result, LNumberRange(11, 25)))
end)

test("Adding a number range and a literal number", function()
	local range = LNumberRange(0, 10)
	local num = LNumber(5)
	local result = range:BinaryOperator(num, "+")
	assert(rangesEqual(result, LNumberRange(5, 15)))
end)

-- Subtraction tests
test("Subtracting two number ranges", function()
	local range1 = LNumberRange(10, 20)
	local range2 = LNumberRange(1, 5)
	local result = range1:BinaryOperator(range2, "-")
	-- the smallest is the smallest minus the largest, the largest the largest minus the smallest
	assert(rangesEqual(result, LNumberRange(5, 19)))
end)

test("Subtracting a literal number from a number range", function()
	local range = LNumberRange(10, 20)
	local num = LNumber(5)
	local result = range:BinaryOperator(num, "-")
	assert(rangesEqual(result, LNumberRange(5, 15)))
end)

-- Multiplication tests
test("Multiplying two positive number ranges", function()
	local range1 = LNumberRange(2, 4)
	local range2 = LNumberRange(3, 5)
	local result = range1:BinaryOperator(range2, "*")
	assert(rangesEqual(result, LNumberRange(6, 20)))
end)

test("Multiplying a positive and a negative number range", function()
	local range1 = LNumberRange(2, 4)
	local range2 = LNumberRange(-3, -1)
	local result = range1:BinaryOperator(range2, "*")
	assert(rangesEqual(result, LNumberRange(-12, -2)))
end)

-- Division tests
test("Dividing two positive number ranges", function()
	local range1 = LNumberRange(10, 20)
	local range2 = LNumberRange(2, 4)
	local result = range1:BinaryOperator(range2, "/")
	assert(rangesEqual(result, LNumberRange(2.5, 10)))
end)

-- Edge case tests
test("Adding a number range to zero", function()
	local range = LNumberRange(-5, 5)
	local zero = LNumber(0)
	local result = range:BinaryOperator(zero, "+")
	assert(rangesEqual(result, range))
end)

test("Multiplying a number range by zero", function()
	local range = LNumberRange(-5, 5)
	local zero = LNumber(0)
	local result = range:BinaryOperator(zero, "*")
	assert(rangesEqual(result, LNumber(0)))
end)

test("Arithmetic with infinite ranges", function()
	local positiveInf = LNumberRange(0, math.huge)
	local negativeInf = LNumberRange(-math.huge, 0)
	-- inf + -inf is nan
	local result = positiveInf:BinaryOperator(negativeInf, "+")
	assert(result == Number())
	result = positiveInf:BinaryOperator(LNumberRange(1, math.huge), "+")
	assert(rangesEqual(result, LNumberRange(1, math.huge)))
end)

test("Arithmetic on ranges that can give nan", function()
	-- 0 * inf
	local result = LNumberRange(0, math.huge):BinaryOperator(LNumber(0), "*")
	assert(tostring(result) == "0 | nan")
	-- 0 / 0
	result = LNumberRange(-1, 1):BinaryOperator(LNumberRange(-1, 1), "/")
	assert(result == Number())
	-- inf / inf, the other quotients are 0 .. inf
	result = LNumberRange(1, math.huge):BinaryOperator(LNumberRange(1, math.huge), "/")
	assert(tostring(result) == "0..inf | nan")
	-- a number that is not known can be nan
	result = LNumberRange(1, 2):BinaryOperator(Number(), "+")
	assert(result == Number())
end)

-- the smallest and the largest value of an operation on ranges
test("Subtracting a range from a number", function()
	local result = LNumber(10):BinaryOperator(LNumberRange(1, 3), "-")
	assert(rangesEqual(result, LNumberRange(7, 9)))
end)

test("Multiplying a range with a negative number", function()
	local result = LNumberRange(1, 3):BinaryOperator(LNumber(-2), "*")
	assert(rangesEqual(result, LNumberRange(-6, -2)))
end)

test("Dividing by a range that has zero in it can be anything", function()
	local result = LNumberRange(1, 3):BinaryOperator(LNumberRange(-1, 1), "/")
	assert(rangesEqual(result, LNumberRange(-math.huge, math.huge)))
end)

test("Modulo of a range", function()
	-- -inf % 64 is nan, and a huge a % b can be anything as a - floor(a / b) * b overflows
	assert(LNumberRange(-math.huge, 65535):BinaryOperator(LNumber(64), "%") == Number())
	assert(LNumberRange(0, 2 ^ 1023):BinaryOperator(LNumber(3), "%") == Number())
	-- -1e-20 % 64 is 64
	assert(rangesEqual(LNumberRange(0, 65535):BinaryOperator(LNumber(64), "%"), LNumberRange(0, 64)))
	assert(rangesEqual(LNumberRange(0, 10):BinaryOperator(LNumber(64), "%"), LNumberRange(0, 10)))
	assert(rangesEqual(LNumberRange(-10, 0):BinaryOperator(LNumber(-64), "%"), LNumberRange(-10, 0)))
	-- -4.9e-324 % 64 is -4.9e-324, a / b underflows to -0
	local lo, hi = LNumberRange(-1, 65535):BinaryOperator(LNumber(64), "%"):UnpackRange()
	assert(lo < 0 and lo > -1e-300 and hi == 64)
	-- 0.1 is not exact, so a - floor(a / 0.1) * 0.1 can be a little outside of 0 .. 0.1
	lo, hi = LNumberRange(0, 100):BinaryOperator(LNumber(0.1), "%"):UnpackRange()
	assert(lo < 0 and lo > -1e-12 and hi > 0.1 and hi < 0.1 + 1e-12)
	assert(tostring(LNumberRange(1, 2):BinaryOperator(LNumberRange(-1, 1), "%")) == "number")
	assert(tostring(LNumberRange(1, 2):BinaryOperator(LNumber(0), "%")) == "nan")
end)

test("Power of a range", function()
	assert(rangesEqual(LNumberRange(-2, 2):BinaryOperator(LNumber(2), "^"), LNumberRange(0, 4)))
	assert(rangesEqual(LNumberRange(-3, 2):BinaryOperator(LNumber(3), "^"), LNumberRange(-27, 8)))
	assert(rangesEqual(LNumber(0.5):BinaryOperator(LNumberRange(1, 2), "^"), LNumberRange(0.25, 0.5)))
	assert(rangesEqual(LNumberRange(-1, 1):BinaryOperator(LNumber(-2), "^"), LNumberRange(1, math.huge)))
	assert(rangesEqual(LNumberRange(-1, 1):BinaryOperator(LNumber(-1), "^"), LNumberRange(-math.huge, math.huge)))
	-- a negative base to a power that is not a whole number is nan
	assert(tostring(LNumberRange(-4, -1):BinaryOperator(LNumber(0.5), "^")) == "nan")
	assert(tostring(LNumberRange(-4, 4):BinaryOperator(LNumber(0.5), "^")) == "0..2 | nan")
end)

test("Bit operators on ranges", function()
	assert(rangesEqual(LNumberRange(1, 4):BinaryOperator(LNumberRange(1, 4), "~"), LNumberRange(0, 7)))
	assert(rangesEqual(LNumberRange(1, 4):BinaryOperator(LNumberRange(1, 4), "|"), LNumberRange(0, 7)))
	assert(rangesEqual(LNumber(5):BinaryOperator(LNumberRange(1, 4), "&"), LNumberRange(0, 4)))
	assert(rangesEqual(LNumberRange(-5, 5):BinaryOperator(LNumber(255), "&"), LNumberRange(0, 255)))
	assert(rangesEqual(LNumberRange(0, 255):BinaryOperator(LNumber(2), ">>"), LNumberRange(0, 255)))
	assert(rangesEqual(LNumberRange(1, 4):BinaryOperator(LNumber(31), "<<"), LNumberRange(-0x80000000, 0x7FFFFFFF)))
	assert(rangesEqual(LNumberRange(0, 2 ^ 32):PrefixOperator("~"), LNumberRange(-0x80000000, 0x7FFFFFFF)))
end)

test("Modulo of a short range that does not wrap around", function()
	local result = LNumberRange(65, 70):BinaryOperator(LNumber(64), "%")
	assert(rangesEqual(result, LNumberRange(1, 6)))
	-- 63, 64 and 65 are 63, 0 and 1, and something just below 64 can be 64
	result = LNumberRange(63, 65):BinaryOperator(LNumber(64), "%")
	assert(rangesEqual(result, LNumberRange(0, 64)))
end)
