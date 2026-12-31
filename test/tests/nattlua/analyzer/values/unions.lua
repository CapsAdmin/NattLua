local current_environment = require("nattlua.analyzer.base.current_environment")
local LString = require("nattlua.types.string").LString
local variables = require("nattlua.analyzer.base.variables")

test("a union of two numbers has both of them, in the order they are written", function()
	local a = analyze[[local type a = 1337 | 8888]]
	current_environment.PushAnalyzerEnvironment(a, "typesystem")
	local union = variables.GetLocalOrGlobalValue(a, LString("a"))
	current_environment.PopAnalyzerEnvironment(a)
	equal(2, union:GetCardinality())
	equal(1337, union:GetData()[1]:GetData())
	equal(8888, union:GetData()[2]:GetData())
end)

test("a union can start with a pipe before its first member", function()
	local a = analyze[[local type a = | 1337 | 8888]]
	current_environment.PushAnalyzerEnvironment(a, "typesystem")
	local union = variables.GetLocalOrGlobalValue(a, LString("a"))
	current_environment.PopAnalyzerEnvironment(a)
	equal(2, union:GetCardinality())
	equal(1337, union:GetData()[1]:GetData())
	equal(8888, union:GetData()[2]:GetData())
end)

test("a pipe with nothing after it is a union without members", function()
	local a = analyze[[local type a = |]]
	current_environment.PushAnalyzerEnvironment(a, "typesystem")
	local union = variables.GetLocalOrGlobalValue(a, LString("a"))
	current_environment.PopAnalyzerEnvironment(a)
	equal(union.Type, "union")
	equal(0, union:GetCardinality())
end)

test("a union of two unions has the members of both", function()
	local a = analyze[[
        local type a = 1337 | 888
        local type b = 666 | 777
        local type c = a | b
    ]]
	current_environment.PushAnalyzerEnvironment(a, "typesystem")
	local union = variables.GetLocalOrGlobalValue(a, LString("c"))
	current_environment.PopAnalyzerEnvironment(a)
	equal(4, union:GetCardinality())
end)

test("adding a number to a union adds it to each member", function()
	analyze[[
		--union + object
		local a = _ as (1 | 2) + 3
		attest.equal(a, _ as 4 | 5)
	]]
end)

test("adding two unions gives the sum of every pair of their members", function()
	analyze[[
		--union + union
		local a = _ as 1 | 2
		local b = _ as 10 | 20

		attest.equal(a + b, _ as 11 | 12 | 21 | 22)
	]]
end)

test("a union of literals is literal", function()
	local a = analyze[[
        local type a = 1 | 2 | 3
    ]]
	current_environment.PushAnalyzerEnvironment(a, "typesystem")
	assert(variables.GetLocalOrGlobalValue(a, LString("a")):IsLiteral() == true)
	current_environment.PopAnalyzerEnvironment(a)
end)

test("a union of literals and string is not literal", function()
	local a = analyze[[
        local type a = 1 | 2 | 3 | string
    ]]
	current_environment.PushAnalyzerEnvironment(a, "typesystem")
	assert(variables.GetLocalOrGlobalValue(a, LString("a")):IsLiteral() == false)
	current_environment.PopAnalyzerEnvironment(a)
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a union of any and a function type can be called", function()
	analyze[[
		local x: any | function=()>(boolean)
		x()
	]]
end)

test("unions with the same members in another order are equal", function()
	analyze[[
		local type a = 1 | 5 | 2 | 3 | 4
		local type b = 5 | 3 | 4 | 2 | 1
		attest.equal<|a == b, true|>
	]]
end)

test("a type that is an empty union can be added to by assigning it a union with itself", function()
	analyze[[
		local type a = |
		type a = a | 1
		type a = a | 2
		attest.equal<|a, 1|2|>
	]]
end)

test("an empty union that is given to a string parameter is reported as nil", function()
	analyze[[
		local function test(foo: string)
		end

		local type t = |

		attest.expect_diagnostic("error", "nil {mismatch} string")
		test(t)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a union of string and string can be given to a function that takes a string", function()
	analyze[[
		local type s = _  as string | string
		string.reverse(s)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a union of a range and a number inside of it can be the index given to table.remove", function()
	analyze[[
		table.remove(_ as {[number] = number}, _ as (-inf .. 2) | 1)
	]]
end)

-- TODO: might be a duplicate of "a union of a range and a number inside of it can be the index given to table.remove"
-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a union of a range and a number inside of it can be given to table.remove as the index", function()
	analyze[[
		table.remove(_ as {[number] = number}, _ as (-inf .. 2) | 1)
	]]
end)

test("strings that look like numbers or symbols are different types from the number or symbol", function()
	analyze[[
		local type A = 1 | "1"
		local x: A = "1"
		local y: A = 1
		local type B = true | "true"
		local z: B = "true"
		local w: B = true
		local type C = nil | "nil"
		local v: C = "nil"
		local u: C = nil
	]]
end)

test("a string of another number is not in a union of a number and the string of it", function()
	analyze(
		[[
	    local type A = 1 | "1"
	    local x: A = "2"
	]],
		"{mismatch}"
	)
end)

test("a table from one side of or that is the same as one from the other is not added twice", function()
	local analyzer = analyze[[
		local a = _ as {x = 1} | nil
		local b = _ as {x = 1} | {z = 3}
		local c = a or b
		local d = b or a
	]]
	equal(2, variables.GetLocalOrGlobalValue(analyzer, LString("c")):GetCardinality())
	equal(2, variables.GetLocalOrGlobalValue(analyzer, LString("d")):GetCardinality())
end)
