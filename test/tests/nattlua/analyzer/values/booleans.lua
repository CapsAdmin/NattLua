local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString
local Union = require("nattlua.types.union").Union
local cast = require("nattlua.analyzer.cast")
local shared = require("nattlua.types.shared")

test("boolean is a union of true and false, and is both truthy and falsy", function()
	local a = analyze("local a: boolean")
	-- boolean is a union
	assert(shared.Equal(Union(cast({true, false})), variables.GetLocalOrGlobalValue(a, LString("a"))))
	-- boolean is truthy and falsy
	equal(true, variables.GetLocalOrGlobalValue(a, LString("a")):IsTruthy())
	equal(true, variables.GetLocalOrGlobalValue(a, LString("a")):IsFalsy())
end)

test("not true is false", function()
	analyze("attest.equal(not true, false)")
end)

test("not of a number is false", function()
	analyze("attest.equal(not 1, false)")
end)
