analyze[[
local x = 2
x *= 2
attest.equal(x, 4)
]]
analyze[[
local t = {field = 10}
t.field += 5
attest.equal(t.field, 15)
]]
analyze[[
local t = {inner = {value = 100}}
t.inner.value -= 25
attest.equal(t.inner.value, 75)
]]

-- an operation that is not valid is reported at what is assigned
analyze("local a = 1 a += {}", "1 %+ { } is not a valid binary operation")
analyze("a = 1 a += {}", "1 %+ { } is not a valid binary operation")
analyze("local t = {a = {1}} local i = 1 t.a[i] += {}", "1 %+ { } is not a valid binary operation")
analyze([[
	local mt = {__add = function(a: any, b: any) error("no", 2) end}
	local a = setmetatable({}, mt)
	a += 1
]], "no")
