test("reading an index that was not written of a list that is declared with number keys is the declared value", function()
	analyze[[
		local x: {[number] = 1337} = {1337}
		attest.equal(x[5], _ as 1337)
	]]
end)

test("a list of lists that is read with a range has a list of numbers in it once it is not nil", function()
	analyze[[
		local type Instruction = {[number] = number}
		local type InstructionList = {[number] = Instruction}
		local IRList = _ as InstructionList
		local loopStart = _ as -inf .. inf
		local i = 0
		local curIR = assert(IRList[loopStart + i])[1]
		attest.equal(curIR, _ as number)
	]]
end)

test("reading a list type with a literal index gives the type of its values without nil", function()
	analyze[[
		local a: {[number]=string}
		attest.equal(a[1], _ as string)
	]]
end)

test("a table with fields and a list part is a list to what takes a list", function()
	analyze[[
		local type Node = {kind = string, [number] = number}
		local n: Node = {kind = "a", 1}
		table.insert(n, 2)

		local function first(list: {[number] = any}) return list[1] end
		first(n)

		for i, v in ipairs(n) do
			attest.equal(i, _ as number)
			attest.equal(v, _ as number)
		end
	]]
end)

test("a table with only named fields is not a list to what takes a list", function()
	analyze(
		[[
	    local function first(list: {[number] = any}) return list[1] end
	    first(_ as {kind = string})
	]],
		"has no key number"
	)
end)
