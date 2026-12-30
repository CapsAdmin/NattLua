local variables = require("nattlua.analyzer.base.variables")
local nl = require("nattlua")

-- what the refinements say of each path where the comparison reads them, as "kind path" -> the first comparison
local function refine(code)
	local compiler = nl.Compiler(code, "refinements", {analyzer = {compare_refinements = true}})
	compiler:Lex()
	compiler:Parse()
	-- what the code reports is not what these tests are about
	compiler.OnDiagnostic = function() end
	local analyzer = require("nattlua.analyzer.analyzer").New({compare_refinements = true})
	analyzer.narrowing.all = {}
	compiler:Analyze(analyzer)
	assert(type(compiler.AnalyzedResult) ~= "string", compiler.AnalyzedResult)
	local out = {}

	for _, entry in ipairs(analyzer.narrowing.all) do
		local key = entry.kind .. " " .. entry.path
		out[key] = out[key] or entry
	end

	return out, analyzer.narrowing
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

test("a condition with a call of a function whose body is not known is not modeled", function()
	local _, narrowing = refine[[
		local function f(x: string | nil, g: function=()>(boolean))
			if g() then
			end
		end
	]]
	equal(narrowing.counts.modeled["then"], nil)
end)

-- the code is analyzed with what the refinements say applied, and is to report nothing
local function applied(code)
	local compiler = nl.Compiler(code, "refinements")
	local analyzer = require("nattlua.analyzer.analyzer").New({apply_refinements = true})
	-- an error is what Analyze fails with in tests
	_G.TEST = true
	local ok, err = compiler:Analyze(analyzer)
	_G.TEST = false

	if not ok then error(err, 2) end
end

test("applied, a comparison with a constant narrows to the constant", function()
	applied[[
		local function f(s: false | string)
			if s == "x" then
				attest.equal(s, _ as "x")
			end
		end
	]]
end)

test("applied, after a branch of x ~= y returns x is y", function()
	applied[[
		local x = _ as 1 | 2 | 3
		if x == 1 then return end
		attest.equal(x, _ as 2 | 3)
		if x ~= 3 then return end
		attest.equal(x, _ as 3)
	]]
end)

test("applied, what one part of an or says does not hold in the branch", function()
	applied[[
		local function f(a: "x" | "y", c: boolean)
			if a == "x" or c then
				attest.equal(a, _ as "x" | "y")
			end
		end
	]]
end)

test("applied, a constant in a condition says the other part is what is true", function()
	applied[[
		local a = _ as 1 | nil
		if a or true and a or false then
			attest.equal(a, _ as 1)
		end
	]]
end)

test("applied, type(x) narrows any to that type", function()
	applied[[
		local function f(x: any)
			if type(x) == "boolean" then
				attest.equal(x, _ as boolean)
			end
		end
	]]
end)

test("a value that has no fields is not what a field of it is compared with", function()
	local r = refine[[
		local function f(x: nil | {k = "a" | "b"})
			if x.k == "a" then
			end
		end
	]]
	assert(not r["then x"].new:find("nil", 1, true), r["then x"].new)
end)

test("applied, a method of a table found in the __index of its metatable is a field it has", function()
	applied[[
		local META = {}
		META.__index = META

		function META:Foo()
			return 1
		end

		local type T = {@MetaTable = META, x = number}

		local function f(o: T)
			if o.Foo then attest.equal(o.x, _ as number) end
		end
	]]
end)

test("a comparison with < > <= >= narrows numbers and ranges", function()
	local r = refine[[
		local function f(x: number, y: 1 | 2 | 3)
			if x > 0 then
			end
			if 2 < y then
			end
		end
	]]
	equal(r["then x"].new, "0<..inf")
	equal(r["then y"].new, "3")
end)

test("applied, a constant is or is not what a comparison with < says", function()
	applied[[
		local t = {1, 2, 3}
		for i = 1, #t do
			if i > 1 then
				attest.equal(t[i], i)
			end
		end
	]]
end)

