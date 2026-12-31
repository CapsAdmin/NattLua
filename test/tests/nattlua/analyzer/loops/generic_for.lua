test("pairs on a table that is known goes over all of it", function()
	analyze[[
		local tbl = {1,2,3}
		local key_sum = 0
		local val_sum = 0

		for key, val in pairs(tbl) do
			key_sum = key_sum + key
			val_sum = val_sum + val
		end

		attest.equal(key_sum, 6)
		attest.equal(val_sum, 6)
	]]
end)

test("ipairs on a list that is known goes over all of it", function()
	analyze[[
		local sum = 0

		for i, num in ipairs({10, 20}) do
			sum = sum + i + num
		end

		attest.equal(sum, 33)
	]]
end)

test("pairs gives the keys and values that are known", function()
	analyze[[
		local t = {foo = true}
		for k,v in pairs(t) do
			attest.equal(k, _ as "foo")
			attest.equal(v, _ as true)
		end
	]]
end)

test("pairs on a map gives what its keys and values are declared as", function()
	analyze[[
		local tbl:{[number] = number} = {1,2,3}

		for key, val in pairs(tbl) do
			attest.equal(key, _ as number)
			attest.equal(val, _ as number)
		end
	]]
end)

-- TODO: looks off, it is pending without a reason
test("ipairs on a list of numbers gives any number", function()
	pending[[
		local tbl = {1,2,3} as {[number] = number}
		local key_sum = 0
		local val_sum = 0

		for key, val in ipairs(tbl) do
			key_sum = key_sum + key
			val_sum = val_sum + val

			attest.equal(key, _ as number)
			attest.equal(val, _ as number)
		end

		attest.equal(key_sum, _ as number | 0)
		attest.equal(val_sum, _ as number | 0)
	]]
end)

test("pairs on any gives any", function()
	analyze[[
		local key, val

		for k,v in pairs(Any()) do
			key = k
			val = v
		end

		attest.equal(key, _ as any | nil)
		attest.equal(val, _ as any | nil)
	]]
end)

-- TODO: looks off, k is any, but the index that ipairs gives is always a number
test("ipairs on any gives any, and is analyzed twice", function()
	analyze([[
		local type i = 0
		for k,v in ipairs(_ as any) do
			attest.equal(k, _ as any)
			attest.equal(v, _ as any)

			type i = i + 1
		end

		attest.equal<|i, 2|>
	]])
end)

test("the body is analyzed twice when it is not known how many times it runs, with gmatch", function()
	analyze[[
		local vr = nil
		local type i = 1

		for p in string.gmatch(_ as string, ".") do
			if p == "n" then
				if i == 1 then
					attest.equal(vr, _ as nil)
				elseif i == 2 then
					attest.equal(vr, _ as "s" | nil)
				end
			elseif p == "F" then
				vr = "s"
			end

			type i = i + 1
		end
		attest.equal<|i, 3|>
	]]
end)

test("the body is analyzed twice when it is not known how many times it runs, with pairs", function()
	analyze[[
		local vr = nil
		local type i = 1

		for p, v in pairs(_ as {[string] = number}) do
			if p == "n" then
				if i == 1 then
					attest.equal(vr, _ as nil)
				elseif i == 2 then
					attest.equal(vr, _ as "s" | nil)
				end
			elseif p == "F" then
				vr = "s"
			end

			type i = i + 1
		end

		attest.equal<|i, 3|>
	]]
end)

-- TODO: looks off, p is a number, so it is never "n" or "F", the attests on vr never run and vr is never written to
test("the body is analyzed twice when it is not known how many times it runs, with ipairs", function()
	analyze[[
		local vr = nil
		local type i = 1

		for p, v in ipairs(_ as {[number] = number}) do
			if p == "n" then
				if i == 1 then
					attest.equal(vr, _ as nil)
				elseif i == 2 then
					attest.equal(vr, _ as "s" | nil)
				end
			elseif p == "F" then
				vr = "s"
			end

			type i = i + 1
		end

		attest.equal<|i, 3|>
	]]
end)

-- TODO: looks off, n in known can not be "a" after the loop, as "b" always comes after it, it could be only "b" or "c"
test("a list that is one of several gives what is in any of them", function()
	analyze[[
		local function empty(q: boolean, l: List<|string|>)
			local r = {}
			for _, v in ipairs(q and l or {}) do r[1] = v end
			attest.equal(r[1], _ as nil | string)
		end
		local function known(q: boolean, l: {"a", "b"})
			local n = 0
			for _, v in ipairs(q and l or {"c"}) do n = v end
			attest.equal(n, _ as "a" | "b" | "c")
		end
	]]
end)

