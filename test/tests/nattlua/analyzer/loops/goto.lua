-- the ones that only jump forward are in ../analysis/unreachable.lua, break.lua and continue.lua
test("a goto that goes back up is followed for as long as it is certain that it is taken", function()
	analyze[[
		local n = 0
		::again::
		n = n + 1
		if n < 3 then goto again end
		attest.equal(n, 3)

		local x: nil | string = nil
		::retry::
		if not x then x = "value" goto retry end
		attest.equal(x, _ as string)
	]]
end)

test("the statements can be run in another order than they are written in", function()
	analyze[[
		local r = 0
		goto two
		::one::
		r = r + 1
		goto done
		::two::
		r = r + 10
		goto one
		::done::
		attest.equal(r, 11)
	]]
end)

test("a loop made with a goto is left with another goto", function()
	analyze[[
		local i = 0
		::top::
		i = i + 1
		if i == 5 then goto out end
		goto top
		::out::
		attest.equal(i, 5)
	]]
end)

test("a goto that goes back up in a loop is a loop of its own each time around", function()
	analyze[[
		local c = 0
		for i = 1, 3 do
			local tries = 0
			::again::
			tries = tries + 1
			c = c + 1
			if tries < 2 then goto again end
		end
		attest.equal(c, 6)
	]]
end)

test("a goto that might go back up makes a loop that is run any number of times", function()
	analyze[[
		local u = _ as function=()>(boolean)

		local n = 0
		::again::
		n = n + 1
		local last = n
		if u() then goto again end
		attest.equal(n, _ as 1 | number)
		attest.equal(last, _ as 1 | number)
	]]
end)

test("the end of the loop is the only way out, so what is known there is known after it", function()
	analyze[[
		local read = _ as function=()>(nil | string)
		local line = read()
		::again::
		if not line then line = read() goto again end
		attest.equal(line, _ as string)
	]]
end)

test("what is assigned before going back up is what the variable is the next time", function()
	analyze[[
		local u = _ as function=()>(boolean)

		local y = 0
		if u() then y = 2 end
		::again::
		if y == 2 then
			y = 4
			goto again
		end
		attest.equal(y, _ as 0 | 4)
	]]
end)

test("a loop that is only left with a return or never ends", function()
	analyze[[
		local function f(): number
			::top::
			if math.random() > 0.5 then return 1 end
			goto top
		end
		attest.equal(f(), _ as number)
	]]
end)

test("a break in a loop made with a goto leaves the loop around it", function()
	analyze[[
		local n = 0
		for i = 1, 3 do
			::again::
			n = n + 1
			if n == 3 then break end
			goto again
		end
		attest.equal(n, 3)
	]]
end)

test("loops made with gotos can overlap", function()
	analyze[[
		local s = ""
		::a::
		s = s .. "a"
		::b::
		s = s .. "b"
		if s == "ab" then goto a end
		if s == "abab" then goto b end
		attest.equal(s, "ababb")
	]]
end)

test("what comes after an if is not run when every branch of it jumps", function()
	analyze[[
		local u = _ as function=()>(boolean)

		local x = 1
		if u() then x = 2 goto a else x = 3 goto a end
		x = 4
		::a::
		attest.equal(x, _ as 2 | 3)
		local y = 0
		for i = 1, 3 do
			if u() then break else goto continue end
			y = 1
			::continue::
		end
		attest.equal(y, 0)
	]]
end)

test("a goto out of a do leaves what comes after the do", function()
	analyze[[
		local u = _ as function=()>(boolean)

		local y = 0
		do
			if u() then goto a end
		end
		y = 4
		::a::
		attest.equal(y, _ as 0 | 4)
	]]
end)

test("what is known after an if with a goto to the end of the loop is not known the next time around it", function()
	analyze[[
		local y = 0

		if math.random() > 0.5 then y = 5 end

		for i = 1, 3 do
			if y < 5 then
				y = y + 2

				goto next
			end

			::next::
		end

		attest.equal(y, _ as 5 | 6)
	]]
end)

test("a loop that a goto leaves in one branch and goes on in the other can be run more than once", function()
	analyze[[
		local y = 0

		for i = 1, 3 do
			if math.random() > 0.5 then
				y = y + 1

				goto next
			else
				goto done
			end

			::next::
		end

		::done::
		attest.subset_of(_ as 0 | 3, y)
	]]
	analyze[[
		local y = 0

		for _, v in ipairs({1, 2, 3}) do
			if math.random() > 0.5 then
				y = y + 1

				goto next
			else
				goto done
			end

			::next::
		end

		::done::
		attest.subset_of(_ as 0 | 3, y)
	]]
end)

test("the condition of a loop that a goto leaves says nothing of what comes after it", function()
	analyze[[
		local y = 0

		repeat
			if math.random() > 0.5 then goto done end

			y = 4
		until y > 1

		::done::
		attest.subset_of(_ as 0 | 4, y)
	]]
	analyze[[
		local x: nil | number = _ as nil | number

		while x == nil do
			if math.random() > 0.5 then goto done end

			x = _ as nil | number
		end

		::done::
		attest.equal(x, _ as nil | number)
	]]
end)

test("a condition on a field that is changed after a label that is jumped over is not always false when it is jumped back to", function()
	pending[[
		local t = {x = 0}

		goto check
		::again::
		if t.x > 0 then t.y = true end
		t.x = t.x + 1
		::check::
		if _ as boolean then goto again end
	]]
end)
