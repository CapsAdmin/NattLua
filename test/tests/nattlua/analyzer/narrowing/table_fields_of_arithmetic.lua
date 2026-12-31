test("a field in a table constructor follows x when it is z = x + y", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		local t = {sum = z}

		if x == 1 then
			attest.equal(t.sum, _ as 2 | 3)
		end
	]])
end)

test("a field several tables deep follows x when it is z = x + y", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		local data = {
			level1 = {
				level2 = {
					sum = z
				}
			}
		}

		if x == 1 then
			attest.equal(data.level1.level2.sum, _ as 2 | 3)
		end
	]])
end)

-- TODO: might be a duplicate of "a field that is assigned z = x + y follows x in the if, and is what it was after it"
test("a field that is assigned z = x + y follows x", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		local t = {}
		t.result = z

		if x == 1 then
			attest.equal(t.result, _ as 2 | 3)
		end
	]])
end)

test("a field of a table with weak values follows x when it is z = x + y", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		local weak = setmetatable({}, {__mode = "v"})
		weak.result = z

		if x == 1 then
			attest.equal(weak.result, _ as 2 | 3)
		end
	]])
end)

-- TODO: might be a duplicate of "a field that is assigned z = x + y follows x in the if, and is what it was after it"
test("a field that is assigned z = x + y to an empty table follows x", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		local t = {}
		t.sum = z

		if x == 1 then
			-- z narrows to 2|3, so t.sum should also narrow to 2|3
			attest.equal(t.sum, _ as 2 | 3)
		end
	]])
end)

-- TODO: might be a duplicate of "a field in a table constructor follows x when it is z = x + y"
test("a field in a table constructor that is z = x + y is narrowed by an if on x", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		local t = {sum = z}

		if x == 1 then
			attest.equal(t.sum, _ as 2 | 3)
		end
	]])
end)

-- TODO: might be a duplicate of "a field that is assigned z = x + y follows x in the if, and is what it was after it"
test("a field that is assigned z = x + y after the table is made follows x", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		local t = {}
		t.result = z

		if x == 1 then
			attest.equal(t.result, _ as 2 | 3)
		end
	]])
end)

test("a field that is assigned z = x + y follows x in the if, and is what it was after it", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		local t = {}
		t.sum = z

		if x == 1 then
			attest.equal(t.sum, _ as 2 | 3)
		end

		-- After the if, t.sum should be back to full domain
		attest.equal(t.sum, _ as 2 | 3 | 4)
	]])
end)

test("fields made with + and - both follow x", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local a = x + y
		local b = x - y

		local t = {}
		t.sum = a
		t.diff = b

		if x == 1 then
			attest.equal(t.sum, _ as 2 | 3)
			attest.equal(t.diff, _ as -1 | 0)
		end
	]])
end)

test("a field that is made in two steps from x and y follows x", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local a = x + y
		local b = a + 1

		local t = {value = b}

		if x == 1 then
			-- a = 2|3, b = 3|4, so t.value = 3|4
			attest.equal(t.value, _ as 3 | 4)
		end
	]])
end)

test("a field made from parameters follows x", function()
	analyze([[
		local function test(x: 1 | 2, y: 1 | 2)
			local z = x + y

			local t = {sum = z}

			if x == 1 then
				attest.equal(t.sum, _ as 2 | 3)
			end
		end

		test(1, 2)
		test(2, 1)
	]])
end)

test("a field that is z = x + y is only the sums of equal values when x == y", function()
	analyze([[
		local x: 1 | 2
		local y: 1 | 2
		local z = x + y

		local t = {sum = z}

		if x == y then
			-- x == y means z = 2|4
			attest.equal(t.sum, _ as 2 | 4)
		end
	]])
end)
