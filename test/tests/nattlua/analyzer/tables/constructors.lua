-- TODO: might be a duplicate of "a table made of ... in a function that nothing calls has any at every index" in varargs.lua
test("varargs with an unknown length in a table give any at every index", function()
	analyze[[
		local tbl = {...}
		attest.equal(tbl[1], _ as any)
		attest.equal(tbl[2], _ as any)
		attest.equal(tbl[100], _ as any)
	]]
end)

test("items without a key are numbered from 1 when there are named fields before them", function()
	analyze[[
		local a = {foo = true, bar = false, 1,2,3}
		attest.equal(a[1], 1)
		attest.equal(a[2], 2)
		attest.equal(a[3], 3)
	]]
end)

-- TODO: might be a duplicate of "a nil before a value takes up an index and nils after the last value are not in the length"
test("a nil in front of a value in a table takes up an index and is counted in the length", function()
	analyze[[
		local x = {nil, ""}
		attest.equal(#x, 2)
		attest.equal(x[1], nil)
		attest.equal(x[2], "")
	]]
end)

test("a call of any fills the rest of the list when it is last, and is one value when it is not", function()
	analyze[[
		§analyzer.config.allow_global_lookup = true
		attest.equal({UnknownGlobal()}, _ as {[1 .. inf] = any})
		attest.equal({UnknownGlobal(), 1}, _ as {any, 1})
		§analyzer.config.allow_global_lookup = false
	]]
end)

test("a nil before a value takes up an index and nils after the last value are not in the length", function()
	analyze[[
		local x = {nil, 1, nil, nil}
		attest.equal(#x, 2)
		attest.equal(x[1], nil)
		attest.equal(x[2], 1)
		attest.equal(x[3], nil)
	]]
end)

-- TODO: might be a duplicate of "a nil before a value takes up an index and nils after the last value are not in the length"
test("nils after the last value in a table are nil and not in the length", function()
	analyze[[
		local x = {1, nil, nil}
		attest.equal(#x, 1)
		attest.equal(x[1], 1)
		attest.equal(x[2], nil)
		attest.equal(x[3], nil)
	]]
end)

test("the length of a table with only nils is 0", function()
	analyze[[
		local x = {nil, nil, nil}
		attest.equal(#x, 0)
	]]
end)

test("a call to match in a table gives a string or nil for each capture, and nil after the last", function()
	analyze[[
		local ipv4 = {(_  as string):match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")}
		attest.equal(ipv4[1], _ as string | nil)
		attest.equal(ipv4[2], _ as string | nil)
		attest.equal(ipv4[3], _ as string | nil)
		attest.equal(ipv4[4], _ as string | nil)
		attest.equal(ipv4[5], _ as nil)
	]]
end)

test("a field with a type and no value is that type", function()
	analyze([[
		local x = {
			foo: string,
		}

		attest.equal(x.foo, _ as string)
	]])
end)

test("a field with a type and a value that does not match it is an error", function()
	analyze(
		[[
	    local x = {
	        foo: string = 1337,
	    }
	]],
		"1337{any}{mismatch}{any}string"
	)
end)

test("a field whose key is an expression can have a type and no value", function()
	analyze[[
		local x = {
			["foo" .. "_" .. "bar"]: number
		}
		attest.equal(x.foo_bar, _ as number)
	]]
end)

test("a field whose key is an expression is an error when its value does not match its type", function()
	analyze(
		[[
	    local x = {
	        ["foo" .. "_" .. "bar"]: number = "test"
	    }
	    attest.equal(x.foo_bar, _ as number)  
	]],
		"{any}{mismatch}{any}number"
	)
end)

test("fields with a type and a value are the type and not the value", function()
	analyze[[
		local x = {
			foo: boolean = true,
			["bar"]: string = "hello",
		}
		attest.equal<|x, {foo = boolean, bar = string}|>
	]]
end)

test("a failing call as the last positional value in a table constructor is an error", function()
	analyze(
		[[
	    -- a failing call as the last positional value in a table constructor should report the error
	    local f = nil
	    local t = {f()}
	]],
		"{cannot_be_called}"
	)
end)

test("calling a number as the last positional value in a table constructor is an error", function()
	analyze(
		[[
	    local t = {(5)()}
	]],
		"{cannot_be_called}"
	)
end)

test("a call that gives one of several tuples is its first value in a table, and all of its values at the end of one", function()
	analyze[[
		local s = _ as string | "x"
		local a = {path = s:gsub("a", "b"), n = 1}
		attest.equal(a.path, _ as string | "x")
		local b = {s:gsub("a", "b"), true}
		attest.equal(b[1], _ as string | "x")
		attest.equal(b[2], true)
		local c = {s:gsub("a", "b")}
		attest.equal(c[1], _ as string | "x")
		attest.equal(c[2], _ as number | 0)
	]]
end)

test("one of several tuples that can go on without end does not make the table without end", function()
	analyze[[
		local function f(): (string, nil) | (number, ...any) return "a", nil end
		local t = {f()}
		attest.equal(t[1], _ as number | string)
	]]
end)

test("a list can be sparse", function()
	analyze[[
		local x = {
			[2] = 2,
			[10] = 3,
		}

		attest.equal(x[10], 3)
	]]
end)

test("the keys of a table can be given by locals", function()
	analyze[[
		local RED = 1
		local BLUE = 2
		local x = {
			[RED] = 2,
			[BLUE] = 3,
		}
		attest.equal(x[RED], 2)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a field of a union of tables can be read next to a condition on another field of it in the same constructor", function()
	analyze[[
		-- make sure table key values clear affected upvalues

		local buff: {x = number, y = number} | {x = number, y = string}

		local x = {
			bar = buff.y,
			foo = bit.band(buff.x, 1) ~= 0 and "directory" or "file"
		}
	]]
end)

-- TODO: might be a duplicate of "true and false can be keys, with a value that is nil from a local or written as nil"
test("true and false can be keys, with a value from a local that is nil", function()
	analyze[[
		--- tnew
		local a = nil
		local b = {}
		local t = {[true] = a, [false] = b or 1}
		attest.equal(t[true], nil)
		attest.equal(t[false], b)
	]]
end)

-- TODO: might be a duplicate of "true and false can be keys, with a value that is nil from a local or written as nil"
test("true and false can be keys, with nil written as the value", function()
	analyze[[
		--- tdup
		local b = {}
		local t = {[true] = nil, [false] = b or 1}
		attest.equal(t[true], nil)
		attest.equal(t[false], b)
	]]
end)

test("true and false can be keys, with a value that is nil from a local or written as nil", function()
	analyze[[
		do --- tnew
			local a = nil
			local b = {}
			local t = {[true] = a, [false] = b or 1}

			attest.equal(t[true], nil)
			attest.equal(t[false], b)
		end

		do --- tdup
			local b = {}
			local t = {[true] = nil, [false] = b or 1}
			attest.equal(t[true], nil)
			attest.equal(t[false], b)
		end
	]]
end)

test("a field given a number in the constructor is the literal number", function()
	analyze[[
		local a = {a = 1}
		attest.equal(a.a, nil as 1)
	]]
end)

test("a field of a table in a table is the literal it was given in the constructor", function()
	analyze[[
		local a = {a = {a = 1}}
		attest.equal(a.a.a, nil as 1)
	]]
end)

test("self in the constructor of a table is that table", function()
	analyze[[
		local a = {a = Any() as self}
		attest.equal(a.a, a)
	]]
end)
