local variables = require("nattlua.analyzer.base.variables")

test("a number or string is a number when its type is number and both again after the if", function()
	analyze([[
		local a: number | string

		if type(a) == "number" then
			attest.equal(a, _ as number)
		end

		attest.equal(a, _ as number | string)
	]])
end)

test("type equal to and not equal to boolean splits a literal from true and false", function()
	analyze[[
		local a: 1 | false | true

		if type(a) == "boolean" then
			attest.equal(a, _ as boolean)
		end

		if type(a) ~= "boolean" then
			attest.equal(a, 1)
		else
			attest.equal(a, _ as boolean)
		end
	]]
end)

test("a type check for table inside a truthy check leaves only the table of a union with string and nil", function()
	analyze[[
		local x: string | {} | nil

		if x then
			if type(x) == "table" then
				attest.equal(x, {})
			end
		end
	]]
end)

test("type(x) of any is any type name, and what it is compared to says what x is", function()
	analyze[[
		local a = _ as any

		if type(a) == "number" then attest.equal(a, _ as number) end

		local b = _ as any | nil

		if type(b) == "number" then attest.equal(b, _ as number) end
	]]
end)

test("two variables that are given the same any are narrowed each on their own", function()
	analyze[[
		local function f(...: ...any)
			local a, b = ...

			if type(a) == "string" then
				attest.equal(a, _ as string)
				attest.equal(b, _ as any)
			end
		end
	]]
end)

test("type(x) narrows x to the values of that lua type", function()
	analyze[[
		local function f(x: string | number | nil)
			if type(x) == "number" then attest.equal(x, _ as number) end
		end
	]]
end)

-- TODO: might be a duplicate of "a field of a value that is its declared type is narrowed in the branch, and any to what it is compared with" in fields.lua
test("type(x) narrows any to that type", function()
	analyze[[
		local function f(x: any)
			if type(x) == "boolean" then
				attest.equal(x, _ as boolean)
			end
		end
	]]
end)

test("type(x) compared with a variable that is a constant narrows x like the constant does", function()
	analyze[[
		local function f(x: 1 | "1")
			local t = "number"

			if type(x) ~= t then attest.equal(x, "1") end
		end
	]]
end)

test("type(t[k]) narrows t[k] where k is a variable", function()
	analyze[[
		local args: List<|string | List<|string|>|>
		local x = _ as number

		if type(args[x]) == "string" then
			attest.equal(args[x], _ as string)
		else
			attest.equal(args[x], _ as nil | {[number] = nil | string})
		end
	]]
end)

-- x is T: a boolean that says that x is a T when it is true
test("a function that returns a guard narrows what it is given", function()
	analyze[[
		local type A = {kind = "a", a = number}
		local type B = {kind = "b", b = string}

		-- a function that returns a guard narrows what it is given
		local function is_a(x: A | B): x is A
			return x.kind == "a"
		end

		local function f(x: A | B)
			if is_a(x) then
				attest.equal(x, _ as A)
			else
				attest.equal(x, _ as B)
			end
		end
	]]
end)

test("a condition cast to a guard narrows to a type that is more than what the value was declared as", function()
	analyze[[
		local type Shape = {kind = string}
		local type Circle = Shape & {radius = number}

		-- a condition cast to a guard narrows to a type that is more than what the value was declared as
		local function f(s: Shape)
			if (s.kind == "circle") as s is Circle then
				attest.equal(s.radius, _ as number)
			end

			if not ((s.kind == "circle") as s is Circle) then return end

			attest.equal(s.radius, _ as number)
		end
	]]
end)

test("nil is not what the guard says, also when nil is unchecked", function()
	analyze[[
		local type Shape = {kind = string}
		local type Circle = Shape & {radius = number}

		-- nil is not what the guard says, also when nil is unchecked
		local function f(s: nil | Shape)
			§analyzer.config.unchecked_nil = true

			if s and (s.kind == "circle") as s is Circle then
				attest.equal(s, _ as Circle)
			end
		end
	]]
end)

test("self of a method is what is narrowed by a call of it", function()
	analyze[[
		local META = {}
		META.__index = META
		local type A = {kind = "a"}
		local type B = {kind = "b"}

		-- self of a method is what is narrowed by a call of it
		function META.IsA(self: A | B): self is A
			return self.kind == "a"
		end

		local function f(x: A | B)
			if META.IsA(x) then attest.equal(x, _ as A) end
		end
	]]
end)

test("a value does not have the fields of the guarded type after a return where the guard is true", function()
	analyze(
		[[
	    local type Shape = {kind = string}
	    local type Circle = Shape & {radius = number}

	    local function f(s: Shape)
	        if (s.kind ~= "circle") as s is Circle then return end

	        local r = s.radius
	    end
	]],
		"has no key \"radius\""
	)
end)

