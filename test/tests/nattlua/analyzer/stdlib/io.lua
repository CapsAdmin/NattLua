-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("the iterator of io.lines and file:lines() ends with nil, so the line in the loop is a string", function()
	analyze[[
		local f = io.open("x", "rb")

		if f then
			for line in f:lines() do
				local x = line:sub(1, 1)
			end

			for line in f:lines("*l") do
				local x = line:sub(1, 1)
			end
		end

		for line in io.lines("file.txt") do
			local x = line:upper()
		end

		for line in io.lines("file.txt", "*l") do
			local x = line
		end
	]]
end)

test("io.write accepts numbers as well as strings", function()
	analyze[[
		io.write("a", 1, 2.5, "\n")
		io.write(_ as number)
		io.write(_ as string | number)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("io functions that work on the default input and output files can be called with and without a file", function()
	analyze[[
		local out = io.output()
		io.output("file.txt")
		local input = io.input()
		io.input("file.txt")
		local tmp = io.tmpfile()
		io.close(tmp)
		io.close()
	]]
end)