test("each entry of a list whose type says them, up to the first nil", function()
	analyze[[
		local function all(l: {"a", "b"})
			local s = ""
			for i, v in ipairs(l) do s = s .. v end
			attest.equal(s, "ab")
		end
		local function maybe(l: {string, number | nil})
			local n = 0
			for i, v in ipairs(l) do n = i end
			attest.equal(n, _ as 1 | 2)
		end
		local l = {"a", "b", "c"}
		l[2] = nil
		local n = 0
		for i, v in ipairs(l) do n = i end
		attest.equal(n, 1)
	]]
end)

-- TODO: looks off, tbl is only declared and never given a value, so at runtime ipairs is given nil and throws
test("a field that is checked in the loop is narrowed", function()
	analyze[[
		local tbl: {[number] = {
			foo = nil | {[number] = boolean}
		}}

		for k,v in ipairs(tbl) do
			if v.foo then
				attest.equal(v.foo,  _ as {[number] = boolean})
			end
		end
	]]
end)

test("a field that was narrowed is iterated as the table it is, not as what the field could be", function()
	analyze[[
		local function d(config: {messages = nil | List<|string|>})
			if config.messages then
				for i, msg in ipairs(config.messages) do attest.equal(msg, _ as string) end
			end
		end
		d({messages = {"x"}})
	]]
end)

