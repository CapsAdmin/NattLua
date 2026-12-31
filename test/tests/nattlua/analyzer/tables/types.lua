local current_environment = require("nattlua.analyzer.base.current_environment")
local shared = require("nattlua.types.shared")
local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

test("a table that refers to itself through a nested table is a subset of another one just like it", function()
	local analyzer = analyze([[
        local a = {a=true}
        a.foo = {lol = a}

        local b = {a=true}
        b.foo = {lol = b}
    ]])
	local a = variables.GetLocalOrGlobalValue(analyzer, LString("a"))
	local b = variables.GetLocalOrGlobalValue(analyzer, LString("b"))
	local ok, err = shared.IsSubsetOf(a, b)

	if not ok then error(err) end

	equal(true, ok)
end)

test("a table type is literal when all of its fields are, also in nested tables", function()
	local a = analyze[[
        local type a = {a = 1, b = 2}
    ]]
	current_environment.PushAnalyzerEnvironment(a, "typesystem")
	equal(variables.GetLocalOrGlobalValue(a, LString("a")):IsLiteral(), true)
	current_environment.PopAnalyzerEnvironment(a)
	local a = analyze[[
        local type a = {a = 1, b = 2, c = {c = true}}
        ]]
	current_environment.PushAnalyzerEnvironment(a, "typesystem")
	equal(variables.GetLocalOrGlobalValue(a, LString("a")):IsLiteral(), true)
	current_environment.PopAnalyzerEnvironment(a)
end)

test("a table type is not literal when a key or a value is a type like string, or a nested field is any", function()
	local a = analyze[[
        local type a = {a = number, [string] = boolean}
    ]]
	current_environment.PushAnalyzerEnvironment(a, "typesystem")
	equal(variables.GetLocalOrGlobalValue(a, LString("a")):IsLiteral(), false)
	current_environment.PopAnalyzerEnvironment(a)
	local a = analyze[[
        local type a = {a = 1, b = 2, c = {c = any}}
    ]]
	current_environment.PushAnalyzerEnvironment(a, "typesystem")
	equal(variables.GetLocalOrGlobalValue(a, LString("a")):IsLiteral(), false)
	current_environment.PopAnalyzerEnvironment(a)
end)

test("self in a table type that is extended is the extended table, also in the functions of the base", function()
	local a = analyze[[
	        -- self reference
	        local type Base = {
	            Test = function=(self, number)>(number),
	        }

	        local type Foo = Base extends {
	            GetPos = function=(self)>(number),
	        }

	        -- have to use as here because {} would not be a subset of Foo
	        local x = _ as Foo

	        attest.equal(x:Test(1), _ as number)
	        attest.equal(x:GetPos(), _ as number)

	        local func = x.Test
	    ]]
	equal(variables.GetLocalOrGlobalValue(a, LString("func")):GetInputSignature():GetWithNumber(1):Get(LString("GetPos")).Type, "function")
	equal(variables.GetLocalOrGlobalValue(a, LString("func")):GetInputSignature():GetWithNumber(1):Get(LString("Test")).Type, "function")
end)

test("a field that is self in a table type is the table that extends it", function()
	analyze[[
		local type a = {
			foo = self,
		}

		local type b = {
			bar = true,
		} extends a

		attest.equal<|b.bar, true|>
		attest.equal<|b.foo, b|>
	]]
end)

test("a table that extends another table has the fields of both", function()
	analyze[[
		local type A = {
			Foo = true,
		}

		local type B = {
			Bar = false,
		}

		attest.equal<|A extends B, {Foo = true, Bar = false}|>
	]]
end)

test("table + table has the fields of both, and the right one decides a field that both have", function()
	analyze[[
		local type A = {
			Foo = true,
			Bar = 1,
		}

		local type B = {
			Bar = false,
		}

		attest.equal<|A + B, {Foo = true, Bar = false}|>
	]]
end)

