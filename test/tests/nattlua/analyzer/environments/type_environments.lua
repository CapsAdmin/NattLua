local current_environment = require("nattlua.analyzer.base.current_environment")
local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

test("a local and a local type of the same name each have their own value", function()
	local analyzer = analyze[[
        local a = 1
        local type a = 2
    ]]
	current_environment.PushAnalyzerEnvironment(analyzer, "runtime")
	equal(variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetData(), 1)
	current_environment.PopAnalyzerEnvironment(analyzer)
	current_environment.PushAnalyzerEnvironment(analyzer, "typesystem")
	equal(variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetData(), 2)
	current_environment.PopAnalyzerEnvironment(analyzer)
end)

test("a type that is set to nil is deleted, and a local of the same name is what it is given", function()
	analyze[[
		type a = 2
		attest.equal<|a, 2|>
		type a = nil
		local a = 1
		attest.equal<|a, 1|>
	]]
end)

test("runtime code can read a local type by its name", function()
	analyze[[
		local type a = number
		attest.equal(a, _ as number)
	]]
end)

test("runtime code can read a local type that is a literal by its name", function()
	analyze[[
		local type a = 1
		attest.equal(a, 1)
	]]
end)

test("types declared after PushTypeEnvironment are put in the given table until PopTypeEnvironment", function()
	analyze[[
		local type tl = {x=1337}

		do
			PushTypeEnvironment<|tl|>
			type foo = 1
			PopTypeEnvironment<||>
			type bar = 2
		end

		attest.equal(tl, {x=1337, foo=1})
		attest.equal(bar, 2)

		type foo = nil
		type bar = nil
	]]
end)

test("PushTypeEnvironment can be used inside another one, each table gets the types declared in its own", function()
	analyze[[
		local type tl = {x=1337}

		do
			PushTypeEnvironment<|tl|>
			type foo = 1
			local type lol = {}
			do
				PushTypeEnvironment<|lol|>
				type bar = 2
				PopTypeEnvironment<||>
			end
			type x = lol
			PopTypeEnvironment<||>
		end

		attest.equal<|tl, {
			foo = 1,
			x={bar=2}
		}|>

		type foo = nil
		type bar = nil
		type x = nil
	]]
end)
