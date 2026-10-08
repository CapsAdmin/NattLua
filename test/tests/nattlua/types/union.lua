local Number = require("nattlua.types.number").Number
local LNumber = require("nattlua.types.number").LNumber
local Union = require("nattlua.types.union").Union
local Tuple = require("nattlua.types.tuple").Tuple
local cast = require("nattlua.analyzer.cast")
local shared = require("nattlua.types.shared")

test("a union should not contain duplicates", function()
	assert(shared.Equal(Union(cast{"a", "b", "a", "a"}), Union(cast({"a", "b"}))))
end)

local larger = Union(cast({"a", "b", "c"}))
local smaller = Union(cast({"a", "b"}))
local different = Union(cast({"b", "x", "y"}))

test("a union should be a subset of an identical union", function()
	assert(shared.IsSubsetOf(smaller, smaller))
end)

test("a smaller union should be a subset of a larger union", function()
	assert(shared.IsSubsetOf(smaller, larger))
end)

test("a larger union should not be a subset of a smaller union", function()
	assert(not shared.IsSubsetOf(larger, smaller))
end)

test("a different union should not be a subset of a union", function()
	assert(not shared.IsSubsetOf(different, larger))
end)

test("a larger union should not be a subset of a different union", function()
	assert(not shared.IsSubsetOf(larger, different))
end)

pending("a tuple of one smaller union should be a subset of a larger union", function()
	assert(shared.IsSubsetOf(Tuple({smaller}), larger))
end)

test("a smaller union should be a subset of a tuple containing 1 larger union", function()
	assert(shared.IsSubsetOf(smaller, Tuple({larger})))
end)

test("a number should be a subset of a union with numbers", function()
	assert(shared.IsSubsetOf(LNumber(24), Union{Number(), Number()}))
end)

test("a smaller union within an empty union should be identical to the smaller union", function()
	assert(shared.Equal(smaller, Union({smaller})))
end)

test("a union containing one literal number should be a subset of a union containing a number", function()
	assert(shared.IsSubsetOf(Union(cast({1})), Number()))
end)

local A = Union(cast({1, 2, 3}))
local B = Union(cast{1, 2, 3, 4})

test(tostring(B) .. " should equal the union of " .. tostring(A) .. " and " .. tostring(B), function()
	assert(shared.Equal(B, A:Union(B)))
	equal(4, B:GetCardinality())
	assert(shared.IsSubsetOf(A, B))
end)

assert(tostring(Union()) == "|")

test("adding numbers, strings and ranges to a union should not scan the union", function()
	local LString = require("nattlua.types.string").LString
	local LNumberRange = require("nattlua.types.range").LNumberRange
	local equal = shared.Equal
	local calls = 0
	shared.Equal = function(...)
		calls = calls + 1
		return equal(...)
	end
	local ok, err = pcall(function()
		local u = Union()

		for i = 1, 200 do
			u:AddType(LNumber(i))
			u:AddType(LNumber(i))
			u:AddType(LNumberRange(i, i + 1))
			u:AddType(LString(tostring(i)))
		end

		assert(u:GetCardinality() == 600)
	end)
	shared.Equal = equal
	assert(ok, err)
	assert(calls == 0, "shared.Equal was called " .. calls .. " times")
end)
