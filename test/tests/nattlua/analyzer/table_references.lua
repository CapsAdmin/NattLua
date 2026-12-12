analyze[[
	local t = {inner = {}}
	local a = t.inner
	local b = t.inner
	a.v = 1
	attest.equal(b.v, 1)
	attest.equal(t.inner.v, 1)
]]
analyze[[
	local t = {} as {f = {a = number | nil}}
	local f = t.f

	if f.a then
		attest.equal(f.a, _ as number)
		attest.equal(t.f.a, _ as number)
	end
]]
analyze[[
	local x = {} as {a = number | nil} | nil
	local y = x or {}

	if y.a then attest.equal(y.a, _ as number) end

	attest.equal(x, _ as {a = number | nil} | nil)
]]
analyze[[
	local function get(): {a = number | nil}
		return {a = 1}
	end

	local x = get()
	local y = x or {}

	if y.a then attest.equal(y.a, _ as number) end
]]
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
analyze[[
	local type T = {a = number | nil, inner = {b = number | nil}}
	local p: T = {inner = {}}
	local q: T = {inner = {}}
	p.inner.b = 2
	attest.equal(q.inner.b, _ as number | nil)
]]
-- a value of a declared type has its own nested tables, writes to them reach neither the type nor other values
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
