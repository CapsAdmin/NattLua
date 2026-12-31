test("a field that a called function writes in a branch is the old or the new value", function()
	analyze[[
		local t = {i = 1}
		local function set7() t.i = 7 end

		if math.random() > 0.5 then set7() end

		attest.equal(t.i, _ as 1 | 7)
	]]
end)

test("a field that a called function writes is the new value", function()
	analyze[[
		local t = {i = 1}
		local function set7() t.i = 7 end

		set7()

		attest.equal(t.i, 7)
	]]
end)

test("a field that a called function writes in the if is not written in the else", function()
	analyze[[
		local t = {i = 1}
		local function set7() t.i = 7 end

		if math.random() > 0.5 then
			set7()
		else
			attest.equal(t.i, 1)
		end
	]]
end)

test("a write in a function that is called in a branch is certain in the function", function()
	analyze[[
		local t = {i = 1}
		local function set7()
			t.i = 7
			attest.equal(t.i, 7)
		end

		if math.random() > 0.5 then set7() end
	]]
end)

test("a variable that a called function writes in a branch is the old or the new value", function()
	analyze[[
		local x = 1
		local function set7() x = 7 end

		if math.random() > 0.5 then set7() end

		attest.equal(x, _ as 1 | 7)
	]]
end)

test("a field that a __newindex sets in a branch is the old or the new value", function()
	analyze[[
		local m = setmetatable({}, {__newindex = function(self, k, v) rawset(self, k, v) end})
		m.i = 5

		if math.random() > 0.5 then m.i = 7 end

		attest.equal(m.i, _ as 5 | 7)
	]]
end)

test("a field that a called function writes in a branch of its own is the old or the new value", function()
	analyze[[
		local t = {i = 1}
		local function set7()
			if math.random() > 0.5 then t.i = 7 end
		end

		set7()

		attest.equal(t.i, _ as 1 | 7)
	]]
end)

test("a write after the call in the same branch replaces what the call wrote", function()
	analyze[[
		local t = {i = 1}
		local function set7() t.i = 7 end

		if math.random() > 0.5 then
			set7()
			t.i = 8
		end

		attest.equal(t.i, _ as 1 | 8)
	]]
end)

test("a field that is written through two functions called in a branch is the old or the new value", function()
	analyze[[
		local t = {i = 1}
		local function set7() t.i = 7 end
		local function outer() set7() end

		if math.random() > 0.5 then outer() end

		attest.equal(t.i, _ as 1 | 7)
	]]
end)

test("a function that reads a field gives what a call in the same branch wrote, and the old value in the other", function()
	analyze[[
		local t = {i = 1}
		local function set7() t.i = 7 end
		local function get() return t.i end

		if math.random() > 0.5 then
			set7()
			attest.equal(get(), 7)
		else
			attest.equal(get(), 1)
		end

		attest.equal(get(), _ as 1 | 7)
	]]
end)

test("a call after another one in the same branch replaces what it wrote", function()
	analyze[[
		local id = 0
		local function next_id() id = id + 1 end

		if math.random() > 0.5 then
			next_id()
			next_id()
		else
			next_id()
		end

		-- both branches call it, what was written before the if is not what it is after it
		attest.equal(id, _ as 1 | 2)
	]]
end)

test("a function without a return that is called in a branch that might not be run still returns nothing", function()
	analyze[[
		local str: string
		local x: boolean

		if x then
			local count = 0
			str:gsub("a", function(s) count = count + 1 end)
			local function f() local y = 1 end
			attest.equal(f(), nil)
		end
	]]
end)
