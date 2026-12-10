local Code = require("nattlua.code").New

test("the source of a code object that is not used anymore is collected", function()
	collectgarbage()
	collectgarbage()
	local before = collectgarbage("count")

	for i = 1, 5 do
		local code = Code(("x"):rep(4 * 1024 * 1024) .. i, "big" .. i)
		equal(code:GetByte(1), string.byte("x"))
	end

	collectgarbage()
	collectgarbage()
	local grown = collectgarbage("count") - before
	assert(grown < 4 * 1024, "the heap grew by " .. math.floor(grown) .. " KB")
end)

test("the source of a code object that is used is kept", function()
	local code = Code("local x = 1" .. ("-"):rep(100), "kept")
	collectgarbage()
	collectgarbage()
	equal(code:GetStringSlice(1, 11), "local x = 1")
	equal(code:GetName(), "kept")
end)
