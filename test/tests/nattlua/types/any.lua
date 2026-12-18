local Any = require("nattlua.types.any").Any

-- Any() gives one any, which a variable is given a copy of. Nothing that is done with anys writes to it, which is
-- seen by making it error when it is written to while code that has anys in many places is analyzed
test("the any of Any() is not written to", function()
	local any = Any()
	assert(any == Any())
	-- the base environment that the tests share was analyzed before this
	assert(not any:GetUpvalue(), "the any of Any() is of a variable")
	local meta = getmetatable(any)
	local fields = {}

	for k, v in pairs(any) do
		fields[k] = v
	end

	for k in pairs(fields) do
		any[k] = nil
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
		error("the any of Any() was written to: " .. tostring(k), 2)
	end
	setmetatable(any, frozen)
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

		-- the parameters of a function that is not called are what Any() gives
		local function not_called(p, q)
			if type(p) == "number" then
				attest.equal(p, _ as number)
				attest.equal(q, _ as any)
			end

			local r = p
			r = q
			return p + q, r
		end
	]]
	)
	setmetatable(any, meta)

	for k, v in pairs(fields) do
		any[k] = v
	end

	assert(ok, err)
end)
