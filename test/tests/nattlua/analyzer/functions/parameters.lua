local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

test("untyped arguments are ref any and the calls do not change the signature", function()
	local analyzer = analyze[[
        local function test(a,b,c)
            return a+c
        end

        test(1,"",3)
    ]]
	local func = variables.GetLocalOrGlobalValue(analyzer, LString("test"))
	local args = func:GetInputSignature()

	for i = 1, 3 do
		equal("any", args:GetWithNumber(i).Type)
		equal(true, func:IsInputModifier(i, "ref"))
	end

	equal("number", func:GetOutputSignature():GetWithNumber(1).Type)
end)

test("an untyped parameter of a function with typed ones is what each call gives it", function()
	analyze[[
		local function f(a: number, b)
			return b
		end

		attest.equal(f(1, "x"), "x")
		attest.equal(f(1, true), true)
	]]
end)

test("an untyped parameter can be given a number in one call and a string in another", function()
	analyze[[
		local func = function(one, two) end
		func(1, 2)
		func(1, "2")
	]]
end)

test("a ref parameter declared as string or nil is the literal string it is given", function()
	analyze[[
		local function foo(str: ref (nil | string))
			return str
		end
		attest.equal(foo("hello"), "hello")
	]]
end)

test("a string split in a loop gives the exact parts with ref parameters, and any number of strings without ref", function()
	analyze[[
		do
			local function length_split(str: ref string, len: ref (1 .. inf))
				assert(len > 0)
				local str_len = #str
				attest.equal(str_len, 3)

				attest.expect_diagnostic("warning", "if condition is always true")
				if str_len >= len then
					local tbl = {}
					local max = math.floor(str_len / len)
					attest.equal(max, 3)

					for i = 0, max do
						local left = i * len + 1
						local right = left + len - 1
						local res = str:sub(left, right)

						if res == "" then break end

						table.insert(tbl, res)
					end

					return tbl
				end

				return {str}
			end

			attest.equal(length_split("abc", 1), {"a", "b", "c"})
		end

		do
			local function length_split(str: ref string, len: ref (1 .. inf))
				assert(len > 0)
				local str_len = #str

				attest.expect_diagnostic("warning", "if condition is always true")
				if str_len >= len then
					local tbl = {}
					local max = math.floor(str_len / len)
					attest.equal(max, 1)

					for i = 0, max do
						local left = i * len + 1
						local right = left + len - 1
						local res = str:sub(left, right)

						if res == "" then break end

						table.insert(tbl, res)
					end

					return tbl
				end

				return {str}
			end

			attest.equal(length_split("abc", 2), {"ab", "c"})
		end

		do
			local function length_split(str: ref string, len: ref (1 .. inf))
				assert(len > 0)
				local str_len = #str

				attest.expect_diagnostic("warning", "if condition is always true")
				if str_len >= len then
					local tbl = {}
					local max = math.floor(str_len / len)

					for i = 0, max do
						local left = i * len + 1
						local right = left + len - 1
						local res = str:sub(left, right)

						if res == "" then break end

						table.insert(tbl, res)
					end

					return tbl
				end

				return {str}
			end

			attest.equal(length_split("abc", 3), {"abc"})
		end

		do
			local function length_split(str: string, len: (1 .. max))
				assert(len > 0)
				local str_len = #str
				attest.equal(str_len, _  as 0 .. 0x7fffff00)

				if str_len >= len then
					local tbl = {}
					local max = math.floor(str_len / len)
					attest.equal(str_len, _  as 1 .. 0x7fffff00)

					for i = 0, max do
						attest.equal(i, _  as 0 .. max)
						local left = i * len + 1
						local right = left + len - 1
						attest.equal(left, _  as 1 .. inf)
						attest.equal(right, _  as 1 .. inf)
						local res = str:sub(left, right)
						attest.equal(res, _  as string)

						if res == "" then break end

						table.insert(tbl, res)
					end

					return tbl
				end

				return {str}
			end

			-- the loop can add any number of them
			attest.equal(length_split("abc", 3), _ as { [1 .. 0x7ffffffc] = nil | string } | { [1] = string })
		end
	]]
end)

test("a modifier of a parameter can be written in < and >, also in function types", function()
	analyze[[
		local function f(x: <ref> string)
			attest.equal(x, "foo")
		end

		f("foo")

		local h: function=(x: <ref> {foo = nil | string})>(nil)
		local t = {foo = "x"}
		h(t)
		attest.equal(t.foo, "x")
	]]
end)

