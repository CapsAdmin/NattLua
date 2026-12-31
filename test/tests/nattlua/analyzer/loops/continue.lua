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
