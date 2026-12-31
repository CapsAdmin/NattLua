test("argument that does not fit is the one highlighted", function()
	local d = diagnose_one[[
		local function f(a: number, b: string) end
		f(1, 2)
	]]
	equal(d.msg, phrased("{argument 2} 2 {mismatch} string"))
	equal(d.text, "2")
	equal(d.line, 2)
	equal(d.column, 8)

	-- the object of a method call is the first argument
	local d = diagnose_one[[
		local t = {}
		function t:m(x: number) end
		t:m("a")
	]]
	equal(d.text, "\"a\"")

	-- a function that is called through its type
	local d = diagnose_one[[
		local x: function=(number)>(nil) = function(a: number) end
		x("a")
	]]
	equal(d.text, "\"a\"")

	-- the arguments of a function that is defined by the analyzer
	local d = diagnose_one[[local y = string.rep(1, 2)]]
	equal(d.msg, phrased("{argument 1} 1 {mismatch} string"))
	equal(d.text, "1")

	-- the values of the last expression are the remaining arguments
	local d = diagnose_one[[
		local function f(...: ...number) end
		f(1, 2, "3")
	]]
	equal(d.text, "\"3\"")
end)

test("a table with a contract that is not any is reported as mutated by a call that is any", function()
	local d = diagnose_one[[
		local function f(g: any)
			local l: {x = number} = {x = 1}
			g(l)
		end

		f(_ as any)
	]]
	equal(d.msg, "cannot mutate argument { [\"x\"] = number } with contract { [\"x\"] = number }")
	equal(d.text, "g(l)")
end)

test("select with the index zero says that the index is out of range", function()
	local d = diagnose_one[[local x = select(0, 1, 2)]]
	equal(d.msg, "bad argument #1 to 'select' (index out of range)")
	equal(d.text, "select(0, 1, 2)")
end)

test("calling something that is not a function says what it is", function()
	local d = diagnose_one[[
		local f = 1
		f()
	]]
	equal(d.msg, phrased("1 {cannot_be_called}"))
	equal(d.text, "f()")

	local d = diagnose_one[[
		local f = nil
		f()
	]]
	equal(d.msg, phrased("nil {cannot_be_called}"))
end)

test("looping over something that cannot be called is reported once at what is looped over", function()
	local d = diagnose_one[[for k, v in 1 do end]]
	equal(d.msg, phrased("1 {cannot_be_called}"))
	equal(d.text, "1")
end)

-- TODO: looks off, the wording of the message is written out instead of with a placeholder like {no_key} or {mismatch}
test("what is wrong with the value of a ref parameter names the argument once", function()
	equal(
		diagnose_one([=[
		local function f(x: ref number) end
		f("a")
	]=]).msg,
		"argument #1: \"a\" does not match number"
	)
end)
