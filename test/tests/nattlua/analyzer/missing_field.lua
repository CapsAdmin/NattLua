-- a field that only some of the types of a union have is nil in the others, which is still reported
analyze[[
	local type A = {kind = "a", x = number}
	local type B = {kind = "b", y = string}
	local function dot(o: A | B)
		attest.expect_diagnostic("error", "{no_key}")
		local x = o.x
		attest.equal(x, _ as number | nil)
	end
	local function by_key(o: A | B)
		attest.expect_diagnostic("error", "{no_key}")
		local x = o["x"]
		attest.equal(x, _ as number | nil)
	end
	local function text(o: A | string)
		attest.expect_diagnostic("error", "{no_key}")
		local x = o.x
		attest.equal(x, _ as number | nil)
	end
	local function list(o: List<|A|> | A)
		attest.expect_diagnostic("error", "{no_key}")
		local x = o.x
		attest.equal(x, _ as number | nil)
	end
	local function told_apart(o: A | B)
		if o.kind == "a" then attest.equal(o.x, _ as number) end
	end
]]
-- indexing a nil stops the program, it does not give nil
analyze[[
	local type A = {kind = "a", x = number}
	local function nilable(o: A | nil)
		attest.expect_diagnostic("error", "cannot index nil")
		local x = o.x
		attest.equal(x, _ as number)
	end
]]
