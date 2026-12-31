local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

test("functions in a table that nothing calls are analyzed, which gives them their return types", function()
	local analyzer = analyze[[
        local lib = {}

        function lib.foo1(a, b)
            return lib.foo2(a, b)
        end

        function lib.main()
            return lib.foo1(1, 2)
        end

        function lib.foo2(a, b)
            return a + b
        end
    ]]
	local lib = variables.GetLocalOrGlobalValue(analyzer, LString("lib"))
	-- untyped parameters stay ref any, what the calls give them is not merged into the signature
	equal("any", lib:Get(LString("foo1")):GetInputSignature():GetWithNumber(1).Type)
	equal(true, lib:Get(LString("foo1")):IsInputModifier(1, "ref"))
	equal("number", assert(lib:Get(LString("foo1")):GetOutputSignature():GetWithNumber(1)).Type)
	equal("any", lib:Get(LString("foo2")):GetInputSignature():GetWithNumber(2).Type)
	equal(
		"number",
		lib:Get(LString("foo2")):GetOutputSignature():GetWithNumber(1):GetType("number").Type
	)
end)

test("a function that another one made, with a loop that may not run, can be called in a function nothing calls", function()
	analyze[[
		-- this has to do with the analyzer
		-- not calling analyzer:ClearError() when analyzing unreachable code

		local function build(name: string)
			return function()
				while math.random() > 0.5 do end
				attest.equal(name, _ as string)
			end
		end

		local foo = build("double")

		local function Read()
			foo()
		end
	]]
end)

-- TODO: might be a duplicate of "every function that is found while the functions that were never called are analyzed is analyzed"
test("a function in a function in a function that is never called is analyzed", function()
	local d = diagnose_one[=[
		local function outer(x: number)
			local function inner(y: number)
				local function innermost(z: number)
					local bad: number = "a"
				end
			end
		end
	]=]
	equal(d.msg, phrased("string {mismatch} number"))
	equal(d.text, "\"a\"")
end)

test("every function that is found while the functions that were never called are analyzed is analyzed", function()
	-- a function that is found by a function that is found is analyzed after the one that found it
	local diagnostics = diagnose[=[
		local function a()
			local function b()
				local function c()
					local function d()
						local x: number = "1"
					end
					local y: number = "2"
				end
				local z: number = "3"
			end
		end
	]=]
	equal(#diagnostics, 3)
end)

-- TODO: looks off, nothing is attested, and x is 2 after the label for the analyzer while LuaJIT jumps over the assignment and has 1
test("a goto can jump over an assignment to a label further down", function()
	analyze[[
		local x = 1
		goto foo
		x = 2
		::foo::
	]]
end)
