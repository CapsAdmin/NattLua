local LString = require("nattlua.types.string").LString
local String = require("nattlua.types.string").String
local Any = require("nattlua.types.any").Any
local shared = require("nattlua.types.shared")
local any = Any()
local foo = LString("foo")
local all_letters = String()
local foo_bar = LString("foo bar")

test("'foo' should be contained within all letters", function()
	assert(shared.IsSubsetOf(foo, all_letters))
end)

test("all letters should not be contained within 'foo'", function()
	assert(not shared.IsSubsetOf(all_letters, foo))
end)

test("'foo' should be contained in any", function()
	assert(shared.IsSubsetOf(foo, any))
end)

test("any should be contained within 'foo'", function()
	assert(shared.IsSubsetOf(any, foo))
end)

test("a literal string should not be equal to the number, symbol or range it looks like", function()
	local LNumber = require("nattlua.types.number").LNumber
	local LNumberRange = require("nattlua.types.range").LNumberRange
	local Union = require("nattlua.types.union").Union
	local True = require("nattlua.types.symbol").True
	local Nil = require("nattlua.types.symbol").Nil
	assert(not shared.Equal(LString("1"), LNumber(1)))
	assert(not shared.Equal(LString("1..2"), LNumberRange(1, 2)))
	assert(Union({LNumber(1), LString("1")}):GetCardinality() == 2)
	assert(Union({True(), LString("true")}):GetCardinality() == 2)
	assert(Union({Nil(), LString("nil")}):GetCardinality() == 2)
	assert(Union({String(), LString("string")}):GetCardinality() == 2)
end)

do -- where the text of a string is written
	local LStringConcat = require("nattlua.types.string").LStringConcat
	local token = {is_token = true}
	local other = {is_token = true}
	local LStringOfToken = require("nattlua.types.string").LStringOfToken
	local written = LStringOfToken("Get", token)
	-- a copy of a string is written where the string is
	equal(token, written:Copy().Provenance)
	equal(token, written:CopyLiteralness(LString("x")).Provenance)
	-- what is not literal is not written anywhere
	equal(false, written:CopyLiteralness(String()).Provenance)
	equal(false, written:Widen().Provenance)
	-- a string that is made of two is written where each of them is, and is not when none of them is
	local name = LStringOfToken("Origin", other)
	local both = LStringConcat(written, name, "Get", "Origin")
	equal("GetOrigin", both:GetData())
	equal(2, #both.Provenance)
	equal(token, both.Provenance[1])
	equal(other, both.Provenance[2])
	-- text that is not written is kept as it is, where a number is
	local with_number = LStringConcat(name, LString("x"), "Origin", 1)
	equal(other, with_number.Provenance[1])
	equal("1", with_number.Provenance[2])
	-- a string is the same string whether or not it is written somewhere
	assert(shared.Equal(written, LString("Get")))
	equal(false, LStringConcat(LString("a"), LString("b"), "a", "b").Provenance)
end
