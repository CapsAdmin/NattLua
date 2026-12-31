test("pcall and xpcall give the function the arguments after it, and return true and what it returns", function()
	analyze[[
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
end)

-- TODO: looks off, in LuaJIT the message of error("oh no") starts with the file and line
test("pcall gives false and the message of a function that always throws, and true and the value of one that does not", function()
	analyze[[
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
end)

test("pcall of a function type gives any boolean, and what the function returns or a string", function()
	analyze[[
		local f: function=()>(number)
		local ok, res = pcall(f)
		attest.equal(ok, _ as boolean)
		attest.equal(res, _ as number | string)
	]]
end)

test("xpcall of a function that throws gives false and what the handler returns, and calls the handler with the message", function()
	analyze[[
		local function failing()
			error("error message")
		end
		local err_captured
		local ok, err = xpcall(failing, function(msg)
			err_captured = msg
			return "wrapped: " .. msg
		end)
		attest.equal(ok, false)
		attest.equal(err, "wrapped: error message")
		attest.equal(err_captured, "error message")
	]]
end)

-- TODO: looks off, the handler of the xpcall always returns "x", but res is any string when ok is false
test("a function that calls one that can throw can throw too, in a pcall and in an xpcall", function()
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

		if not ok then attest.equal(res, "x") end
	]]
end)

test("an assert that can fail is an error that a pcall can catch, and one that can not fail is not", function()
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
end)

test("what is caught in a function is not thrown out of it", function()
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
end)

test("a type error in a pcall is reported also when the program catches what it throws", function()
	analyze(
		[[
		pcall(function()
			local x: number = "foo"
		end)
	]],
		"foo.-number"
	)
end)

test("a type error in an xpcall with a handler is reported", function()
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
end)

test("an attest that fails in a pcall is reported", function()
	analyze(
		[[
		pcall(function()
			attest.equal(1, 2)
		end)
	]],
		"expected 2 got 1"
	)
end)

test("what was caught is reported when it is thrown where nothing catches it", function()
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
end)

test("what a pcall or an xpcall caught is not caught again by the one around it", function()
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
end)

test("pcall and xpcall of a function with several signatures use the one that takes the arguments", function()
	analyze[[
		local f: function=(command: string)>(number) | function=()>(boolean)
		local ok, res = pcall(f, "x")
		attest.equal(res, _ as number | string)
		local ok, res = pcall(f)
		attest.equal(res, _ as boolean | string)
		local ok, res = xpcall(f, function(msg) return msg end, "x")
		attest.equal(res, _ as number | string)
		pcall(os.execute, "")
	]]
end)

-- TODO: looks off, an attest that fails is not noticed, as TEST_DISABLE_ERROR_PRINT also keeps errors from failing the test, and in LuaJIT the message of error("LOL") starts with the file and line. They hold without it too
test("pcall gives false and the message of a function that throws, and true and the value of one that returns", function()
	_G.TEST_DISABLE_ERROR_PRINT = true
	analyze[[
        local function test(x)
            error("LOL")
            return "foo"
        end
        local ok, err = pcall(test, "foo")
        attest.equal<|ok, false|>
        attest.equal<|err, "LOL"|>


        local function test(x)
            return "foo"
        end
        local ok, err = pcall(test, "foo")
        attest.equal<|ok, true|>
        attest.equal<|err, "foo"|>
    ]]
	_G.TEST_DISABLE_ERROR_PRINT = false
end)

-- TODO: looks off, an attest that fails is not noticed, as TEST_DISABLE_ERROR_PRINT also keeps errors from failing the test. They hold without it too
test("pcall gives false for a require that fails, and false and the message for an assert that fails", function()
	_G.TEST_DISABLE_ERROR_PRINT = true
	analyze[[
        local ok, test = pcall(require, "lol")
        if not ok then
            test = "ok"
        end

        attest.equal(ok, false)
        attest.equal(test, "ok")
    ]]
	analyze[[
        local ok, err = pcall(function() assert(false, "LOL") end)

        attest.equal(ok, false)
        attest.equal(err, "LOL")
    ]]
	_G.TEST_DISABLE_ERROR_PRINT = false
end)

-- TODO: looks off, the message is only checked when err is a string, and nothing checks that it is one
test("pcall of a require that does not find the module gives false and a message with not found in it", function()
	analyze[[
		local ok, err = pcall(require, "foo")
		attest.equal(ok, false)
		if type(err) == "string" then
			attest.equal(not not err:find("not found"), true)
		end
	]]
end)

test("pcall and xpcall of any function give a boolean and values that can be anything", function()
	analyze[[
		local type f = Function

		local a, b, c = xpcall(f, f, 1,2,3)
		attest.equal(a, _ as boolean)
		attest.equal(b, _ as any)
		attest.equal(c, _ as any | nil)

		local a, b, c = pcall(f, 1,2,3)
		attest.equal(a, _ as boolean)
		attest.equal(b, _ as any | string)
		attest.equal(c, _ as any | nil)
	]]
end)

test("xpcall gives what the handler returns, also when the function might not throw", function()
	analyze[[
		local ok, res = xpcall(
			function()
				if math.random() > 0.5 then error("x") end

				return 1
			end,
			function(msg)
				return {msg = msg}
			end
		)

		if not ok then attest.equal(res.msg, _ as string) end
	]]
	analyze[[
		local ok, res = xpcall(function() error("x") end, function() end)
		attest.equal(ok, false)
		attest.equal(res, nil)
	]]
end)
