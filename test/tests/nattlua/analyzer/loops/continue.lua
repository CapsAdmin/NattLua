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