test("a comparison with what the analysis gave of a call narrows like one with the constant it is", function()
	applied[[
		local function get() return "b" end
		local function f(k: "a" | "b" | "c", l: "a" | "b")
			if k == get() then
				attest.equal(k, _ as "b")
			end
			if k == l then
				attest.equal(k, _ as "a" | "b")
			end
		end
	]]
end)

test("applied, a call of a function that returns a condition says what the condition says of what it is given", function()
	applied[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {Data = string | false}

		function META:IsLiteral()
			return self.Data ~= false
		end

		local function is_string(x: any)
			return type(x) == "string"
		end

		local function f(s: META.@SelfArgument, v: string | number)
			if s:IsLiteral() then
				attest.equal(s.Data, _ as string)
			else
				attest.equal(s.Data, false)
			end

			if is_string(v) then
				attest.equal(v, _ as string)
			else
				attest.equal(v, _ as number)
			end
		end
	]]
end)

test("applied, what is not false is any without false, which is not the same as false | any", function()
	applied[[
		local function f(x: false | any)
			if not x then return end

			attest.equal(x, _ as any)
		end
	]]
end)

test("applied, t[k] is a path when the analysis gives k one value", function()
	applied[[
		local t = {} as {[1] = string | nil, [2] = number | nil}
		local k = 1

		if t[k] then
			attest.equal(t[k], _ as string)
		end

	]]
end)

test("the right side of an and is refined by the left side being true, of an or by it being false", function()
	local r = refine[[
		local function f(s: false | string, x: nil | {foo = number})
			local a = s == "a" and s
			local b = not x or x.foo
		end
	]]
	equal(r["and s"].new, "\"a\"")
	assert(r["or x"].new:find("foo", 1, true) and not r["or x"].new:find("nil", 1, true), r["or x"].new)
end)

test("applied, the right side of an and sees what the refinements say of the left side", function()
	applied[[
		local function f(s: false | string)
			local _ = s == "a" and attest.equal(s, _ as "a")
		end
	]]
end)

test("applied, the body of a while loop is run when its condition is true, after it when it is false", function()
	applied[[
		local function f(x: nil | {next = any})
			while x do
				attest.equal(x, _ as {next = any})
				x = x.next
			end

			attest.equal(x, nil)
		end
	]]
end)

test("applied, after a while loop with a break nothing is known of its condition", function()
	applied[[
		local function f(x: nil | {next = any}, c: boolean)
			while x do
				if c then break end
				x = x.next
			end

			attest.equal(x, _ as nil | {next = any})
		end
	]]
end)

test("applied, after a repeat loop without a break its until condition is true", function()
	applied[[
		local function f(x: number | nil, g: function=()>(number | nil))
			repeat
				x = g()
			until x

			attest.equal(x, _ as number)
		end
	]]
end)

test("applied, a field of a value that is its declared type is narrowed in the branch, and any to what it is compared with", function()
	applied[[
		local function f(self: {a = number | nil}, x: any)
			if self.a then
				attest.equal(self.a, _ as number)
			end

			if type(x) == "boolean" then
				attest.equal(x, _ as boolean)
			end
		end
	]]
end)

test("applied, a local that was given a condition says what the condition says", function()
	applied[[
		local function f(x: number | nil, t: {y = string | nil})
			local ok = x ~= nil and t.y ~= nil

			if ok then
				attest.equal(x, _ as number)
				attest.equal(t.y, _ as string)
			end

			if not ok then return end

			attest.equal(x, _ as number)
		end
	]]
end)

test("applied, a local that was given a condition says nothing when what it is about is given another value", function()
	applied[[
		local function f(x: number | nil, y: number | nil)
			local ok = x ~= nil
			x = y

			if ok then attest.equal(x, _ as number | nil) end
		end
	]]
end)

