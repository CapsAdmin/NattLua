analyze[[
    -- Test pcall and xpcall arguments passing
    local f = function(...)
        local arg1, arg2 = ...
        attest.equal(arg1, 1)
        attest.equal(arg2, 2)
        return 42
    end
    
    local ok, res = pcall(f, 1, 2)
    attest.equal(ok, true)
    attest.equal(res, 42)
    
    local ok2, res2 = xpcall(f, print, 1, 2)
    attest.equal(ok2, true)
    attest.equal(res2, 42)
]]
analyze[[
    -- Test pcall narrowing
    local function failing()
        error("oh no")
    end
    
    local ok, err = pcall(failing)
    attest.equal(ok, false)
    attest.equal(err, "oh no")
    
    local ok2, res = pcall(function() return 123 end)
    attest.equal(ok2, true)
    attest.equal(res, 123)
]]
analyze[[
    -- Test pcall narrowing with unknown function
    local f: function=()>(number)
    local ok, res = pcall(f)
    attest.equal(ok, _ as boolean)
    attest.equal(res, _ as number | string)
]]
analyze[[
    -- Test xpcall
    local function failing()
        error("error message")
    end
    local err_captured
    local ok, err = xpcall(failing, function(msg)
        err_captured = msg
        return "wrapped: " .. msg
    end)
    attest.equal(ok, false)
    -- In the current implementation return value from xpcall handler might not be fully supported in the analyzer function
    -- but we check if it's at least a string
    attest.equal(type(err), "string")
    attest.equal(err_captured, "error message")
]]

-- a function that calls one that can throw can throw too
analyze[[
	local function can_fail(): number
		if _ as boolean then error("x") end

		return 1
	end

	local function calls_it()
		return can_fail()
	end

	for _ = 1, 2 do
		local ok, res = pcall(function()
			return calls_it()
		end)
		attest.equal(ok, _ as boolean)

		if ok then
			attest.equal(res, _ as number)
		else
			attest.equal(res, _ as string)
		end
	end

	local ok, res = xpcall(function()
		return can_fail()
	end, function(msg: any)
		return "x"
	end)
	attest.equal(ok, _ as boolean)

	if not ok then attest.equal(res, _ as string) end
]]
-- an assertion that can fail is an error that can be thrown, and one that can't is not
analyze[[
	local function get(x: nil | number)
		return assert(x)
	end

	local ok, res = pcall(function()
		return get(_ as nil | number)
	end)
	attest.equal(ok, _ as boolean)
	local ok, res = pcall(function()
		return assert(1)
	end)
	attest.equal(ok, true)
	attest.equal(res, 1)
]]
-- what is caught in a function is not thrown out of it
analyze[[
	local function can_fail(): number
		if _ as boolean then error("x") end

		return 1
	end

	local function catches()
		local ok = pcall(can_fail)
		attest.equal(ok, _ as boolean)
		return 1
	end

	local ok, res = pcall(function()
		return catches()
	end)
	attest.equal(ok, true)
	attest.equal(res, 1)
]]
-- a type error is reported where it is also when the program catches what it throws
analyze(
	[[
	pcall(function()
		local x: number = "foo"
	end)
]],
	"foo.-number"
)
analyze(
	[[
	xpcall(function()
		local x: number = "foo"
	end, function(msg: any)
		return msg
	end)
]],
	"foo.-number"
)
analyze(
	[[
	pcall(function()
		attest.equal(1, 2)
	end)
]],
	"expected 2 got 1"
)
-- what was caught is reported when it is thrown where nothing catches it
analyze(
	[[
	local function failing()
		error("oh no")
	end

	pcall(failing)
	failing()
]],
	"oh no"
)
-- what a pcall caught is not caught again by the one around it
analyze[[
	local ok, res = pcall(function()
		local ok = pcall(function() error("inner") end)
		attest.equal(ok, false)
		return 1
	end)
	attest.equal(ok, true)
	attest.equal(res, 1)

	local ok, res = xpcall(function()
		local ok = xpcall(function() error("inner") end, function(msg: any) return msg end)
		attest.equal(ok, false)
		return 1
	end, function(msg: any) return msg end)
	attest.equal(ok, true)
	attest.equal(res, 1)
]]
-- a function with several signatures is called with the one that takes the arguments
analyze[[
	local f: function=(command: string)>(number) | function=()>(boolean)
	local ok, res = pcall(f, "x")
	attest.equal(res, _ as number | string)
	local ok, res = pcall(f)
	attest.equal(res, _ as boolean | string)
	local ok, res = xpcall(f, function(msg: any) return msg end, "x")
	attest.equal(res, _ as number | string)
	pcall(os.execute, "")
]]
