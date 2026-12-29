-- a function that is given to one that does not say when it calls it can have been called any number of times
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function direct(run: Run)
		local b = {skipped = 0}
		run(function() b.skipped = b.skipped + 1 end)
		attest.equal(b.skipped, _ as number)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function variable(run: Run)
		local n = 0
		run(function() n = n + 1 end)
		attest.equal(n, _ as number)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function in_table(run: function=(o: {f = function=()>(nil)})>(nil))
		local b = {skipped = 0}
		run({f = function() b.skipped = b.skipped + 1 end})
		attest.equal(b.skipped, _ as number)
	end
]]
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
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function not_given(run: function=()>(nil))
		local n = 0
		local f = function() n = n + 1 end
		run()
		attest.equal(n, 0)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function declared(run: Run)
		local s: string | nil = nil
		run(function() s = "a" end)
		attest.equal(s, _ as string | nil)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function flag(run: Run)
		local done = false
		run(function() done = true end)
		attest.equal(done, _ as boolean)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function unknown(run: Run, make: function=()>(string))
		local s = nil
		run(function() s = make() end)
		attest.equal(s, _ as any)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function through_local(run: Run)
		local n = 0
		local function add() n = n + 1 end
		run(function() add() end)
		attest.equal(n, _ as number)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function by_name(run: Run)
		local n = 0
		local function add() n = n + 1 end
		run(add)
		attest.equal(n, _ as number)
	end
]]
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
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function own(run: Run)
		local n = 0
		run(function() local n = 0 n = n + 1 end)
		attest.equal(n, 0)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function branch(run: Run, q: boolean)
		local n = nil
		if q then run(function() n = "a" end) end
		attest.equal(n, _ as nil | string)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function inside(run: function=(f: function=(x: number)>(nil))>(nil))
		local n = 0
		run(function(x) attest.equal(n, _ as number) n = n + x end)
		attest.equal(n, _ as number)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function body(f: function=()>(nil)) f() end
	local function body_declared()
		local n = 0
		body(function() n = n + 1 end)
		attest.equal(n, _ as number)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function list(run: Run)
		local list = {}
		run(function() list[#list + 1] = "a" end)
		attest.equal(#list, _ as number)
		attest.equal(list[1], _ as string | nil)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function inserted(run: Run)
		local list = {}
		run(function() table.insert(list, "a") end)
		attest.equal(#list, _ as number)
		attest.equal(list[1], _ as string | nil)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function typed_list(run: Run)
		local list = {} as List<|string|>
		if list[1] then return end
		run(function() table.insert(list, "a") end)
		attest.equal(list[1], _ as string | nil)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function typed_field(run: Run)
		local t: {x = nil | number} = {}
		run(function() t.x = 1 end)
		attest.equal(t.x, _ as number | nil)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function parameter(run: Run, x: number | nil)
		if x then return end
		run(function() x = 1 end)
		attest.equal(x, _ as number | nil)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function nested(run: Run)
		local t = {a = {b = false}}
		run(function() t.a.b = true end)
		attest.equal(t.a.b, _ as boolean)
	end
]]
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function untyped(f) f() end
	local function called()
		local n = 0
		untyped(function() n = n + 1 end)
		attest.equal(n, 1)
	end
]]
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
analyze[[
	local type Run = function=(f: function=()>(nil))>(nil)
	local function keeps_declared_values(run: Run, make: function=()>("a" | "b"))
		local x = "a" as "a" | "b"
		run(function() x = make() end)
		attest.equal(x, _ as "a" | "b")
	end
]]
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
-- sort and gsub do not know how many times they call it when what they are given is not known, pcall does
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