test("applied, a local that was given a field narrows what the field is of", function()
	applied[[
		local type A = {Type = "a", x = number}
		local type B = {Type = "b", y = string}
		local type C = {Type = "c", y = boolean}

		local function chain(node: A | B | C)
			local kind = node.Type

			if kind == "a" then
				attest.equal(node.x, _ as number)
			elseif kind == "b" then
				attest.equal(node.y, _ as string)
			else
				attest.equal(node.y, _ as boolean)
			end
		end

		local function either(node: A | B | C)
			local kind = node.Type

			if kind == "b" or kind == "c" then attest.equal(node.y, _ as string | boolean) end

			local copy = kind

			if copy ~= "a" then return end

			attest.equal(node.x, _ as number)
		end

		local function nested(t: {node = A | B})
			local kind = t.node.Type

			if kind == "a" and t.node.x > 1 then attest.equal(t.node.x, _ as 1<..inf) end
		end

		local function value(t: {x = number | string | nil})
			local x = t.x

			if type(x) == "number" then
				attest.equal(t.x, _ as number)
			elseif x ~= nil then
				attest.equal(t.x, _ as string)
			end
		end
	]]
end)

test("applied, a local that is given a variable of the same name is of the variable before it", function()
	applied[[
		local type A = {Type = "a", x = number}
		local type B = {Type = "b", x = string}

		local function f(node: A | B, x: number | nil)
			local before, y = node, x

			do
				local node, x = node, x ~= nil

				if node.Type == "a" then attest.equal(node.x, _ as number) end

				if x then
					attest.equal(x, _ as true)
					attest.equal(y, _ as number | nil)
				end

				local y = y ~= nil

				if y then attest.equal(y, _ as true) end
			end
		end

		local function same(x: number | nil)
			local x = x

			if x ~= nil then attest.equal(x, _ as number) end
		end
	]]
end)

test("applied, a local that was given a field says nothing when it or what the field is of is given another value", function()
	applied[[
		local type A = {Type = "a"}
		local type B = {Type = "b"}

		local function table_written(node: A | B, other: A | B)
			local kind = node.Type
			node = other

			if kind == "a" then attest.equal(node.Type, _ as "a" | "b") end
		end

		local function local_written(node: A | B, other: "a" | "b")
			local kind = node.Type
			kind = other

			if kind == "a" then attest.equal(node.Type, _ as "a" | "b") end
		end

		local function field_written(t: ref {x = nil | number}, other: nil | number)
			local x = t.x
			t.x = other

			if x then attest.equal(t.x, _ as nil | number) end
		end

		local function written_by_call(node: A | B, other: A | B)
			local kind = node.Type
			local function set() node = other end
			set()

			if kind == "a" then attest.equal(node.Type, _ as "a" | "b") end
		end

		local function local_written_by_call(node: A | B, other: "a" | "b")
			local kind = node.Type
			local function set() kind = other end
			set()

			if kind == "a" then attest.equal(node.Type, _ as "a" | "b") end
		end

		local function maybe_written(node: A | B, other: A | B, maybe: boolean)
			local kind = node.Type

			if maybe then node = other end

			if kind == "a" then attest.equal(node.Type, _ as "a" | "b") end
		end

		local function written_in_loop(node: A | B, list: List<|A | B|>)
			local kind = node.Type
			local seen = nil

			for _, other in ipairs(list) do
				if kind == "a" then seen = node.Type end

				node = other
			end

			-- the first time it is "a", the other times it is of what was in the list
			attest.equal(seen, _ as nil | "a" | "b")
		end
	]]
end)

test("the refinements that a join is of are kept, and after an if what its condition says of the variables together", function()
	local _, narrowing = refine[[
		local function f(a: nil | number, b: nil | number)
			if a and not b then return nil end

			if a then
			end
		end
	]]
	local last

	for _, entry in ipairs(narrowing.all) do
		if entry.kind == "then" and entry.path == "b" then last = entry end
	end

	equal(last.new, "number")
end)

