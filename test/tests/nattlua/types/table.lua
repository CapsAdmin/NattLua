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

test("a copy of a table has the table it is a copy of as its origin", function()
	local tbl = Table()
	equal(tbl, tbl:GetOrigin())
	local copy = tbl:Copy()
	equal(tbl, copy:GetOrigin())
	-- also a copy of a copy, and what is made of a class
	equal(tbl, copy:Copy():GetOrigin())
	equal(tbl, tbl:NewInstance():GetOrigin())
	equal(tbl, tbl:CopyForReturn():GetOrigin())
	-- two tables that are made apart are not copies of each other
	assert(Table():GetOrigin() ~= tbl)
end)

test("a copy of an instance has the entries of its type until it is written to", function()
	local inner = Table()
	assert(inner:Set(LString("foo"), Number()))
	local class = Table()
	assert(class:Set(LString("inner"), inner))
	local instance = class:NewInstance()
	local copy = instance:CopyForReturn()
	assert(copy ~= instance)
	equal(class, copy:GetContract())
	equal(class, copy:GetOrigin())
	equal(inner, copy:GetData()[1].val)
	assert(copy:Delete(LString("inner")))
	equal(0, #copy:GetData())
	equal(1, #class:GetData())
	equal(1, #instance:GetData())
end)

test("a table says which types it was given as", function()
	local tbl = Table()
	local contract = Table()
	tbl:AddGivenAs(contract)
	tbl:AddGivenAs(contract)
	equal(1, #tbl:GetGivenAs())
	equal(contract, tbl:GetGivenAs()[1])
end)

test("a copy refers to the same classes as what it is a copy of", function()
	local class = Table()
	class:Set(LString("x"), Number())
	class:SetSelfArgument(class)
	local holder = Table()
	holder:Set(LString("class"), class)
	assert(holder:Copy():Get(LString("class")) == class)
	-- a class is copied when it is what is copied, and refers to its copy
	class:Set(LString("next"), class)
	local copy = class:Copy()
	assert(copy ~= class)
	assert(copy:Get(LString("next")) == copy)
end)

test("what told tables apart before does not change what a table is a subset of", function()
	local function tagged(tag)
		local tbl = Table()
		tbl:Set(LString("tag"), LString(tag))
		return tbl
	end

	local class, instance = tagged("class"), tagged("instance")
	instance:SetMetaTable(class)
	local contracted = tagged("a")
	contracted:SetContract(tagged("b"))

	for _ = 1, 2 do
		assert(shared.IsSubsetOfWithoutReason(class, instance))
		assert(shared.IsSubsetOfWithoutReason(contracted, tagged("a")))
		assert(shared.IsSubsetOfWithoutReason(contracted, tagged("b")))
		assert(not shared.IsSubsetOfWithoutReason(contracted, tagged("c")))
		-- the key that tells these apart is tried first from here on
		assert(not shared.IsSubsetOfWithoutReason(tagged("a"), tagged("b")))
	end
end)
