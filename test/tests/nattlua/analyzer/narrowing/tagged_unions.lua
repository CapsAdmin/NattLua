local variables = require("nattlua.analyzer.base.variables")

test("the tag of a union of two tables is the other literal in the else", function()
	analyze[[
		local type Shape = { kind = "circle", radius = number } | { kind = "square", sideLength = number }

		local function area(shape: Shape)
			if shape.kind == "circle" then
				attest.equal(shape.kind, "circle")
			else
				attest.equal(shape.kind, "square")
			end
		end
	]]
end)

test("the tag of a union of tables is known after an if that returns when it is not that tag", function()
	analyze[[
		local x = _ as {type = "number"} | {type = "symbol"}

		if x.type ~= "number" then return end

		attest.equal(x.type, "number")
	]]
end)

test("the field that is compared is the literal it is compared to, for each table of the union", function()
	analyze([[
		local type A = {Type = "human", name = string}
		local type B = {Type = "cat", lives = number}
		local x: A | B
		if x.Type == "cat" then
			attest.equal(x.Type, "cat")
		end
		if x.Type == "human" then
			attest.equal(x.Type, "human")
		end
	]])
end)

test("the field that is compared is the literal of the other table in the else", function()
	analyze([[
		local type A = {kind = "a", val = number}
		local type B = {kind = "b", val = string}
		local x: A | B
		if x.kind == "a" then
			attest.equal(x.kind, "a")
		else
			attest.equal(x.kind, "b")
		end
	]])
end)

test("a union of tables is narrowed by the field that tells them apart, also after an early return", function()
	analyze[[
		local type A = {Type = "a", x = number}
		local type B = {Type = "b", y = string}

		local function equal(o: A | B)
			if o.Type == "a" then return 1 end

			attest.equal(o.Type, "b")
			attest.equal(o, B)
		end

		local function not_equal(o: A | B)
			if o.Type ~= "a" then return 1 end

			attest.equal(o.Type, "a")
			attest.equal(o, A)
		end

		local function chain(o: A | B)
			if o.Type == "a" then return o.x end

			if o.Type == "b" then return o.y end

			return 3
		end
	]]
end)

test("a field that is one of several tables is narrowed by a field of it", function()
	analyze[[
		local type A = {Type = "a", a = number}
		local type B = {Type = "b", b = string}

		local function f(t: {x = A | B})
			if t.x.Type == "a" then
				attest.equal(t.x.a, _ as number)
			end
		end
	]]
end)

test("a value is not false after an early return on it or on a field of its field", function()
	analyze[[
		-- a field of a field is compared, the value that has the field is still what it is when the comparison is false
		local type A = {Type = "a"}
		local type B = {Type = "b"}
		local type T = {x = A | B}

		local function f(t: T | false)
			if not t or t.x.Type ~= "a" then return end

			attest.equal(t, _ as T)
		end
	]]
end)

test("a field that several tables of a union have is narrowed by a field of it", function()
	analyze[[
		-- the same when the table is one of several tables, each of which has the field
		local type A = {Type = "a", a = number}
		local type B = {Type = "b", b = string}
		local type C = {Type = "c", x = A | B}
		local type D = {Type = "d", x = false | A | B}

		local function f(t: C | D)
			if t.x and t.x.Type == "a" then
				attest.equal(t.x.a, _ as number)
			end

			if t.x and t.x.Type ~= "a" then
				attest.equal(t.x.b, _ as string)
			end
		end
	]]
end)

test("a method that all tables of a union have does not say which of them it is when its result is negated", function()
	analyze[[
		local type A = {Type = "a", IsNil = function=(self: any)>(boolean)}
		local type B = {Type = "b", IsNil = function=(self: any)>(boolean)}

		local function f(kv: {val = A | B})
			if not kv.val:IsNil() then
				attest.equal(kv.val.Type, _ as "a" | "b")
			end
		end
	]]
end)

test("a field narrows the table it is of, a union of tables to those with that field", function()
	analyze[[
		local type A = {Type = "a", x = number}
		local type B = {Type = "b", y = string}

		local function f(t: A | B)
			if t.Type == "a" then
				attest.equal(t.Type, "a")
				attest.equal(t.x, _ as number)
			end
		end
	]]
end)

