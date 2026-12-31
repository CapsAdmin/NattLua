test("reading a table with literal string keys by any string gives any of its values or nil", function()
	analyze[[
		local tbl = {
			[ '"' ] = 1,
			[ "0" ] = 2,
		}

		local key: string
		local val = tbl[key]
		attest.equal(val, _ as 1 | 2 | nil)
	]]
end)

test("non literal keys are treated as literals when used multiple times in the same scope", function()
	analyze[[
		local foo: string
		local bar: string

		local a = {}
		a[foo] = a[foo] or {}
		a[foo][bar] = a[foo][bar] or 1

		attest.equal(a[foo][bar], 1)
	]]
end)

test("a key that is cast to string or string reads any of the values or nil in an untyped function", function()
	analyze[[
		local lol = {
			foo = true,
			bar = false,
			lol = 1,
		}

		local function test(token)
			-- here token is, string | string, but it should be string when being used as key
			return lol[token]
		end

		local x = test(lol as string | string)
		attest.equal(x, _ as 1 | true | false | nil)
	]]
end)

test("any number reads the value of the number key, and any string reads the values of the named fields or nil", function()
	analyze[[
		local function foo(tbl: {
			[number] = true,
			foo = true,
			bar = false,
		})
			local x = tbl[_ as number]
			local y = tbl[1]
			local z = tbl[_ as string]
			attest.equal(x,y)
			attest.equal(z, _ as nil | boolean)
		end
	]]
end)

test("what is assigned last with a number variable as the key is what the same variable reads", function()
	analyze[[
		local lol: number
		local t = {}

		t[lol] = 1
		t[lol] = 2
		attest.equal(t[lol], 2)
	]]
end)

test("a key that is one of two names reads the value of either field", function()
	analyze[[
		local tbl = {}
		tbl.foo = true
		tbl.bar = false

		local key = _ as "foo" | "bar"
		attest.equal<|tbl[key], true | false|>
	]]
end)

test("calling a function read by any string returns what any of them returns, also when they may throw", function()
	analyze[[
		local throw = function() error("!") end

		local map = {
			foo = function() if math.random() > 0.5 then throw() end return 1 end,
			bar = function() if math.random() > 0.5 then throw() end return 2 end,
		}

		local function main()
			local x = map[_ as string]
			if x then
				local val = x()
				return val
			end
			error("nope")
		end

		attest.equal(main(), _ as 1 | 2)
	]]
end)

test("any string reads any from a table declared with any as key and value", function()
	analyze[[
		local type t = {[any] = any}
		attest.equal(t["foo" as string], _ as any)
	]]
end)

test("any number reads the values of all keys that are unions of numbers, or nil", function()
	analyze[[
		local lookup = {
			[_ as 1 | 2] = "foo",
			[_ as 1337 | 155] = "bar",
		}

		attest.equal(lookup[_ as number], _ as "foo" | "bar" | nil)
	]]
end)

test("what is written with a number that is not known may be found with a known number", function()
	analyze[[
		local x = {}
		x[_ as number] = 1337
		attest.equal(x[5], _ as nil | 1337)
	]]
end)

test("reading known fields with a string that is not known is any of their values or nil", function()
	analyze[[
		local type_func_map = {
			[ "nil"     ] = true,
			[ "table"   ] = "lol",
			[ "string"  ] = 1337,
			[ "number"  ] = false,
			[ "boolean" ] = true,
		}

		attest.equal(type_func_map[_ as string], _ as true | "lol" | 1337 | false | nil)
	]]
end)

test("finding a value with one string does not mean that another string finds one", function()
	analyze[[
		local tbl = {
			foo = true,
			bar = true,
		}
		local key: string

		if tbl[key] then
			local key: string
			local xx = tbl[key]
			attest.equal(xx, _  as nil | true)
			local key2: string
			local xx = tbl[key2]
			attest.equal(xx, _  as nil | true)
		end
	]]
end)

test("finding a value with one number does not mean that another number finds one", function()
	analyze[[
		local tbl = {
			[1] = true,
			[2] = true,
		}
		local key: number

		if tbl[key] then
			local key: number
			local xx = tbl[key]
			attest.equal(xx, _  as nil | true)
			local key2: number
			local xx = tbl[key2]
			attest.equal(xx, _  as nil | true)
		end
	]]
end)

