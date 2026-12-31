test("returning a number parameter where the return type is string is an error", function()
	analyze(
		[[
        local function test(a: number): string
            return a
        end
    ]],
		"number{any}{mismatch}{any}string"
	)
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a literal string can be returned where the return type is string", function()
	local analyzer = analyze[[
        function foo(a: number):string return '' end
    ]]
end)

test("a return type with ref keeps the literal that is returned", function()
	analyze[[
		local function test(): ref number
			return 1
		end

		local x = test()
		attest.equal(x, 1)
	]]
end)

test("a return type of number widens the literal that is returned", function()
	analyze[[
		local function test(): number
			return 1
		end

		local x = test()
		attest.equal(x, _ as number)
	]]
end)

test("returning fewer values than are declared is an error for each value that is missing", function()
	analyze(
		[[
	local function lasterror(): string,number
		return _ as string, _ as number
	end

	local function blocking(): boolean | nil,string,number
		local ret = _ as number

		if ret < 0 then return nil, lasterror() end

		if _ as boolean then return true end

		return false
	end

	local a, b, c = blocking()
	]],
		"index 2 {does_not_exist}{any}index 3 {does_not_exist}"
	)
end)

test("what is written to a field of a returned table is checked against the declared return type", function()
	analyze(
		[[
	    local function new(): {x = number}
	        return {x = 1}
	    end
	    local t = new()
	    t.x = "hello"
	]],
		"\"hello\" {mismatch} number"
	)
end)

-- TODO: looks off, the expected error is only "y", which other messages have in them too
test("a key that the declared return type does not have can not be written to the returned table", function()
	analyze(
		[[
	    local function new(): {x = number}
	        return {x = 1}
	    end
	    local t = new()
	    t.y = true
	]],
		"y"
	)
end)

test("the table that a second call returns is of the declared return type too, what is written to it is checked", function()
	analyze(
		[[
	    -- a function with typed arguments is analyzed once, what the calls after the first give is of the type too
	    local function new(a: number): {x = number}
	        return {x = a}
	    end
	    local t1 = new(1)
	    local t2 = new(2)
	    t2.x = "hello"
	]],
		"\"hello\" {mismatch} number"
	)
end)

test("nil and an error message from another call can be returned for ErrorReturn", function()
	analyze[[
		local function last_error()
			if math.random() > 0.5 then
				return "strerror returns null"
			end

			if math.random() > 0.5 then
				return _ as string
			end

			return "no error"
		end

		local function test(): ErrorReturn<|{foo = number}|>
			if math.random() > 0.5 then
				return {foo = _ as number}
			end
			return nil, last_error()
		end
	]]
end)

test("values that are one of the tuples in a declared union of tuples can be returned", function()
	analyze[[
		local function test(): (1,"lol1") | (2,"lol2")
			return 2, "lol2"
		end
	]]
end)

test("returning values that are none of the tuples in a declared union of tuples is an error", function()
	analyze(
		[[
	    local function test(): (1,"lol1") | (2,"lol2")
	        return "", "lol2"
	    end
	]],
		"\"\"{any}{mismatch}{any}1"
	)
end)

-- TODO: looks off, the expected error is only the line of code, so any error on that line matches
test("a second value that does not match in a return in a branch is an error at that return", function()
	analyze(
		[[
	    local function func(): number, number
	        if math.random() > 0.5 then
	            return 1, "" -- HERE
	        end

	        return 1,2
	    end
	]],
		"return 1, \"\" %-%- HERE"
	)
end)

test("a return with too few values is an error when a return in a branch before it has enough", function()
	analyze(
		[[
	    local function func(): number, number
	        if math.random() > 0.5 then
	            return 1, 2
	        end

	        return 3 -- HERE
	    end
	]],
		"{because} index 2 {does_not_exist}"
	)
end)

test("a function with a single return that has too few values is an error", function()
	analyze(
		[[
	    local function func(): number, number
	        return 1
	    end
	]],
		"index 2 {does_not_exist}"
	)
end)

