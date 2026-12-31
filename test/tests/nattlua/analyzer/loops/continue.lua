test("the code after a continue in a branch runs when the branch was not taken, and it is analyzed", function()
	analyze[[
		local function f(list: {[number] = number | string})
			for _, v in ipairs(list) do
				if type(v) ~= "number" then continue end
				attest.equal(v, _ as number)
				attest.expect_diagnostic("error", "{mismatch} string")
				local bad: string = 1
			end
		end
		f({1, "a"})
	]]
end)

test("a goto to a label that ends the loop is a continue", function()
	analyze[[
		local function f(list: {[number] = number | string})
			for _, v in ipairs(list) do
				if type(v) ~= "number" then goto continue end
				attest.equal(v, _ as number)
				::continue::
			end
		end
		f({1, "a"})
	]]
end)

test("a goto to the end of the outer loop ends the inner loop and jumps over what is after it", function()
	analyze[[
		local x = 0

		for i = 1, 3 do
			for j = 1, 3 do
				if j == 2 then goto continue end

				x = x + 1
			end

			x = 100
			::continue::
		end

		attest.equal(x, 3)
	]]
end)

test("what comes after a continue that might be taken might not have run", function()
	analyze[[
		local x = 1

		for i = 1, 1 do
			if math.random() > 0.5 then continue end

			x = 2
		end

		attest.equal(x, _ as 1 | 2)
		local y = 1

		for i = 1, 1 do
			if math.random() > 0.5 then goto continue end

			y = 2
			::continue::
		end

		attest.equal(y, _ as 1 | 2)
	]]
end)

test("the code after a continue that is always reached is not run", function()
	analyze[[
		local x = 1

		for i = 1, 3 do
			do
				continue
			end

			x = 2
		end

		attest.equal(x, 1)
	]]
end)