test("when each type is a subset of the other as the fields can be nil, the guard is what has more of them", function()
	analyze[[
		local type Type = {typename = string | nil}
		local type Record = Type & {fields = {[string] = Type | nil} | nil}

		local function f(t: Type)
			if (t as any).fields as t is Record then
				attest.equal(t.fields, _ as {[string] = Type | nil} | nil)
			end
		end
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a guard of one of the types of a union parameter is not what the others are after a return", function()
	analyze[[
		-- what a parameter is of a union is values of its types, a guard of one of the types is not what the others are
		local type F = {typename = "function" | nil, min_arity = number | nil}
		local type T = {typename = "tuple" | nil, size = number | nil}

		local function arity(t: F | T)
			if ((t as any).typename == "function") as t is F then return t.min_arity end

			return t.size
		end
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a local that holds a table written in the code is seen as the guarded type and can be given its fields", function()
	analyze[[
		-- a local of a declared type that holds a table written in the code is seen as the guarded type, and can be
		-- given its fields
		local type Type = {typename = string | nil}
		local type GenericType = Type & {typename = "generic" | nil, t = Type | nil}
		local val: Type = {}
		val.typename = "generic"

		if (val.typename == "generic") as val is GenericType then
			val.t = {}
			local t: Type | nil = val.t
		end
	]]
end)

test("a guard of a union whose members and the guarded type are subsets of each other is the guarded type", function()
	analyze[[
		-- a guard of a union whose members are subsets of the guarded type and the other way around, as fields that can
		-- be nil make them, is the guarded type for each of them
		local type Type = {typename = string | nil}
		local type GenericType = Type & {typename = "generic" | nil, typeargs = {[number] = Type | nil} | nil}
		local type RecordLikeType = Type & {fields = {[string] = Type | nil} | nil, meta_fields = {[string] = Type | nil} | nil}

		local function f(rec: GenericType | Type)
			if (rec as any).fields as rec is RecordLikeType then
				attest.equal(rec.meta_fields, _ as {[string] = Type | nil} | nil)
			end
		end
	]]
end)

test("what is written to a value the guard narrows is not written to the guarded type", function()
	analyze[[
		-- what is written to a value the guard narrows is not written to the guarded type, which other values of it are
		local type Type = {typename = "array" | "map" | nil}
		local type ArrayLikeType = Type & {elements = Type | nil, inferred_len = number | nil}

		local function f(a: {typename = "array"}, b: Type)
			local x: Type = a
			local t = math.random() > 0.5 and b or x

			if (t as any).elements as t is ArrayLikeType then
				t.inferred_len = nil
				attest.equal(t.inferred_len, nil)
			end
		end

		attest.equal<|ArrayLikeType.inferred_len, number | nil|>
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("the right side of and sees what a guard of a union on its left side says", function()
	analyze[[
		local type Type = {typename = string | nil}
		local type GenericType = Type & {typename = "generic" | nil, typeargs = {[number] = Type | nil} | nil}
		local type RecordLikeType = Type & {fields = {[string] = Type | nil} | nil, meta_fields = {[string] = Type | nil} | nil}

		local function f(rec: GenericType | Type)
			local x = ((rec as any).fields as rec is RecordLikeType) and rec.meta_fields
		end
	]]
end)

test("a method shared by the types of a union narrows what it is called on, however the method is written", function()
	analyze[[
		local META = {}
		META.__index = META
		local type A = {kind = "a", x = number, @MetaTable = META}
		local type B = {kind = "b", y = string, @MetaTable = META}
		local type C = {kind = "c", @MetaTable = META}

		-- the types of a union share the method, and what it is called on is self however the method is written
		function META.IsAB(self: A | B | C): self is (A | B)
			return self.kind == "a" or self.kind == "b"
		end

		function META:IsKind(kind: string)
			return self.kind == kind
		end

		function META.IsOne(self: A | B | C, n: number)
			return n == 1
		end

		local function f(x: A | B | C, n: 1 | 2)
			if x:IsAB() then
				attest.equal(x.kind, _ as "a" | "b")
			else
				attest.equal(x.kind, "c")
			end

			if x:IsKind("b") then attest.equal(x.y, _ as string) end

			if x:IsOne(n) then attest.equal(n, 1) else attest.equal(n, 2) end
		end
	]]
end)

test("a value that is never the guarded type is still what it was in a condition with the guard in it", function()
	analyze[[
		local type A = {kind = "a", x = number}
		local type B = {kind = "b", y = string}
		local type C = {kind = "c", z = string}

		local function is_a(x: A | B | C): x is A
			return x.kind == "a"
		end

		-- a B is never an A, it is still a B in a condition with the guard in it
		local function f(x: B | C, q: boolean)
			if is_a(x) and q then
				attest.equal(x.kind, _ as "b" | "c")
			else
				attest.equal(x.kind, _ as "b" | "c")
			end
		end
	]]
end)

test("a number or string is the number after an if on type(value) ~= number that returns", function()
	analyze[[
		local function f(val: number | string)
			if type(val) ~= "number" then return nil end

			attest.equal(val, _ as number)
		end
	]]
end)

test("a number or boolean is the number after an if on type(value) ~= number that returns", function()
	analyze[[
		local function f(val: number | boolean)
			if type(val) ~= "number" then return nil end

			attest.equal(val, _ as number)
		end
	]]
end)

test("a number or string is the number after an if on type(value) ~= number that throws", function()
	analyze[[
		local function f(val: number | string)
			if type(val) ~= "number" then error("not a number") end

			attest.equal(val, _ as number)
		end
	]]
end)

test("type(value) ~= number is the string in the if and the number in the else", function()
	analyze[[
		local function f(val: number | string)
			if type(val) ~= "number" then
				attest.equal(val, _ as string)
			else
				attest.equal(val, _ as number)
			end
		end
	]]
end)

test("a number or string is the number after an if on type(value) == string that throws", function()
	analyze[[
		local function f(val: number | string)
			if type(val) == "string" then error("a string") end

			attest.equal(val, _ as number)
		end
	]]
end)

test("type(x) == number on the left of and lets math.ceil round x, or else gives false", function()
	analyze[[
		local x: 1.5 | "STRING"
		local y = type(x) == "number" and math.ceil(x)
		attest.equal(y, _ as 2 | false)
	]]
end)

-- TODO: might be a duplicate of "type(t[k]) narrows t[k] where k is a variable"
test("type(list[x]) == string narrows the item, and the else has the list or nil", function()
	analyze[[
		local args: List<|string | List<|string|>|>

		local x =_ as number

		if type(args[x]) == "string" then
			attest.equal(args[x], _ as string)
		else
			attest.equal(args[x], _ as nil | {[number] = nil | string})
		end
	]]
end)