test("the variables given what a call gives, when it is one of several tuples, are what one of the tuples has", function()
	local r = refine[[
		local function foo(): (number, string) | (nil, nil) return _ as any end

		local function f()
			local a, b = foo()

			if a then
			end
		end
	]]
	equal(r["then b"].new, "string")
end)

test("what the branches of an if that do not return know of variables together is what one of them has after it", function()
	local _, narrowing = refine[[
		local function f(): (true, nil) | (false, string) return _ as any end

		local function g(): true return true end

		local function h(x: boolean, y: boolean)
			local ok, err

			if x then ok, err = f() else ok, err = g() end

			if not ok then
			end

			local a, b = f()

			-- without an else, what was known before the if and what the condition says
			if y and a then a, b = g() end

			if not a then
			end
		end
	]]
	local last = {}

	for _, entry in ipairs(narrowing.all) do
		if entry.kind == "then" then last[entry.path] = entry.new end
	end

	equal(last.err, "string")
	equal(last.b, "string")
end)

test("applied, a field given a value is not what a condition said of it with others, whichever of them it is", function()
	applied[[
		local function f(a: nil | number, t: {x = nil | number})
			if a or t.x then
				if not a then attest.equal(t.x, _ as number) end

				t.x = _ as nil | number

				if not a then attest.equal(t.x, _ as nil | number) end
			end
		end
	]]
end)

test("some of the tables of a union are narrower than all of them, also when their structure makes them subsets of each other", function()
	local LString = require("nattlua.types.string").LString
	local analyzer = analyze[[
		local all = _ as {a = number | nil} | {}
	]]
	local all = variables.GetLocalOrGlobalValue(analyzer, LString("all"))
	local relation = require("nattlua.analyzer.narrowing").Relation
	equal(relation(all, all:GetData()[1]), "new narrower")
	equal(relation(all, all), "same")
end)

test("t[k] where k is a variable is a path, the field of the key k has until it is given another value", function()
	local r = refine[[
		local t = {} as {[string] = number | nil}

		local function f(k: string, j: string)
			if t[k] then
			end
		end
	]]
	equal(r["then t[k]"].new, "number")
end)

test("applied, t[k] where k is a variable is narrowed, and not when k is given another value", function()
	applied[[
		local t = {} as {[string] = number | nil}

		local function f(k: string, j: string)
			if t[k] then
				attest.equal(t[k], _ as number)
				k = j
				attest.equal(t[k], _ as number | nil)
			end
		end
	]]
end)

test("applied, t[s.i] where s.i is a field is narrowed, and not when s.i is given another value", function()
	applied[[
		local t = {} as {[number] = string | nil}

		local function f(s: {i = number, j = number})
			if t[s.i] then
				attest.equal(t[s.i], _ as string)
				attest.equal(t[s.j], _ as string | nil)
				local alias = s
				attest.equal(t[alias.i], _ as string)
				s.i = s.j
				attest.equal(t[s.i], _ as string | nil)
			end
		end
	]]
end)

test("applied, a variable given the value of a field is not the key of the field when it is given another value", function()
	applied[[
		local t = {} as {[number] = string | nil}

		local function f(s: {i = number}, j: number)
			local k = s.i
			k = j

			if t[k] then
				attest.equal(t[k], _ as string)
				attest.equal(t[s.i], _ as string | nil)
			end
		end
	]]
end)

test("applied, t[f()] is not narrowed, a call can give another value each time", function()
	applied[[
		local t = {} as {[number] = string | nil}

		local function f(get: function=()>(number))
			if t[get()] then attest.equal(t[get()], _ as string | nil) end
		end
	]]
end)

test("type(x) compared with a variable that is a constant narrows x like the constant does", function()
	local r = refine[[
		local function f(x: 1 | "1")
			local t = "number"

			if type(x) ~= t then
			end
		end
	]]
	equal(r["then x"].new, "\"1\"")
end)