test("a field that is one of several literals in one table of a union is narrowed to the one it is compared with", function()
	analyze[[
		local function f(x: {k = "a" | "b"} | {k = "c"})
			if x.k == "a" then attest.equal(x.k, "a") end
		end
	]]
end)

test("a union with a deferred type is narrowed by the members that the type is given later", function()
	analyze[[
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

test("a union with any in it is narrowed by the Type of its tables, and any stays", function()
	analyze[[
		local type A = {Type = "a", fa = number}
		local type B = {Type = "b", fb = number}
		local function f(x: A | B | any)
			if x.Type == "a" then
				attest.equal(x, _ as A | any)
			end
		end
	]]
end)

test("what is known of a field does not say that every value has the field", function()
	analyze[[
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
end)

test("a field that is true or false tells what another field is in both branches", function()
	analyze[[
		local x = _  as {foo = true, bar = 1337} | {foo = false, bar = 777}

		if x.foo then
			attest.equal(x.bar, 1337)
		else
			attest.equal(x.bar, 777)
		end
	]]
end)

-- TODO: might be a duplicate of "comparing the tag with a number leaves the table that has it, and the other one in the else"
test("comparing the tag with a number leaves only the table that has it", function()
	analyze[[
		local x = _  as {foo = true, bar = 1337, lol = "!?", kind = 1} | {foo = false, bar = 777, kind = 2}

		if x.kind == 2 then
			attest.equal(x, {foo = false, bar = 777, kind = 2})
		end
	]]
end)

test("comparing the tag with a number leaves the table that has it, and the other one in the else", function()
	analyze[[
		local x = _  as {foo = true, bar = 1337, lol = "!?", kind = 1} | {foo = false, bar = 777, kind = 2}

		if x.kind == 2 then
			attest.equal(x, {foo = false, bar = 777, kind = 2})
		else
			attest.equal(x.bar, 1337)
		end
	]]
end)

-- TODO: looks off, nothing checks that the else is not reached, it only throws an error at runtime
test("an or of two fields that covers every table of the union leaves all of them and nothing for the else", function()
	analyze[[
		local x = _  as {foo = true, bar = 1337, lol = "!?", kind = 1} | {foo = false, bar = 777, kind = 2}

		if x.kind == 2 or x.bar == 1337 then
			attest.equal(x.bar, _ as 1337 | 777)
		else
			error("shouldn't be reached")
		end
	]]
end)

test("a field that is not equal to its value in one table is its value in the other", function()
	analyze[[
		local x = _  as {foo = true, bar = 1337, lol = "!?", kind = 1} | {foo = false, bar = 777, kind = 2}

		if x.bar ~= 1337 then
			attest.equal(x.bar, 777)
		else
			attest.equal(x.bar, 1337)
		end
	]]
end)

test("some of the tables of a union are narrower than all of them, also when their structure makes them subsets of each other", function()
	local LString = require("nattlua.types.string").LString
	local analyzer = analyze[[
		local all = _ as {a = number | nil} | {}
	]]
	local all = variables.GetLocalOrGlobalValue(analyzer, LString("all"))
	local relation = require("nattlua.analyzer.refinement").Relation
	equal(relation(all, all:GetData()[1]), "new narrower")
	equal(relation(all, all), "same")
end)

-- TODO: looks off, only the tag that was compared is checked, not that x is the table with that tag
test("comparing the tag of a union of two tables leaves the tag as what it is compared with", function()
	analyze([[
		local type A = {Type = "human"}
		local type B = {Type = "cat"}

		local x: A | B

		if x.Type == "cat" then
			attest.equal(x.Type, "cat")
		end

		if x.Type == "human" then
			attest.equal(x.Type, "human")
		end
	]])
end)

-- TODO: might be a duplicate of "comparing the tag of a union of two tables leaves the tag as what it is compared with"
test("the Type of a union of two tables is the literal it is compared with", function()
	analyze[[
		local type A = {Type = "human"}
		local type B = {Type = "cat"}

		local x: A | B

		-- x.Type becomes a union of A.Type and B.Type
		--

		if x.Type == "human" then
			attest.equal(x.Type, "human")
		end
	]]
end)
