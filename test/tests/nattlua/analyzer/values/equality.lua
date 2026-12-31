test("two calls that return a table may or may not give the same table, so comparing them is true or false", function()
	analyze[[
		local type get_a_table = function=()>({})

		attest.equal(get_a_table() == get_a_table(), _ as true | false)
	]]
end)

test("a table is equal to another variable that holds it", function()
	analyze[[
		-- if a table is created a runtime, it should have a reference id that it can compare itself to
		local a = {}
		local b = a
		attest.equal(a == b, true)
	]]
end)

test("two tables that are made apart from each other are not equal", function()
	analyze[[
		local a = {}
		local b = {}
		attest.equal(a == b, false)
	]]
end)

test("two empty table types are equal, as the typesystem compares what the types are", function()
	analyze[[
		local type a = {}
		local type b = {}
		attest.equal<|a == b, true|>
	]]
end)

test("an empty table type is not equal to one with number keys", function()
	analyze[[
		local type a = {}
		local type b = {[number] = number}
		attest.equal<|a == b, false|>
	]]
end)

test("two table types with the same key and value types are equal", function()
	analyze[[
		local type a = {[number] = number}
		local type b = {[number] = number}
		attest.equal<|a == b, true|>
	]]
end)

test("a table type with literals is not equal to one with the types that the literals are of", function()
	analyze[[
		local type a = {[1] = 4}
		local type b = {[number] = number}

		attest.equal<|a == b, false|>
	]]
end)

test("nil is equal to nil", function()
	analyze("attest.equal(nil == nil, true)")
end)
