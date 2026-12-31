test("a field of a table that is given to a call of any is what it was or any", function()
	analyze([[
		local x = {foo = true}

		Any()(x)

		attest.equal<|x.foo, any | true|>
	]])
end)

test("an analyzer function can write to the table that it is given", function()
	analyze[[
		local analyzer function unknown(tbl: {[any] = any} | {} )
			tbl:Set(types.LString("foo"), types.LString("bar"))
		end

		local x = {}

		unknown(x)

		attest.equal(x.foo, "bar")
	]]
end)

test("a type function that writes to a table in a branch gives what it was or what was written", function()
	pending[[
		local function string_mutator<|tbl: {[any] = any}|>
			for key, val in pairs(tbl) do
				tbl[key] = nil
			end
			tbl[string] = string
		end

		local a = {foo = true}

		if math.random() > 0.5 then
			string_mutator(a)
			attest.equal<|a, {[string] = string}|>
		end

		attest.equal<|a, {foo = true} | {[string] = string}|>
	]]
end)

-- TODO: might be a duplicate of "a write through ref in a branch gives the old or the new value in the function and after the call"
test("a write through ref in a branch gives the old or the new value", function()
	analyze[[
		local function mutate_table(tbl: ref {foo = number})
			if math.random() > 0.5 then
				tbl.foo = 2
			end
		end

		local tbl = {}

		tbl.foo = 1

		mutate_table(tbl)

		attest.equal(tbl.foo, _ as 1 | 2)
	]]
end)

-- TODO: might be a duplicate of "a write through ref replaces a value that was assigned, and reports nothing"
test("a write through ref is what the field is after the call", function()
	analyze[[
		local function mutate_table(tbl: ref {foo = number})
			tbl.foo = 2
		end

		local tbl = {}

		tbl.foo = 1

		mutate_table(tbl)

		attest.equal(tbl.foo, 2)
	]]
end)

test("writing to an Immutable parameter is an error", function()
	analyze(
		[[
	    local function mutate_table(tbl: Immutable<|{lol = number}|>)
	        tbl.lol = 1
	    end

	    local tbl = {lol = 2}

	    mutate_table(tbl)

	    attest.equal(tbl.lol, 2)
	]],
		"immutable"
	)
end)

test("a write through ref replaces the value of a table constructor", function()
	analyze([[
		local function mutate_table(tbl: ref {lol = number})
			tbl.lol = 1
		end

		local tbl = {lol = 2}

		mutate_table(tbl)

		attest.equal(tbl.lol, 1)
	]])
end)

test("a write through ref replaces a value that was assigned, and reports nothing", function()
	analyze([[
		local function mutate_table(tbl: ref {lol = number})
			tbl.lol = 1
		end

		local tbl = {}

		tbl.lol = 2

		mutate_table(tbl)

		attest.equal(tbl.lol, 1)

		§assert(not error_handling.GetDiagnostics(analyzer)[1])
	]])
end)

test("a write through ref in a branch gives the old or the new value in the function and after the call", function()
	analyze[[
		local function mutate_table(tbl: ref {foo = number})
			if math.random() > 0.5 then
				tbl.foo = 2
				attest.equal<|typeof tbl.foo, 2|>
			end
			attest.equal<|typeof tbl.foo, 1 | 2|>
		end

		local tbl = {}

		tbl.foo = 1

		mutate_table(tbl)

		attest.equal<|typeof tbl.foo, 1 | 2|>
	]]
end)

test("a table given to a function type can be reported as mutated by an external call", function()
	analyze[[
		§analyzer.config.external_mutation = true

		local type func = function=(number, {[string] = boolean}, number)>(nil)

		local test = {foo = true}

		func(1, test, 2)
		§assert(error_handling.GetDiagnostics(analyzer)[1].msg:find("can be mutated by external call"))
	]]
end)

test("a parameter without ref has the type its field is declared as", function()
	analyze[[
		local function foo(x: {value = string})
			attest.equal<|typeof x.value, string|>
		end

		foo({value = "test"})
	]]
end)

test("a parameter with ref has the value the field was given", function()
	analyze[[
		local function foo(x: ref {value = string})
			attest.equal<|typeof x.value, "test"|>
		end

		foo({value = "test"})
	]]
end)

