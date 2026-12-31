test("a large type in a message is cut off", function()
	local keys = {}

	for i = 1, 200 do
		table.insert(keys, "key" .. i .. " = " .. i)
	end

	local d = diagnose_one("local x: number = {" .. table.concat(keys, ", ") .. "}")
	equal(d.msg:find(phrased(" ... {mismatch} number"), nil, true) ~= nil, true)
	equal(#d.msg < 400, true)
end)

test("an error in a function that is not called says so", function()
	local _, compiler = diagnose[[
		local function f(x: number)
			local a: string = x
		end
	]]
	assert(compiler.errors[1]:find("in a function that is not called", nil, true), compiler.errors[1])
end)

test("a table that does not fit a union says what differs from the member it nearly was", function()
	local d = diagnose_one[[
		local type A = {kind = "a", x = number}
		local type B = {kind = "b", y = string, z = number}
		local function f(v: A | B) end
		f({kind = "b", y = 1, z = 2})
	]]
	local msg = d.msg:gsub("%s+", " ")
	equal(msg:find("field \"y\"", 1, true) ~= nil, true)
	equal(msg:find("field \"x\"", 1, true), nil)
	equal(msg:find("field \"kind\"", 1, true), nil)
end)
