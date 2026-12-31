local nl = require("nattlua")

test("a name that is built from strings knows where each of the strings is written", function()
	-- a name that is built from strings knows where each of the strings is written, which is what is renamed when the
	-- name is. The key of a table is the string it was made with
	local code = [[
local function build(name)
	local t = {}
	t[name] = 1
	t["Get" .. name] = 2
	t["Is" .. "Fixed"] = 3
	t[name .. 1] = 4
	return t
end
return build("Origin")
]]
	local compiler = nl.Compiler(code, "provenance")
	assert(compiler:Analyze())
	local result = compiler.AnalyzedResult:GetFirstValue()
	local keys = {}

	for _, keyval in ipairs(result:GetData()) do
		keys[keyval.key:GetData()] = keyval.key.Provenance
	end

	local function position_of(text, nth)
		local at = 0

		for _ = 1, nth or 1 do
			at = code:find(text, at + 1, true)
		end

		return at
	end

	local function describe(provenance)
		if provenance.is_token then
			return "token " .. provenance:GetStringValue() .. " " .. provenance.start
		end

		local out = {}

		for _, part in ipairs(provenance) do
			out[#out + 1] = type(part) == "string" and ("text " .. part) or ("token " .. part:GetStringValue() .. " " .. part.start)
		end

		return table.concat(out, ", ")
	end

	-- the string that was written is the token, where the call is
	equal("token Origin " .. position_of("\"Origin\""), describe(keys["Origin"]))
	-- the strings that it is made of are the ones that were written, in the order of the text
	equal("token Get " .. position_of("\"Get\"") .. ", token Origin " .. position_of("\"Origin\""), describe(keys["GetOrigin"]))
	equal("token Is " .. position_of("\"Is\"") .. ", token Fixed " .. position_of("\"Fixed\""), describe(keys["IsFixed"]))
	-- a number is text and not where something is written
	equal("token Origin " .. position_of("\"Origin\"") .. ", text 1", describe(keys["Origin1"]))
end)
