test("table.insert of a number and then a string gives a list with the number first and the string second", function()
	analyze[[
		local tbl = {}
		table.insert(tbl, _ as number)
		table.insert(tbl, _ as string)
		attest.equal(tbl, {_ as number, _ as string})
	]]
end)

test("a second value that is inserted in one of several branches is one of them or nil", function()
	analyze[[
		local x = {666}

		if math.random() > 0.5 then
			table.insert(x, 1337)
		elseif math.random() > 0.5 then
			table.insert(x, 7777)
		elseif math.random() > 0.5 then
			table.insert(x, 555)
		end

		attest.equal(x[2], _ as 1337 | 7777 | 555 | nil)
	]]
end)

test("table.remove with an index returns the value there and moves the ones after it down", function()
	analyze[[
		local tbl = {"foo","bar","faz"}
		attest.equal(#tbl, 3)
		attest.equal(table.remove(tbl, 2), "bar")
		attest.equal(tbl, {"foo", "faz"})
	]]
end)

test("a value that is one of several is inserted once", function()
	analyze[[
		local t = {}
		table.insert(t, _ as "a" | "b")
		attest.equal(#t, 1)
		attest.equal(t[1], _ as "a" | "b")
	]]
end)

test("a table literal can be pushed to a list parameter", function()
	analyze[[
		local type T = {x = number}
		local function push(dst: {[number] = T})
			dst[#dst + 1] = {x = 1}
		end
		push({{x = 0} as T})
	]]
end)

test("a parameter can be pushed to a list of its type", function()
	analyze[[
		local type T = {x = number}
		local function push(dst: {[number] = T}, val: T)
			dst[#dst + 1] = val
		end
		push({{x = 0} as T}, {x = 1})
	]]
end)

test("table literals can be pushed to a list parameter in a numeric for loop", function()
	analyze[[
		local type T = {x = number}
		local function pushN(dst: {[number] = T}, n: number)
			for i = 1, n do
				dst[#dst + 1] = {x = i}
			end
		end
		pushN({{x = 0} as T}, 3)
	]]
end)

test("what is read from a list with a literal index can be pushed to another list", function()
	analyze[[
		local type T = {x = number}
		local function push(dst: {[number] = T}, src: {[number] = T})
			dst[#dst + 1] = src[1]
		end
		push({{x = 0} as T}, {{x = 1} as T})
	]]
end)

test("what is read from a list and passed through assert can be pushed to another list", function()
	analyze[[
		local type T = {x = number}
		local function merge(dst: {[number] = T}, src: {[number] = T})
			for i = 1, #src do
				dst[#dst + 1] = assert(src[i])
			end
		end
		merge({{x = 0} as T}, {{x = 1} as T})
	]]
end)

-- TODO: might be a duplicate of "what is read from a list in a loop up to its length is not nil and can be pushed to another list"
test("what a loop up to the length of a list reads from it can be pushed to another list", function()
	analyze([[
		local type T = {x = number}
		local dst: {[number] = T} = {{x = 0} as T}
		local src: {[number] = T} = {{x = 1} as T}
		for i = 1, #src do
			dst[#dst + 1] = src[i]
		end
	]])
end)

test("what a loop up to the length of a list parameter reads from it can be pushed to another parameter", function()
	analyze([[
		local type T = {x = number}
		local function merge(dst: {[number] = T}, src: {[number] = T})
			for i = 1, #src do
				dst[#dst + 1] = src[i]
			end
		end
		merge({{x = 0} as T}, {{x = 1} as T})
	]])
end)

test("what is read from a list of any in a loop up to its length can be pushed to a typed list", function()
	analyze([[
		local type T = {x = number}
		local function merge(dst: {[number] = T}, src: {[number] = any})
			for i = 1, #src do
				dst[#dst + 1] = src[i]
			end
		end
		merge({{x = 0} as T}, {{x = 1}})
	]])
end)

-- The zod pattern: helper function called from closure, deep in constructor chain
test("a list in a field can be pushed to by a helper that a closure stored in a constructed object calls", function()
	analyze([[
		local type Issue = {code = string, message = string}
		local type Payload = {issues = {[number] = Issue}}

		local function mergeIssues(source: {[number] = any}, dest: Payload)
			for i = 1, #source do
				dest.issues[#dest.issues + 1] = source[i]
			end
		end

		local type Internals = {
			parse = nil | function=(Payload)>(Payload),
			def = {[string] = any},
		}

		local type Schema = {
			_zod = Internals,
		}

		local function make_constructor(
			initializer: function=(any, any)>(nil)
		): function=({[string] = any})>(Schema)
			return function(def: {[string] = any}): Schema
				local inst: Schema = {
					_zod = {
						def = def,
					} as Internals,
				}
				initializer(inst, def)
				return inst
			end
		end

		local MySchema = make_constructor(function(inst: any, def: any)
			inst._zod.parse = function(payload: Payload): Payload
				local result: Payload = {
					issues = {{code = "a", message = "b"} as Issue},
				}
				mergeIssues(result.issues, payload)
				return payload
			end
		end)

		local s = MySchema({})
		local p: Payload = {issues = {{code = "x", message = "y"} as Issue}}
		if s._zod.parse then
			s._zod.parse(p)
		end
	]])
end)

test("table.remove gives the removed value and moves the ones after it down", function()
	analyze[[
		local t = {"a", "b", "c"}
		local r = table.remove(t, 2)
		attest.equal(r, "b")
		attest.equal(#t, 2)
		attest.equal(t[1], "a")
		attest.equal(t[2], "c")
		attest.equal(t[3], nil)
	]]
end)

test("a function that calls itself can take the keys of a path with table.remove to set a nested field", function()
	analyze[[
		local function set_recursive(t, path, value)
			local key = table.remove(path, 1)
			if not path[1] then
				t[key] = value
			else
				t[key] = t[key] or {}
				set_recursive(t[key], path, value)
			end
		end

		local data = {}
		set_recursive(data, {"a", "b", "c"}, 42)
		attest.equal(data.a.b.c, 42)

		local data2 = {}
		set_recursive(data2, {"x", "y"}, "final")
		attest.equal(data2.x.y, "final")
	]]
end)

test("the length of a list does not change what is removed from it later", function()
	analyze[[
		local a = _ as List<|string|>
		local n = #a
		attest.equal(table.remove(a), _ as nil | string)
		local b = _ as List<|string|>

		if #b == 0 then attest.equal(table.remove(b), _ as nil | string) end
	]]
end)

test("what is read from a list in a loop up to its length is not nil and can be pushed to another list", function()
	analyze[[
		local type T = {x = number}
		local dst: {[number] = T} = {{x = 0} as T}
		local src: {[number] = T} = {{x = 1} as T}
		for i = 1, #src do
			dst[#dst + 1] = src[i]
			attest.equal(src[i], _ as T)
		end
	]]
end)

test("table.insert in a list that is declared as a list or nil is not an error", function()
	local diagnostics = diagnose[[
		local t: List<|number|> | nil = {}
		table.insert(t, 1)
	]]
	equal(#diagnostics, 0)
end)