test("a write through ref is on the table the variable has at the call, and not on the one it is given after it", function()
	analyze[[
		local function mutate(tbl: ref {foo = number, [string] = any})
			tbl.lol = true
			tbl.foo = 3
		end

		local tbl = {foo = 1}

		attest.equal(tbl.foo, 1)

		tbl = {foo = 2}

		attest.equal(tbl.foo, 2)

		mutate(tbl)

		attest.equal(tbl.foo, 3)
		attest.equal(tbl.lol, true)

		tbl = {foo = 4}

		attest.equal(tbl.foo, 4)
	]]
end)

test("a ref parameter that is given on through nested functions writes to the first table", function()
	analyze[[
		local t = {lol = "lol"}

		;(function(val: ref {[string] = string})
			val.foo = "foo"
			;(function(val: ref {[string] = string})
				val.bar = "bar"
				;(function(val: ref {[string] = string})
					val.faz = "faz"
					val.lol = "ROFL"
				end)(val)
			end)(val)
		end)(t)

		attest.equal(t, {
			foo = "foo",
			bar = "bar",
			faz = "faz",
			lol = "ROFL",
		})
	]]
end)

test("a type function without ref changes what a field is as a type and not as a value", function()
	analyze[[
		local function string_mutator<|tbl: {[any] = any}|>
			for key, val in pairs(tbl) do
				tbl[key] = nil
			end
			tbl[string] = string
		end

		local a = {foo = true}

		string_mutator(a)

		attest.equal<|a.foo, string|>
		attest.equal(a.foo, true)
	]]
end)

test("a type function with ref that writes to the string key gives every field that type", function()
	analyze[[
		local function string_mutator<|tbl: ref {[any] = any}|>
			for key, val in pairs(tbl) do
				tbl[key] = nil
			end

			tbl[string] = string
		end

		local a = {foo = true}
		string_mutator(a)
		attest.equal<|a.foo, string|>
		attest.equal<|a.bar, string|>
	]]
end)

test("a parameter without ref that is given on to another function still has all that it is declared with", function()
	analyze[[
		local function inner(tbl: {foo = number})
			attest.equal<|typeof tbl.foo, number|>
		end

		local function outer(tbl: {foo = number, bar = number})
			attest.equal<|typeof tbl.foo, number|>
			inner(tbl)
			attest.equal<|typeof tbl.foo, number|>
			attest.equal<|typeof tbl.bar, number|>
		end

		local tbl = {foo = 1, bar = 2}
		outer(tbl)
		attest.equal(tbl.foo, _ as number)
		attest.equal(tbl.bar, _ as number)
	]]
end)

test("a parameter is a view of the table, what the caller's table has beyond what is declared is not seen through it", function()
	analyze(
		[[
	    local function inner(tbl: {foo = number, bar = number}) end

	    local function outer(tbl: {foo = number})
	        inner(tbl)
	    end

	    outer({foo = 1, bar = 2})
	]],
		"{no_key} \"bar\""
	)
end)

test("a table that is given as two arguments is what is declared in both", function()
	analyze[[
		local function takes_two(a: {x = number}, b: {x = number})
			attest.equal<|typeof a.x, number|>
			attest.equal<|typeof b.x, number|>
		end

		local tbl = {x = 1}
		takes_two(tbl, tbl)
		attest.equal(tbl.x, _ as number)
	]]
end)

test("what a function without ref writes is not known to the caller, only what its parameter type allows", function()
	analyze[[
		local function modify(tbl: {val = number})
			tbl.val = 999
		end

		local tbl = {val = 1}
		modify(tbl)
		attest.equal(tbl.val, _ as number)
	]]
end)

test("a write through ref after a call without ref is what the field is after both", function()
	analyze[[
		local function no_ref(tbl: {val = number})
			tbl.val = 50
		end

		local function with_ref(tbl: ref {val = number})
			tbl.val = 100
		end

		local tbl = {val = 1}
		no_ref(tbl)
		attest.equal(tbl.val, _ as number)
		with_ref(tbl)
		attest.equal(tbl.val, 100)
	]]
end)

test("a parameter without ref is what it is declared as through recursive calls", function()
	analyze[[
		local function recurse(tbl: {count = number}, depth: number)
			if depth > 0 then
				recurse(tbl, depth - 1)
			end
			attest.equal<|typeof tbl.count, number|>
		end

		local tbl = {count = 0}
		recurse(tbl, 3)
		attest.equal(tbl.count, _ as number)
	]]
end)

