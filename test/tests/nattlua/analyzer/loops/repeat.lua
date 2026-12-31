test("the body is run once when the condition is true", function()
	analyze[[
		local a = 1
		attest.expect_diagnostic("warning", "loop expression is always true")
		repeat
			attest.equal(a, 1)
			a = a + 1
		until true

		attest.equal(a, 2)
	]]
end)

test("a loop with a known end is followed one time after the other", function()
	analyze[[
		local x = 1

		repeat
			x = x + 1
		until x > 3

		attest.equal(x, 4)
	]]
end)

test("a while and a repeat that are both run once", function()
	analyze[[
		local a = 1
		attest.expect_diagnostic("warning", "while loop only executed once")
		while true do
			a = a + 1
			break
		end
		local b = a

		attest.expect_diagnostic("warning", "loop expression is always true")
		repeat
			b = b + 1
		until true

		attest.equal(a, 2)
		attest.equal(b, 3)
	]]
end)

test("the body is run at least once", function()
	analyze[[
		local t = {}

		repeat
			table.insert(t, 1)
		until math.random() > 0.5

		attest.equal(#t, _ as 1 .. 0x7ffffffc)
		attest.equal(t[1], 1)
	]]
end)

test("a break the first time around is not an error", function()
	analyze[[
		attest.expect_diagnostic("warning", "repeat loop only executed once")
		repeat
			break
		until false
	]]
end)

test("a return the first time around is not an error", function()
	analyze[[
		local function f()
			attest.expect_diagnostic("warning", "repeat loop only executed once")
			repeat
				return 1
			until false
		end

		local x = f()
	]]
end)

test("the condition is after the body, it sees the locals of the body and says nothing of it", function()
	analyze[[
		local function f(x: number | nil, g: function=()>(number | nil))
			repeat
				attest.equal(x, _ as number | nil)
				x = g()
				local y = g()
			until y
		end
	]]
end)

test("a loop still ends by its condition after more times than are followed", function()
	analyze[[
		local tokens = {}
		for i = 1, 100 do tokens[i] = "x" end
		tokens[101] = "$EOF$"
		local i = 1
		attest.expect_diagnostic("warning", "too many iterations")

		repeat
			i = i + 1
		until tokens[i] == "$EOF$"

		attest.subset_of(101, i)
		attest.expect_diagnostic("error", "{mismatch}")
		local reached: string = i
	]]
end)

test("after a repeat loop without a break its until condition is true", function()
	analyze[[
		local function f(x: number | nil, g: function=()>(number | nil))
			repeat
				x = g()
			until x

			attest.equal(x, _ as number)
		end
	]]
end)

test("a loop that is only sometimes over after some times around can go on any number of times", function()
	analyze[[
		local x, y = 0, 0

		repeat
			if math.random() > 0.5 then
				x = x + 1
				y = 3
			end

			y = y + 1
		until y > 5

		attest.subset_of(100, x)
	]]
end)

test("a field that the until condition is about can be what any of the times gave it", function()
	analyze[[
		local t = {x = 0, y = 0}

		repeat
			if math.random() > 0.5 then t.x = t.y end

			t.y = t.y + 2
		until t.x > 2

		attest.subset_of(_ as 4 | 66, t.x)
	]]
end)
