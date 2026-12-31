test("a?.field of nil is nil", function()
	analyze[[
		local a: nil
		local x = a?.field
		attest.equal(x, nil)
	]]
end)

test("a?.field of a table that can not be nil is the field", function()
	analyze[[
		local a: {field = number}
		local x = a?.field
		attest.equal(x, _ as number)
	]]
end)

test("a?.field of a table that can be nil is the field or nil", function()
	analyze[[
		local a: nil | {field = number}
		local x = a?.field
		attest.equal(x, _ as nil | number)
	]]
end)

test("a?.b?.c of nil is nil", function()
	analyze[[
		local a: nil
		local x = a?.b?.c
		attest.equal(x, nil)
	]]
end)

test("a?.b?.c of tables that can not be nil is the innermost field", function()
	analyze[[
		local a: {b = {c = number}}
		local x = a?.b?.c
		attest.equal(x, _ as number)
	]]
end)

test("a call f?.() of nil is nil", function()
	analyze[[
		local f: nil
		local x = f?.(1, 2)
		attest.equal(x, nil)
	]]
end)

test("a?.field or b?.other is either of the fields, or nil when both a and b can be nil", function()
	analyze[[
		local a: nil | {field = number}
		local b: nil | {other = string}
		local x = a?.field or b?.other
		attest.equal(x, _ as nil | number | string)
	]]
end)

-- TODO: looks off, a?.field ?? 99 is never nil, as 99 is what it gives when the left side is nil, so nil should not be in the result
test("a?.field ?? 99 of a table that can be nil is typed as the field, 99 or nil", function()
	analyze[[
		local a: nil | {field = number}
		local x = a?.field ?? 99
		attest.equal(x, _ as 99 | nil | number)
	]]
end)