-- TODO: looks off, why it is only for when there is a jit is not known
test("finding a value with a string or number that is in no variable does not mean that the next one finds one", function()
	if jit then
		analyze[[
	        local tbl = {
	            foo = true,
	            bar = true,
	        }
	        if tbl[_ as string] then
	            local xx = tbl[_ as string]
	            attest.equal(xx, _  as nil | true)
	        end
	    ]]
		analyze[[
	        local tbl = {
	            [1] = true,
	            [2] = true,
	        }
	        if tbl[_ as number] then
	            local xx = tbl[_ as number]
	            attest.equal(xx, _  as nil | true)
	        end
	    ]]
	end
end)

test("reading a list with a key that is any is one of its values or nil", function()
	analyze[[
		local tbl = {1, 2}
		local x = tbl[_ as any]
		attest.equal(x, _ as 1 | 2 | nil)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("nested tables can be created lazily with keys we know nothing about", function()
	analyze[[
		local cache = {}

		local function add(section: any, key: any, subkey: any)
			cache[section] = cache[section] or {}
			cache[section][key] = cache[section][key] or {}
			cache[section][key][subkey] = true
		end
	]]
end)

-- TODO: might be a duplicate of "what is written to t[k] is only known as long as k has the same value"
test("a table that is written with a key that is any is found with the same key and can be written to", function()
	analyze[[
		local cache = {}
		local section = _ as any
		local key = _ as any
		cache[section] = {}
		attest.equal(cache[section], {})
		cache[section][key] = true
	]]
end)

test("reading a table that has a range as key with a number we know nothing about can be nil", function()
	analyze[[
		local type T = {[0 .. 9] = number}
		local type w = T[number]
		attest.equal<|w, nil | number|>
		local t = _ as {[1 .. inf] = string}
		attest.equal(t[_ as number], _ as nil | string)
	]]
end)

test("what is written to t[k] is only known as long as k has the same value", function()
	analyze[[
		local cache = {}
		local k = _ as any
		cache[k] = {}
		attest.equal(cache[k], {})
		k = _ as any
		attest.equal(cache[k], _ as nil | {})
	]]
end)

test("what is written to t[k] may not be found when k may have been assigned in a branch", function()
	analyze[[
		local cache = {}
		local k = _ as any
		cache[k] = {}

		if _ as boolean then
			k = _ as any
		end

		attest.equal(cache[k], _ as nil | {})
	]]
end)

test("what is written to t[k] may not be found after calling a function that assigns k", function()
	analyze[[
		local cache = {}
		local k = _ as any
		cache[k] = {}

		local function change()
			k = _ as any
		end

		change()
		attest.equal(cache[k], _ as nil | {})
	]]
end)

test("narrowing the variable that is used as a key does not make it another key", function()
	analyze[[
		local cache = {}
		local k = _ as any
		cache[k] = {}

		if k then
			attest.equal(cache[k], {})
		end

		local s = _ as string | nil
		if s then
			cache[s] = 1
			if s ~= "a" then
				attest.equal(cache[s], 1)
			end
		end
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("writing and reassigning the key many times does not run into the mutation limit", function()
	analyze[[
		local cache = {}
		local k = _ as any

		for i = 1, 60 do
			k = _ as any
			cache[k] = i
		end
	]]
end)

test("reading with a string that is not the key that was written might not find anything", function()
	analyze[[
		local k = _ as string
		local k2 = _ as string
		local m = {a = "x"}
		m[k] = "y"
		attest.equal(m[k], "y")
		attest.equal(m[k2], _ as "y" | nil)
	]]
end)

test("a constructor with a key that is a string that is not known is a string or nil when read with another one", function()
	analyze[[
		local quote = _ as string
		local map = {["\n"] = "\\n", [quote] = "\\" .. quote}
		local c = _ as string
		local found = map[c]
		attest.equal(found, _ as nil | string)
	]]
end)

test("a value that is set with a key that is one of several may not be set for each of them", function()
	analyze[[
		local function f(k: "a" | "b")
			local t = {}
			t[k] = true
			attest.equal(t.a, _ as true | nil)
			attest.equal(t.b, _ as true | nil)
		end
	]]
end)

test("writing with a key that is one of several leaves each of the fields as it was or as what is written", function()
	analyze[[
		local function f(k: "a" | "b")
			local t = {a = 1, b = 2}
			t[k] = 5
			attest.equal(t.a, _ as 1 | 5)
			attest.equal(t.b, _ as 2 | 5)
		end
	]]
end)

test("what is written in a loop over a list of keys that are one of several may not be there", function()
	analyze[[
		local function f(list: List<|"a" | "b"|>)
			local t = {}

			for _, k in ipairs(list) do
				t[k] = true
			end

			attest.equal(t.a, _ as true | nil)
		end
	]]
end)

test("a table made outside of a function that fills it in may have the string key the next time it is called", function()
	analyze[[
		local cache = {}
		local function get(key: string)
			attest.equal(cache[key] == nil, _ as boolean)
			cache[key] = 1
		end
	]]
end)

test("a table made outside of a function that fills it in may have a key that is one of several the next time", function()
	analyze[[
		local cache = {}
		local function get(key: "a" | "b")
			attest.equal(cache[key] == nil, _ as boolean)
			cache[key] = false
		end
	]]
end)

test("reading with a key that is one of several is nil for the keys the table does not have", function()
	analyze[[
		local A = {a = 1, b = 2}
		local function f(key: "a" | "b" | "c")
			attest.equal(A[key], _ as 1 | 2 | nil)
		end
	]]
end)

test("a key that is not known and is kept nowhere is not the same as another one", function()
	analyze[[
		local function f() return _ as number end
		local function g() return _ as number end
		local t = {}
		t[f()] = 1
		t[g()] = 2
		attest.equal(t[f()], _ as 1 | 2 | nil)
		local s = {}
		s[_ as string] = "a"
		attest.equal(s[g() .. ""], _ as "a" | nil)
	]]
end)

test("a range that is partly outside of the keys, or too long to look up key by key, has what the keys in it have", function()
	analyze[[
		local type T = {[0 .. 2] = number}
		attest.equal<|T[-inf .. 2], nil | number|>
		local type Big = {[0 .. 287] = string}
		attest.equal<|Big[0 .. 287], string|>
		attest.equal<|Big[0 .. 300], nil | string|>
		local type Lit = {[1] = "a", [500] = "b"}
		attest.equal<|Lit[0 .. 200], nil | "a"|>
	]]
end)

test("a key that is one of several numbers is each of them", function()
	analyze[[
		local type U = {[0 | number] = string}
		attest.equal<|U[0 .. inf], nil | string|>
		attest.equal<|U[0 .. 300], string|>
	]]
end)

test("reading with a range can be nil when the keys are whole numbers, but not when ranges cover all of it", function()
	analyze[[
		-- a range is every number in it, so keys that are whole numbers do not cover it, a key between them is nil
		local map = {}
		local function a() return 1 end
		for i = 0, 255 do map[i] = a end
		local function byte(): 0 .. 255 return 1 end
		attest.equal(map[byte()], _ as nil | a)
		attest.equal(map[_ as 0.5 .. 1.5], _ as nil | a)

		-- ranges that are keys cover it when they have all of it between them
		local type R = {[0 .. 1] = string, [1 .. 3] = number, [3.5 .. 4] = boolean}
		attest.equal<|R[0 .. 3], number | string|>
		attest.equal<|R[0 .. 4], nil | boolean | number | string|>

		local partial = {}
		for i = 0, 254 do partial[i] = "x" end
		attest.equal(partial[byte()], _ as nil | "x")
	]]
end)

test("what is written to t[i + 1] is what is read of t[i + 1], and t[i] is another field", function()
	analyze[[
		local function f(i: number)
			local t = {}
			t[i] = 1
			t[i + 1] = "x"
			attest.equal(t[i + 1], "x")
			attest.equal(t[i], 1)
		end
		f(_ as number)
	]]
end)

test("a cache made outside of the function has what an earlier call put there, also when its keys are tables", function()
	analyze(
		[[
	    local type K = {name = string}
	    local cache = {}

	    local function get(k: K)
	        if cache[k] then local x: number = "analyzed" end
	        cache[k] = true
	    end
	]],
		"string.-does not match.-number"
	)
end)

test("a cache made inside of the function has nothing for a key that is a table", function()
	analyze[[
		local type K = {name = string}

		local function get(k: K)
			local cache = {}
			attest.equal(cache[k], nil)
		end
	]]
end)

test("a cache made outside of the function has what an earlier call put there when its keys are one of several tables", function()
	analyze(
		[[
	    local type K = {name = string} | {id = number}
	    local cache = {}

	    local function get(k: K)
	        if cache[k] then local x: number = "analyzed" end
	        cache[k] = true
	    end
	]],
		"string.-does not match.-number"
	)
end)

test("a declared map made outside of the function can have been given the key somewhere else", function()
	analyze[[
		local type A = {Type = "a", x = number}
		local type B = {Type = "b", y = number}
		local map: Map<|A | B, A | B|> = setmetatable({}, {__mode = "k"})
		local function set(k: A | B, v: A | B) map[k] = v end
		local function get(k: A | B) attest.equal(map[k], _ as nil | A | B) end
	]]
end)
