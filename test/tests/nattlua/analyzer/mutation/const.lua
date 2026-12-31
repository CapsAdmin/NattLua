-- const declaration tests (LJ3)
test("const declares a variable that can be used in arithmetic", function()
	analyze[[
		const MAX_ITEM = 100
		local x = MAX_ITEM + 1
		attest.equal(x, 101)
	]]
end)

test("const declares several variables at once", function()
	analyze[[
		const OP_A, OP_B, OP_C = 1, 2, 3
		attest.equal(OP_A, 1)
		attest.equal(OP_B, 2)
		attest.equal(OP_C, 3)
	]]
end)

test("const declares a table whose fields can be read", function()
	analyze[[
		const LAT_2D = {base = 0, top = 10}
		local base = LAT_2D.base
		local top = LAT_2D.top
		attest.equal(base, 0)
		attest.equal(top, 10)
	]]
end)

test("const function declares a function that can be called", function()
	analyze[[
		const function foo()
			return 42
		end
		attest.equal(foo(), 42)
	]]
end)

test("the table that a const variable refers to is not immutable, only the variable is", function()
	analyze[[
		const tab = {}
		tab.field = 1            -- OK!
		attest.equal(tab.field, 1)
	]]
end)

test("const without a value is nil", function()
	analyze[[
		const FOO
		attest.equal(FOO, nil)
	]]
end)

test("assigning to a const variable is an error", function()
	analyze[[
		const X = 42
		attest.expect_diagnostic("error", "cannot assign to const variable")
		X = 43
	]]
end)

test("declaring a local with the name of a const variable in the same scope is an error", function()
	analyze[[
		const X = 42
		attest.expect_diagnostic("error", "cannot redeclare const variable")
		local X = 10
	]]
end)

test("a function parameter with the name of a const variable is an error", function()
	analyze[[
		const MAX = 100
		local function foo(MAX)
			return MAX
		end
		-- foo is not called, it is analyzed (and the parameter is declared) at the end
		attest.expect_diagnostic("error", "cannot redeclare const variable")
	]]
end)

test("assigning to one of several const variables declared at once is an error", function()
	analyze[[
		const A, B, C = 1, 2, 3
		attest.expect_diagnostic("error", "cannot assign to const variable")
		A = 42
	]]
end)

test("declaring a local with the name of a const variable in an inner scope is an error", function()
	analyze[[
		const X = 42
		attest.expect_diagnostic("error", "cannot redeclare const variable")
		do
			local X = 10
		end
	]]
end)
