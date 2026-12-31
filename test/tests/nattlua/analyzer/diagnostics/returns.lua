test("a returned value that does not fit is the one highlighted", function()
	local d = diagnose_one[[local function f(): number return "x" end]]
	equal(d.msg, phrased("{return 1} \"x\" {mismatch} number"))
	equal(d.text, "\"x\"")

	local d = diagnose_one[[local function f(): number, string return 1, 2 end]]
	equal(d.msg, phrased("{return 2} 2 {mismatch} string"))
	equal(d.text, "2")

	local d = diagnose_one[[
		local function g() return 1, 2 end
		local function f(): number, string return g() end
	]]
	equal(d.text, "g()")
end)

test("a function that does not return what it should highlights what it should return", function()
	local d = diagnose_one[[local function f(): number end]]
	equal(d.msg, phrased("{return 1} nil {mismatch} number"))
	equal(d.text, "number")

	local d = diagnose_one[[local function f(): number return end]]
	equal(d.text, "return")
end)

test("values that fit none of the tuples a function returns are reported where they are returned", function()
	local d = diagnose_one[=[
		local function f(x: string | nil): (true, nil) | (nil, string)
			if math.random() > 0.5 then return nil, x end
			return true
		end
		f("a")
	]=]
	equal(d.msg, phrased("(nil, nil | string) {mismatch} (nil, string) | (true, nil) {because} nil {mismatch} string"))
	equal(d.text, "nil")
end)
