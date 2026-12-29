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
-- a list has no named fields, one that something else in the union has tells them apart and is not reported
analyze[[
	local type A = {kind = "a", x = number}
	local type B = {kind = "b", y = string}
	local type L = List<|A | string|>
	local function dot(o: L | A)
		attest.equal(o.x, _ as number | nil)
		attest.equal(o["x"], _ as number | nil)
	end
	local function by_condition(o: L | A)
		if o.kind then
			attest.equal(o, _ as A)
			return
		end
		attest.equal(o, _ as L)
	end
	local type Nested = {[number] = string | A | self}
	local function nested(o: string | A | Nested)
		if type(o) ~= "table" or o.kind then return end
		attest.equal(o, _ as Nested)
	end
	-- the ones that are not lists are reported as before
	local function other(o: L | A | B)
		attest.expect_diagnostic("error", "{no_key}")
		local x = o.x
		attest.equal(x, _ as number | nil)
	end
]]
-- a field that none of them has is reported
analyze[[
	local type A = {kind = "a", x = number}
	local function lists(o: List<|number|> | List<|string|>)
		attest.expect_diagnostic("error", "{no_key}")
		attest.expect_diagnostic("error", "{no_key}")
		local x = o.x
	end
	local function misspelled(o: List<|A|> | A)
		attest.expect_diagnostic("error", "{no_key}")
		attest.expect_diagnostic("error", "{no_key}")
		local x = o.knd
	end
	local function by_key(o: List<|A|> | A)
		attest.expect_diagnostic("error", "{no_key}")
		attest.expect_diagnostic("error", "{no_key}")
		local x = o["knd"]
	end
]]
-- calling a method that a list does not have stops the program
analyze[[
	local type A = {Get = function=(self)>(number)}
	local function method(o: List<|string|> | A)
		attest.expect_diagnostic("error", "{no_key}")
		o:Get()
	end
]]
