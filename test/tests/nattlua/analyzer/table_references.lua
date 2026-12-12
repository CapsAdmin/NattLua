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
