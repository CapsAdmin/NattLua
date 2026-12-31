test("declaring a local as a type that is not defined is an error that names the type", function()
	analyze([[
		local a: UNKNOWN_GLOBAL = true
	]], 'type "UNKNOWN_GLOBAL" {not_defined}')
end)

test("calling a type function that is not defined is an error that names it", function()
	analyze([[
		unknown_type_function<|1,2,3|>
	]], 'type "unknown_type_function" {not_defined}')
end)

test("an undefined global is reported at its name", function()
	local d = diagnose_one[[local y = UNKNOWN_GLOBAL]]
	equal(d.msg, phrased("global \"UNKNOWN_GLOBAL\" {not_defined}"))
	equal(d.text, "UNKNOWN_GLOBAL")
	equal(d.line, 1)
	equal(d.column, 11)
end)

test("undefined type in a function argument is reported once", function()
	-- the function body is analyzed again later, which should not report it a second time
	local d = diagnose_one[[local function f(a: TNope) end]]
	equal(d.msg, phrased("type \"TNope\" {not_defined}"))
	equal(d.text, "TNope")
	equal(d.column, 21)
end)

test("undefined type does not cause more errors where it is used", function()
	local d = diagnose_one[[local a: UNKNOWN = true]]
	equal(d.msg, phrased("type \"UNKNOWN\" {not_defined}"))
	equal(d.text, "UNKNOWN")
end)

test("an undefined type function is reported as a type that is not defined, at its name", function()
	local d = diagnose_one[[local x = 1 as UNDEFINED<|1|>]]
	equal(d.msg, phrased("type \"UNDEFINED\" {not_defined}"))
	equal(d.text, "UNDEFINED")
end)

test("a type that is not there is an error, a global that is not there at runtime is a warning", function()
	local function severity(code)
		return diagnose(code, nil, true)[1].severity
	end

	equal(severity[[local a: UNKNOWN = true]], "error")
	equal(severity[[local type a = UNKNOWN]], "error")
	equal(severity[[local a = UNKNOWN_GLOBAL]], "warning")
end)

-- TODO: looks off, all of the code is commented out, so nothing is checked
test("a global that is not defined is an error", function()
	analyze[[
		-- this will error with not defined
		--attest.equal(TOTAL_STRANGER_COUNT, _ as number)
		--attest.equal(TOTAL_STRANGER_STRING, _ as string)
	]]
end)