-- TODO: might be a duplicate of "a return with too few values is an error when a return in a branch before it has enough"
test("a return with too few values is an error after a branch with an unknown condition", function()
	analyze(
		[[
	    local function func(): number, number
	        if Any() then
	            return 1, 2
	        end

	        return 3
	    end
	]],
		"index 2 {does_not_exist}"
	)
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("each return can match another tuple of a return type that is a union of tuples", function()
	analyze[[
		local maybe: boolean

		local function ReadLiteralString(multiline_comment : boolean): (true,) | (false, string)
			if maybe then
				if multiline_comment then return false, "multiline comment not allowed" end
				return false, "a string"
			end

			if maybe then
				return true
			end

			return false, "another string"
		end
	]]
end)

-- TODO: looks off, err and num are not checked
test("a return type can be a union of a value and a tuple", function()
	analyze[[
		local function func(x: number): true | (nil, string, number)
			if x == 0 then return true end

			return nil, "error", 1
		end

		local ok, err, num = func(1)
		attest.equal(ok, _ as true | nil)
	]]
end)

-- TODO: looks off, the expected error is only a comment in the code, so any error on that line matches
test("a value that does not match the tuple in a union of a value and a tuple is an error", function()
	analyze(
		[[
	    local function func(x: number): true | (nil, string, number)
	        return nil, 1, 1 -- HERE
	    end
	]],
		"HERE"
	)
end)

test("a returned value that can be nil is checked for what else it can be", function()
	analyze(
		[[
	    local function f(x: string | nil): number | nil
	        return x
	    end
	]],
		"string.-does not match.-number"
	)
end)

-- TODO: looks off, the expected error does not say what does not match
test("a returned table that can be nil is checked against the table it is declared as", function()
	analyze(
		[[
	    local type A = {type = "a"}
	    local type B = {type = "b"}

	    local function f(x: A | nil): B | nil
	        return x
	    end
	]],
		"does not match"
	)
end)

test("return types in parentheses are checked like the ones without", function()
	for _, return_type in ipairs({"number, string", "(number, string)"}) do
		analyze(
			"local function f(): " .. return_type .. " return 1 end",
			"return #2.-nil does not match string"
		)
		analyze(
			"local function f(): " .. return_type .. " end",
			"return #1.-nil does not match number"
		)
		analyze("local function f(): " .. return_type .. " return 1, 'x' end f()")
	end
end)

test("a missing value of a tuple at the end of the return types is an error", function()
	analyze(
		"local function f(): number, (string, boolean) return 1, 'x' end",
		"return #3.-nil does not match"
	)
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("varargs and any can be left out of a return, and a tuple at the end takes the rest of the values", function()
	analyze[[
		local function a(): (number, string | nil) return 1, nil end
		local function b(): (number, ...string) return 1 end
		local function c(): (number, any) return 1 end
		local function d(): number, (string, boolean) return 1, "x", true end
	]]
end)

test("a function that returns nothing is an error when it is declared to return a number and a string", function()
	analyze(
		[[
	    local function area(): number,string
	        local foo = 1
	    end
	]],
		"nil {mismatch} number"
	)
end)

test("a function that ends with a loop that never ends and returns inside of it is not missing a return", function()
	local diagnostics = diagnose[=[
		local function f(x: number): string
			while true do
				if x > 0.5 then return "a" end
			end
		end
	]=]
	equal(#diagnostics, 0)

	local diagnostics = diagnose[=[
		local function f(x: number): string
			repeat
				if x > 0.5 then return "a" end
			until false
		end
	]=]
	equal(#diagnostics, 0)
end)

test("a function that ends with a loop that can end returns nothing when it does", function()
	local d = diagnose_one[=[
		local function f(x: number): string
			while true do
				if x > 0.5 then break end
			end
		end
	]=]
	equal(d.msg, phrased("{return 1} nil {mismatch} string"))
	equal(d.text, "string")

	local d = diagnose_one[=[
		local function f(x: number): string
			for i = 1, 10 do
				if x > 0.5 then return "a" end
			end
		end
	]=]
	equal(d.msg, phrased("{return 1} nil {mismatch} string"))

	local d = diagnose_one[=[
		local function f(x: number): string
			repeat
				if x > 0.5 then break end
			until false
		end
	]=]
	equal(d.msg, phrased("{return 1} nil {mismatch} string"))
end)

test("a function that can fall through a branch with a loop that never ends returns nothing", function()
	local function has(diagnostics, msg)
		for _, d in ipairs(diagnostics) do
			if d.msg == msg then return true end
		end

		return false
	end

	-- the return in the loop is always reached when x is more than 1, but x can be less
	local diagnostics = diagnose[=[
		local function f(x: number): string
			if x > 1 then
				while true do
					if x > 0.5 then return "a" end
				end
			end
		end
	]=]
	equal(has(diagnostics, phrased("{return 1} nil {mismatch} string")), true)

	local diagnostics = diagnose[=[
		local function f(x: number): string
			if x > 1 then
				repeat
					if x > 0.5 then return "a" end
				until false
			end
		end
	]=]
	equal(has(diagnostics, phrased("{return 1} nil {mismatch} string")), true)

	-- the same when it is not known that the return is reached
	local d = diagnose_one[=[
		local function f(x: number): string
			if x > 1 then
				while true do
					if math.random() > 0.5 then return "a" end
				end
			end
		end
	]=]
	equal(d.msg, phrased("{return 1} nil {mismatch} string"))

	-- when everything leaves the function there is nothing to fall through
	local diagnostics = diagnose[=[
		local function f(x: number): string
			if x > 1 then
				while true do
					if math.random() > 0.5 then return "a" end
				end
			else
				return "b"
			end
		end
	]=]
	equal(#diagnostics, 0)
end)

test("a return that is always reached in a branch does not make the function always return", function()
	local function has(diagnostics, msg)
		for _, d in ipairs(diagnostics) do
			if d.msg == msg then return true end
		end

		return false
	end

	-- the return is always reached if x is more than 1, but x can be less
	local diagnostics = diagnose[=[
		local function f(x: number): string
			if x > 1 then
				if x > 0.5 then return "a" end
			end
		end
	]=]
	equal(has(diagnostics, phrased("{return 1} nil {mismatch} string")), true)

	local diagnostics = diagnose[=[
		local function f(x: number): string
			if x > 1 then
				while true do
					return "a"
				end
			end
		end
	]=]
	equal(has(diagnostics, phrased("{return 1} nil {mismatch} string")), true)

	local diagnostics = diagnose[=[
		local function f(x: number): string
			if x > 1 then
				for i = 1, 2 do
					if x > 0.5 then return "a" end
				end
			end
		end
	]=]
	equal(has(diagnostics, phrased("{return 1} nil {mismatch} string")), true)

	-- when every way leaves the function there is nothing to fall through
	local diagnostics = diagnose[=[
		local function f(x: number): string
			if x > 1 then
				if x > 0.5 then return "a" end
			else
				return "b"
			end
		end
	]=]
	equal(#diagnostics, 1)
	equal(diagnostics[1].msg, "if condition is always true")
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a function can declare two return types without parentheses and return two literals", function()
	analyze[[
		local a = function(): number,string return 1,"" end
	]]
end)
