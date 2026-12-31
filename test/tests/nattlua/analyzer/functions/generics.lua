test("a generic function without a return type returns what its body sees, any for a parameter of type T: any", function()
	analyze[[
		local function foo<|A: any, B: any|>(a: A, b: B)
			-- the body sees what A and B are declared as, the call is what decides what they are
			attest.equal(a, _ as any)
			attest.equal(b, _ as any)
			return a, b
		 end

		 -- without a return type what is returned is what the body sees
		 local x,y = foo<|number, number|>(1, 2)
		 attest.equal(x, _ as any)
		 attest.equal(y, _ as any)
	]]
end)

test("several return types that are type parameters are what the call gives or what the arguments are", function()
	analyze[[
		local function foo<|A: any, B: any|>(a: A, b: B): (A, B)
			attest.equal(a, _ as any)
			return a, b
		end

		-- the return type says what the call gives
		local x, y = foo<|number, number|>(1, 2)
		attest.equal(x, _ as number)
		attest.equal(y, _ as number)
		local i, j = foo(1, "a")
		attest.equal(i, _ as number)
		attest.equal(j, _ as string)
	]]
end)

test("type arguments can be a type and a range that make up the table a parameter is", function()
	analyze[[
		local function Array<|T: any, Size: number|>(init: nil | {[Size] = T})
			attest.equal<|T, string|>
			attest.equal<|Size, 1..10|>
			attest.subset_of(init, _ as nil | {[Size] = T})
			return init
		end

		local arr = Array<|string, 1..10|>({"hello", "world"})
		attest.subset_of(arr, _ as nil | {[1..10] = string})
	]]
end)

-- TODO: might be a duplicate of "type arguments can be a type and a range that make up the table a parameter is"
test("type arguments can be a type and a range in a call in a do block", function()
	analyze[[
		local function Array<|T: any, Size: number|>(init: nil | {[Size] = T})
			attest.equal<|T, string|>
			attest.equal<|Size, 1..10|>
			attest.subset_of(init, _ as nil | {[Size] = T})
			return init
		end

		do
			local arr = Array<|string, 1..10|>({"hello", "world"})
			attest.subset_of(arr, _ as nil | {[1..10] = string})
		end
	]]
end)

test("a returned table that is made in the body has the type argument as its values", function()
	analyze[[
		local function sorted_keys<|A: any, B: any|>(m: {[A] = B}): ({[number] = A})
			local keys = {}

			for k, _ in pairs(m) do
				table.insert(keys, k)
			end

			table.sort(keys)
			return keys
		end

		local keys = sorted_keys<|string, string|>({foo = "123", bar = "123", faz = "123"})
		attest.equal<|keys, {[number] = string}|>
	]]
end)

test("the type parameters of a call that does not give them are what the arguments are", function()
	analyze[[
		local function id<|T: any|>(x: T): T return x end
		attest.equal(id(1), _ as number)
		attest.equal(id("a"), _ as string)
		attest.equal(id(true), _ as boolean)
		attest.equal(id<|1|>(1), _ as 1)
	]]
end)

test("a type parameter that is declared as ref keeps the literal value of the argument", function()
	analyze[[
		local function id<|T: ref any|>(x: T): T return x end
		attest.equal(id(1), _ as 1)
	]]
end)

test("type parameters are inferred from the keys and values of a table or a list", function()
	analyze[[
		local function keys<|K: any, V: any|>(xs: {[K] = V}): List<|K|>
			local ks = {}
			for k in pairs(xs) do table.insert(ks, k) end
			return ks
		end
		attest.equal(keys(_ as {[string] = number}), _ as List<|string|>)
		attest.equal(keys({a = 1, b = 2}), _ as List<|string|>)

		local function first<|T: any|>(xs: List<|T|>): T | nil return xs[1] end
		attest.equal(first(_ as List<|number|>), _ as number | nil)
		attest.equal(first({"a", "b"}), _ as string | nil)
	]]
end)

