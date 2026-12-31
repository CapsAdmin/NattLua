test("an Exclude written as an analyzer function removes a member from the union it is given", function()
	analyze([[
		local analyzer function Exclude(T: any, U: any)
			T:RemoveType(U)
			return T
		end

		local a: Exclude<|1|2|3, 2|>

		attest.equal(a, _ as 1|3)
	]])
end)

test("comparing the result of an own Exclude with other numbers is an error that says both unions", function()
	analyze(
		[[
	        local analyzer function Exclude(T: any, U: any)
	            T:RemoveType(U)
	            return T
	        end

	        local a: Exclude<|1|2|3, 2|>

	        attest.equal(a, _ as 11|31)
	    ]],
		"expected 11 | 31 got 1 | 3"
	)
end)

-- TODO: might be a duplicate of "an Exclude written as an analyzer function removes a member from the union it is given"
test("an Exclude written as an analyzer function gives the union without the member", function()
	analyze[[
		local analyzer function Exclude(T: any, U: any)
			T:RemoveType(U)
			return T
		end

		local a: Exclude<|1|2|3, 2|>
		attest.equal(a, _ as 1|3)
	]]
end)

-- TODO: might be a duplicate of "an Exclude written as an analyzer function removes a member from the union it is given"
test("an Exclude written as an analyzer function can return a copy of the union", function()
	analyze([[
		local analyzer function Exclude(T: any, U: any)
			T:RemoveType(U)
			return T:Copy()
		end

		local a: Exclude<|1|2|3, 2|>

		attest.equal(a, _ as 1|3)
	]])
end)

-- TODO: might be a duplicate of "comparing the result of an own Exclude with other numbers is an error that says both unions"
test("comparing the copy that an own Exclude returns with other numbers is an error that says both unions", function()
	analyze(
		[[
	    local analyzer function Exclude(T: any, U: any)
	        T:RemoveType(U)
	        return T:Copy()
	    end

	    local a: Exclude<|1|2|3, 2|>

	    attest.equal(a, _ as 11|31)
	]],
		"expected 11 | 31 got 1 | 3"
	)
end)

test("keysof the type of a nested table is a union of its keys", function()
	analyze[[
		local a = {
			b = {
				foo = true,
				bar = false,
				faz = 1,
			}
		}

		attest.equal(_ as keysof<|typeof a.b|>, _ as "bar" | "faz" | "foo")
	]]
end)

-- TODO: looks off, it is disabled with if false without a reason
test("Omit with string removes the string index and keeps the named fields", function()
	if false then
		analyze[[
	    local xx: {
	        [string] = true,
	        foo = 1337,
	    }

	    local yy: Omit<|xx, string|>
	    attest.equal(yy, {
	        foo = 1337,
	    })
	]]
	end
end)

test("Partial makes every field one that can be nil", function()
	analyze[[
		attest.equal<|
			Partial<|{
				foo = 1337 | nil,
				bar = 666,
			}|>,
			{
				foo = 1337 | nil,
				bar = 666 | nil,
			}
		|>
	]]
end)

test("Required removes nil from every field", function()
	analyze[[
		attest.equal<|
			Required<|{
				foo = 1337 | nil,
				bar = 666,
			}|>,
			{
				foo = 1337,
				bar = 666,
			}
		|>
	]]
end)

-- TODO: looks off, the error is only that 444 is not 666, it does not check that a value that fits the type of the field can not be written either
test("writing another value to a field of a Readonly table is an error", function()
	analyze(
		[[

	    local tbl = Readonly<|{
	        foo = 1337 | nil,
	        bar = 666,
	    }|>

	    tbl.bar = 444

	]],
		"444 {mismatch} 666"
	)
end)

