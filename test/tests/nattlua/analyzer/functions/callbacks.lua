test("an untyped callback given to an untyped parameter is not given a signature", function()
	analyze[[
		local function call(n: number, cb)
			return cb(n)
		end

		attest.equal(call(1, function(x) return x end), _ as number)
	]]
end)

test("an untyped callback that returns a literal string fits a declared callback without a diagnostic", function()
	analyze[[
		local function test(cb: function=(string)>(string))

		end

		test(function(s)
			return ""
		end)

		§assert_diagnostic_count(analyzer)
	]]
end)

test("untyped parameters of a callback are what the declared callback takes", function()
	analyze[[
		local function foo(x: function=(number, string)>())

		end

		foo(function(x, y)
			attest.equal(x, _ as number)
			attest.equal(y, _ as string)
		end)
	]]
end)

-- TODO: looks off, only x is attested, y is not
test("a callback can declare the same parameter types as the declared callback", function()
	analyze[[
		local function foo(x: function=(number, string)>())

		end

		foo(function(x: number, y: string)
			attest.equal(x, _ as number)
		end)
	]]
end)

test("the untyped parameters of a callback are what the function type declares, in order", function()
	analyze[[
		local type F = function=(foo: number, a: string, b: boolean, c: string)>(nil)

		local function foo(a: string, b: F)

		end

		foo("hello", function(a,b,c,d)
			attest.equal(a, _ as number)
			attest.equal(b, _ as string)
			attest.equal(c, _ as boolean)
			attest.equal(d, _ as string)
		end)

		§assert_diagnostic_count(analyzer)
	]]
end)

test("the untyped parameters of a callback are typed by a tuple that is repeated without end in the function type", function()
	analyze[[
		local type F = function=(foo: number, ...: (string,)*inf)>(nil)

		local function foo(a: string, b: F)

		end

		foo("hello", function(a,b,c,d)
			attest.equal(a, _ as number)
			attest.equal(b, _ as string)
			attest.equal(c, _ as string)
			attest.equal(d, _ as string)
		end)
	]]
end)

test("the untyped parameters of a callback are typed by a typed vararg in the function type", function()
	analyze[[
		local type F = function=(foo: number, ...: ...string)>(nil)

		local function foo(a: string, b: F)

		end

		foo("hello", function(a,b,c,d)
			attest.equal(a, _ as number)
			attest.equal(b, _ as string)
			attest.equal(c, _ as string)
			attest.equal(d, _ as string)
		end)
	]]
end)

test("a function that takes any number of arguments can be given where a callback is expected", function()
	analyze[[
		local s = _ as string
		local f = load(string.gmatch(s, ".*"))
	]]
end)

test("untyped parameters of a function given for a ref type with a typed ... are the values it is called with", function()
	analyze[[
		local type F = function=(foo: number, ...: (string,)*inf)>(nil)

		local function foo(a: string, b: ref F)
			b(1, "foo", "bar")
		end

		foo("hello", function(a,b,c,d)
			attest.equal(a, 1)
			attest.equal(b, "foo")
			attest.equal(c, "bar")
			attest.equal(d, nil)
		end)
	]]
end)

test("untyped parameters of a function that is not called by its receiver are what the declared type and its ... say", function()
	analyze[[
		local type F = function=(foo: number, ...: (string,)*inf)>(nil)

		local function foo(a: string, b: ref F)
		end

		foo("hello", function(a,b,c,d)
			attest.equal(a, _ as number)
			attest.equal(b, _ as string)
			attest.equal(c, _ as string)
			attest.equal(d, _ as string)
		end)
	]]
end)

test("a function given to one that does not say when it calls it can have been called any number of times", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function direct(run: Run)
			local b = {skipped = 0}
			run(function() b.skipped = b.skipped + 1 end)
			attest.equal(b.skipped, _ as number)
		end
	]]
end)

test("a local that a given function adds to is any number after the call", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function variable(run: Run)
			local n = 0
			run(function() n = n + 1 end)
			attest.equal(n, _ as number)
		end
	]]
