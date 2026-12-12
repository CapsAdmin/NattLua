local Number = require("nattlua.types.number").Number
local LNumber = require("nattlua.types.number").LNumber
local LString = require("nattlua.types.string").LString
local Table = require("nattlua.types.table").Table
local shared = require("nattlua.types.shared")

test("union and get", function()
	local contract = Table()
	assert(contract:Set(LString("foo"), Number()))
	assert(assert(contract:Get(LString("foo")).Type == "number"))
	equal(false, contract:Get(LString("asdf")))
	local tbl = Table()
	tbl:SetContract(contract)
	assert(tbl:Set(LString("foo"), LNumber(1337)))
	equal(1337, tbl:Get(LString("foo")):GetData())
	assert(shared.IsSubsetOf(tbl, contract))
	assert(not shared.IsSubsetOf(contract, tbl))
end)

test("errors when trying to modify a table without a defined structure", function()
	local tbl = Table()
	tbl:SetContract(Table())
	assert(not tbl:Set(LString("foo"), LNumber(1337)))
end)

test("copy from constness", function()
	local contract = Table()
	contract:Set(LString("foo"), LString("bar"))
	contract:Set(LString("a"), Number())
	local tbl = Table()
	tbl:Set(LString("foo"), LString("bar"))
	tbl:Set(LString("a"), LNumber(1337))
	assert(tbl:CopyLiteralness(contract))
	assert(assert(tbl:Get(LString("foo"))):IsLiteral())
end)
analyze[[
    local t = {a = 1}
    t.a = 2
    -- a copy has the writes of the table it was copied from
    § local copy = env.runtime.t:Copy() assert(copy.mutator:HasWrites()) copy.mutator:ClearTracked()
]]

test("a table misses a key of a contract that comes after a key that can be nil", function()
	local Union = require("nattlua.types.union").Union
	local Nil = require("nattlua.types.symbol").Nil
	local contract = Table()
	assert(contract:Set(LString("a"), Union({Nil(), Number()})))
	assert(contract:Set(LString("b"), Number()))
	equal(false, (Table():ContainsAllKeysIn(contract)))
	local tbl = Table()
	assert(tbl:Set(LString("b"), LNumber(1)))
	equal(true, (tbl:ContainsAllKeysIn(contract)))
end)
