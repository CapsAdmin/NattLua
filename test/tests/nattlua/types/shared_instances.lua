local Any = require("nattlua.types.any").Any
local symbol = require("nattlua.types.symbol")
local LNumber = require("nattlua.types.number").LNumber
local Number = require("nattlua.types.number").Number
local LString = require("nattlua.types.string").LString
local String = require("nattlua.types.string").String

-- Any(), Nil(), True(), False(), Number() and String() give one of each, and LNumber and LString one for each value,
-- which a variable or a field is given a copy of. Nothing that is done with them
-- writes to them, which is seen by making them error when they are written to while code that has them in many places
-- is analyzed
test("what Any(), Nil(), True(), False(), Number(), String(), LNumber and LString give is not written to", function()
	local shared = {
		["Any()"] = Any(),
		["Nil()"] = symbol.Nil(),
		["True()"] = symbol.True(),
		["False()"] = symbol.False(),
		["Number()"] = Number(),
		["String()"] = String(),
		["LNumber(1)"] = LNumber(1),
		["LNumber(0)"] = LNumber(0),
		["LString(\"number\")"] = LString("number"),
		["LString(\"ab\")"] = LString("ab"),
	}
	assert(shared["Any()"] == Any() and shared["Nil()"] == symbol.Nil())
	assert(shared["True()"] == symbol.True() and shared["False()"] == symbol.False())
	assert(shared["LNumber(1)"] == LNumber(1) and shared["LString(\"ab\")"] == LString("ab"))
	assert(shared["Number()"] == Number() and shared["String()"] == String())
	local restore = {}

	for name, obj in pairs(shared) do
		-- the base environment that the tests share was analyzed before this
		assert(not obj:GetUpvalue(), "what " .. name .. " gives is of a variable")
		local meta = getmetatable(obj)
		local fields = {}

		for k, v in pairs(obj) do
			fields[k] = v
		end

		for k in pairs(fields) do
			obj[k] = nil
		end

		local frozen = {}

		for k, v in pairs(meta) do
			frozen[k] = v
		end

		frozen.__index = function(_, k)
			local v = fields[k]

			if v ~= nil then return v end

			return meta[k]
		end
		frozen.__newindex = function(_, k)
			error("what " .. name .. " gives was written to: " .. tostring(k), 2)
		end
		setmetatable(obj, frozen)
		restore[obj] = {meta = meta, fields = fields}
	end

	local ok, err = pcall(
		analyze,
		[[
		local a, b = _ as any, _ as any

		if type(a) == "number" then
			attest.equal(a, _ as number)
			attest.equal(b, _ as any)
		end

		local function f(x: any, y)
			if x then y = x end

			return x + 1, y
		end

		f(_ as any, _ as any)
		local t = {x = _ as any}
		t.y = _ as any

		if t.x == 1 then attest.equal(t.y, _ as any) end

		type _G.g = any
		g = _ as any
		g = b
		type _G.g = nil
		local n = a + b
		local len = #a
		local called = (_ as any)()
		local map: {[string] = any} = {}
		map.k = b

		for k, v in pairs(_ as any) do
			attest.equal(k, _ as any)
		end

		local yes, no, none = true, false, nil
		local maybe = _ as boolean
		local opt = _ as number | nil

		if maybe then
			attest.equal(maybe, true)
			attest.equal(yes, true)
		else
			attest.equal(maybe, false)
		end

		if opt then attest.equal(opt, _ as number) else attest.equal(opt, nil) end

		local one, zero = 1, 0
		local counter = 0
		counter = counter + 1
		counter += 1
		local list = {1, 1, 0}
		local len = #list

		for i = 1, #list do
			list[i] = list[i] + 1
		end

		for i = 1, 10 do
			if i == 1 then zero = 1 end
		end

		local kind = type(one)
		local joined = "a" .. "b"
		local named = {[joined] = 1}
		named.ab = named[joined] + one
		local s = maybe and "a" .. "b" or kind
		attest.equal(s, _ as "ab" | "number")
		-- unknown keys, kept in a variable, in a field, and nowhere
		local function wide(get: function=()>(number), name: string, obj: {i = number, name = string})
			local keyed = {} as {[number | string] = boolean | nil}
			keyed[get()] = true
			keyed[name] = false
			keyed[obj.i] = true
			keyed[obj.name .. name] = true

			attest.expect_diagnostic("warning", "if condition is always true")
			if keyed[obj.i] then attest.equal(keyed[obj.i], true) end

			obj.i = get()
			local w = get() + obj.i
			return w, keyed[name]
		end

		local both = maybe and yes or no
		local flags = {on = true, off = false, gone = nil}
		flags.on = not flags.on
		local x, y = maybe, maybe

		if x then attest.equal(y, _ as boolean) end

		-- the parameters of a function that is not called are what Any() gives
		local function not_called(p, q, r: boolean, s: nil | number)
			if type(p) == "number" then
				attest.equal(p, _ as number)
				attest.equal(q, _ as any)
			end

			if r then attest.equal(r, true) end

			if not s then attest.equal(s, nil) end

			local u = p
			u = q
			return p + q, u, r, s
		end
	]]
	)

	for obj, saved in pairs(restore) do
		setmetatable(obj, saved.meta)

		for k, v in pairs(saved.fields) do
			obj[k] = v
		end
	end

	assert(ok, err)
end)