end)

test("a function that is given in a table can have been called any number of times", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function in_table(run: function=(o: {f = function=()>(nil)})>(nil))
			local b = {skipped = 0}
			run({f = function() b.skipped = b.skipped + 1 end})
			attest.equal(b.skipped, _ as number)
		end
	]]
end)

test("a function that is given to any can have been called any number of times", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function as_any(run: any)
			local b = {skipped = 0}
			local n = 0
			run(function() b.skipped = b.skipped + 1 n = n + 1 end)
			attest.equal(b.skipped, _ as number)
			attest.equal(n, _ as number)
		end
	]]
end)

test("a local with a declared type can be what it was or what a given function assigns to it", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function declared(run: Run)
			local s: string | nil = nil
			run(function() s = "a" end)
			attest.equal(s, _ as string | nil)
		end
	]]
end)

test("a flag that a given function sets is true or false after the call", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function flag(run: Run)
			local done = false
			run(function() done = true end)
			attest.equal(done, _ as boolean)
		end
	]]
end)

-- TODO: looks off, s is any, but it can only be nil or a string as make is declared to return a string
test("an untyped local that is nil is any after a given function assigns the result of a declared function to it", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function unknown(run: Run, make: function=()>(string))
			local s = nil
			run(function() s = make() end)
			attest.equal(s, _ as any)
		end
	]]
end)

test("what a given function changes by calling another local function can have changed any number of times", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function through_local(run: Run)
			local n = 0
			local function add() n = n + 1 end
			run(function() add() end)
			attest.equal(n, _ as number)
		end
	]]
end)

test("a local function that is given by its name can have been called any number of times", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function by_name(run: Run)
			local n = 0
			local function add() n = n + 1 end
			run(add)
			attest.equal(n, _ as number)
		end
	]]
end)

test("a given function does not change a later local with the same name as the one it uses", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function shadowed(run: Run)
			local n = 0
			local f = function() n = n + 1 end
			local n = 0
			run(f)
			attest.equal(n, 0)
		end
	]]
end)

test("a given function that has a local of the same name does not change the one outside", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function own(run: Run)
			local n = 0
			run(function() local n = 0 n = n + 1 end)
			attest.equal(n, 0)
		end
	]]
end)

test("a local is what it was or what is assigned when the function is given in a branch that might not run", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function branch(run: Run, q: boolean)
			local n = nil
			if q then run(function() n = "a" end) end
			attest.equal(n, _ as nil | string)
		end
	]]
end)

test("a given function already sees what earlier calls of it can have written", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function inside(run: function=(f: function=(x: number)>(nil))>(nil))
			local n = 0
			run(function(x) attest.equal(n, _ as number) n = n + x end)
			attest.equal(n, _ as number)
		end
	]]
end)

test("a function with a declared callback parameter can have called it any number of times, also when its body is known", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function body(f: function=()>(nil)) f() end
		local function body_declared()
			local n = 0
			body(function() n = n + 1 end)
			attest.equal(n, _ as number)
		end
	]]
end)

test("a list that a given function appends to by its length can have any length and no first value", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function list(run: Run)
			local list = {}
			run(function() list[#list + 1] = "a" end)
			attest.equal(#list, _ as number)
			attest.equal(list[1], _ as string | nil)
		end
	]]
end)

test("a list that a given function appends to with table.insert can have any length and no first value", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function inserted(run: Run)
			local list = {}
			run(function() table.insert(list, "a") end)
			attest.equal(#list, _ as number)
			attest.equal(list[1], _ as string | nil)
		end
	]]
end)

test("a first value that was narrowed to nil can be there after a given function inserts into the typed list", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function typed_list(run: Run)
			local list = {} as List<|string|>
			if list[1] then return end
			run(function() table.insert(list, "a") end)
			attest.equal(list[1], _ as string | nil)
		end
	]]
end)