test("Record is a table type with a field of the given type for each string in a union", function()
	analyze[[
		local type CatInfo = {
			age = number,
			breed = string,
		}

		local type CatName = "miffy" | "boris" | "mordred"

		local cats: Record<|CatName, CatInfo|> = {
			miffy = { age = 10, breed = "tabby" },
			boris = { age = 20, breed = "shiba" },
			mordred = { age = 30, breed = "sphynx" },
		}

		attest.equal(cats.boris.age, 20)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a table with only the picked fields can be given where Pick is the declared type", function()
	analyze[[
		local type Todo = {
			title = string,
			description = string,
			done = boolean,
		}

		local TodoPreview = Pick<|Todo, "title" | "done"|>

		local todo: TodoPreview = {
			title = "Get a new car",
			done = false,
		}
	]]
end)

-- TODO: looks off, the expected error is only the word done, which other errors match too, like the one of Omit for a missing key
test("a field that was removed with Omit does not have to be there, and is an error when it is", function()
	analyze(
		[[

	    local type Todo = {
	        title = string,
	        description = string,
	        done = boolean,
	    }

	    local TodoPreview = Omit<|Todo, "done" | "description"|>

	    local todo: TodoPreview = {
	        title = "Get a new car",
	    }

	    local todo: TodoPreview = {
	        title = "Get a new car",
	        done = false,
	    }
	]],
		"done"
	)
end)

test("Exclude removes a member from a union", function()
	analyze[[
		attest.equal<|
			Exclude<|1 | 2 | 3, 2|>,
			1 | 3
		|>
	]]
end)

-- TODO: might be a duplicate of "Extract of number from a union with several numbers gives all of them"
test("Extract of number from a union with one number gives that number", function()
	analyze[[
		attest.equal<|
			Extract<|1337 | "deadbeef", number|>,
			1337
		|>
	]]
end)

test("Extract of number from a union with several numbers gives all of them", function()
	analyze[[
		attest.equal<|
			Extract<|1337 | 231 | "deadbeef", number|>,
			1337 | 231
		|>
	]]
end)

test("Parameters and ReturnType give the declared types of a function by position", function()
	analyze[[
		local function foo(a: number, b: string, c: Table): boolean
			return true
		end

		attest.equal<|Parameters<|foo|>[1], number|>
		attest.equal<|Parameters<|foo|>[2], string|>
		attest.equal<|Parameters<|foo|>[3], Table|>

		attest.equal<|ReturnType<|foo|>[1], boolean|>
	]]
end)

test("ReturnType of an untyped function that was called has every value it can return, and nil when it may not", function()
	analyze[[
		local function foo()
			if math.random() > 0.5 then
				return true
			end

			if math.random() > 0.5 then
				return false
			end
		end

		foo()

		attest.equal<|ReturnType<|foo|>[1], boolean | nil|>
	]]
end)

test("ReturnType of an untyped function that was never called has every value it can return too", function()
	analyze[[
		local function foo()
			if math.random() > 0.5 then
				return true
			end

			if math.random() > 0.5 then
				return false
			end
		end

		attest.equal<|ReturnType<|foo|>[1], boolean | nil|>
	]]
end)

test("Parameters and ReturnType of a function that returns its argument are any without a type, or the declared one", function()
	analyze[[
		local function foo(x)
			return x
		end

		attest.equal<|Parameters<|foo|>[1], any|>
		attest.equal<|ReturnType<|foo|>[1], any|>

		local function foo(x: number)
			return x
		end

		attest.equal<|Parameters<|foo|>[1], number|>
		attest.equal<|ReturnType<|foo|>[1], number|>
	]]
end)

test("Uppercase and Lowercase change the case of a literal string", function()
	analyze[[
		attest.equal<|Uppercase<|"foo"|>, "FOO"|>
		attest.equal<|Lowercase<|"FOO"|>, "foo"|>

		-- something is up with chained calls in the typesystem
		--attest.equal<|Capitalize<|"foo"|>, "Foo"|>
		--attest.equal<|Uncapitalize<|"FOO"|>, "fOO"|>
	]]
end)

test("ReturnType, Parameters, return_type and argument_type of any are any", function()
	analyze[[
		-- any passes the Function contract, what it takes and gives is not known
		local f = _ as any
		attest.equal<|ReturnType<|f|>, any|>
		attest.equal<|Parameters<|f|>, any|>
		attest.equal<|return_type<|f|>, any|>
		attest.equal<|argument_type<|f|>, any|>
	]]
end)

test("a local declared as an enum is the value it is given, and any of the values of the enum in the typesystem", function()
	analyze[[
		local FOO = enum<|{
			A = 1,
			B = 2,
			C = 3,
		}|>

		local x: FOO = 2

		attest.equal(x, _ as 2)
		attest.equal<|x, 1 | 2 | 3|>

		-- make a way to undefine enums
		type A = nil
		type B = nil
		type C = nil
	]]
end)

test("ReturnIfNonLiteral gives the declared return type for an argument that is not literal", function()
	analyze[[
		local test = ReturnIfNonLiteral<|analyzer function(foo: number): number
			return 1
		end|>

		attest.equal(test(_ as number), _ as number)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("ReturnIfNonLiteral takes an analyzer function without a declared return type", function()
	analyze[[
		local test = ReturnIfNonLiteral<|analyzer function(foo: number)
			return 1, 2
		end|>

		local x = test(1)
	]]
end)
