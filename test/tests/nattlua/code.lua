local Code = require("nattlua.code").New

-- in a process of its own, a full collection of the heap of all the tests before it would take long
test("the source of a code object that is not used anymore is collected", function()
	local interpreter = arg and arg[-1] or "luajit"
	local script = [[
		package.path = "./?.lua;" .. package.path
		local Code = require("nattlua.code").New
		collectgarbage()
		local before = collectgarbage("count")

		for i = 1, 5 do
			local code = Code(("x"):rep(4 * 1024 * 1024) .. i, "big" .. i)
			assert(code:GetByte(1) == string.byte("x"))
		end

		collectgarbage()
		collectgarbage()
		io.write(math.floor(collectgarbage("count") - before))
	]]
	local handle = assert(io.popen(interpreter .. " -e '" .. script .. "' 2>&1"))
	local out = handle:read("*a")
	handle:close()
	local grown = tonumber(out)
	assert(grown, "unexpected output: " .. out)
	assert(grown < 4 * 1024, "the heap grew by " .. grown .. " KB")
end)

test("the source of a code object that is used is kept", function()
	local code = Code("local x = 1" .. ("-"):rep(100), "kept")
	collectgarbage()
	equal(code:GetStringSlice(1, 11), "local x = 1")
	equal(code:GetName(), "kept")
end)
