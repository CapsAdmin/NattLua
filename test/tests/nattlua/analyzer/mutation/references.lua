local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

test("locals that are given the same field are the same table", function()
	analyze[[
		local t = {inner = {}}
		local a = t.inner
		local b = t.inner
		a.v = 1
		attest.equal(b.v, 1)
		attest.equal(t.inner.v, 1)
	]]
end)

test("an if on a field of a local that was given a table narrows it in the original too", function()
	analyze[[
		local t = {} as {f = {a = number | nil}}
		local f = t.f

		if f.a then
			attest.equal(f.a, _ as number)
			attest.equal(t.f.a, _ as number)
		end
	]]
end)

test("an if on a field of x or {} does not narrow x, which can still be nil", function()
	analyze[[
		local x = {} as {a = number | nil} | nil
		local y = x or {}

		if y.a then attest.equal(y.a, _ as number) end

		attest.equal(x, _ as {a = number | nil} | nil)
	]]
end)

test("x or {} of a table that a function returned is narrowed by a field of it", function()
	analyze[[
		local function get(): {a = number | nil}
			return {a = 1}
		end

		local x = get()
		local y = x or {}

		if y.a then attest.equal(y.a, _ as number) end
	]]
end)

test("a field that is given another field is narrowed without narrowing a local that was given the first", function()
	analyze[[
		local t = {} as {f = {a = number | nil} | nil}
		local s = {} as {g = {a = number | nil} | nil}
		s.g = t.f
		local a = t.f
		local b = s.g

		if b then
			attest.equal(b, _ as {a = number | nil})
			attest.equal(a, _ as {a = number | nil} | nil)
		end
	]]
end)

test("values of the same declared type do not share their nested tables", function()
	analyze[[
		local type T = {a = number | nil, inner = {b = number | nil}}
		local p: T = {inner = {}}
		local q: T = {inner = {}}
		p.inner.b = 2
		attest.equal(q.inner.b, _ as number | nil)
	]]
end)

test("a value of a declared type has its own nested tables, writes to them reach neither the type nor other values", function()
	analyze[[
		local type T = {a = number | nil, inner = {b = number | nil}}

		local function new(): T
			return {inner = {}}
		end

		local p = new()
		local q = new()
		p.a = 1
		p.inner.b = 2
		attest.equal(q.a, _ as number | nil)
		attest.equal(q.inner.b, _ as number | nil)
		local r: T = {inner = {}}
		attest.equal(r.inner.b, _ as number | nil)

		local function get(x: T)
			return x.inner.b
		end

		attest.equal(get(r), _ as number | nil)
	]]
end)

test("parameters of the same declared type do not share their nested tables", function()
	analyze[[
		local type T = {inner = {b = number | nil}}

		local function f(p: T, q: T)
			p.inner.b = 2
			attest.equal(q.inner.b, _ as number | nil)
		end

		local function g(r: T)
			attest.equal(r.inner.b, _ as number | nil)
		end
	]]
end)

test("and, or and ?? give the table itself and not a copy of it", function()
	analyze[[
		local x = {}
		local y = x or {}
		y.a = 1
		attest.equal(x.a, 1)
		local z = x and x
		z.b = 2
		attest.equal(x.b, 2)
		local w = x ?? {}
		w.c = 3
		attest.equal(x.c, 3)
	]]
end)

test("a field that is given itself or {} is written to without a write to another field of the same type", function()
	analyze[[
		local type Animations = {[string] = {Frame = number} | nil}
		local type Entity = {anims = Animations | nil, other = Animations | nil}

		local function reset(ent: Entity, name: string)
			ent.anims = ent.anims or {}
			ent.anims[name] = {Frame = 1}
			attest.equal(ent.anims[name], _ as {Frame = 1})
			attest.equal(ent.other, _ as Animations | nil)
		end
	]]
end)

test("an if on a field of m or {} does not narrow m, which a function gave and can still be nil", function()
	analyze[[
		local function maybe(): {a = number | nil} | nil
			return nil
		end

		local m = maybe()
		local n = m or {}

		if n.a then attest.equal(n.a, _ as number) end

		attest.equal(m, _ as {a = number | nil} | nil)
	]]
end)

test("a table that is put in itself and in its nested table is the same table in both places", function()
	local a = variables.GetLocalOrGlobalValue(analyze([[
        local a = {nested = {}}
        a.a = a
        a.nested.a = a
    ]]), LString("a"))
	equal(a:Get(LString("nested")):Get(LString("a")), a)
	equal(a:Get(LString("a")), a)
	equal(a:Get(LString("a")), a:Get(LString("nested")):Get(LString("a")))
end)
