local dir = "test/tests/nattlua/analyzer/file_importing/assert_narrowing/"

-- what an assert says is true for the code after it in the function, also when the function was
-- written in another file than the code that calls it from somewhere that is not certain
analyze(
	[[
    local lib = require("]] .. dir .. [[lib")

    local function call(condition: boolean, x: nil | string)
        if condition then
            lib.only(x)
            lib.sometimes(condition, x)
        end
    end

    call(_ as boolean, _ as nil | string)
]]
)
analyze[[
	-- what a call that returns a value or nil and why gives to assert, is the value without the why
	local function f(): ErrorReturn<|List<|string|>|>
		if math.random() > 0.5 then return nil, "err" end

		return {"a"}
	end

	local values = {assert(f())}
	attest.equal(values, _ as {List<|string|>})

	for _, v in ipairs(assert(f())) do
		attest.equal(v, _ as string)
	end
]]
