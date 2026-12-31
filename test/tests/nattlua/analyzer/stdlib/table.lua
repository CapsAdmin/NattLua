test("next of a table with one field gives its key and value", function()
	analyze[[
		local t = {k = 1}
		local a = 1
		local k,v = next({k = 1})
		attest.equal(k, nil as "k")
		attest.equal(v, nil as 1)
	]]
end)

test("the key that next gives is a literal string whose length is known", function()
	analyze[[
		local k,v = next({foo = 1})
		attest.equal(string.len(k), _ as 3)
		attest.equal(v, _ as 1)
	]]
end)

test("table.insert adds a literal after the last item of a list", function()
	analyze[[
		local a = {}
		a[1] = true
		a[2] = false
		table.insert(a, 1337)
		attest.equal(a[3], 1337)
	]]
end)

test("table.concat of a list of literal strings is a literal string", function()
	analyze[[
		local a = {"1", "2", "3"}
		attest.equal(table.concat(a), "123")
	]]
end)

test("table.concat of a list with a string that is not known is any string", function()
	analyze[[
		local a = {"1", "2", "3", _ as string}
		attest.equal(table.concat(a), _ as string)
	]]
end)

test("table.sort of a table with string keys is an error", function()
	analyze(
		[[
	    local tbl = {
	        foo = true,
	        bar = false,
	        faz = 1
	    }
	    table.sort(tbl, function(a, b) end)
	]],
		"foo{any}{mismatch}{any}number"
	)
end)

--[[

    for i,v in ipairs({"LOL",2,3}) do
        if i == 1 then
            print(i,v)
            attest.equal(i, _ as 1)
            attest.equal(v, _ as "LOL")
        end
    end
]]
-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("next can be called on a table with values of different types", function()
	analyze[[
		local a = {
			foo = true,
			bar = false,
			a = 1,
			lol = {},
		}

		local k, v = next(a)
	]]
end)

-- TODO: looks off, joining a part of a list of literals gives any string, where b,c would be possible as it is without the positions
test("table.concat can join a part of the list", function()
	analyze[[
		local a = table.concat({"a", "b", "c"}, ",", 2, 3)
		attest.equal(a, _ as string)
		local b = table.concat({"a", "b", "c"}, ",", 2)
		attest.equal(b, _ as string)
		attest.equal(table.concat({"a", "b"}, ","), "a,b")
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("table.foreach and table.foreachi are deprecated but still present in LuaJIT", function()
	analyze[[
		table.foreach({a = 1}, function(key, value) end)
		table.foreachi({1, 2}, function(index, value) end)
	]]
end)

test("table.copy makes a table of its own with what the table has", function()
	analyze[[
		local copy = require("table.copy")
		local t = {1, 2, "a"}
		local c = copy(t)
		attest.equal(c, _ as {1, 2, "a"})
		c[1] = 5
		attest.equal(t[1], 1)
		attest.equal(copy(_ as {[number] = string}), _ as {[number] = string})
		attest.equal(copy(_ as any), _ as any)
		attest.equal(copy(_ as {1} | {2}), _ as {1} | {2})
	]]
end)

test("table.sort gives the function what the list is declared to have when nothing is known to be in it", function()
	analyze[[
		local list = {} as List<|{n = number}|>
		local function by_n(a: {n = number}, b: {n = number}): boolean return a.n < b.n end
		table.sort(list, by_n)
	]]
end)

test("the values of a list are read in the order that table.sort gave them", function()
	analyze[[
		local a = {3, 1, 2}
		table.sort(a)
		attest.equal(a[1], 1)
		attest.equal(a[3], 3)

		for i, v in ipairs(a) do
			attest.equal(v, i)
		end

		table.sort(a, function(a, b) return a > b end)
		attest.equal(a[1], 3)
		local b = {}
		b[1] = 5
		b[2] = 1
		table.sort(b)
		attest.equal(b[1], 1)
	]]
end)

test("a table.sort that might not be run might not change the order", function()
	analyze[[
		local a = {2, 1}

		if math.random() > 0.5 then table.sort(a) end

		attest.equal(a[1], _ as 1 | 2)
	]]
end)

test("each value can be any of them after table.sort when one of them is not known", function()
	analyze[[
		local a = {2, 1}

		if math.random() > 0.5 then a[1] = 0 end

		table.sort(a)
		attest.equal(a[1], _ as 0 | 1 | 2)
	]]
end)
