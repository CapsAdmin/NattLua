local nl = require("nattlua")

-- what the refinements say of each path where the shadow comparison reads them, as "kind path" -> the first comparison
local function refine(code)
	local compiler = nl.Compiler(code, "refinements", {analyzer = {refinement_shadow = true}})
	compiler:Lex()
	compiler:Parse()
	local analyzer = require("nattlua.analyzer.analyzer").New({refinement_shadow = true})
	analyzer.refinement_shadow.all = {}
	compiler:Analyze(analyzer)
	assert(type(compiler.AnalyzedResult) ~= "string", compiler.AnalyzedResult)
	local out = {}

	for _, entry in ipairs(analyzer.refinement_shadow.all) do
		local key = entry.kind .. " " .. entry.path
		out[key] = out[key] or entry
	end

	return out, analyzer.refinement_shadow
end

test("a variable is narrowed by its truthiness and by a literal", function()
	local r = refine[[
		local function f(s: false | string)
			if s == "x" then
			elseif s then
			else
			end
		end
	]]
	equal(r["then s"].new, "\"x\"")
	equal(r["elseif s"].new, "string")
	equal(r["else s"].new, "false")
end)

test("and, or and not combine what their parts say", function()
	local r = refine[[
		local function f(a: nil | number, b: nil | string)
			if a and b then
			end
			if not (a or b) then
			end
		end
	]]
	equal(r["then a"].new, "number")
	equal(r["then b"].new, "string")
end)

test("what one part of an or says is not known when the other part is what is true", function()
	local r = refine[[
		local function f(a: "x" | "y", c: boolean)
			if a == "x" or c then
			end
		end
	]]
	equal(r["then a"].new, "\"x\" | \"y\"")
end)

test("a field narrows the table it is of, a union of tables to those with that field", function()
	local r = refine[[
		local type A = {Type = "a", x = number}
		local type B = {Type = "b", y = string}

		local function f(t: A | B)
			if t.Type == "a" then
			end
		end
	]]
	equal(r["then t.Type"].new, "\"a\"")
	assert(r["then t"].new:find("[\"x\"]", 1, true), r["then t"].new)
	assert(not r["then t"].new:find("[\"y\"]", 1, true), r["then t"].new)
end)

test("type(x) narrows x to the values of that lua type", function()
	local r = refine[[
		local function f(x: string | number | nil)
			if type(x) == "number" then
			end
		end
	]]
	equal(r["then x"].new, "number")
end)

test("after an if whose branch returns, what holds is what the condition says when it is false", function()
	local r = refine[[
		local function f(x: string | nil)
			if not x then return end
		end
	]]
	equal(r["after x"].new, "string")
end)

test("a variable that a branch that does not return assigns is not compared after the if", function()
	local r = refine[[
		local function f(x: string | nil, c: boolean)
			if not x then return end
			if c then x = "y" else return end
		end
	]]
	equal(r["after x"].new, "string")
end)

test("a condition with a call in it is not modeled", function()
	local _, shadow = refine[[
		local function g() return true end
		local function f(x: string | nil)
			if g() then
			end
		end
	]]
	equal(shadow.counts.modeled["then"], nil)
end)
