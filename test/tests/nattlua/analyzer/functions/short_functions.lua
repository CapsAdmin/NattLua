local function errors_of(code)
	local out = {}

	for _, d in ipairs(diagnose(code)) do
		if d.severity == "error" then table.insert(out, d) end
	end

	return out
end

test("a short function can have one, several or no parameters, a block as its body, or a parameter without bars", function()
	local diagnostics = errors_of[=[
		local f = |a| -> a + 1
		attest.equal(f(1), 2)

		local g = || -> 5
		attest.equal(g(), 5)

		local h = |a, b| -> do
			return a + b
		end
		attest.equal(h(1, 2), 3)

		local i = x -> x * 2
		attest.equal(i(4), 8)
	]=]
	equal(#diagnostics, 0)
end)

test("what a short function returns is checked against the type it is assigned to", function()
	local diagnostics = errors_of[=[
		local f = |a| -> a + 1
		local y: string = f(1)
	]=]
	equal(#diagnostics, 1)
	equal(diagnostics[1].text, "f(1)")
end)

test("a short function that is not called is analyzed too", function()
	local diagnostics = errors_of[=[
		local f = || -> do
			local x: number = "a"
		end
	]=]
	equal(#diagnostics, 1)
	equal(diagnostics[1].text, "\"a\"")
end)

test("a short function can be given as an argument", function()
	local diagnostics = diagnose[=[
		local function apply(f: function=(number)>(number), n: number)
			return f(n)
		end

		attest.equal(apply(|a| -> a + 1, 1), _ as number)

		local function apply2(f: function=(number)>(number), n: number)
			return f(n)
		end

		attest.equal(apply2(x -> x * 2, 2), _ as number)
	]=]
	equal(#diagnostics, 0)
end)
