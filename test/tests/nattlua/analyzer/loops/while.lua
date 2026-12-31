test("a condition that is always true is followed until the break", function()
	analyze[[
		local i = 1

		while true do
			i = i + 1
			if i >= 10 then break end
		end

		attest.equal(i, 10)
	]]
end)

test("a condition that is false does not run the body", function()
	analyze[[
		local a = 0
		while false do
			a = 1
		end
		attest.equal(a, 0)
	]]
end)

test("a condition that is false is a warning", function()
	analyze[[
		attest.expect_diagnostic<|"warning", "always false"|>

		while false do

		end
	]]
end)

test("a loop that always breaks the first time is a warning", function()
	analyze[[
		attest.expect_diagnostic<|"warning", "while loop only executed once"|>

		while true do
			break
		end
	]]
end)

test("a loop that breaks the first time in a branch that is always taken is a warning", function()
	analyze[[
		local i = 0
		attest.expect_diagnostic<|"warning", "while loop only executed once"|>
		attest.expect_diagnostic<|"warning", "if condition is always true"|>

		while true do
			if i == 0 then break end
		end
	]]
end)

-- TODO: looks off, a warning does not make analyze fail, so nothing checks that there is none
test("a loop that ends by its condition after the first time is not a warning", function()
	analyze[[
		local x = 1

		-- TODO: this was expected to be a warning ("while loop only executed once"), it is not

		while x > 0 do
			x = 0
		end
	]]
end)

-- TODO: looks off, it is pending without a reason
test("a loop that always returns the first time is a warning", function()
	pending[[
		attest.expect_diagnostic<|"warning", "while loop only executed once"|>

		while true do
			return
		end
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("the length of a list in the condition", function()
	analyze[[
		local arr = {1, 2, 3}

		while #arr > 0 do
			arr = {}
		end
	]]
end)

test("the condition narrows what it checks in the body", function()
	analyze[[
		local x: nil | number

		while x ~= nil do
			attest.subset_of(x, _ as number)
			x = x + 1
			attest.subset_of(x, _ as number)
			attest.equal(x>10, _ as true | false)
			if x > 10 then break end
		end
	]]
end)

test("the condition is true each time around, also when what it is about was written to in the loop", function()
	analyze[[
		local type Node = {name = nil | string, parent = false | self}
		local function visit(start: Node)
			local node = start
			while node do
				attest.equal(node.name, _ as nil | string)
				node = node.parent
			end
		end
		local function find(start: Node): string | nil
			local node = start
			while node do
				if node.name then return node.name end
				node = node.parent
			end
		end
		local function broken(start: Node)
			local node = start
			while node do
				if math.random() > 0.5 then break end
				node = node.parent
			end
		end
	]]
end)

-- TODO: looks off, it only checks that nothing is reported when the calls differ, not that a condition that is the same for all of them is reported as constant
test("the condition is constant when it is for every time the loop is analyzed, also of a repeat", function()
	equal(#diagnose[[
		local function f(x: ref number)
			while x > 5 do x = x - 1 end
		end
		f(10)
		f(1)
		local function g(x: ref number)
			repeat x = x - 1 until x < 5
		end
		g(10)
		g(1)
	]], 0)
end)

test("a loop with a condition that is not known might not be entered, also when nothing in it changes the condition", function()
	for _, body in ipairs({
		"while a do end",
		"while a do return 1 end",
		"while a do if b then return 1 end end",
		"while a do if b then return 1 else return 2 end end",
	}) do
		analyze(
			"local function f(a: boolean, b: boolean): number " .. body .. " return nil + 1 end",
			"nil %+ 1 is not a valid binary operation"
		)
	end
end)

test("a loop that is always true and has no break never ends", function()
	analyze("local function f(b: boolean): number while true do if b then return 1 end end return nil + 1 end")
end)

test("a loop is still left by its break after more times than are followed", function()
	analyze[[
		local tokens = {}
		for i = 1, 100 do tokens[i] = "x" end
		tokens[101] = "$EOF$"
		local function find_end()
			local i = 1
			attest.expect_diagnostic("warning", "too many iterations")

			while true do
				if tokens[i] == "$EOF$" then break end

				i = i + 1
			end

			return i
		end

		attest.subset_of(find_end(), _ as number)
	]]
end)

test("the condition of a while narrows a variable in the body", function()
	analyze[[
		local x: number | nil
		while x do
			attest.equal(x, _ as number)
			break
		end
	]]
end)

test("the body of a while loop is run when its condition is true, after it when it is false", function()
	analyze[[
		local function f(x: nil | {next = any})
			while x do
				attest.equal(x, _ as {next = any})
				x = x.next
			end

			attest.equal(x, nil)
		end
	]]
end)

test("after a while loop with a break nothing is known of its condition", function()
	analyze[[
		local function f(x: nil | {next = any}, c: boolean)
			while x do
				if c then break end
				x = x.next
			end

			attest.equal(x, _ as nil | {next = any})
		end
	]]
end)

test("a counter in a loop with a break that might be taken is not what it was the first time around", function()
	analyze[[
		local x, y = 0, 0

		while math.random() > 0.5 do
			if x == 3 then y = 1 end

			x = x + 1

			if x == 5 then break end
		end

		attest.subset_of(100, x)
		attest.subset_of(1, y)
	]]
end)

test("a loop that is only sometimes over after some times around can go on any number of times", function()
	analyze[[
		local x, y = 0, 0

		while y < 5 do
			if math.random() > 0.5 then
				x = x + 1
				y = 0
			end

			y = y + 1
		end

		attest.subset_of(100, x)
	]]
end)
