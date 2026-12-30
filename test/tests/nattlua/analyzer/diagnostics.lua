-- what is reported, and which source code is highlighted by it, should be easy to understand
local function only(code)
	local diagnostics = diagnose(code)
	equal(#diagnostics, 1, 2)
	return diagnostics[1]
end

test("undefined global", function()
	local d = only[[local y = UNKNOWN_GLOBAL]]
	equal(d.msg, phrased("global \"UNKNOWN_GLOBAL\" {not_defined}"))
	equal(d.text, "UNKNOWN_GLOBAL")
	equal(d.line, 1)
	equal(d.column, 11)
end)

test("undefined type in a function argument is reported once", function()
	-- the function body is analyzed again later, which should not report it a second time
	local d = only[[local function f(a: TNope) end]]
	equal(d.msg, phrased("type \"TNope\" {not_defined}"))
	equal(d.text, "TNope")
	equal(d.column, 21)
end)

test("undefined type does not cause more errors where it is used", function()
	local d = only[[local a: UNKNOWN = true]]
	equal(d.msg, phrased("type \"UNKNOWN\" {not_defined}"))
	equal(d.text, "UNKNOWN")
end)

test("undefined type function", function()
	local d = only[[local x = 1 as UNDEFINED<|1|>]]
	equal(d.msg, phrased("type \"UNDEFINED\" {not_defined}"))
	equal(d.text, "UNDEFINED")
end)

test("missing key does not list every key that was tried", function()
	local d = only[[
		local tbl: {foo = true} = {foo = true}
		local a = tbl.bar
	]]
	equal(d.msg, phrased("{ [\"foo\"] = true } {no_key} \"bar\""))
	equal(d.text, "tbl.bar")
	equal(d.line, 2)

	-- the more keys the table has the less a list of them is worth
	local d = only[[
		local tbl: {a = 1, b = 2, c = 3, d = 4, e = 5, f = 6} = {a = 1, b = 2, c = 3, d = 4, e = 5, f = 6}
		local x = tbl.missing
	]]
	equal(d.msg:find(phrased("{because}"), nil, true), nil)
	equal(d.text, "tbl.missing")
end)

test("missing key in an empty table", function()
	local d = only[[
		local t = {}
		local x: {} = t
		x.foo = 1
	]]
	equal(d.msg, phrased("{ } {no_key} \"foo\" {because} the table is empty"))
	equal(d.text, "x.foo")
end)

test("key that does not fit the key type of a table", function()
	local d = only[[
		local tbl: {[number] = string | nil} = {}
		tbl.foo = "bar"
	]]
	equal(d.msg:find(phrased("\"foo\" {mismatch} number"), nil, true) ~= nil, true)
end)

test("table that is assigned a key the contract does not allow", function()
	local d = only[[
		local type Foo = {a = number}
		local x: Foo = {a = 1, c = 2}
	]]
	equal(d.msg, phrased("{the_key} \"c\" {key_not_allowed} { [\"a\"] = number }"))
	equal(d.text, "{a = 1, c = 2}")
	equal(d.line, 2)

	local d = only[[local a: {[1 .. inf] = any} = {[-1234] = 1}]]
	equal(d.msg, phrased("{the_key} -1234 {key_not_allowed} { [1..inf] = any }"))
	equal(d.text, "{[-1234] = 1}")
end)

test("table that is assigned to a list type", function()
	local d = only[[local a: {[number] = any} = {foo = 1}]]
	equal(
		d.msg,
		phrased("{ [\"foo\"] = 1 } {mismatch} { [number] = any } {because} {the_key} \"foo\" {key_not_allowed} { [number] = any }")
	)
	equal(d.text, "{foo = 1}")
end)

test("table that is missing a key of the contract", function()
	local d = only[[
		local type Foo = {a = number, b = number}
		local x: Foo = {a = 1}
	]]
	equal(d.text, "{a = 1}")
	equal(d.msg:find(phrased("{mismatch}"), nil, true) ~= nil, true)
	equal(d.msg:find(phrased("{because} { [\"a\"] = number } {no_key} \"b\""), nil, true) ~= nil, true)
end)

test("empty table that is missing a key of the contract says why", function()
	local d = only[[
		local type Foo = {a = number | nil, b = number}
		local x: Foo = {}
	]]
	equal(d.text, "{}")
	equal(d.msg:find(phrased("{because} { } {no_key} \"b\""), nil, true) ~= nil, true)
end)

test("value that does not fit its declared type is the one highlighted", function()
	local d = only[[local y: number = "a"]]
	equal(d.msg, phrased("string {mismatch} number"))
	equal(d.text, "\"a\"")
	equal(d.column, 19)

	-- when the values are not one to one it falls back to the declaration
	local d = only[[
		local function f() return 1, 2 end
		local a, b: string = f()
	]]
	equal(d.text, "b: string")
end)

test("a large type in a message is cut off", function()
	local keys = {}

	for i = 1, 200 do
		table.insert(keys, "key" .. i .. " = " .. i)
	end

	local d = only("local x: number = {" .. table.concat(keys, ", ") .. "}")
	equal(d.msg:find(phrased(" ... {mismatch} number"), nil, true) ~= nil, true)
	equal(#d.msg < 400, true)
end)

test("a condition that was cast is not reported as constant", function()
	-- if false--[[# as true]] then is how typed code makes the analyzer see a branch
	equal(#diagnose[==[if true--[[# as false]] then local a = 1 end]==], 0)
	equal(#diagnose[==[if false as true then local a = 1 else local b = 1 end]==], 0)
	equal(#diagnose[==[local x = _ as boolean
	if x as true then local a = 1 end]==], 0)
	equal(#diagnose[==[while true as false do end]==], 0)
	-- but a condition that is constant on its own still is
	local d = only[==[if true then local a = 1 end]==]
	equal(d.msg, "if condition is always true")
end)

test("argument that does not fit is the one highlighted", function()
	local d = only[[
		local function f(a: number, b: string) end
		f(1, 2)
	]]
	equal(d.msg, phrased("{argument 2} 2 {mismatch} string"))
	equal(d.text, "2")
	equal(d.line, 2)
	equal(d.column, 8)

	-- the object of a method call is the first argument
	local d = only[[
		local t = {}
		function t:m(x: number) end
		t:m("a")
	]]
	equal(d.text, "\"a\"")

	-- a function that is called through its type
	local d = only[[
		local x: function=(number)>(nil) = function(a: number) end
		x("a")
	]]
	equal(d.text, "\"a\"")

	-- the arguments of a function that is defined by the analyzer
	local d = only[[local y = string.rep(1, 2)]]
	equal(d.msg, phrased("{argument 1} 1 {mismatch} string"))
	equal(d.text, "1")

	-- the values of the last expression are the remaining arguments
	local d = only[[
		local function f(...: ...number) end
		f(1, 2, "3")
	]]
	equal(d.text, "\"3\"")
end)

test("a variadic argument fits a parameter that can be nil", function()
	equal(#diagnose[[
		local function f(a: number, b: number | nil) end
		local function g(...: ...number)
			f(1, ...)
		end
	]], 0)

	local d = only[[
		local function f(a: number, b: string) end
		local function g(...: ...number)
			f(1, ...)
		end
	]]
	-- g is analyzed when nothing else called it, which is a deferred call
	equal(d.msg:find(phrased("{argument 2} number {mismatch} string"), nil, true) ~= nil, true)
	equal(d.text, "...")
end)

test("the warning for a function that was called many times says which function", function()
	local diagnostics = diagnose[[
		local function f(x) return x end
		for i = 1, 100 do f(i) end
	]]
	local found

	for _, d in ipairs(diagnostics) do
		if d.msg:find("analyzed 50 times", nil, true) then found = d end
	end

	assert(found, "no warning")
	equal(found.severity, "warning")
	equal(found.text, "f(i)")
	-- where the function is, which is the code of the test here
	equal(found.msg:find("function at .-:%d+ analyzed 50 times") ~= nil, true)
end)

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

test("what is assigned in a loop is not dropped for the assignment after it", function()
	local diagnostics = diagnose[[
		local t = {x = 0}
		for i = 1, _ as number do
			t.x = 1
			t.x = 2
		end
		attest.equal(t.x, _ as number)
	]]
	equal(#diagnostics, 0)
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

test("a condition is only constant if it is for everything the code is analyzed with", function()
	local diagnostics = diagnose[[
		local function check(x)
			if x == 1 then return "one" end

			return "other"
		end

		check(2)
		check(_ as number)
	]]
	local constant = {}

	for _, d in ipairs(diagnostics) do
		if d.msg:find("if condition is always", nil, true) then table.insert(constant, d.msg) end
	end

	equal(#constant, 0)
end)

test("a table with a contract of any is not reported as mutated by a call that is any", function()
	-- the contract is any so there is nothing that a call can do to the table that breaks it
	local diagnostics = diagnose[[
		local function f(g: any)
			local l: any = {x = 1}
			g(l)
		end
	]]
	equal(#diagnostics, 0)
end)

test("a table with a contract that is not any is reported as mutated by a call that is any", function()
	local d = only[[
		local function f(g: any)
			local l: {x = number} = {x = 1}
			g(l)
		end

		f(_ as any)
	]]
	equal(d.msg, "cannot mutate argument { [\"x\"] = number } with contract { [\"x\"] = number }")
	equal(d.text, "g(l)")
end)

test("calling a method that does not exist reports only that it does not exist", function()
	local d = only[[
		local type META = {}
		type META.__index = META
		type META.@Contract = META
		local type Obj = setmetatable<|{x = number}, META|>
		local o: Obj = {x = 1}
		o:Missing()
	]]
	equal(d.msg, "{ [\"x\"] = number } has no key \"Missing\"")
end)

test("a loop that is always true and can only end by a return that is not certain is not reported", function()
	local diagnostics = diagnose[[
		local function f(x: boolean, y: string)
			local s = y

			while true do
				s = s .. "a"

				if x then return s end
			end
		end

		local a = f(true, "")
	]]
	equal(#diagnostics, 0)
	local diagnostics = diagnose[[
		local function f(x: boolean, y: string)
			local s = y

			repeat
				s = s .. "a"

				if x then return s end
			until false
		end

		local a = f(true, "")
	]]
	equal(#diagnostics, 0)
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

test("a loop over something that is not known goes from where it starts", function()
	local diagnostics = diagnose[[
		local function f(x: any)
			for i = 1, #x do
				if i > 1 then print(i) end
			end
		end
	]]
	equal(#diagnostics, 0)
end)

test("the step of a loop that is not known is not reported", function()
	local diagnostics = diagnose[[
		local function f(step: any)
			for i = 1, 10, step do end
		end
	]]
	equal(#diagnostics, 0)
end)

test("the step of a loop that is not a number is reported at the step", function()
	local d = only[[
		for i = 1, 10, "a" do end
	]]
	equal(d.msg, "'for' step must be a number, got \"a\"")
	equal(d.text, "\"a\"")
end)

test("the limit of a loop that is not a number is reported at the limit", function()
	local d = only[[
		for i = 1, "x" do end
	]]
	equal(d.msg, "'for' limit must be a number, got \"x\"")
	equal(d.text, "\"x\"")
end)

test("the start of a loop that is not a number is reported at the start", function()
	local d = only[[
		for i = "x", 10 do end
	]]
	equal(d.msg, "'for' initial value must be a number, got \"x\"")
	equal(d.text, "\"x\"")
end)

test("a loop with a limit that is not a number still has a variable that is a number", function()
	local d = only[[
		for i = 1, "x" do
			local n: number = i
		end
	]]
	equal(d.msg, "'for' limit must be a number, got \"x\"")
end)

test("the limit of a loop that can be nil is reported", function()
	local d = only[[
		local function f(n: number | nil)
			for i = 1, n do end
		end
	]]
	equal(d.msg, "'for' limit must be a number, got nil | number")
	equal(d.text, "n")
end)

test("the limit of a loop that is more than one number is not reported", function()
	local diagnostics = diagnose[[
		local function f(a: number)
			local max = 0
			if a > 1 then max = a end
			for i = 1, max do end
		end
	]]
	equal(#diagnostics, 0)
end)

test("inserting in a list that is declared to be a list or nil is not an error of the analyzer", function()
	local diagnostics = diagnose[[
		local t: List<|number|> | nil = {}
		table.insert(t, 1)
	]]
	equal(#diagnostics, 0)
end)

test("select with an index that is not known is not an error", function()
	local diagnostics = diagnose[[
		local function f(n: number, ...: ...any)
			return select(n, ...)
		end
	]]
	equal(#diagnostics, 0)
end)

test("select with the index zero", function()
	local d = only[[local x = select(0, 1, 2)]]
	equal(d.msg, "bad argument #1 to 'select' (index out of range)")
	equal(d.text, "select(0, 1, 2)")
end)

test("indexing a nil says what is indexed and with what", function()
	local d = only[[
		local a = nil
		local b = a.x
	]]
	equal(d.msg, phrased("{cannot_index} nil with \"x\""))
	equal(d.text, "a.x")
end)

test("assigning to a field of a nil says what is indexed and with what", function()
	local d = only[[
		local a = {}
		a.b.c = 1
	]]
	equal(d.msg, phrased("{cannot_index} nil with \"c\""))
	equal(d.text, "a.b.c")
end)

test("calling something that is not a function says what it is", function()
	local d = only[[
		local f = 1
		f()
	]]
	equal(d.msg, phrased("1 {cannot_be_called}"))
	equal(d.text, "f()")

	local d = only[[
		local f = nil
		f()
	]]
	equal(d.msg, phrased("nil {cannot_be_called}"))
end)

test("a method that a string does not have is a key that is missing", function()
	local d = only[[
		local s = "x"
		s:nope()
	]]
	equal(d.msg, phrased("\"x\" {no_key} \"nope\""))
	equal(d.text, "s:nope")
end)

test("the number of an argument and of a return is written next to the # and the reason follows", function()
	local d = only[[
		local function f(a: number, b: string) return a end
		f(1, 2)
	]]
	equal(d.msg, phrased("{argument 2} 2 {mismatch} string"))

	local d = only[[
		local function f(): number return "x" end
	]]
	equal(d.msg, phrased("{return 1} \"x\" {mismatch} number"))
end)

test("a returned value that does not fit is the one highlighted", function()
	local d = only[[local function f(): number return "x" end]]
	equal(d.msg, phrased("{return 1} \"x\" {mismatch} number"))
	equal(d.text, "\"x\"")

	local d = only[[local function f(): number, string return 1, 2 end]]
	equal(d.msg, phrased("{return 2} 2 {mismatch} string"))
	equal(d.text, "2")

	local d = only[[
		local function g() return 1, 2 end
		local function f(): number, string return g() end
	]]
	equal(d.text, "g()")
end)

test("a function that does not return what it should highlights what it should return", function()
	local d = only[[local function f(): number end]]
	equal(d.msg, phrased("{return 1} nil {mismatch} number"))
	equal(d.text, "number")

	local d = only[[local function f(): number return end]]
	equal(d.text, "return")
end)

test("looping over something that cannot be called is reported once at what is looped over", function()
	local d = only[[for k, v in 1 do end]]
	equal(d.msg, phrased("1 {cannot_be_called}"))
	equal(d.text, "1")
end)

test("the body of a loop over something that cannot be called is still analyzed", function()
	local diagnostics = diagnose[[
		for k, v in 1 do
			local x: number = "a"
		end
	]]
	equal(#diagnostics, 2)
end)

test("what is after a loop is analyzed when the loop calls a function that always throws in a branch", function()
	local d = only[=[
		local function fatal(msg: string)--[[#: nil]]
			error(msg)
		end

		local function f(t: List<|{kind = string}|>)
			for _, x in ipairs(t) do
				if x.kind == "a" then
				else
					fatal("unknown kind")
				end
			end

			local bad: number = "a"
		end
	]=]
	equal(d.msg, phrased("string {mismatch} number"))
	equal(d.text, "\"a\"")
end)

test("a function in a function in a function that is never called is analyzed", function()
	local d = only[=[
		local function outer(x: number)
			local function inner(y: number)
				local function innermost(z: number)
					local bad: number = "a"
				end
			end
		end
	]=]
	equal(d.msg, phrased("string {mismatch} number"))
	equal(d.text, "\"a\"")
end)

test("every function that is found while the functions that were never called are analyzed is analyzed", function()
	-- a function that is found by a function that is found is analyzed after the one that found it
	local diagnostics = diagnose[=[
		local function a()
			local function b()
				local function c()
					local function d()
						local x: number = "1"
					end
					local y: number = "2"
				end
				local z: number = "3"
			end
		end
	]=]
	equal(#diagnostics, 3)
end)

test("a function that ends with a loop that never ends does not return nothing", function()
	local diagnostics = diagnose[=[
		local function f(x: number): string
			while true do
				if x > 0.5 then return "a" end
			end
		end
	]=]
	equal(#diagnostics, 0)

	local diagnostics = diagnose[=[
		local function f(x: number): string
			repeat
				if x > 0.5 then return "a" end
			until false
		end
	]=]
	equal(#diagnostics, 0)
end)

test("a function that ends with a loop that can end returns nothing when it does", function()
	local d = only[=[
		local function f(x: number): string
			while true do
				if x > 0.5 then break end
			end
		end
	]=]
	equal(d.msg, phrased("{return 1} nil {mismatch} string"))
	equal(d.text, "string")

	local d = only[=[
		local function f(x: number): string
			for i = 1, 10 do
				if x > 0.5 then return "a" end
			end
		end
	]=]
	equal(d.msg, phrased("{return 1} nil {mismatch} string"))

	local d = only[=[
		local function f(x: number): string
			repeat
				if x > 0.5 then break end
			until false
		end
	]=]
	equal(d.msg, phrased("{return 1} nil {mismatch} string"))
end)

test("a value that is only assigned in the else of an if in a loop is not the only value after the loop", function()
	local diagnostics = diagnose[=[
		local function f(items: List<|number|>, c: boolean)
			local ignored = false as boolean

			for _, item in ipairs(items) do
				if c then
					print(item)
				else
					ignored = true
				end
			end

			if not ignored then return 1 end
		end
	]=]
	equal(#diagnostics, 0)
end)

test("a value that is assigned in the then and in the else of an if in a loop is the value after the loop", function()
	local d = only[=[
		local function f(items: List<|number|>, c: boolean)
			local x = 0

			for _, item in ipairs(items) do
				if c then
					x = 1
				else
					x = 2
				end
			end

			local y: 0 = x
		end
	]=]
	equal(d.text, "x")
end)

test("comparing with something that can be nil does not change what the other side is", function()
	local diagnostics = diagnose[=[
		local function use(s: string) end

		local function f(a: string, b: string | nil)
			if b ~= a then use(a) end
			if a ~= b then use(a) end
			if b == a then use(a) else use(a) end
		end
	]=]
	equal(#diagnostics, 0)
end)

test("comparing two unions narrows each to the ones that can be equal", function()
	local diagnostics = diagnose[=[
		local function f(a: 1 | 2 | 3, b: 2 | 3 | 4)
			if a == b then
				attest.equal(a, _ as 2 | 3)
				attest.equal(b, _ as 2 | 3)
			end
		end
	]=]
	equal(#diagnostics, 0)
end)

-- a function that is not told what it takes warns about it, which is not what the tests of short
-- functions are about
local function errors_of(code)
	local out = {}

	for _, d in ipairs(diagnose(code)) do
		if d.severity == "error" then table.insert(out, d) end
	end

	return out
end

test("short functions are analyzed", function()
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

test("a short function is a function that its body is checked in", function()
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

test("what a short function is not told it takes is warned about at the name of it", function()
	local d = only[=[
		local f = x -> x
		f(1)
	]=]
	equal(d.msg, "argument is untyped")
	equal(d.text, "x")
	equal(d.column, 13)
end)

test("an untyped parameter of a function with typed ones is warned about, except _", function()
	local d = only[=[
		local function f(_, a: number, b)
			return a
		end
		f(1, 2, 3)
	]=]
	equal(d.msg, "argument is untyped")
	equal(d.text, "b")
end)

test("untyped parameters are not warned about when warn_untyped_arguments is false", function()
	local diagnostics = diagnose([=[
		local function f(a, b)
			return a
		end
		f(1, 2)
	]=], {analyzer = {warn_untyped_arguments = false}})
	equal(#diagnostics, 0)
end)

test("a callback is what the parameter says it is in every call and not only in the first", function()
	for _, parameter in ipairs({
		"function=(number)>(string)",
		"nil | function=(number)>(string)",
		"(function=(number)>(string)) | (function=(string)>(string))",
	}) do
		local f = "local function f(cb: " .. parameter .. ") end\n"
		equal(#diagnose(f .. "f(function(n) return 'x' end)\nf(function(n) return 'y' end)"), 0)
		local d = only(f .. "f(function(n) return 'x' end)\nf(function(n) return 1 end)")
		equal(d.msg, "return #1: 1 does not match string")
		equal(d.text, "1")
	end

	analyze([[
		local function f(cb: nil | function=(number)>(string)) end
		f(function(n) return "x" end)
		f(function(n) attest.equal(n, _ as number) return "y" end)
		f(nil)
		f()
	]])
end)

test("what is wrong with the value of a ref parameter names the argument once", function()
	equal(
		only([=[
		local function f(x: ref number) end
		f("a")
	]=]).msg,
		"argument #1: \"a\" does not match number"
	)
end)

test("a callback that gets its parameter types from where it is passed is not warned about", function()
	local diagnostics = diagnose[=[
		local function apply(f: function=(number)>(number), n: number)
			return f(n)
		end
		apply(function(x) return x + 1 end, 1)
	]=]
	equal(#diagnostics, 0)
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

test("a function that can fall through a branch with a loop that never ends returns nothing", function()
	local function has(diagnostics, msg)
		for _, d in ipairs(diagnostics) do
			if d.msg == msg then return true end
		end

		return false
	end

	-- the return in the loop is always reached when x is more than 1, but x can be less
	local diagnostics = diagnose[=[
		local function f(x: number): string
			if x > 1 then
				while true do
					if x > 0.5 then return "a" end
				end
			end
		end
	]=]
	equal(has(diagnostics, phrased("{return 1} nil {mismatch} string")), true)

	local diagnostics = diagnose[=[
		local function f(x: number): string
			if x > 1 then
				repeat
					if x > 0.5 then return "a" end
				until false
			end
		end
	]=]
	equal(has(diagnostics, phrased("{return 1} nil {mismatch} string")), true)

	-- the same when it is not known that the return is reached
	local d = only[=[
		local function f(x: number): string
			if x > 1 then
				while true do
					if math.random() > 0.5 then return "a" end
				end
			end
		end
	]=]
	equal(d.msg, phrased("{return 1} nil {mismatch} string"))

	-- when everything leaves the function there is nothing to fall through
	local diagnostics = diagnose[=[
		local function f(x: number): string
			if x > 1 then
				while true do
					if math.random() > 0.5 then return "a" end
				end
			else
				return "b"
			end
		end
	]=]
	equal(#diagnostics, 0)
end)

test("a return that is always reached in a branch does not make the function always return", function()
	local function has(diagnostics, msg)
		for _, d in ipairs(diagnostics) do
			if d.msg == msg then return true end
		end

		return false
	end

	-- the return is always reached if x is more than 1, but x can be less
	local diagnostics = diagnose[=[
		local function f(x: number): string
			if x > 1 then
				if x > 0.5 then return "a" end
			end
		end
	]=]
	equal(has(diagnostics, phrased("{return 1} nil {mismatch} string")), true)

	local diagnostics = diagnose[=[
		local function f(x: number): string
			if x > 1 then
				while true do
					return "a"
				end
			end
		end
	]=]
	equal(has(diagnostics, phrased("{return 1} nil {mismatch} string")), true)

	local diagnostics = diagnose[=[
		local function f(x: number): string
			if x > 1 then
				for i = 1, 2 do
					if x > 0.5 then return "a" end
				end
			end
		end
	]=]
	equal(has(diagnostics, phrased("{return 1} nil {mismatch} string")), true)

	-- when every way leaves the function there is nothing to fall through
	local diagnostics = diagnose[=[
		local function f(x: number): string
			if x > 1 then
				if x > 0.5 then return "a" end
			else
				return "b"
			end
		end
	]=]
	equal(#diagnostics, 1)
	equal(diagnostics[1].msg, "if condition is always true")
end)

test("the code after a call to a function that has a type function in its return type is analyzed", function()
	local d = only[=[
		local type function Wrapper<|T: any|>
			return {value = T}
		end

		local function ok(value: number): Wrapper<|number|>
			return {value = value}
		end

		local r = ok(42)
		local y: string = 2
	]=]
	equal(d.text, "2")
end)

test("a function that can return and throws if it does not is not a function that always throws", function()
	local d = only[=[
		local function cast(v: any)
			if v == 1 then return "a" end

			error("not a one")
		end

		local function one(v: any)
			local r = cast(v)
			return r
		end

		local y: nil = one(1)
	]=]
	equal(d.msg, phrased("\"a\" {mismatch} nil"))
	equal(d.text, "one(1)")

	-- what is after the call in a loop is still run
	local d = only[=[
		local function cast(v: any)
			if v == 1 then return "a" end

			error("not a one")
		end

		local function all(list: List<|any|>)
			local out = {}

			for i, v in ipairs(list) do
				out[i] = cast(v)
			end

			return out
		end

		local x: nil = all({1, 2})
	]=]
	equal(d.text, "all({1, 2})")
end)

test("the special fields of a function are types", function()
	local diagnostics = diagnose[=[
		local function f() end
		local type before = f.@CallCount
		attest.equal(before, 0)
		f()
		local type after = f.@CallCount
		attest.equal(after, 1)
	]=]
	equal(#diagnostics, 0)
end)

test("a special field read at runtime is an error", function()
	local d = only[=[
		local META = {}
		type META.@SelfArgument = {a = number}
		local self_type = META.@SelfArgument
	]=]
	equal(d.msg, "the special field \"@SelfArgument\" is only known to the typesystem, read it with local type")
end)

test("values that fit none of the tuples a function returns are reported where they are returned", function()
	local d = only[=[
		local function f(x: string | nil): (true, nil) | (nil, string)
			if math.random() > 0.5 then return nil, x end
			return true
		end
		f("a")
	]=]
	equal(d.msg, phrased("(nil, nil | string) {mismatch} (nil, string) | (true, nil) {because} nil {mismatch} string"))
	equal(d.text, "nil")
end)

test("a special field of a function that is not a type does not exist", function()
	local d = only[=[
		local function f() end
		local type scope = f.@Scope
	]=]
	equal(d.msg, phrased("the special field \"@Scope\" {does_not_exist}"))
	equal(d.text, "f.@Scope")

	local d = only[=[
		local function f() end
		local type nope = f.@Nope
	]=]
	equal(d.msg, phrased("the special field \"@Nope\" {does_not_exist}"))
end)

test("what is nil is narrowed away by a check with an or and an inequality of a field", function()
	local diagnostics = diagnose[=[
		local function f(previous: {path = string | nil, data = List<|number|>} | nil, p: string)
			if not previous or previous.path ~= p then return 1 end

			local d = previous.data
		end

		local function g(previous: {path = string | nil, data = List<|number|>} | nil)
			if not previous or previous.path ~= "a" then return 1 end

			local d = previous.data
		end

		local function h(previous: {path = string | nil, data = List<|number|>} | nil, p: string)
			if not previous or previous.path == p then return 1 end

			local d = previous.data
		end
	]=]
	equal(#diagnostics, 0)
end)

test("what an early return says in a block is not said to the other branch or to the code after the block", function()
	local diagnostics = diagnose[=[
		local function f(a: boolean | nil, b: boolean)
			if b then
				if a then return 1 end

				return 2
			else
				if a then return 3 end

				return 4
			end
		end

		local function g(a: boolean | nil, b: boolean)
			if b then
				if a then return 1 end

				return 2
			end

			if a then return 3 end

			return 4
		end
	]=]
	equal(#diagnostics, 0)

	local d = only[=[
		local function f(a: 1 | nil, b: boolean)
			if b then
				if not a then return end
			end

			local c: 1 = a
		end
	]=]
	equal(d.text, "a")
end)

test("what an early return says of a field is not said outside of the block it is in", function()
	local diagnostics = diagnose[=[
		local function f(t: {x = 1 | nil}, b: boolean)
			if b then
				if t.x then return 1 end

				return 2
			else
				if t.x then return 3 end

				return 4
			end
		end
	]=]
	equal(#diagnostics, 0)

	local d = only[=[
		local function f(t: {x = 1 | nil}, b: boolean)
			if b then
				if not t.x then return end

				local c: 1 = t.x
			end

			local d: 1 = t.x
		end
	]=]
	equal(d.text, "t.x")
	equal(d.line, 8)
end)

test("what an early return says is still said to the code after it in the block it is in", function()
	local diagnostics = diagnose[=[
		local function f(a: 1 | nil)
			if not a then return end

			local c: 1 = a
		end

		local function g(a: 1 | nil, b: boolean)
			if b then
				if not a then return end

				local c: 1 = a
			end
		end
	]=]
	equal(#diagnostics, 0)
end)

test("what the branches of an if return or assign leaves one value after it", function()
	local diagnostics = diagnose[=[
		local function get(): number | nil
			return math.random() > 0.5 and 1 or nil
		end

		local function both_return(c: boolean)
			local obj = get()

			if c then
				if not obj then return 0 end
			else
				if not obj then return 1 end
			end

			return obj + 1
		end

		local function one_returns_one_assigns(c: boolean)
			local obj = get()

			if c then
				if not obj then return 0 end
			else
				if not obj then obj = 7 end
			end

			return obj + 1
		end

		local function nested_assignment(c: boolean)
			local obj = get()

			if c then
				if not obj then obj = get() end

				if not obj then return 0 end
			else
				if not obj then obj = get() end

				if not obj then return 1 end
			end

			return obj + 1
		end
	]=]
	equal(#diagnostics, 0)

	-- when only one of the branches says it is not nil, it can be
	local d = only[=[
		local function get(): number | nil
			return math.random() > 0.5 and 1 or nil
		end

		local function f(c: boolean)
			local obj = get()

			if c then
				if not obj then return 0 end
			end

			return obj + 1
		end
	]=]
	equal(d.text, "obj + 1")
end)

test("only the first error of a function body is reported when the config asks for it", function()
	local diagnostics, compiler = diagnose(
		[[
		local function f(x: number)
			local a: string = x
			local b: string = x
		end
		local c: string = 1
		local d: string = 2
	]],
		{analyzer = {first_error_per_function = true}}
	)
	equal(#diagnostics, 3)
	equal(compiler.analyzer.suppressed_error_count, 1)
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
	local d = only[[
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

test("a type that is not there is an error, a global that is not there at runtime is a warning", function()
	local function severity(code)
		return diagnose(code, nil, true)[1].severity
	end

	equal(severity[[local a: UNKNOWN = true]], "error")
	equal(severity[[local type a = UNKNOWN]], "error")
	equal(severity[[local a = UNKNOWN_GLOBAL]], "warning")
end)

-- what __tostring writes to self is not written to the type that it gives the text of
analyze[[
	local META = {}
	META.__index = META
	function META:__tostring()
		local node = self
		node.x = "written"
		return "A"
	end
	local analyzer function with_meta(tbl: Table, meta: Table)
		tbl:SetMetaTable(meta)
		return tbl
	end
	local type A = with_meta<|{x = false | string | number}, META|>
	local type B = {left = List<|A|>}
	§assert(tostring(env.typesystem.A) == "A")
	local function f(b: B, i: number)
		if b.left[i] then b.left[i].x = "s" end
	end
	f(_ as any, _ as any)
	attest.equal<|A.x, false | string | number|>
]]
-- the text of a type is what its __tostring gives, which does not make what is wrong in it and what it calls unreported
analyze(
	[[
	local META = {}
	META.__index = META
	type META.@SelfArgument = {kind = string}
	function META:GetName(): string
		return 1
	end
	function META:__tostring()
		return self:GetName()
	end
	§tostring(env.typesystem.META)
	local type T = META.@SelfArgument
	local a: T = _ as T
	§tostring(env.runtime.a)
]],
	"1 does not match string"
)