test("a call without ref that only reads a table and returns a number leaves the field as what is declared", function()
	analyze[[
		local function transform(tbl: {x = number}): number
			return tbl.x + 1
		end

		local tbl = {x = 5}
		local result = transform(tbl)
		attest.equal<|typeof result, number|>
		attest.equal(tbl.x, _ as number)
	]]
end)

test("ref in a function type is passed by reference too", function()
	analyze[[
		local f = _ as function=(ref {a = number})>(nil)
		local t = {a = 1}
		f(t)
		attest.equal(t.a, 1)
	]]
end)

test("a field that an untyped function adds to its argument is on the table of the caller", function()
	analyze[[
		local function fill(t)
			t.foo = true
		end

		local tbl = {}
		fill(tbl)
		attest.equal(tbl.foo, true)
	]]
end)

test("a write through ref to a field declared as boolean is the literal that was written after the call", function()
	analyze[[
		local function fill(t: ref {foo = boolean, bar = number})
			t.foo = true
		end

		local tbl = {bar = 1, foo = false}
		fill(tbl)
		attest.equal(tbl.foo, true)
	]]
end)

test("fields that are added through ref by the string key of the parameter are on the table of the caller", function()
	analyze[[
		local function test(tbl: ref {
			Foo = boolean,
			Bar = number,
			[string] = any,
		})
			attest.equal(tbl.Foo, _ as true)
			attest.equal(tbl.Bar, _ as 1337)

			tbl.NewField = 8888
			tbl.NewField2 = 9999

			attest.equal(tbl.NewField, 8888)
			attest.equal(tbl.NewField2, 9999)
		end

		local tbl = {Foo = true, Bar = 1337}

		test(tbl)

		attest.equal(tbl.Foo, _ as true)
		attest.equal(tbl.Bar, _ as 1337)
		attest.equal(tbl.NewField, 8888)
		attest.equal(tbl.NewField2, 9999)
	]]
end)

test("a readonly field is not widened by a call, nothing can write to it after the table is made", function()
	analyze[[
		local type Obj = {readonly Type = string, value = number}
		local function f(o: Obj) end

		local a = {Type = "a", value = 1}
		f(a)
		attest.equal(a.Type, "a")
		attest.equal(a.value, _ as number)
	]]
end)

-- a function that is given a table can write to it what its parameter type allows, unless the parameter is ref
test("a function can write to a table it is given what its parameter type allows, even if its body does not", function()
	analyze[[
		local function check(t: {a = nil | number}) return 1 end

		local function f(t: {a = nil | number})
			if t.a then
				check(t)
				attest.equal(t.a, _ as nil | number)
			end
		end
	]]
end)

test("a field stays narrowed when the table is given to a parameter that is ref and not written to", function()
	analyze[[
		local function check(t: ref {a = nil | number}) return 1 end

		local function f(t: {a = nil | number})
			if t.a then
				check(t)
				attest.equal(t.a, _ as number)
			end
		end
	]]
end)

test("a call does not write to a field that the parameter type does not have", function()
	analyze[[
		local function check(t: {b = nil | number})
			if not t.b then return nil end

			return 1
		end

		local function f(t: {a = nil | number, b = nil | number})
			if t.a then
				check(t)
				attest.equal(t.a, _ as number)
			end
		end
	]]
end)

test("a field is what the parameter type allows after a call that writes to it, not what was written", function()
	analyze[[
		local function set(t: {a = nil | number}) t.a = 5 end

		local t: {a = nil | number} = {}
		t.a = 1
		set(t)
		attest.equal(t.a, _ as nil | number)
	]]
end)

test("a narrowed field can be nil again after a call that sets it to nil", function()
	analyze[[
		local function set(t: {a = nil | number}) t.a = nil end

		local function f(t: {a = nil | number})
			if t.a then
				set(t)
				attest.equal(t.a, _ as nil | number)
			end
		end
	]]
end)

