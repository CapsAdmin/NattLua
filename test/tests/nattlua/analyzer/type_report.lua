local Compiler = require("nattlua.compiler")
local type_report = require("nattlua.analyzer.type_report")

local function report(code)
	local compiler = Compiler.New(code, "test.lua", {analyzer = {type_report = true}})
	assert(compiler:Analyze())
	local out = {}
	type_report.Print(compiler.analyzer.type_report, function(str)
		table.insert(out, str)
	end, 10)
	return table.concat(out)
end

test("casts are told by what they do", function()
	local out = report[[
		local function f(ns: number | string, n: number, x: any)
			local a = 1 as any
			local b = ns as number
			local c = 1 as number
			local d = n as number
			local e = x as number
		end
	]]
	assert(out:find("to any:     1\n", nil, true), out)
	assert(out:find("narrowing:  1 ", nil, true), out)
	assert(out:find("widening:   1 ", nil, true), out)
	assert(out:find("nothing:    1 ", nil, true), out)
	assert(out:find("from any:   1 ", nil, true), out)
end)

test("any is told where it comes from, and not where it is passed on", function()
	local out = report[[
		local function f(x)
			local y = x
			return y.foo
		end
		f(_ as any)
		local t = {} as {[string] = any}
		local z = t.bar
	]]
	assert(out:find("parameter: x @ test.lua:1", nil, true), out)
	assert(out:find("field: table.bar", nil, true), out)
	assert(not out:find("variable", nil, true), out)
end)
