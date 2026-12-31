test("nil fits any declared type or parameter when nil is not checked, like in Teal", function()
	analyze[[
		§analyzer.config.unchecked_nil = true
		local x: number = nil
		local s: string | boolean = nil
		local function f(n: number) return n end
		f(nil)
		local maybe: number | nil
		f(maybe)
	]]
end)

test("what is done to the nil of a value that can be nil is not reported", function()
	analyze[[
		§analyzer.config.unchecked_nil = true
		-- what is done to the nil of a value that can be nil is not reported
		local type Node = {kind = string | nil, e1 = Node | nil, exps = {[number] = Node | nil} | nil, f = function=()>(number) | nil}
		local function f(n: Node | nil, name: string | nil, num: number | nil)
			attest.equal(n.kind, _ as string | nil)
			attest.equal(n.e1.e1.kind, _ as string | nil)
			attest.equal(n.exps[1].kind, _ as string | nil)
			attest.equal(name:upper(), _ as string)
			attest.equal(#name, _ as 0 .. 0x7fffff00)
			attest.equal(num + 1, _ as number)
			attest.equal(name .. "x", _ as string)
			attest.equal(n.f(), _ as number)
			n.kind = "a"
		end
	]]
end)

test("indexing a value that is only nil is still reported", function()
	analyze(
		[[
	    §analyzer.config.unchecked_nil = true
	    local n = nil
	    local x = n.kind
	]],
		"cannot index nil"
	)
end)

-- TODO: looks off, the expected error only says that something does not match, not what
test("a string still does not fit a number when nil is not checked", function()
	analyze(
		[[
	    §analyzer.config.unchecked_nil = true
	    local x: number = "a"
	]],
		"{mismatch}"
	)
end)

-- TODO: looks off, the expected error only says that something does not match, not what
test("a field of the wrong type still does not fit a table type when nil is not checked", function()
	analyze(
		[[
	    §analyzer.config.unchecked_nil = true
	    local t: {a = number | nil} = {a = "a"}
	]],
		"{mismatch}"
	)
end)

-- TODO: looks off, the expected error only says that something does not match, not what
test("nil does not fit a number without the config", function()
	analyze([[local x: number = nil]], "{mismatch}")
end)

test("indexing a value that can be nil is reported without the config", function()
	analyze(
		[[
	    local function f(n: {kind = string} | nil)
	        local x = n.kind
	    end
	]],
		"cannot index nil"
	)
end)

test("a value that is nil is not a table when narrowing, though a table type accepts nil", function()
	analyze[[
		§analyzer.config.unchecked_nil = true
		-- what a type accepts is not what a value is, a value that is nil is not a table when narrowing
		local function f(t: {x = number} | nil, set: {[string] = boolean} | nil)
			if t and math.random() > 0.5 then return end
			if t then attest.equal(t, _ as {x = number}) end

			if set and set["a"] then return end
			if (not set) or set["b"] then return end
			attest.equal(set, _ as {[string] = boolean})
		end
	]]
end)

test("an analyzer function is given what of a value is not nil where it does not take nil", function()
	analyze[[
		§analyzer.config.unchecked_nil = true
		-- an analyzer function is given what of a value is not nil where it does not take nil
		local function f(): {[number] = string | nil} | nil return {} end
		local l = f()
		for i, v in ipairs(l) do attest.equal(v, _ as string) end
		table.insert(l, "a")
		attest.equal(table.concat(l), _ as string)
		local m: {[number] = string | nil}
		for i, v in ipairs(m) do end
	]]
end)

test("a key that can be nil reads only what the table has at the rest of it, a table has no nil key", function()
	analyze[[
		§analyzer.config.unchecked_nil = true
		-- a key that can be nil reads only what the table has at the rest of it, a table has no nil key
		local c = {tk = "x", [1] = true}
		local function f(i: integer | nil)
			local v = c[i]
			attest.equal(v, _ as true | nil)
		end
		f(_ as integer | nil)
	]]
end)

test("a table does not have to have every key of its type, like a record of Teal", function()
	analyze[[
		§analyzer.config.unchecked_nil = true

		local type Ctx = {
			name = string,
			count = number,
		}
		local a: Ctx = {name = "x"}
		local b: Ctx = {}
		local function f(): Ctx
			return {count = 1}
		end
	]]
end)