-- TODO: looks off, i is never given a value, so haystack[i] is haystack[nil] at runtime
test("a typed parameter keeps its contract when its items are given to calls, the table of the caller gets none", function()
	analyze[[
		local function IREqual(IR1: {number, number})
			return true
		end

		local function replaceIRs(haystack: {[number] = {number, number}})
			§ assert(env.runtime.haystack:GetViewOf() and env.runtime.haystack:GetContract())
			local i: number
			IREqual(haystack[i])
			§ assert(env.runtime.haystack:GetViewOf() and env.runtime.haystack:GetContract())
			IREqual(haystack[i])
			§ assert(env.runtime.haystack:GetViewOf() and env.runtime.haystack:GetContract())
		end

		local instList = {{1, 0}}
		§ assert(not env.runtime.instList:GetContract())
		replaceIRs(instList)
		§ assert(not env.runtime.instList:GetContract())
	]]
end)

test("writing to a parameter that is a table of any or an empty table does not change the declared type", function()
	analyze[[
		local x = {1, 2}
		local type AnyTable = {[any] = any} | {}

		local function foo(x: AnyTable)
			attest.equal(x[1], _ as any)
			x[1]= 1
		end

		foo(x)
		attest.equal(x, {1, 2})
		attest.equal<|AnyTable, {[any] = any} | {}|>
	]]
end)

test("a key that a table did not have can be anything after an unknown call, also a method", function()
	analyze[[
		local unknown = _ as any
		local META = {}
		META.__index = META
		function META:Foo() return 1 end
		local obj = setmetatable({Type = "foo"}, META)
		unknown(obj)
		attest.equal(obj.Foo, _ as any)
		obj:Foo()
	]]
end)

test("a class type (the self argument of its methods) is not changed by an unknown call it is given to", function()
	analyze[[
		local unknown = _ as any
		local t = {Type = "foo"}
		§ env.runtime.t:SetSelfArgument(env.runtime.t)
		unknown(t)
		attest.equal<|t.Type, "foo"|>
	]]
end)

test("a field added to a ref parameter whose type has a string key is on the metatable that was given", function()
	analyze[[
		local META = {}
		META.__index = META
		META.MyField = true

		local function extend(tbl: ref {
			__index = self,
			MyField = boolean,
			[string] = any,
		})
			tbl.ExtraField = 1
		end

		extend(META)

		attest.equal(META.ExtraField, 1)
	]]
end)

-- the keys that the type of a parameter has and a table does not are there after the call too when they are not known
test("the keys that a parameter type has and the given table does not may be there after the call", function()
	analyze[[
		local function fill(names: Map<|string, true|>) names.foo = true end
		local function push(l: List<|string|>) table.insert(l, "a") end

		local function f()
			local t = {}
			fill(t)
			attest.equal(t.foo, _ as nil | true)
			attest.equal(next(t), _ as nil | string)
			fill(t)
			attest.equal(t.foo, _ as nil | true)
			local l = {}
			push(l)
			attest.equal(l[1], _ as nil | string)
			push(l)
			local k = {"x"}
			push(k)
			attest.equal(k[2], _ as nil | string)
			local same: List<|string|> = k
		end
	]]
end)

test("a table that is given to a function with a map parameter in a loop may have keys after the loop", function()
	analyze(
		[[
	    local function collect(list: List<|string|>, names: Map<|string, true|>)
	        for _, s in ipairs(list) do names[s] = true end
	    end

	    local function f(lists: List<|List<|string|>|>)
	        local names = {}
	        for _, list in ipairs(lists) do collect(list, names) end
	        if next(names) then local x: number = "analyzed" end
	    end
	]],
		"string.-does not match.-number"
	)
end)

-- TODO: looks off, the last attest reads the field in the typesystem, which gives the declared number whatever the function writes, so it can not fail
test("a write through ref is the literal that was written, a field of a table with a declared type is still all of it", function()
	analyze[[
		local type Shape = {
			Foo = number,
		}

		local function mutate(a: ref Shape)
			a.Foo = 5
		end

		local tbl = {Foo = 1}
		mutate(tbl)
		attest.equal<|tbl.Foo, 5|>

		local function mutate(a)
			a.Foo = 5
		end

		local tbl: Shape = {Foo = 1}
		mutate(tbl)
		attest.superset_of<|tbl.Foo, number|>
	]]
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

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a function that writes to its untyped argument in a loop can be called with an empty table", function()
	analyze[[
		local function fill(t)
			for i = 1, 10 do
				t[i] = i
			end
		end
		local tbl = {}
		fill(tbl)
	]]
end)