test("a field with a declared type is all of that type after a given function writes to it", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function typed_field(run: Run)
			local t: {x = nil | number} = {}
			run(function() t.x = 1 end)
			attest.equal(t.x, _ as number | nil)
		end
	]]
end)

test("a parameter that was narrowed to nil is what it is declared as after a given function assigns to it", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function parameter(run: Run, x: number | nil)
			if x then return end
			run(function() x = 1 end)
			attest.equal(x, _ as number | nil)
		end
	]]
end)

test("a field of a table in a table can be changed by a given function", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function nested(run: Run)
			local t = {a = {b = false}}
			run(function() t.a.b = true end)
			attest.equal(t.a.b, _ as boolean)
		end
	]]
end)

test("a function given to an untyped parameter is called as many times as the body calls it", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function untyped(f) f() end
		local function called()
			local n = 0
			untyped(function() n = n + 1 end)
			attest.equal(n, 1)
		end
	]]
end)

test("a local and a field that can be false or a number can still be false after a given function writes a number", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function keeps_false(run: Run)
			local t = {limit = false as false | number}
			local x = false as false | number
			run(function() t.limit = 1 x = 2 end)
			attest.equal(t.limit, _ as false | number)
			attest.equal(x, _ as false | number)
		end
	]]
end)

test("a local that is one of several literals still is one of them after a given function assigns to it", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function keeps_declared_values(run: Run, make: function=()>("a" | "b"))
			local x = "a" as "a" | "b"
			run(function() x = make() end)
			attest.equal(x, _ as "a" | "b")
		end
	]]
end)

test("a typed list can have no first value after a function that inserts is given in a branch where it is not empty", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function tuple_list(run: Run)
			local list = {} as List<|string|>
			if #list > 0 then
				run(function() table.insert(list, "a") end)
			end
			attest.equal(list[1], _ as string | nil)
		end
	]]
end)

test("gsub and sort call a function any number of times when the string or list is not known, xpcall calls it once", function()
	analyze[[
		local function g(s: string, l: List<|number|>)
			local n = 0
			s:gsub("a", function(x) n = n + 1 return x end)
			attest.equal(n, _ as number)
			local k = 0
			table.sort(l, function(a, b) k = k + 1 return a < b end)
			attest.equal(k, _ as number)
			local seen = false
			xpcall(function() seen = true end, function(e) return e end)
			attest.equal(seen, true)
		end
	]]
end)

test("an untyped parameter of a callback is what the declared callback says, which stores it in a table by name", function()
	analyze[[
		local luadata = {}
		luadata.Types = {}

		function luadata.SetModifier(type: string, callback: function=(string, number)>(string))
			luadata.Types[type] = callback
		end
		luadata.SetModifier("test", function(x)
			attest.equal(x, _ as string)
			return tostring(x)
		end)
	]]
end)

test("a function that returns a string can not be given to a callback that is declared to return a number", function()
	analyze(
		[[
	    local foo = function() return "hello" end

	    local function test(cb: function=()>(number))

	    end

	    test(foo)
	]],
		"hello{any}{mismatch}{any}number"
	)
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a function with a boolean parameter can be given to a callback that takes ...any", function()
	analyze[[
		local function test2(callback: function=(...any)>(...any))

		end

		test2(function(lol: boolean)

		end)
	]]
end)

-- TODO: looks off, the wording of the message is written out instead of with a placeholder like {no_key} or {mismatch}
test("a callback is what the parameter says it is in every call and not only in the first", function()
	for _, parameter in ipairs({
		"function=(number)>(string)",
		"nil | function=(number)>(string)",
		"(function=(number)>(string)) | (function=(string)>(string))",
	}) do
		local f = "local function f(cb: " .. parameter .. ") end\n"
		equal(#diagnose(f .. "f(function(n) return 'x' end)\nf(function(n) return 'y' end)"), 0)
		local d = diagnose_one(f .. "f(function(n) return 'x' end)\nf(function(n) return 1 end)")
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