test("applied, after an if whose branch returns a field is what the condition says when it is false", function()
	applied[[
		local function f(t: {foo = nil | number})
			if not t.foo then return end

			attest.equal(t.foo, _ as number)
		end
	]]
end)

test("applied, a local given arithmetic of constants is what it is of the constants they are narrowed to", function()
	applied[[
		local function f(x: 1 | 2, y: 1 | 2)
			local z = x + y

			if x == 1 then attest.equal(z, _ as 2 | 3) end

			if x ~= 1 then return end

			attest.equal(z, _ as 2 | 3)
		end
	]]
end)

test("applied, the worlds of both sides of an and are what is true together", function()
	applied[[
		local x: 1 | 2
		local y: 1 | 2
		local z: 1 | 2
		local w: 1 | 2
		local a = x + y
		local b = z + w

		if x == y and z == w then
			attest.equal(a, _ as 2 | 4)
			attest.equal(b, _ as 2 | 4)
		end
	]]
end)

test("applied, a pointer that is == nil is NULL, and one that is ~= nil is not", function()
	applied[[
		local ffi = require("ffi")
		local p = ffi.new<|"struct {int x;} *"|>

		if p == nil then
			attest.expect_diagnostic<|"error", "attempt to index null cdata"|>
			local x = p.x
		else
			local x = p.x
		end
	]]
end)

test("applied, after an if whose branch returns a variable of a type is a copy of it with the field narrowed", function()
	applied[[
		local type Info = {addr = nil | number}

		local function find(host: nil | string | Info)
			if type(host) == "table" then
				if not host.addr then return nil, "freed" end

				return host
			end

			return nil, "x"
		end

		local function connect(host: nil | string | Info, other: Info)
			local res, err = find(host)

			if not res then return res, err end

			attest.equal(res.addr, _ as number)
			-- the type is not narrowed, only the variable
			attest.equal(other.addr, _ as nil | number)
		end
	]]
end)

test("applied, a cdata is true also when it is NULL, and its lua type is cdata", function()
	applied[[
		local ffi = require("ffi")

		local function f(x: nil | ffi.new<|"struct {int x;} *"|>, y: number | ffi.new<|"int[1]"|>)
			if not x then return end

			attest.equal(x, _ as ffi.new<|"struct {int x;} *"|>)

			if type(y) == "cdata" then attest.equal(y, _ as ffi.new<|"int[1]"|>) end
		end
	]]
end)

test("applied, a field of a cdata is narrowed as the condition read it, which reads it through __index", function()
	applied[[
		local ffi = require("ffi")
		local str_v = ffi.new("const char *[?]", 1)

		if str_v[0] ~= nil then
			local x = str_v[0]
			§ assert(env.runtime.x:GetNullPointer() == false)
		end
	]]
end)

test("applied, type(t[k]) narrows t[k] where k is a variable", function()
	applied[[
		local args: List<|string | List<|string|>|>
		local x = _ as number

		if type(args[x]) == "string" then
			attest.equal(args[x], _ as string)
		else
			attest.equal(args[x], _ as nil | {[number] = nil | string})
		end
	]]
end)

test("applied, a call that gives what it is given is true when what it is given is", function()
	applied[[
		local tbl = {} as {foo = nil | {bar = 1337 | false}}

		if tbl.foo and attest.equal(tbl.foo.bar, _ as 1337 | false) then
			attest.equal(tbl.foo.bar, 1337)
		end
	]]
end)

test("applied, a value that is nil | any and known to be the any of a tuple is the any", function()
	applied[[
		local function get(): (string, any) | (nil, nil) return _ as any end

		local function f()
			local key, val = get()

			if not key then return end

			attest.equal(val, _ as any)
		end
	]]
end)

test("applied, a comparison with a call that gives what it is given is a comparison with what it is given", function()
	applied[[
		local function f(x: false | 1)
			if attest.equal(x, _ as false | 1) == false then
				attest.equal(x, false)
			else
				attest.equal(x, 1)
			end
		end
	]]
end)

