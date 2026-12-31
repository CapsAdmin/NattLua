test("untyped parameters of a function that is cast to a function type are what that type says", function()
	analyze[[
		local type signature = function=(string, boolean, number)>(string)
		local funca = function(a, b, c)
			attest.equal(a, _ as string)
			attest.equal(b, _ as boolean)
			attest.equal(c, _ as number)
		end as signature
	]]
end)

test("a as T is a new value of the type, a keeps its own", function()
	analyze[[
		local a = {x = 1}
		local b = a as {x = number}
		attest.equal(b.x, _ as number)
		a.x = "s"
		attest.equal(a.x, "s")
	]]
end)

test("a function that is cast still has its body, with the types of the cast", function()
	analyze[[
		local f = (function(x) return x end) as function=(number)>(number)
		attest.equal(f(1), _ as number)
	]]
end)

test("what is not a table cast to a table type is a new value of it, writing to it does not change the type", function()
	analyze[[
		local type T = {mods = false | {[number] = string}}
		local a = _ as T
		a.mods = {} as {[number] = string}
		local b = _ as T
		attest.equal(b.mods, _ as false | {[number] = string})
	]]
end)

test("in the typesystem a table that was given a type is that type, like a module that is a table cast to its types", function()
	analyze[[
		local type env = {}
		type env.E = {loaded = number}

		local function module()
			return {E = {}} as env
		end

		local type m = module()
		attest.equal<|m.E, {loaded = number}|>
	]]
end)

-- TODO: looks off, the local b is not used
test("a local given Any() as any is any", function()
	analyze[[
		local a = Any() as any
		local b = 2
		attest.equal(a, _ as any)
	]]
end)
