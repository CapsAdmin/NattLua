test("the length of a list with the keys 1 .. inf is from 1 up to the largest size of a table", function()
	analyze[[
		local t = {} as {[1 .. inf] = number}
		attest.equal(#t, _ as 1 .. 0x7ffffffc)
	]]
end)

test("the length of a table does not count named fields", function()
	analyze[[
		local x = {666, foo = true}
		attest.equal(#x, 1)
	]]
end)

test("the length of a table with a gap between its number keys ends before the gap", function()
	analyze[[
		local x = {[1] = 1, [2] = 1, [5] = 2}
		attest.equal(#x, 2)
	]]
end)

test("the length of a table with a key that is any number is any number", function()
	analyze[[
		local x = {[1 as number] = 1, [2] = 1}
		attest.equal(#x, _ as number)
	]]
end)

test("the length can be zero when values are only inserted in a numeric for loop that may not run", function()
	analyze[[
		local function f(n: number)
			local out = {}

			for i = 1, n do
				table.insert(out, i)
			end

			attest.equal(#out == 0, _ as boolean)
		end
	]]
end)

test("the length can be zero when values are only pushed in an ipairs loop that may not run", function()
	analyze[[
		local function f(list: List<|number|>)
			local out = {}

			for _, v in ipairs(list) do
				out[#out + 1] = v
			end

			attest.equal(#out == 0, _ as boolean)
		end
	]]
end)

test("one insert that may not run gives a length from 0 to 1", function()
	analyze[[
		local out = {}

		if _ as boolean then
			table.insert(out, 1)
		end

		attest.equal(#out, _ as 0 .. 1)
	]]
end)

test("inserts that always run give a length that is known", function()
	analyze[[
		local out = {}
		table.insert(out, 1)
		table.insert(out, 2)
		attest.equal(#out, 2)
	]]
end)

test("an insert that always runs and one that may not give a length from 1 to 2", function()
	analyze[[
		local out = {}
		table.insert(out, 1)

		if _ as boolean then
			table.insert(out, 2)
		end

		attest.equal(#out, _ as 1 .. 2)
	]]
end)

-- what is added with a key that is one of several, like the length that is not known, is added to one of them
test("two inserts under different conditions give a length from 0 to 2", function()
	analyze[[
		local function f(c: boolean, d: boolean)
			local out = {}

			if c then table.insert(out, 1) end

			if d then table.insert(out, 2) end

			attest.equal(#out, _ as 0 .. 2)
		end
	]]
end)

test("the length can be zero after two inserts under the same condition", function()
	analyze[[
		local function f(c: boolean)
			local out = {}

			if c then table.insert(out, 1) end

			if c then table.insert(out, 2) end

			attest.equal(#out == 0, _ as boolean)
		end
	]]
end)

test("the length can be zero when a loop only inserts the values that pass a condition", function()
	analyze[[
		local function f(list: List<|"a" | "b"|>)
			local out = {}

			for _, k in ipairs(list) do
				if k ~= "a" then table.insert(out, k) end
			end

			attest.equal(#out == 0, _ as boolean)
		end
	]]
end)

-- TODO: might be a duplicate of "an insert that always runs and one that may not give a length from 1 to 2"
test("an insert that always runs and one under a boolean parameter give a length from 1 to 2", function()
	analyze[[
		local function f(c: boolean)
			local out = {}
			table.insert(out, 1)

			if c then table.insert(out, 2) end

			attest.equal(#out, _ as 1 .. 2)
		end
	]]
end)

test("an index in a loop up to the length of the same list does not give nil", function()
	analyze[[
		local arr: {[number] = string} = {"a", "b", "c"}
		for i = 1, #arr do
			local val = arr[i]
			attest.equal(val, _ as string)
		end
	]]
end)

test("an index in a loop up to the length of another list can give nil", function()
	analyze[[
		local arr: {[number] = string} = {"a", "b", "c"}
		local other: {[number] = string} = {"x"}
		for i = 1, #other do
			local val = arr[i]
			attest.equal(val, _ as nil | string)
		end
	]]
end)

test("a write to a bounded index is checked against what the table is declared as", function()
	analyze[[
		local type List = {[number] = string | nil}

		local function clear(t: List)
			for i = 1, #t do
				t[i] = nil
			end
		end

		local function clear_from_end(t: List)
			for i = #t, 1, -1 do
				t[i] = nil
			end
		end
	]]
	analyze(
		[[
		local type List = {[number] = string}

		local function clear(t: List)
			for i = 1, #t do
				t[i] = nil
			end
		end
	]],
		"nil does not match string"
	)
end)

test("t[#t] is nil when the list can be empty, which it can't be when it has a first entry", function()
	analyze[[
		local type L = List<|string|>
		local type N = nil | string
		local function plain(t: L) attest.equal(t[#t], _ as N) end
		local function local_length(t: L) local n = #t attest.equal(t[n], _ as N) end
		local function first(t: L) if t[1] then attest.equal(t[#t], _ as string) end attest.equal(t[#t], _ as N) end
		local function first_and(t: L) local x = t[1] and t[#t] attest.equal(x, _ as N) if t[1] and t[#t] == "a" then attest.equal(t[#t], _ as string) end end
		local function more(t: L) if #t > 0 then attest.equal(t[#t], _ as string) else attest.equal(t[#t], _ as N) end end
		local function more_swapped(t: L) if 0 < #t then attest.equal(t[#t], _ as string) end end
		local function at_least(t: L) if #t >= 1 then attest.equal(t[#t], _ as string) end end
		local function two(t: L) if #t == 2 then attest.equal(t[#t], _ as string) else attest.equal(t[#t], _ as N) end end
		local function at_least_two(t: L) if #t > 1 then attest.equal(t[#t], _ as string) else attest.equal(t[#t], _ as N) end end
		local function not_zero(t: L) if #t ~= 0 then attest.equal(t[#t], _ as string) end end
		local function returned(t: L) if #t == 0 then return end attest.equal(t[#t], _ as string) end
		local function asserted(t: L) assert(#t > 0) attest.equal(t[#t], _ as string) end
		local function known_length(t: L) local n = #t if n > 0 then attest.equal(t[n], _ as string) end if n ~= 0 then attest.equal(t[n], _ as string) end if n == 0 then return end attest.equal(t[n], _ as string) end
		local function read_before(t: L) local n = #t local x = t[n] if n > 0 then attest.equal(t[n], _ as string) end end
		local function up(t: L) for i = 1, #t do attest.equal(t[i], _ as string) attest.equal(t[#t], _ as N) end end
		local function down(t: L) for i = #t, 1, -1 do attest.equal(t[i], _ as string) end end
		local function down_too_far(t: L) for i = #t, 0, -1 do attest.equal(t[i], _ as N) end end
		local function up_from_zero(t: L) for i = 0, #t do attest.equal(t[i], _ as N) end end
		local function pushed(t: L) t[#t + 1] = "a" attest.equal(t[#t], _ as string) attest.equal(t[1], _ as string) end
		local function pushed_local(t: L) local n = #t + 1 t[n] = "a" attest.equal(t[#t], _ as string) end
		local function inserted(t: L) table.insert(t, "a") attest.equal(t[#t], _ as string) end
		local function pushed_maybe(t: L, q: boolean) if q then t[#t + 1] = "a" end attest.equal(t[#t], _ as N) end
		local function popped(t: L) if #t > 0 then t[#t] = nil attest.equal(t[#t], _ as N) end end
		local function removed(t: L) if #t > 0 then table.remove(t) attest.equal(t[#t], _ as N) end end
		local function field(o: {l = L}) if #o.l > 0 then attest.equal(o.l[#o.l], _ as string) end attest.equal(o.l[#o.l], _ as N) end
		local function while_more(t: L) while #t > 0 do attest.equal(t[#t], _ as string) t[#t] = nil end end
		local function whole(t: {[number] = string}) attest.equal(t[#t], _ as string) end
		local function known(t: {"a", "b"}) attest.equal(t[#t], _ as "b") end
		local function either(t: L, q: boolean) if #t > 0 and q then attest.equal(t[#t], _ as string) end if q or #t > 0 then attest.equal(t[#t], _ as N) end end
		local function table_values(t: List<|{x = number}|>) if #t > 0 then attest.equal(t[#t].x, _ as number) end end
		local own = {}
		own[#own + 1] = "a"
		attest.equal(own[#own], "a")
		local function filled(n: number) local t = {} for i = 1, n do t[#t + 1] = "x" end attest.equal(t[#t], _ as nil | "x") if #t > 0 then attest.equal(t[#t], _ as "x") end end
		local function last(t: L) if t[#t] then attest.equal(t[#t], _ as string) end end
		local function no_last(t: L) if not t[#t] then return end attest.equal(t[#t], _ as string) end
		local function or_no_last(t: L, q: boolean) if q or not t[#t] then local x = 1 else attest.equal(t[#t], _ as string) end end
		local function last_nil(t: L) if t[#t] ~= nil then attest.equal(t[#t], _ as string) end if t[#t] == nil then return end attest.equal(t[#t], _ as string) end
		local function last_false(t: List<|boolean|>) if not t[#t] then attest.equal(t[#t], _ as nil | boolean) end end
		local function last_and(t: List<|{x = number}|>) return t[#t] and t[#t].x == 1 end
		local function other_last(t: L, o: L) if t[#o] then attest.equal(t[#t], _ as N) end end
		local function changed_in_loop(t: List<|{x = number}|>, f: function=(ref any)>(nil)) for i = #t, 1, -1 do if t[i].x == 1 then f(t) end end for i = #t, 1, -1 do if t[i].x == 2 then f(t[i]) end end end
	]]
end)

test("the length of one of several lists is one number", function()
	analyze[[
		local type A = {[1 .. inf] = string | nil}
		local function one(u: A | {[1 .. inf] = number | nil})
			for i = #u, 1, -1 do attest.equal(u[i], _ as nil | number | string) end
		end
	]]
end)

-- bounded reverse for loop does not add nil to table access
-- Fix: for i = #t, 1, -1 do t[i] end should not produce nil | value
-- because the loop variable is bounded by the table's length.
-- TODO: looks off, the comment says that t[i] has no nil, but neither t[i] nor result is attested
test("what is read in a loop down from the length of a list can be inserted into another list", function()
	analyze[[
		local t = {}
		table.insert(t, "a")
		table.insert(t, "b")
		table.insert(t, "c")
		local result = {}
		for i = #t, 1, -1 do
			table.insert(result, t[i])
		end
	]]
end)

-- bounded forward for loop does not add nil to table access
-- TODO: looks off, the comment says that t[i] has no nil, but neither t[i] nor result is attested
test("what is read in a loop up to the length of a list can be inserted into another list", function()
	analyze[[
		local t = {}
		table.insert(t, "a")
		table.insert(t, "b")
		table.insert(t, "c")
		local result = {}
		for i = 1, #t do
			table.insert(result, t[i])
		end
	]]
end)

-- bounded for loop on List<|T|> should not include nil in element type
-- List<|number|> is defined as {[number] = number | nil}, but when iterating
-- with for i = 1, #t the access is bounded and nil should be stripped.
test("an index in a loop up to the length of a List does not give the nil of its declared type", function()
	analyze[[
		local t = {} as List<|number|>
		for i = 1, #t do
			attest.equal<|t[i], number|>
		end
	]]
end)

test("an index in a loop down from the length of a List does not give the nil of its declared type", function()
	analyze[[
		local t = {} as List<|string|>
		for i = #t, 1, -1 do
			attest.equal<|t[i], string|>
		end
	]]
end)