test("a key that is a table is a value of its type and not the type, which what is known of the key would be written to", function()
	local code = [[
		local type Path = {parent = false | self, name = string}
		local function f(paths: Map<|Path, true|>)
			for path in pairs(paths) do
				if path.parent then attest.equal(path.parent.parent, _ as typeof Path.parent) end

				local root = path

				while root.parent do
					root = root.parent
				end

				attest.equal(paths[path], _ as nil | true)
			end
		end
	]]
	equal(#diagnose(code), 0)
end)

test("what is written to a value of a list or a map is not written to the type it is declared as", function()
	analyze[[
		local type Fact = {dead = boolean}
		local list: List<|Fact|> = {}
		local map: Map<|string, Fact|> = {}

		for _, fact in ipairs(list) do
			fact.dead = true
		end

		for _, fact in pairs(map) do
			fact.dead = true
		end

		local _, fact = next(map)

		if fact then fact.dead = true end

		local new: Fact = {dead = false}
		attest.equal<|Fact, {dead = boolean}|>
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("the keys that are known can be used as strings", function()
	analyze[[
		local e = {
			SOCK_SEQPACKET = 5,
			SOCK_DCCP = 6,
		}
		local what = "SOCK_"

		for k, v in pairs(e) do
			if k:sub(0, #what) == what then
				local lol = k:sub(#what + 1)
				lol:lower()
			end
		end
	]]
end)

test("an iterator that is made from a table with some known keys", function()
	analyze[[
		   local function sort(a: ref any, b: ref any)
			return assert(a.key) > assert(b.key)
		end

		local function to_list(map: ref Table)
			local list = {}

			for k, v in pairs(map) do
				table.insert(list, {key = k, val = v})
			end

			table.sort(list, sort)
			return list
		end

		local function sorted_pairs(map: ref Table)
			local list = to_list(map)
			local i = 0
			return function()
				i = i + 1

				if not list[i] then return end

				return list[i].key, list[i].val
			end
		end

		local t = _ as {
			["PixelVisHandle"] = {["functions"] = {}, ["members"] = {}},
			[string] = {["members"] = {}, ["functions"] = {}},
		}

		for k, v in sorted_pairs(t) do
			attest.equal(k, _ as string | "PixelVisHandle")
			attest.equal(v, _ as {["functions"] = {}, ["members"] = {}})
		end
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("every return path of the iterator is nil at the second index", function()
	analyze[[
		local function it()
			if _ as boolean then return nil, nil end

			return nil
		end

		for x, y in it do end
	]]
end)

-- TODO: looks off, only idx is attested, what child is is not checked
test("a function that returns the iterator, its state and the first control value gives the loop all three", function()
	analyze[[
		local type Block = {[number] = Block | nil}

		local function children_iter(b: Block, at: integer): integer | nil, Block | nil
			at = at + 1
			local c = b[at]

			if c then return at, c end

			return nil
		end

		local function children(b: Block): function=(Block, integer)>(integer | nil, Block | nil), Block, integer
			return children_iter, b, 0
		end

		local function walk(b: Block)
			for idx, child in children(b) do
				attest.equal(idx, _ as number)
			end
		end
	]]
end)

-- TODO: looks off, a is only declared and never given a value, so at runtime pairs is given nil and throws
test("what is written in a pairs loop over a table with string keys may not have been written", function()
	analyze[[
		local a: {[string] = number}
		local b = true

		for k,v in pairs(a) do
			attest.equal(k, _ as string)
			attest.equal(v, _ as number)
			b = false
		end

		attest.equal(b, _ as true | false)
	]]
end)

-- TODO: looks off, a is only declared and never given a value, so at runtime pairs is given nil and throws
test("what is written in a pairs loop over a table with a known field is always written", function()
	analyze[[
		local a: {foo = number}
		local b = true

		for k,v in pairs(a) do
			b = false
		end

		attest.equal(b, _ as false)
	]]
end)

test("pairs gives both values of a field that was assigned another one in a branch", function()
	analyze[[
		local e = {}

		e.FOO = 1337

		if math.random() > 0.5 then
			e.FOO = 666
		end

		for k,v in pairs(e) do
			attest.equal(k, "FOO")
			attest.equal(v, _ as 666 | 1337)
		end
	]]
end)

test("a list can be turned into a map from its values to their indexes while ipairs goes over it", function()
	analyze[[
		local x = {"foo", "bar", "faz"}

		for i, v in ipairs(x) do
			attest.subset_of(i, _ as number)
			x[v] = i
			x[i] = nil
		end
		attest.equal(x, _ as {foo = 1, bar = 2, faz = 3})
	]]
end)

test("the key and value that pairs gives for a map are not nil", function()
	analyze[[
		local function f(map: {[string] = number})
			for k, v in pairs(map) do
				attest.equal(k, _ as string)
				attest.equal(v, _ as number)
			end
		end
	]]
end)

test("the index and value that ipairs gives for a list are not nil", function()
	analyze[[
		local function f(list: List<|string|>)
			for i, v in ipairs(list) do
				attest.equal(i, _ as number)
				attest.equal(v, _ as string)
			end
		end
	]]
end)

test("the keys and values of a known list can be added up in a pairs loop", function()
	analyze[[
		--pairs loop
		local tbl = {4,5,6}
		local k, v = 0, 0

		for key, val in pairs(tbl) do
			k = k + key
			v = v + val
		end

		attest.equal(k, 6)
		attest.equal(v, 15)
	]]
end)

-- TODO: looks off, k could be 1 .. inf, which is what the keys of a List are declared as, and not any number
test("pairs on a List parameter gives any number and string, also when the given list has an item that can be nil", function()
	analyze[[
		local function AddSymbols(tbl: List<|string|>)
			for k,v in pairs(tbl) do
				attest.equal(k, _ as number)
				attest.equal(v, _ as string)
			end
		end

		local t: {[1] = nil | string} = {"hello"}
		AddSymbols(t)
	]]
end)

-- TODO: looks off, only the number of diagnostics is checked, and not that one of them is the one in the body
test("the body of a loop over something that cannot be called is still analyzed", function()
	local diagnostics = diagnose[[
		for k, v in 1 do
			local x: number = "a"
		end
	]]
	equal(#diagnostics, 2)
end)

-- TODO: looks off, it is pending because the loop does not end while analyzing, it stops with too many iterations
test("next and a table can be given to a for loop without a call of pairs", function()
	pending[[
		for k,v in next, {1} do
			attest.equal(k, 1)
			attest.equal(v, 1)
		end
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("pairs can go over a parameter that can be nil inside an if on it", function()
	analyze[[
		local function f(t: {x = number} | nil)
			if t then
				for k, v in pairs(t) do
				end
			end
		end
		f({x = 1})
	]]
end)

test("next as the iterator goes through the table it is given and ends", function()
	analyze[[
		local keys = {}
		local count = 0

		for k, v in next, {a = 1, b = "x"} do
			count = count + 1
			keys[count] = k
		end

		attest.equal(count, 2)
		attest.equal(keys[1], "a")
		attest.equal(keys[2], "b")
	]]
end)

test("an iterator is called with its state and the last key", function()
	analyze[[
		local function iterate(limit, i)
			if i < limit then return i + 1 end
		end

		local sum = 0

		for i in iterate, 3, 0 do
			sum = sum + i
		end

		attest.equal(sum, 6)
	]]
end)

test("the times after a break that might be taken are any number of times", function()
	analyze[[
		local y = 0

		for _, v in ipairs({1, 2, 3, 4, 5}) do
			if math.random() > 0.5 then break end

			y = y + 1
		end

		attest.subset_of(_ as 0 | 5, y)
	]]
end)