test("a type parameter in a union with nil is inferred without the nil", function()
	analyze[[
		local function or_default<|T: any|>(x: T | nil, d: T): T return x or d end
		attest.equal(or_default(_ as number | nil, 2), _ as number)
	]]
end)

test("a type parameter is inferred from what a given function returns", function()
	analyze[[
		local function map<|A: any, B: any|>(xs: List<|A|>, f: function=(A)>(B)): List<|B|> return {} end
		attest.equal(map(_ as List<|number|>, function(x: number): string return tostring(x) end), _ as List<|string|>)
	]]
end)

test("a type parameter is inferred from varargs and in a call of a function in a table", function()
	analyze[[
		local function sum<|T: any|>(...: T): T return (...) end
		attest.equal(sum(1, 2, 3), _ as number)

		local M = {}
		function M.id<|T: any|>(x: T): T return x end
		attest.equal(M.id(1), _ as number)
	]]
end)

test("type arguments are those of the call, not of a call it is in", function()
	analyze[[
		local function id<|T: any|>(x: T): T return x end
		local function wrap(y: number) return id(y) end
		attest.equal(wrap(1), _ as number)
		local function outer<|U: any|>(u: U) return id<|string|>("s") end
		attest.equal(outer<|number|>(1), _ as string)
	]]
end)

test("the body of a generic function can narrow a parameter and throw like that of other functions", function()
	analyze[[
		local function unwrap<|T: any|>(x: T | nil): T
			if x then return x end
			error("nil")
		end
		attest.equal(unwrap(_ as number | nil), _ as number)
	]]
end)

test("a type parameter with a constraint is what the call gives and not the constraint", function()
	analyze[[
		local type Circle = {area = number, r = number}
		local function largest<|S: {area = number}|>(shapes: List<|S|>): S | nil
			local max = 0
			local largest: S | nil = nil
			for _, s in ipairs(shapes) do
				if s.area >= max then
					max = s.area
					largest = s
				end
			end
			return largest
		end
		attest.equal(largest(_ as List<|Circle|>), _ as Circle | nil)
	]]
end)

-- TODO: looks off, the expected error does not say which key is missing, it should name area
test("an inferred type that lacks a field of the constraint is an error", function()
	analyze(
		[[
	    local function largest<|S: {area = number}|>(s: S): S return s end
	    largest(_ as {r = number})
	]],
		"{no_key}"
	)
end)

-- TODO: looks off, the expected error does not say which key is missing, it should name area
test("a type argument that lacks a field of the constraint is an error", function()
	analyze(
		[[
	    local function largest<|S: {area = number}|>(s: S): S return s end
	    largest<|{r = number}|>(_ as {r = number})
	]],
		"{no_key}"
	)
end)

test("a generic function with no body is the type of a function that is generic", function()
	analyze[[
		local type Id = function<|T: any|>(x: T): T end
		local f = _ as Id
		attest.equal(f(1), _ as number)
		attest.equal(f("a"), _ as string)
		local r = {cb = f}
		attest.equal(r.cb(true), _ as boolean)

		local type Cmp = function<|T: any|>(a: T, b: T): boolean end
		local c = _ as Cmp
		attest.equal(c(1, 2), _ as boolean)
	]]
end)

test("a call with type arguments is runtime code and so are its arguments, also in a table constructor", function()
	analyze[[
		-- f<|T|>(x) is a call in the code, x is code too
		local function unwrap<|T: any|>(x: T | nil): T
			if x then return x end
			error("nil")
		end
		attest.equal(unwrap<|number|>(_ as number | nil), _ as number)
		local t = {a = unwrap<|string|>(_ as string | nil), [2] = unwrap<|number|>(tonumber("1") or 0)}
		attest.equal(t.a, _ as string)
		attest.equal(t[2], _ as number)
	]]
end)

test("a function expression and a function that is declared in a table can be generic", function()
	analyze[[
		local id = function<|T: any|>(x: T): T return x end
		attest.equal(id(1), _ as number)
		attest.equal(id("a"), _ as string)
		local M = {}
		function M.id<|T: any|>(x: T): T return x end
		attest.equal(M.id(true), _ as boolean)
	]]
end)