test("a parameter typed by a field that the function has just written has the widened type of that field", function()
	analyze[[
		local META = {}

		function META.GetSet(name: ref string, default: ref any)
			META[name] = default as NonLiteral<|default|>
			local x = function(val: META[name], ...: ...string)
				if name == "Str" then
					attest.equal(val, _ as string)
				else
					attest.equal(val, _ as number)
				end
				attest.equal<|..., _ as ((string,)*inf,)|>
			end
		end

		META.GetSet("Str", "1")
		META.GetSet("Num", 1)
		attest.equal(META.Str, _ as string)
		attest.equal(META.Num, _ as number)
	]]
end)

test("a parameter typed by a field keeps the type that the field had when the function was made", function()
	pending[[
		local META = {}

		function META.GetSet(name: ref string, default: ref any)
			META[name] = default as NonLiteral<|default|>
			local x = function(val: META[name]) end
		end

		META.GetSet("Data", "1")
		META.GetSet("Data", 1)
	]]
end)

test("untyped parameters are nil for the arguments that are left out", function()
	local analyzer = analyze[[
        local function foo(a, b, c)
            return a, b, c
        end

        local r1, r2, r3 = foo(1)
        attest.equal(r1, 1)
        attest.equal(r2, _ as nil)
        attest.equal(r3, _ as nil)

        local r4, r5, r6 = foo(1, 2)
        attest.equal(r4, 1)
        attest.equal(r5, 2)
        attest.equal(r6, _ as nil)
    ]]
end)

test("an untyped parameter of a function that nothing calls is a warning", function()
	local analyzer = analyze[[
        -- First verify it warns
        attest.expect_diagnostic("warning", "argument is untyped")
        local function foo(arg) end
    ]]
end)

test("a ref parameter that is a key of a table stays literal, so indexing the table with it gives that field", function()
	analyze[[
		local type tbl = {}
		tbl.foo = 1337
		local function test(key: ref keysof<|tbl|>)
			return tbl[key]
		end
		attest.equal(test("foo"), 1337)
	]]
end)

test("a ref parameter that can be nil is the literal of one call and nil in a call that leaves it out", function()
	analyze[[
		local i = 0
		local function test(x: ref (string | nil))
			if i == 0 then
				attest.equal<|typeof x, "foo"|>
			elseif i == 1 then
				attest.equal<|typeof x, nil|>
			end
			i = i + 1
		end

		test("foo")
		test()
	]]
end)

test("a ref number parameter that is given any is number", function()
	analyze[[
		local function foo(x: ref number)
			attest.equal(x, _ as number)
		end

		foo(_ as any)
	]]
end)

test("a parameter declared as number is returned as number, and an untyped one as the literal it is given", function()
	analyze[[
		local function test(num: number)
			attest.equal<|num, number|>
			return num
		end

		local a = test(1)
		attest.equal<|typeof a, number|>


		local function test(num)
			attest.equal<|num, 1|>
			return num
		end

		local a = test(1)
		attest.equal<|typeof a, 1|> -- TODO: we have to use typeof here because earlier we do type a = nil
	]]
end)

test("untyped parameters are ref any in the signature of a function that returns nil, whatever it was called with", function()
	analyze[[
		local function test(a,b): nil

		end

		test(true, true)
		test(false, false)

		attest.equal(test, _ as function=(a: ref any, b: ref any)>(nil))
	]]
end)

test("parameters declared as any are any without ref in the signature of a function that returns nil", function()
	analyze[[
		local function test(a: any,b: any): nil

		end

		test(true, true)
		test(false, false)

		attest.equal(test, _ as function=(a: any, b: any)>(nil))
	]]
end)

test("the untyped parameter in a signature allows what the function was called with", function()
	analyze[[
		local function test(a, b)

		end

		test(true, false)
		test(false, true)
		test(1, "")

		local analyzer function check(func: any, other: any)
			local a = func:GetInputSignature():GetWithNumber(1)     -- this is being crawled for some reason
			local b = types.Union({
				types.LNumber(1),
				types.False(),
				types.True()
			})

			assert(shared.IsSubsetOf(b, a))
		end

		check(test, "!")
	]]
end)