test("what is not modeled of a condition is what the value the analysis gave of it says", function()
	local r = refine[[
		local function f(level: 1 | 2)
			local info = level == 1 and (level + 10) or level
		end
	]]
	equal(r["or level"].new, "2")
end)

test("applied, a field or a variable given a value that facts are known of is that value in them", function()
	applied[[
		local function f(x: 1 | 2, y: 1 | 2)
			local z = x + y
			local t = {sum = z, inner = {sum = z}}
			local w = z

			if x == 1 then
				attest.equal(t.sum, _ as 2 | 3)
				attest.equal(t.inner.sum, _ as 2 | 3)
				attest.equal(w, _ as 2 | 3)
			end
		end
	]]
end)

test("applied, arithmetic of ranges is worked out of what they are narrowed to", function()
	applied[[
		local function f(x: 0 .. 10, y: 0 .. 10)
			local z = x + y
			local b = z + 1

			if x == 5 then
				attest.equal(z, _ as 5 .. 15)
				attest.equal(b, _ as 6 .. 16)
			end
		end
	]]
end)

test("applied, a union with a type that is declared before what it is is narrowed by the members of what it is", function()
	applied[[
		local type T = deferred
		-- made before what T is, it has T and not the members of it
		local type MaybeT = T | nil
		local A = {}
		A.__index = A
		type A.@SelfArgument = {Type = "a", data = number}
		local B = {}
		B.__index = B
		type B.@SelfArgument = {Type = "b", list = {[number] = string}}
		type T = A.@SelfArgument | B.@SelfArgument

		local function f(obj: MaybeT)
			if obj and obj.Type == "b" then attest.equal(obj.list, _ as {[number] = string}) end
		end
	]]
end)

test("applied, what a condition says in a loop that runs any number of times is not widened", function()
	applied[[
		local function f(list: {[number] = string})
			for _, v in ipairs(list) do
				if v == ".." then attest.equal(v, "..") end
			end
		end
	]]
end)

test("applied, a global the program sets is narrowed like a variable", function()
	applied[[
		SOME_GLOBAL = _ as nil | {inner = nil | {x = number}}

		local function f()
			if SOME_GLOBAL and SOME_GLOBAL.inner then attest.equal(SOME_GLOBAL.inner.x, _ as number) end

			if not SOME_GLOBAL then return end

			attest.equal(SOME_GLOBAL, _ as {inner = nil | {x = number}})
		end
	]]
end)

-- a field that is nil or any is narrowed by a condition like any other field
analyze[[
	local type T = {parent = nil | any}
	local function f(t: T)
		if t.parent and t.parent:IsStatement() then
			attest.equal(t.parent, _ as any)
		end
	end
]]

-- a union with any in it is narrowed by the Type of its tables, and any stays
analyze[[
	local type A = {Type = "a", fa = number}
	local type B = {Type = "b", fb = number}
	local function f(x: A | B | any)
		if x.Type == "a" then
			attest.equal(x, _ as A | any)
		end
	end
]]

-- a field of a field of a typed table is narrowed by a condition that returns, like a field of the table
analyze[[
	local type T = {M = nil | Map<|number, Map<|string, number|>|>}

	local function read(self: T, index: number, modifier: string)
		if not self.M then return false end

		if not self.M[index] then return false end

		return self.M[index][modifier]
	end

	local function read_deep(self: T, index: number)
		if not self.M then return nil end

		local inner = self.M[index]

		if not inner then return nil end

		return inner
	end
]]

-- a key of a list that a condition says is there is not nil past its end
analyze[[
	local w = {[_ as number] = {x = 1}}
	local fact = {worlds = w}
	local y = fact.worlds[1] and fact.worlds[1].x

	if fact.worlds[1] and fact.worlds[1].x then
		attest.equal(fact.worlds[1].x, 1)
	end
]]