test("a parameter is its constraint in the body, and what is returned has the other fields of the argument", function()
	analyze[[
		local type Type = {typename = string, typeid = number}

		local function a_type<|T: Type|>(t: T): T
			attest.equal(t.typename, _ as string)
			t.typeid = 5
			return t
		end

		local v = a_type({typename = "x", typeid = 1, args = {}})
		attest.equal<|typeof v.args, {}|>
	]]
end)

test("the body can not read a field that the constraint does not have, also when the argument has it", function()
	analyze(
		[[
	    local type Type = {typename = string, typeid = number}
	    local function a_type<|T: Type|>(t: T): T return t.args end
	    a_type({typename = "x", typeid = 1, args = {}})
	]],
		"has no key \"args\""
	)
end)

-- TODO: looks off, the expected error only says which return value it is, not what does not match
test("returning a new table that only fits the constraint is an error when the return type is the type parameter", function()
	analyze(
		[[
	    local type Type = {typename = string, typeid = number}
	    local function a_type<|T: Type|>(t: T): T return {typename = "a", typeid = 1} end
	    a_type({typename = "x", typeid = 1, args = {}})
	]],
		"return #1"
	)
end)

test("a ref parameter with a type parameter is the table that is given, and what the body writes reaches the caller", function()
	analyze[[
		local type Type = {typename = string, typeid = number}

		local function a_type<|T: Type|>(t: ref T): T
			attest.equal(t.typename, "x")
			t.typeid = 5
			return t
		end

		local x = {typename = "x", typeid = 1, args = {}}
		local v = a_type(x)
		attest.equal(x.typeid, 5)
		attest.equal(v.typeid, 5)
	]]
end)

