local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString
local error_handling = require("nattlua.analyzer.base.error_handling")
local function diagnostics(analyzer)
	local out = {}

	for _, d in ipairs(error_handling.GetDiagnostics(analyzer)) do
		table.insert(out, d.severity .. ": " .. d.msg)
	end

	return table.concat(out, "\n")
end

test("a type that is set without local in a do block is global", function()
	local analyzer = analyze[[
        do
            type a = 2
        end
        local b: a
        type a = nil
    ]]
	equal(2, variables.GetLocalOrGlobalValue(analyzer, LString("b")):GetData())
end)

test("a local with the name of a library does not get its type from the base environment", function()
	analyze[[
		local math = {}
		-- since math is defined explicitly as a local here
		-- it should not get its type from the base environment
		math = {}
	]]
end)

test("a type can be read from _G, and is the same as the runtime value of that name", function()
	analyze[[
		local a: _G.string

		attest.equal(a, _G.string)
	]]
end)

test("a global can be declared with a type where it is assigned", function()
	analyze[[
		a: number = (Any() as function=()>(number))()

		attest.equal(a, nil as number)
	]]
end)

test("a global function that the typesystem declares is not reported as made by the code when it is assigned", function()
	local analyzer = analyze[[
        type _G.is_num = function=(number)>(boolean)
        function is_num(n: number) return n > 0 end
        is_num = function(n: number) return n < 0 end
        type _G.is_num = nil
    ]]
	equal(diagnostics(analyzer), "")
end)

-- TODO: might be a duplicate of "each value assigned to a declared global is checked, also after a first value that does not match it"
test("the first value of a global has to fit what the typesystem declares it as", function()
	analyze(
		[[
	        type _G.count = number
	        count = "a"
	        type _G.count = nil
	    ]],
		"{mismatch}"
	)
end)

test("a later value of a declared global has to fit its type, also when the first value did", function()
	analyze(
		[[
	        type _G.count = number
	        count = 1
	        count = "a"
	        type _G.count = nil
	    ]],
		"{mismatch}"
	)
end)

test("a global function with a parameter of another type than the typesystem declares is an error", function()
	analyze(
		[[
	        type _G.is_num = function=(number)>(boolean)
	        function is_num(n: string) return true end
	        type _G.is_num = nil
	    ]],
		"{mismatch}"
	)
end)

-- TODO: looks off, the expected warning is only the name of the global, so any warning that mentions it matches
test("assigning a global that is not declared is still reported", function()
	analyze([[
		undeclared_global = 1
	]], nil, "undeclared_global")
end)

test("each value assigned to a declared global is checked, also after a first value that does not match it", function()
	local analyzer = analyze(
		[[
        type _G.count = number
        count = "a"
        count = "b"
        type _G.count = nil
    ]],
		"{mismatch}"
	)
	local _, mismatches = diagnostics(analyzer):gsub("error:", "")
	equal(mismatches, 2)
end)

test("a function of the language like print is a declared global, so a number can not be assigned to it", function()
	analyze([[
		print = 1
	]], "1 {mismatch}")
end)

test("a library of the language like string is a declared global, so nil can not be assigned to it", function()
	analyze([[
		string = nil
	]], "nil {mismatch}")
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("string keys of the global environment are normal strings with string methods", function()
	analyze[[
		for k in pairs(_G) do
			local x = k:lower()
		end
		local k = next(package)
		local y = k:upper()
	]]
end)