test("a table declared as a list of numbers is not literal when it is given literals", function()
	analyze[[
		local tbl:{[number] = number} = {1,2,3}
		local analyzer function check_literal(tbl: any)
			assert(tbl:IsLiteral() == false)
		end
		check_literal(tbl)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("an empty table can be given to a parameter of A & B that writes to a field, when all fields can be nil", function()
	analyze[[
		local type ShapeA = {Foo = boolean | nil}
		local type ShapeB = {Bar = string | nil}

		local function mutate(obj: ShapeA & ShapeB)
			obj.Bar = "asdf"
		end

		local obj = {}
		mutate(obj)
	]]
end)

test("writing to a parameter that is Immutable of A & B is an error", function()
	analyze(
		[[
	    local type ShapeA = {Foo = boolean | nil}
	    local type ShapeB = {Bar = string | nil}

	    local function mutate(obj: Immutable<|ShapeA & ShapeB|>)
	        obj.Bar = "asdf"
	    end

	    local obj = {Foo = nil}
	    mutate(obj)
	]],
		"immutable"
	)
end)

-- TODO: might be a duplicate of "an empty table can be given to a parameter of A & B that writes to a field, when all fields can be nil"
test("an empty table can be given as A & B when all the fields in both can be nil", function()
	analyze[[
		local type ShapeA = {Foo = boolean | nil}
		local type ShapeB = {Bar = string | nil}

		local function mutate(obj: ShapeA & ShapeB)

		end

		local obj = {}
		-- should be okay, because all the values in the contract can be nil
		mutate(obj)
	]]
end)

test("an empty table can not be given as A & B when their fields can not be nil", function()
	analyze(
		[[
	    local type ShapeA = {Foo = boolean}
	    local type ShapeB = {Bar = string}

	    local function mutate(obj: ShapeA & ShapeB)

	    end

	    local obj = {}
	    mutate(obj)
	]],
		"{ } {no_key}{any}Foo"
	)
end)

test("a table with only the fields of A can not be given as A & B", function()
	analyze(
		[[
	    local type ShapeA = {Foo = boolean}
	    local type ShapeB = {Bar = string}

	    local function mutate(obj: ShapeA & ShapeB)

	    end

	    local obj = {Foo = true}
	    mutate(obj)
	]],
		"{no_key} \"Bar\""
	)
end)

test("an optional field of a parameter that is A & B is what was last assigned to it", function()
	analyze[[
		local type Foo = {}
		local type Bar = {
			field = number | nil,
		}

		local function test(ent: Foo & Bar)
			attest.equal(ent.field, _ as nil | number)
			ent.field = 1
			attest.equal(ent.field, _ as number)
			ent.field = nil
			attest.equal(ent.field, _ as nil)
		end

		test(_ as Foo & Bar)
	]]
end)

-- TODO: might be a duplicate of "an optional field of a parameter that is A & B is what was last assigned to it"
test("an optional field of A & B is what was last assigned to it in a function that is not called", function()
	analyze[[
		local type Foo = {}
		local type Bar = {
			field = number | nil,
		}

		local function test(ent: Foo & Bar)
			attest.equal(ent.field, _ as nil | number)
			ent.field = 1
			attest.equal(ent.field, _ as number)
			ent.field = nil
			attest.equal(ent.field, _ as nil)
		end
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("optional fields of A & B can be assigned nil and the result of a method after a comparison with it", function()
	analyze[[
		local type Entity = {
			GetModel = function=(self)>(string),
			GetBodygroup = function=(self, number)>(number),
		}

		type Entity.@Name = "Entity"

		local type HeadPos = {
			findheadpos_head_bone = number | nil,
			findheadpos_head_attachment = string | nil,
			findheadpos_last_mdl = string | nil,
		}

		local function FindHeadPosition(ent: Entity & HeadPos)

			if ent.findheadpos_last_mdl ~= ent:GetModel() then
				ent.findheadpos_head_bone = nil
				ent.findheadpos_head_attachment = nil
				ent.findheadpos_last_mdl = ent:GetModel()
			end

		end
	]]
end)

test("table + table is the same as table & table when they have no field in common", function()
	analyze[[
		local type Foo = { bar = 1337 }
		local type Bar = { foo = 8888 }
		attest.equal<|Foo + Bar, Foo & Bar|>
	]]
end)

test("a table with one more field that can be nil is a subset of the table without it", function()
	analyze[[
		local analyzer function test(a: any, b: any)
			error_handling.ErrorIfFalse(analyzer, shared.IsSubsetOf(b, a))
		end

		test(_ as {foo = number}, _ as {foo = number, bar = nil | number})
	]]
end)

test("a table that a type function returns has its fields analyzed as types", function()
	analyze[[
		local function test<||>
			-- make sure we are analyzing nodes in the typesystem
			return {
				a = 1 | 2,
				b = function=(string)>(number),
			}
		end

		attest.equal(test().a, _ as 1 | 2)
		attest.equal(test().b, _ as function=(string)>(number))
	]]
end)

test("a string key that starts with @ is an ordinary field in the runtime", function()
	analyze[[
		local tbl = {}
		tbl["@hello"] = true
		attest.equal(tbl, {["@hello"] = true})
	]]
end)

test("setting a string key that starts with @ in the typesystem is an error when there is no such special field", function()
	analyze(
		[[
	    local tbl = {}
	    type tbl["@hello"] = true
	    attest.equal(tbl, {["@hello"] = true})
	]],
		"special field .*hello.* {does_not_exist}"
	)
end)

test("a copy of a table type that refers to itself is another object that is equal to it", function()
	analyze[[
		local type X = {
			foo = true | false | self,
			func = function=()>((self, CurrentType<|"tuple"|>)),
			bar = {x = 1, ref = CurrentType<|"table"|>},
			ref = function=(CurrentType<|"table"|>)>(nil),
		 }

		 local analyzer function test(x: any)
			local copy = x:Copy()
			assert(copy ~= x)
			assert(tostring(copy) == tostring(x))
			assert(shared.Equal(copy, x))
			assert(shared.Equal(x, copy))
		 end

		 test(X)
	]]
end)

test("tables whose fields can be nil or lists of different types are not equal", function()
	analyze[[
		attest.equal<|{test = nil | {string}} == {test = nil | {number}}, false|>
	]]
end)

test("special fields that do not exist are an error when they are set and when they are read", function()
	do -- unknown special fields (like the old @Self) should be reported, not crash the analyzer
		analyze(
			[[
	        local meta = {}
	        meta.__index = meta
	        type meta.@Self = {}
	    ]],
			"special field .- {does_not_exist}"
		)
		analyze(
			[[
	        local type T = {}
	        type T.@Foo = 1
	    ]],
			"special field .- {does_not_exist}"
		)
		analyze(
			[[
	        local type T = {}
	        local type x = T.@Foo
	    ]],
			"special field .- {does_not_exist}"
		)
		analyze(
			[[
	        local function f() end
	        local type x = typeof f
	        local type y = x.@Foo
	    ]],
			"special field .- {does_not_exist}"
		)
	end
end)

test("what is written to a copy of a table made by an analyzer function is not written to the other one", function()
	analyze[[
		analyzer function copy_of(tbl: Table): Table
			return tbl:Copy()
		end

		local t = {x = 1}
		local c = copy_of(t)
		c.x = 2
		attest.equal(c.x, 2)
		attest.equal(t.x, 1)
		t.x = 3
		attest.equal(c.x, 2)
	]]
end)

test("extending a table with a number is an error", function()
	analyze([[local type A = {a = number} & 1]], "cannot be extended with")
end)

test("extending a table with a deferred type that is not set yet is an error", function()
	analyze(
		[[
	    local type B = deferred
	    local type A = {a = number} & B
	    type B = {b = number}
	]],
		"cannot be extended with"
	)
end)

test("a generic array type with a length takes a list of that length", function()
	analyze[[
		local function Array<|T: any, L: number|>
			return {[1 .. L] = T}
		end

		local list: Array<|number, 3|> = {1, 2, 3}
	]]
end)

test("a generic array type with a length does not take a list that is longer", function()
	analyze(
		[[
	        local function Array<|T: any, L: number|>
	            return {[1 .. L] = T}
	        end

	        local list: Array<|number, 3|> = {1, 2, 3, 4}
	    ]],
		"{the_key} 4 {key_not_allowed}"
	)
end)

test("readonly is only a marker in front of a field name", function()
	analyze[[
		local type T = {readonly = number}
		attest.equal<|T.readonly, number|>
	]]
end)

test("a type made with extends has the methods and fields of both types", function()
	analyze[[
		local type Vec2 = {x = number, y = number}
		local type Vec3 = {z = number} extends Vec2

		local type Base = {
			Test = function=(self)>(number),
		}

		local type Foo = Base extends {
			SetPos = function=(self, pos: Vec3)>(nil),
			GetPos = function=(self)>(Vec3),
		}

		-- have to use the as operator here because {} would not be a subset of Foo
		local x = _ as Foo

		x:SetPos({x = 1, y = 2, z = 3})
		local a = x:GetPos()
		local z = a.x + 1

		attest.equal(z, _ as number)

		local test = x:Test()
		attest.equal(test, _ as number)
	]]
end)

test("a field that is left out of a table given as A & B can be nil, in the function and in what it returns", function()
	analyze[[
		local type MyTable = {foo = number}

		local function foo(tbl: MyTable & {bar = boolean | nil})
			attest.equal<|tbl.foo, number|>
			attest.equal<|tbl.bar, boolean | nil|>
			return tbl
		end

		local tbl = foo({
			foo = 1337
		})

		attest.equal<|tbl.foo, number|>
		attest.equal<|tbl.bar, boolean | nil|>
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a json type can refer to the union it is in with CurrentType and a level", function()
	analyze[[
		local type Json = string | number | boolean | nil | {[string] = CurrentType<|"union", 2|>} | {[number] = CurrentType<|"union", 1|>}
		-- TODO, when we want to get the current union, we have to get it 1 level above the current because of how the union operator is evaluated

		local json: Json = {
			foo = {1, 2, 3},
			bar = true,
			faz = {
				asdf = true,
				bar = false,
				foo = {1,2,3},
				lol = {},
			}
		}
	]]
end)

-- TODO: looks off, foo = {1, 2, 3} has number keys that the type does not allow either, so the error can be about it and not about [2] = false
test("a table in a table is checked against the union that CurrentType refers to", function()
	analyze(
		[[
	    local type Json = string | number | boolean | {[string] = CurrentType<|"union"|>}

	    local json: Json = {
	        foo = {1, 2, 3},
	        bar = true,
	        faz = {
	            asdf = true,
	            [2] = false,
	            foo = {1,2,3},
	            lol = {},
	        }
	    }
	]],
		"2{any}{mismatch}{any}string"
	)
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("the values from an index and up can be the union that the table is in with CurrentType", function()
	analyze[[
		local type VirtualNode = string | {string, {[string] = any}, [3 .. inf] = CurrentType<|"union"|>}
		local myNode: VirtualNode = {
			"div",
			{id = "parent"},
			{"div", {id = "first-child"}, "I'm the first child"},
			{"div", {id = "second-child"}, "I'm the second child"},
		}
	]]
end)

-- TODO: looks off, it is pending without a reason
test("a number key in a table deep in a type that refers to itself with CurrentType is an error", function()
	pending(
		[[
	    local type VirtualNode = string | {string, {[string] = any}, [3 .. inf] = CurrentType<|"union"|>}
	    local myNode: VirtualNode = {
	        "div",
	        {id = "parent"},
	        {"div", {id = "first-child"}, "I'm the first child"},
	        {"div", {1,id = "second-child"}, "I'm the second child"},
	    }
	]],
		"1{any}{mismatch}{any}string"
	)
end)

test("the name of the type that is assigned is that type, also in a table in it", function()
	analyze[[
		local type Node = {kind = string, exps = {[number] = Node}, m = {[string] = {x = Node}}}
		local function f(n: Node)
			attest.equal(n.exps[1].kind, _ as string)
			attest.equal(n.m["a"].x.kind, _ as string)
		end
	]]
end)

test("in a union that is assigned the name is the union, not the table it is written in", function()
	analyze[[
		local type T = {kind = "a", name = string} | {kind = "wrap", inner = T}
		local type D = deferred
		type D = {kind = "a", name = string} | {kind = "list", items = {[number] = D | nil}} | nil

		local function f(t: T, d: D)
			local wrapped: T = {kind = "wrap", inner = t}

			if t.kind == "wrap" then
				local inner = t.inner

				if inner.kind == "a" then attest.equal(inner.name, _ as string) end
			end

			local list: D = {kind = "list", items = {d}}
		end
	]]
end)

test("a field that is self in a table type is the table type itself", function()
	analyze[[
		local type a = {
			b = self,
		}
		attest.equal(a, a.b)
	]]
end)

test("a function in a table type whose parameter is self can be called as a method", function()
	analyze[[
		local type Entity = {
			GetChildBones = function=(string, number)>({[number] = number}),
			GetBoneCount = function=(self)>(number),
		}

		local e = _ as Entity
		attest.equal(e:GetBoneCount(), _ as number)
	]]
end)

test("a field that is self in a table type has the fields of the table, also several levels deep", function()
	analyze[[
		local type Foo = {
			x = number,
			y = self,
		}

		local x = {} as Foo

		attest.equal(x.y.y.y.x, _ as number)
	]]
end)

test("a field that has the name of the type it is declared in has the fields of that type, also several levels deep", function()
	analyze[[
		local type Foo = {
			x = number,
			y = Foo,
		}

		local x = {} as Foo

		attest.equal(x.y.y.y.x, _ as number)
	]]
end)

test("two table types can refer to each other when their fields are added after both are declared", function()
	analyze[[
        local type Ping = {}
        local type Pong = {}

        type Ping.pong = Pong
        type Pong.ping = Ping

        local x: Pong

        attest.equal(x.ping.pong.ping, Ping)
        attest.equal(x.ping.pong.ping.pong, Pong)
    ]]
end)

test("a copy of a table that is its own __index and is in its function types is equal to it", function()
	analyze[[
		local x = {foo = 1, bar = 2}
		x.__index = x
		x.func = _ as function=(lol: x | nil)>(x)
		x.bar = _ as function=(lol: x)>({lol = x})

		§assert(shared.Equal(env.runtime.x, env.runtime.x:Copy()))
	]]
end)
