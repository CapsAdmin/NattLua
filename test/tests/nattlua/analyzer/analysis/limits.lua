test("assigning a field many times in a row is not too many mutations", function()
	local lines = {"local t = {x = 0}"}

	for i = 1, 150 do
		table.insert(lines, "t.x = t.x + 1")
	end

	table.insert(lines, "local v = t.x")
	equal(#diagnose(table.concat(lines, "\n")), 0)
end)

test("assigning a variable many times in a row is not too many mutations", function()
	local lines = {"local x = 0"}

	for i = 1, 150 do
		table.insert(lines, "x = x + 1")
	end

	table.insert(lines, "local v = x")
	equal(#diagnose(table.concat(lines, "\n")), 0)
end)

test("a method with a typed self and a return type is not analyzed for every call", function()
	local function call_limit_warnings(method)
		local lines = {
			"local META = {}",
			"META.__index = META",
			"type META.@SelfArgument = {v = number, @MetaTable = META}",
			"function META:Get()" .. method.signature .. " return self.v end",
			"local obj = setmetatable({v = 1}, META)",
		}

		for i = 1, 60 do
			table.insert(lines, "obj:Get()")
		end

		local count = 0

		for _, d in ipairs(diagnose(table.concat(lines, "\n"))) do
			if d.msg:find("analyzed 50 times", nil, true) then count = count + 1 end
		end

		return count
	end

	equal(call_limit_warnings({signature = ": number"}), 0)
	-- without it the result can be more precise for the object it is called on, so it is
	assert(call_limit_warnings({signature = ""}) > 0)
end)

test("a function that takes nothing and has a return type is not analyzed for every call", function()
	local function call_limit_warnings(signature)
		local lines = {"local function get()" .. signature .. " return 1 end"}

		for i = 1, 60 do
			table.insert(lines, "get()")
		end

		local count = 0

		for _, d in ipairs(diagnose(table.concat(lines, "\n"))) do
			if d.msg:find("analyzed 50 times", nil, true) then count = count + 1 end
		end

		return count
	end

	equal(call_limit_warnings(": number"), 0)
	assert(call_limit_warnings("") > 0)
end)

test("checking a field a lot of times in a function does not run out of mutations", function()
	-- what a check says is only true inside of the block of it
	local code = {"local function f(t: {kind = \"a\" | \"b\"})"}

	for i = 1, 150 do
		table.insert(code, "if t.kind == \"a\" then local x = t.kind end")
	end

	table.insert(code, "end")
	table.insert(code, "f({kind = \"a\"})")
	local diagnostics = diagnose(table.concat(code, "\n"))
	equal(#diagnostics, 0)
end)
