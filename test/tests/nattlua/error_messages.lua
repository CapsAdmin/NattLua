local error_messages = require("nattlua.error_messages")
local LNumber = require("nattlua.types.number").LNumber
local Number = require("nattlua.types.number").Number
local LString = require("nattlua.types.string").LString
local Table = require("nattlua.types.table").Table
local Union = require("nattlua.types.union").Union
local Tuple = require("nattlua.types.tuple").Tuple
local Function = require("nattlua.types.function").Function

-- what a message shows of a type is the start of its whole text
local function whole_then_cut(obj)
	local str = tostring(obj)

	if #str <= 300 then return str end

	local cut = 300

	while cut > 1 do
		local byte = str:byte(cut + 1)

		if not byte or byte < 0x80 or byte >= 0xC0 then break end

		cut = cut - 1
	end

	return str:sub(1, cut) .. " ..."
end

local function big_table(n, prefix)
	local tbl = Table()

	for i = 1, n do
		tbl:Set(LString(prefix .. i), Union({LNumber(i), LString("ø" .. i)}))
	end

	return tbl
end

local function check(obj)
	local whole = whole_then_cut(obj)
	equal(whole, error_messages.ErrorMessageToString({obj}))
	-- the text of a type is whole again after a message
	equal(whole, whole_then_cut(obj))
end

test("a message shows the same start of a large type as its whole text", function()
	check(big_table(200, "key"))
	check(Tuple({big_table(50, "a"), big_table(3, "b"), Number()}))
	check(Union({big_table(30, "x"), big_table(30, "y"), LString("z")}))
	check(Function(Tuple({big_table(40, "in"), Number()}), Tuple({Union({big_table(20, "o"), Number()})})))
	local outer = Table()

	for i = 1, 20 do
		outer:Set(LNumber(i), Tuple({big_table(10, "n" .. i), Union({big_table(5, "u" .. i), LNumber(i)})}))
	end

	check(outer)
end)

test("a message shows the whole text of a small type", function()
	check(big_table(2, "k"))
	check(Tuple({Number(), LString("a")}))
end)

test("multibyte characters at where a message cuts a type are not split", function()
	for pad = 1, 8 do
		local tbl = Table()
		tbl:Set(LString(("a"):rep(250 + pad)), LString(("ø"):rep(100)))
		check(tbl)
	end
end)