-- t[k] where k is a variable whose value is not known is narrowed by a condition, like a constant key
analyze[[
	local W = {} as any
	local function take(x: {[number] = any}) end

	local function read(alias: Map<|any, any|>)
		if alias[W] then take(alias[W]) end
	end
]]

-- the values of a call that gives one of several tuples are known together also when one of them ends in ...any
analyze[[
	local function load(f: function=(...any)>(...any))
		local ok, res = pcall(f)

		if not ok then error(res) end

		attest.equal(res, _ as any)
	end
]]

-- t[k] where k is the key of a loop over a table is narrowed by a condition
analyze[[
	local function count(open: Map<|string, boolean|>)
		local diagnostics = {} as Map<|string, List<|number|>|>

		for name in pairs(open) do
			if diagnostics[name] and #diagnostics[name] == 0 then end
		end
	end
]]

test("t[k] is narrowed when k is one of several numbers", function()
	applied[[
		local function f(k: 0 | number, op: 2)
			local t = {}
			if math.random() > 0.5 then t[k] = op end

			if t[k] then attest.equal(t[k], 2) end
		end
		f(_ as 0 | number, 2)
	]]
end)

test("t[k] is narrowed when k is a range, and only t[k] of that k", function()
	applied[[
		local function h(t: {[number] = {[number] = number} | nil}, i: 1 .. inf, j: 1 .. inf)
			if t[i] then
				attest.equal(t[i], _ as {[number] = number})
				attest.equal(t[j], _ as nil | {[number] = number})
			end
		end
	]]
end)

test("t[i - 1] is a field of its own until i is given another value", function()
	applied[[
		local type T = {[number] = number}
		local function f(t: {[number] = T | nil}, i: number, j: number)
			if t[i - 1] then
				attest.equal(t[i - 1], _ as T)
				attest.equal(t[-1 + i], _ as T)
				attest.equal(t[i + 1], _ as nil | T)
				attest.equal(t[i], _ as nil | T)
				attest.equal(t[j - 1], _ as nil | T)
				i = i + 1
				attest.equal(t[i - 1], _ as nil | T)
			end

			if t[1 + j] then attest.equal(t[j + 1], _ as T) end
		end
	]]
end)

test("a variable that is one number narrows what it is compared with like the number does", function()
	applied[[
		local function f(n: number)
			local m = 1
			if n < m then error("") end
			attest.equal(n, _ as 1 .. inf | nan)
		end
		local function g(n: number, min: ref (0 | 1))
			if n < min then error("") end
			return n
		end
		attest.equal(g(_ as number, 1), _ as 1 .. inf | nan)
	]]
end)

test("an unknown number of i - 1 is written with what it is of", function()
	applied[=[
		local analyzer function text(x: any)
			return types.LString(tostring(x))
		end
		local function f(i: number, r: 0 .. inf, u: 1 | number)
			attest.equal(text(i - 1), "number --[[i - 1]]")
			attest.equal(text(-1 + i), "number --[[i - 1]]")
			attest.equal(text(u - 1), "(0 | number) --[[u - 1]]")
			attest.equal(text(i * 2), "number")
			local d = i - 1
			attest.equal(text(d), "number")
			local t = {}
			t[i - 1] = true
			attest.equal(text(t), "{ [number --[[i - 1]]] = true }")
			local t2 = {}
			t2[r + 2] = true
			attest.equal(text(t2), "{ [2..inf --[[r + 2]]] = true }")
		end
	]=]
end)

