test("table.sort sorts known numbers in ascending order", function()
	analyze[[
		local tbl = {3, 2, 1}
		table.sort(tbl)
		attest.equal(tbl, {1, 2, 3})
	]]
end)

test("table.sort sorts known numbers with the function it is given", function()
	analyze[[
		local tbl = {1, 2, 3}

		table.sort(tbl, function(a, b)
			return a > b
		end)

		attest.equal(tbl, {3, 2, 1})
	]]
end)

test("each value can be any of them after table.sort when the result of the compare function is not known", function()
	analyze[[
		local tbl = {1, 3, 2}

		table.sort(tbl, function(a, b)
			return _ as boolean
		end)

		attest.equal(tbl[1], _ as 1 | 2 | 3)
		attest.equal(tbl[3], _ as 1 | 2 | 3)
	]]
end)

-- joining what is not a string or a number does not make the analyzer fail
test("table.concat with a table in the list is an error, and strings and numbers are joined", function()
	analyze[[
		attest.expect_diagnostic("error", "{mismatch}")
		local x = table.concat({"a", {}, 1})
		attest.equal(table.concat({"a", "b", 1}, "-"), "a-b-1")
	]]
end)

test("tostring of a table does not give away its address, and of one of several values is a string", function()
	analyze[[
		-- where a table is in the memory of the analyzer is not what the program sees
		attest.equal(tostring({}), "table: 0x000000000000")
		attest.equal(tostring(_ as 1 | true), _ as string)
	]]
end)

test("next can give nothing for a table whose only field may not have been added", function()
	analyze[[
		local function f(n: number)
			local t = {}

			if n > 1 then t.a = true end

			attest.equal(next(t) ~= nil, _ as boolean)
		end
	]]
end)

test("next gives a key for a table written with a field", function()
	analyze[[
		local t = {a = 1}
		attest.equal(next(t) ~= nil, true)
	]]
end)

test("next gives a key when one field is certain and another may not have been added", function()
	analyze[[
		local function f(n: number)
			local t = {}
			t.a = true

			if n > 1 then t.b = true end

			attest.equal(next(t) ~= nil, true)
		end
	]]
end)

test("next gives nil for an empty table", function()
	analyze[[
		local t = {}
		attest.equal(next(t) == nil, true)
	]]
end)

test("next can give nothing for a table where a key that is not known may have been added", function()
	analyze[[
		local function f(k: string, c: boolean)
			local t = {}

			if c then t[k] = true end

			attest.equal(next(t) ~= nil, _ as boolean)
		end
	]]
end)

test("next can give nothing for a table that is only added to in a loop", function()
	analyze[[
		local function f(list: List<|"a" | "b"|>)
			local t = {}

			for _, k in ipairs(list) do
				t[k] = true
			end

			attest.equal(next(t) ~= nil, _ as boolean)
		end
	]]
end)

test("next can give nothing for a map with string keys", function()
	analyze[[
		local function f(map: {[string] = number})
			attest.equal(next(map) == nil, _ as boolean)
		end
	]]
end)

test("next can give nothing for a list", function()
	analyze[[
		local function f(list: List<|number|>)
			attest.equal(next(list) == nil, _ as boolean)
		end
	]]
end)