test("the return type of a generic function can be a type function of its type parameters", function()
	analyze[[
		local type function Wrapper<|T: any, E: any|>
			return {
				["ok"] = true,
				["value"] = T,
			} | {
				["ok"] = false,
				["error"] = E,
			}
		end

		local function ok<|T: any|>(value: T): Wrapper<|T, any|>
			return {ok = true, value = value}
		end

		local r = ok<|number|>(42)
		attest.equal<|r, Wrapper<|number, any|>|>
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a generic function that returns a type function of its type parameter can be called through a module table", function()
	analyze[[
		local type function Wrapper<|T: any, E: any|>
			return {
				["ok"] = true,
				["value"] = T,
			} | {
				["ok"] = false,
				["error"] = E,
			}
		end

		local M = {}

		local function ok<|T: any|>(value: T): Wrapper<|T, any|>
			return {ok = true, value = value}
		end
		M.ok = ok

		-- Call through the module table
		local r = M.ok<|number|>(42)
	]]
end)

-- TODO: might be a duplicate of "a generic function without a return type returns what its body sees, any for a parameter of type T: any"
test("a generic function without a return type gives any for each value it returns", function()
	analyze[[
		local function foo<|A: any, B: any|>(a: A, b: B)
			return a, b
		end
		local x,y = foo<|number, number|>(1, 2)
		attest.equal(x, _ as any)
		attest.equal(y, _ as any)
	]]
end)

-- TODO: might be a duplicate of "a returned table that is made in the body has the type argument as its values"
test("a returned table with the keys of the argument has the type argument as its values", function()
	analyze[[
		local function sorted_keys<|A: any, B: any|>(m: {[A] = B}): ({[number] = A})
			local keys = {}
			for k, _ in pairs(m) do
				table.insert(keys, k)
			end
			table.sort(keys)
			return keys
		end

		local keys = sorted_keys<|string, string|>({foo = "123", bar = "123", faz = "123"})
		attest.equal<|keys, {[number] = string}|>
	]]
end)

-- TODO: might be a duplicate of "the type parameters of a call that does not give them are what the arguments are"
test("a return type that is only the type parameter is what the argument is", function()
	analyze[[
		local function identity<|T: any|>(value: T): T
			return value
		end
		local x = identity(42)
		attest.equal(x, _ as number)
	]]
end)

test("a return type that is the type parameter in parentheses is what the argument is", function()
	analyze[[
		local function identity<|T: any|>(value: T): (T)
			return value
		end
		local x = identity(42)
		attest.equal(x, _ as number)
	]]
end)

test("a type parameter in a table in the return type is what the argument is", function()
	analyze[[
		local function wrap<|T: any|>(value: T): ({["v"] = T})
			return {v = value}
		end
		local x = wrap(42)
		attest.equal(x.v, _ as number)
	]]
end)

-- TODO: might be a duplicate of "several return types that are type parameters are what the call gives or what the arguments are"
test("a type parameter that is returned twice is what the argument is in both values", function()
	analyze[[
		local function dup<|T: any|>(value: T): (T, T)
			return value, value
		end
		local x, y = dup(42)
		attest.equal(x, _ as number)
		attest.equal(y, _ as number)
	]]
end)

-- TODO: looks off, err is never called
test("a generic function can take a type function of its type parameters and return only one of them", function()
	analyze[[
		local type function Wrapper<|T: any, E: any|>
			return {
				["ok"] = true,
				["value"] = T,
			} | {
				["ok"] = false,
				["error"] = E,
			}
		end

		local function ok<|T: any|>(value: T): Wrapper<|T, any|>
			return {ok = true, value = value}
		end

		local function err<|E: any|>(error: E): Wrapper<|any, E|>
			return {ok = false, error = error}
		end

		local function unwrap<|T: any, E: any|>(result: Wrapper<|T, E|>): T
			if result.ok then
				return result.value as T
			end
			error("unwrap failed" as any)
		end

		local r = ok<|number|>(42)
		local val = unwrap<|number, any|>(r)
		attest.equal(val, _ as number)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a generic function can call another one with its own type parameter when both return a type function", function()
	analyze[[
		local type function Wrapper<|T: any, E: any|>
			return {
				["ok"] = true,
				["value"] = T,
			} | {
				["ok"] = false,
				["error"] = E,
			}
		end

		local function ok<|T: any|>(value: T): Wrapper<|T, any|>
			return {ok = true, value = value}
		end

		-- map calls ok internally with a different type parameter
		local function map<|T: any, U: any, E: any|>(
			result: Wrapper<|T, E|>,
			fn: function=(T)>(U)
		): Wrapper<|U, E|>
			if result.ok then
				return ok<|U|>(fn(result.value))
			end
			return {ok = false, error = result.error}
		end

		local r = ok<|number|>(42)
		local r2 = map<|number, string, any|>(r, function(n: number): string
			return tostring(n)
		end)
	]]
end)

test("results of a generic function can be given in a list to one that returns a list of their values", function()
	analyze[[
		local type function Wrapper<|T: any, E: any|>
			return {
				["ok"] = true,
				["value"] = T,
			} | {
				["ok"] = false,
				["error"] = E,
			}
		end

		local function ok<|T: any|>(value: T): Wrapper<|T, any|>
			return {ok = true, value = value}
		end

		local function collect<|T: any, E: any|>(
			results: List<|Wrapper<|T, E|>|>
		): Wrapper<|List<|T|>, E|>
			local values = {} as List<|T|>
			for i = 1, #results do
				local r = assert(results[i])
				if not r.ok then
					return {ok = false, error = r.error}
				end
				values[i] = r.value
			end
			return ok<|List<|T|>|>(values)
		end

		local batch = collect<|number, string|>({
			[1] = ok<|number|>(1),
			[2] = ok<|number|>(2),
			[3] = ok<|number|>(3),
		})
		attest.equal(batch, _ as Wrapper<|List<|number|>, string|>)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("the type inferred from a table in a field declared as T or nil is T, so the result can be given other keys", function()
	analyze[[
		-- a table read from a field declared as T | nil is a table of T, and what is inferred from it is T
		local type Prios = {[string] = number | nil}
		local function copy<|T: any|>(t: T): T
			return t
		end
		local m = {} as {prios = Prios | nil}
		m.prios = {a = 1}
		local c = copy(m.prios)
		c["unknown"] = -10
	]]
end)
