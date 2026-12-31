test("a condition that was cast is not reported as constant", function()
	-- if false--[[# as true]] then is how typed code makes the analyzer see a branch
	equal(#diagnose[==[if true--[[# as false]] then local a = 1 end]==], 0)
	equal(#diagnose[==[if false as true then local a = 1 else local b = 1 end]==], 0)
	equal(#diagnose[==[local x = _ as boolean
	if x as true then local a = 1 end]==], 0)
	equal(#diagnose[==[while true as false do end]==], 0)
	-- but a condition that is constant on its own still is
	local d = diagnose_one[==[if true then local a = 1 end]==]
	equal(d.msg, "if condition is always true")
end)

test("the warning for a function that was called many times says which function", function()
	local diagnostics = diagnose[[
		local function f(x) return x end
		for i = 1, 100 do f(i) end
	]]
	local found

	for _, d in ipairs(diagnostics) do
		if d.msg:find("analyzed 50 times", nil, true) then found = d end
	end

	assert(found, "no warning")
	equal(found.severity, "warning")
	equal(found.text, "f(i)")
	-- where the function is, which is the code of the test here
	equal(found.msg:find("function at .-:%d+ analyzed 50 times") ~= nil, true)
end)

test("a condition is only constant if it is for everything the code is analyzed with", function()
	local diagnostics = diagnose[[
		local function check(x)
			if x == 1 then return "one" end

			return "other"
		end

		check(2)
		check(_ as number)
	]]
	local constant = {}

	for _, d in ipairs(diagnostics) do
		if d.msg:find("if condition is always", nil, true) then table.insert(constant, d.msg) end
	end

	equal(#constant, 0)
end)

test("a loop that is always true and can only end by a return that is not certain is not reported", function()
	local diagnostics = diagnose[[
		local function f(x: boolean, y: string)
			local s = y

			while true do
				s = s .. "a"

				if x then return s end
			end
		end

		local a = f(true, "")
	]]
	equal(#diagnostics, 0)
	local diagnostics = diagnose[[
		local function f(x: boolean, y: string)
			local s = y

			repeat
				s = s .. "a"

				if x then return s end
			until false
		end

		local a = f(true, "")
	]]
	equal(#diagnostics, 0)
end)

test("the step of a loop that is not a number is reported at the step", function()
	local d = diagnose_one[[
		for i = 1, 10, "a" do end
	]]
	equal(d.msg, "'for' step must be a number, got \"a\"")
	equal(d.text, "\"a\"")
end)

test("the limit of a loop that is not a number is reported at the limit", function()
	local d = diagnose_one[[
		for i = 1, "x" do end
	]]
	equal(d.msg, "'for' limit must be a number, got \"x\"")
	equal(d.text, "\"x\"")
end)

test("the start of a loop that is not a number is reported at the start", function()
	local d = diagnose_one[[
		for i = "x", 10 do end
	]]
	equal(d.msg, "'for' initial value must be a number, got \"x\"")
	equal(d.text, "\"x\"")
end)

test("the limit of a loop that can be nil is reported", function()
	local d = diagnose_one[[
		local function f(n: number | nil)
			for i = 1, n do end
		end
	]]
	equal(d.msg, "'for' limit must be a number, got nil | number")
	equal(d.text, "n")
end)

test("an untyped parameter of a short function is warned about at its name", function()
	local d = diagnose_one[=[
		local f = x -> x
		f(1)
	]=]
	equal(d.msg, "argument is untyped")
	equal(d.text, "x")
	equal(d.column, 13)
end)

test("an untyped parameter of a function with typed ones is warned about, except _", function()
	local d = diagnose_one[=[
		local function f(_, a: number, b)
			return a
		end
		f(1, 2, 3)
	]=]
	equal(d.msg, "argument is untyped")
	equal(d.text, "b")
end)

test("untyped parameters are not warned about when warn_untyped_arguments is false", function()
	local diagnostics = diagnose([=[
		local function f(a, b)
			return a
		end
		f(1, 2)
	]=], {analyzer = {warn_untyped_arguments = false}})
	equal(#diagnostics, 0)
end)

test("the untyped parameter of a callback that gets its type from where it is passed is not warned about", function()
	local diagnostics = diagnose[=[
		local function apply(f: function=(number)>(number), n: number)
			return f(n)
		end
		apply(function(x) return x + 1 end, 1)
	]=]
	equal(#diagnostics, 0)
end)
