local Number = require("nattlua.types.number").Number
local LNumber = require("nattlua.types.number").LNumber
local Union = require("nattlua.types.union").Union
local Tuple = require("nattlua.types.tuple").Tuple
local cast = require("nattlua.analyzer.cast")
local shared = require("nattlua.types.shared")
local error_messages = require("nattlua.error_messages")
local Table = require("nattlua.types.table").Table
local LString = require("nattlua.types.string").LString
local String = require("nattlua.types.string").String
local Deferred = require("nattlua.types.deferred").Deferred
local Nil = require("nattlua.types.symbol").Nil
local False = require("nattlua.types.symbol").False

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

test("a tuple of one smaller union should be a subset of a larger union", function()
	pending(function()
		assert(shared.IsSubsetOf(Tuple({smaller}), larger))
	end)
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

test("tables that a key tells apart are only the same when they are equal or have the same name", function()
	local function kind(name, value)
		local tbl = Table()
		tbl:Set(LString("kind"), LString(name))
		tbl:Set(LString("value"), value)
		return tbl
	end

	-- the key is the one that last told two tables apart
	assert(not shared.IsSubsetOf(kind("a", Number()), kind("b", Number())))
	equal(shared.GetTagHash(), LString("kind").Hash)
	equal(Union({kind("a", Number()), kind("b", Number())}):GetCardinality(), 2)
	equal(Union({kind("a", Number()), kind("b", Number()), kind("a", Number())}):GetCardinality(), 2)
	equal(Union({kind("a", Number()), kind("a", String())}):GetCardinality(), 2)
	local a, b = kind("a", Number()), kind("b", Number())
	a:SetName(LString("T"))
	b:SetName(LString("T"))
	equal(Union({a, b}):GetCardinality(), 1)
	equal(Union({a:NewInstance(), b:NewInstance()}):GetCardinality(), 1)
end)

test("a deferred member that is not resolved yet is a subset of a union that has it too", function()
	local deferred = Deferred()
	local a = Union({deferred, Nil()})
	local b = Union({deferred, False(), Nil()})
	assert(shared.IsSubsetOf(a, b))
	assert(shared.IsSubsetOfWithoutReason(a, b))
	assert(not shared.IsSubsetOf(b, a))
	assert(not shared.IsSubsetOf(Union({Deferred(), Nil()}), b))
end)

do
	local function table_of(fields)
		local tbl = Table()

		for key, val in pairs(fields) do
			tbl:Set(LString(key), val)
		end

		return tbl
	end

	local function why(a, b)
		local ok, reason = shared.IsSubsetOf(a, b)
		assert(not ok)
		return error_messages.ErrorMessageToString(reason)
	end

	test("why a type is not one of a union", function()
		-- the members that are nothing like it are not listed
		equal(error_messages.ExpandPhrases("\"x\" {mismatch} \"a\" | \"b\"", false), why(LString("x"), Union({LString("a"), LString("b")})))
		equal(
			error_messages.ExpandPhrases("string {mismatch} nil | number", false),
			why(Union({String(), Nil()}), Union({Number(), Nil()}))
		)
		-- the one that it nearly was is
		local circle = table_of({kind = LString("circle"), r = Number()})
		local rect = table_of({kind = LString("rect"), w = Number()})
		local wrong = table_of({kind = LString("rect"), w = String()})
		local shape = Union({circle, rect, Nil()})
		local reason = why(wrong, shape)
		assert(reason:find(error_messages.ExpandPhrases("{because} field \"w\" {mismatch} {because} string {mismatch} number", false), nil, true))
		-- and is said the same way of a member of a union, without repeating it
		equal(reason, why(Union({wrong, Nil()}), shape))
		-- the first one when more are as near
		reason = why(table_of({z = Number()}), Union({table_of({x = Number()}), table_of({y = Number()})}))
		assert(reason:find(error_messages.ExpandPhrases("{no_key} \"x\"", false), nil, true))
		assert(not reason:find(error_messages.ExpandPhrases("{no_key} \"y\"", false), nil, true))
	end)
end

do -- the text of unions of tables of unions is not made of all of them when only the start is wanted
	local obj = Union({LString("a"), LString("b")})

	for i = 1, 40 do
		local members = {}

		for name = 1, 4 do
			local tbl = Table()
			tbl:Set(LString("key" .. i .. "_" .. name), obj)
			members[name] = tbl
		end

		obj = Union(members)
	end

	assert(#error_messages.TypeToString(obj, 100) < 110)
end