-- the any of a field of one table of a union does not keep what the condition rules out of the field of the others
analyze[[
	local type A = {Type = "a", v = false | string}
	local type B = {Type = "b", v = any}
	local function f(x: A | B, y: {t = A | B})
		if x.v then attest.equal(x.v, _ as any | string) end

		if y.t.v then attest.equal(y.t.v, _ as any | string) end

		if x.v ~= false then attest.equal(x.v, _ as any | string) end
	end
]]
analyze[[
    -- what is known of a field does not say that every value has the field
    local type A = {Type = "a", list = List<|string|>}
    local type B = {Type = "b"}
    local type C = {Type = "c"}
    local function first(o: A | B | C)
        if o.Type == "a" and not o.list[1] then return 1 end
        if o.Type == "b" then return 2 end
        attest.equal(o.Type, _ as "a" | "c")
    end
    local function last(o: A | B | C)
        if o.Type == "a" and not o.list[#o.list] then return 1 end
        if o.Type == "b" then return 2 end
        attest.equal(o.Type, _ as "a" | "c")
    end
    local type D = {Type = "a", f = {x = number | nil}}
    local function field(o: D | B | C)
        if o.Type == "a" and not o.f.x then return 1 end
        if o.Type == "b" then return 2 end
        attest.equal(o.Type, _ as "a" | "c")
    end
]]
analyze[[
    -- a value that can be any of several narrower ones is all of them, in whichever order they are
    local type S = {is = function=(self, string)>(boolean), name = function=(self)>(string)}
    local function empty_or(self: S, q: boolean, scope: "local" | "global")
        local word = q and "" or self:name()
        if word == "macroexp" and scope == "local" then return nil end
        if scope == "global" then attest.equal(word, _ as string | "") end
    end
    local function empty_or_after(self: S, q: boolean, scope: "local" | "global")
        local word = q and self:name() or ""
        if word == "macroexp" and scope == "local" then return nil end
        if scope == "global" then attest.equal(word, _ as string | "") end
    end
    local function declared(word: "" | string, scope: "local" | "global")
        if word == "macroexp" and scope == "local" then return nil end
        if scope == "global" then attest.equal(word, _ as string | "") end
    end
]]
-- a field that is not declared is reported and is not known to be nil, what the rest of the condition says still holds
analyze[[
    local type N = {name = string}
    local type A = {kind = "a", x = number}
    local type B = {kind = "b", x = string}
    local function plain(n: N, x: nil | number)
        attest.expect_diagnostic("error", "{no_key}")
        if n.flag and x then attest.equal(x, _ as number) end
    end
    local function told_apart(n: N, x: A | B)
        attest.expect_diagnostic("error", "{no_key}")
        if n.flag and x.kind == "a" then attest.equal(x.x, _ as number) end
    end
]]
-- a key that is one of several tables is the variable that it is of, until that is given another value
analyze[[
    local type A = {kind = "a", x = number}
    local type B = {kind = "b", y = string}
    local type R = {n = number}
    local function cached(t: Map<|A | B, R|>, p: A | B): R
        if t[p] then return t[p] end
        t[p] = {n = 1}
        return assert(t[p])
    end
    local function returned(t: Map<|A | B, R|>, p: A | B)
        if not t[p] then return end
        attest.equal(t[p], _ as R)
    end
    local function other(t: Map<|A | B, R|>, p: A | B, q: A | B)
        if t[p] then attest.equal(t[q], _ as nil | R) end
    end
    local function reassigned(t: Map<|A | B, R|>, p: A | B, q: A | B)
        if t[p] then
            p = q
            attest.equal(t[p], _ as nil | R)
        end
    end
    local function entries(t: Map<|A | B, R|>, l: List<|A | B|>)
        local a = assert(l[1])
        local b = assert(l[2])
        if t[a] then attest.equal(t[b], _ as nil | R) end
    end
    local function removed(t: Map<|A | B, R|>, p: A | B)
        if t[p] then
            t[p] = nil
            attest.equal(t[p], _ as nil)
        end
    end
    local function in_loop(t: Map<|A | B, R|>, l: List<|A | B|>)
        for _, p in ipairs(l) do
            if t[p] then attest.equal(t[p], _ as R) end
            for _, q in ipairs(l) do
                if t[p] then attest.equal(t[q], _ as nil | R) end
            end
        end
    end
]]
