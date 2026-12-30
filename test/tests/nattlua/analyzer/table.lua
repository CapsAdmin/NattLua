local current_environment = require("nattlua.analyzer.base.current_environment")
local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString
local shared = require("nattlua.types.shared")

test("reassignment", function()
	local analyzer = analyze[[
        local tbl = {}
        tbl.foo = true
        tbl.foo = false
    ]]
	local tbl = variables.GetLocalOrGlobalValue(analyzer, LString("tbl"))
	equal(false, tbl:Get(LString("foo")):GetData())
	local analyzer = analyze[[
        local tbl = {foo = true}
        tbl.foo = false
    ]]
	local tbl = variables.GetLocalOrGlobalValue(analyzer, LString("tbl"))
	equal(false, tbl:Get(LString("foo")):GetData())
end)

test("typed field", function()
	local analyzer = analyze[[
        local tbl: {foo = boolean} = {foo = true}
    ]]
	equal(
		true,
		variables.GetLocalOrGlobalValue(analyzer, LString("tbl")):Get(LString("foo")):GetData()
	)
end)

test("typed table invalid reassignment should error", function()
	local analyzer = analyze(
		[[
            local tbl: {foo = 1} = {foo = 2}
        ]],
		"2 {mismatch} 1"
	)
end)

test("typed table invalid reassignment should error", function()
	local analyzer = analyze(
		[[
            local tbl: {foo = 1} = {foo = 1}
            tbl.foo = 2
        ]],
		"2 {mismatch} 1"
	)
	local v = variables.GetLocalOrGlobalValue(analyzer, LString("tbl"))
	analyze(
		[[
            local tbl: {foo = {number, number}} = {foo = {1,1}}
            tbl.foo = {66,66}
            tbl.foo = {1,true}
        ]],
		"{any}true {mismatch}{any}number"
	)
end)

test("typed table correct assignment not should error", function()
	analyze([[
        local tbl: {foo = true} = {foo = true}
        tbl.foo = true
    ]])
end)

test("nested typed list field should widen to contract", function()
	analyze([[
        local tbl: {loadings = List<|boolean|>} = {
            loadings = {true},
        }

        tbl.loadings[1] = false
        attest.equal(tbl.loadings[1], false)
    ]])
end)

test("nested typed table field should widen to contract", function()
	analyze([[
        local tbl: {inner = {flag = boolean}} = {
            inner = {flag = true},
        }

        tbl.inner.flag = false
        attest.equal(tbl.inner.flag, false)
    ]])
end)

test("self referenced tables should be equal", function()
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

test("indexing nil in a table should be allowed", function()
	local analyzer = analyze([[
        local tbl = {foo = true}
        local a = tbl.bar
    ]])
	equal("symbol", variables.GetLocalOrGlobalValue(analyzer, LString("a")).Type)
	equal(nil, variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetData())
end)

test("indexing nil in a table with a contract should error", function()
	analyze(
		[[
        local tbl: {foo = true} = {foo = true}
        local a = tbl.bar
    ]],
		"{no_key} \"bar\""
	)
end)

test("string: any", function()
	analyze([[
        local a: {[string] = any | nil} = {} -- can assign a string to anything, (most common usage)
        a.lol = "aaa"
        a.lol2 = 2
        a.lol3 = {}
    ]])
end)

test("empty type table shouldn't be writable", function()
	analyze([[
        local a: {} = {}
        a.lol = true
    ]], "{no_key}{any}lol")
end)

test("wrong right hand type should error", function()
	analyze(
		[[
        local {a,b} = nil
    ]],
		"expected a table on the right hand side, got"
	)
end)

test("should error when key doesn't match the type", function()
	analyze(
		[[
        local a: {[string] = string | nil} = {}
        a.lol = "a"
        a[1] = "a"
    ]],
		"{any}{mismatch}{any}string"
	)
end)

test("with typed numerically indexed table should error", function()
	analyze(
		[[
        local tbl: {1,true,3} = {1, true, 3}
        tbl[2] = false
    ]],
		"false{any}{mismatch}{any}true"
	)
end)

test("which has no data but contract says it does should return what the contract says", function()
	analyze[[
        local tbl = {} as {[string] = 1}
        attest.equal(tbl.foo, 1)
    ]]
	analyze(
		[[
        local tbl = {} as {[string] = 1}
        attest.equal(tbl[true], nil)
    ]],
		"{no_key} true"
	)
end)

test("is literal", function()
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

test("is not literal", function()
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
analyze[[
        -- table extending table
        local type A = {
            Foo = true,
        }

        local type B = {
            Bar = false,
        }

        attest.equal<|A extends B, {Foo = true, Bar = false}|>
    ]]
analyze[[
        -- table + table
        local type A = {
            Foo = true,
            Bar = 1,
        }

        local type B = {
            Bar = false,
        }

        attest.equal<|A + B, {Foo = true, Bar = false}|>
    ]]
analyze[[
        -- index literal table with string
        local tbl = {
            [ '"' ] = 1,
            [ "0" ] = 2,
        }

        local key: string
        local val = tbl[key]
        attest.equal(val, _ as 1 | 2 | nil)
    ]]
analyze[[
        -- non literal keys should be treated as literals when used multiple times in the same scope
        local foo: string
        local bar: string

        local a = {}
        a[foo] = a[foo] or {}
        a[foo][bar] = a[foo][bar] or 1

        attest.equal(a[foo][bar], 1)
    ]]
analyze[[
        -- table is not literal
        local tbl:{[number] = number} = {1,2,3}
        local analyzer function check_literal(tbl: any)
            assert(tbl:IsLiteral() == false)
        end
        check_literal(tbl)
    ]]
analyze[[
        -- var args with unknown length
        local tbl = {...}
        attest.equal(tbl[1], _ as any)
        attest.equal(tbl[2], _ as any)
        attest.equal(tbl[100], _ as any)
    ]]
analyze[[
    local list: {[number] = any} | {}
    list = {}
    attest.equal(list, _ as {})
    attest.equal<|list, {[number] = any} | {}|>
]]
analyze[[
    local a = {foo = true, bar = false, 1,2,3}
    attest.equal(a[1], 1)
    attest.equal(a[2], 2)
    attest.equal(a[3], 3)
]]
analyze[[
    local x = {nil, ""}
    attest.equal(#x, 2)
    attest.equal(x[1], nil)
    attest.equal(x[2], "")
]]

test("deep nested copy", function()
	local a = variables.GetLocalOrGlobalValue(analyze([[
        local a = {nested = {}}
        a.a = a
        a.nested.a = a
    ]]), LString("a"))
	equal(a:Get(LString("nested")):Get(LString("a")), a)
	equal(a:Get(LString("a")), a)
	equal(a:Get(LString("a")), a:Get(LString("nested")):Get(LString("a")))
end)

analyze[[
    local lol = {
        foo = true,
        bar = false,
        lol = 1,
    }
    
    local function test(token)
        -- here token is, string | string, but it should be string when being used as key
        return lol[token]
    end         
    
    local x = test(lol as string | string)
    attest.equal(x, _ as 1 | true | false | nil)    
]]
analyze[[
    local type T = {Foo = "something" | nil, Bar = "definetly"}

    local a = {} as T
    attest.equal<|a.Foo, nil | "something"|>

    a.Foo = nil
    attest.equal(a.Foo, nil)

    a.Foo = "something"
    attest.equal(a.Foo, "something")


    a.Foo = _ as "something" | nil
    attest.equal<|a.Foo, "something" | nil|>

    attest.equal<|a.Bar, "definetly"|>
]]
analyze[[
    local function fill(t)
        t.foo = true
    end
    
    local tbl = {}
    fill(tbl)
    attest.equal(tbl.foo, true)
]]
analyze[[
    local function fill(t: ref {foo = boolean, bar = number})
        t.foo = true
    end
    
    local tbl = {bar = 1, foo = false}
    fill(tbl)
    attest.equal(tbl.foo, true)
]]
analyze[[
    local type ShapeA = {Foo = boolean | nil}
    local type ShapeB = {Bar = string | nil}
    
    local function mutate(obj: ShapeA & ShapeB)
        obj.Bar = "asdf"
    end
    
    local obj = {}
    mutate(obj)
]]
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
analyze[[
    local type ShapeA = {Foo = boolean | nil}
    local type ShapeB = {Bar = string | nil}

    local function mutate(obj: ShapeA & ShapeB)

    end

    local obj = {}
    -- should be okay, because all the values in the contract can be nil
    mutate(obj)
]]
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
analyze[[
    §analyzer.config.allow_global_lookup = true
    attest.equal({UnknownGlobal()}, _ as {[1 .. inf] = any})
    attest.equal({UnknownGlobal(), 1}, _ as {any, 1})
    §analyzer.config.allow_global_lookup = false
]]
analyze[[
    local x = {nil, 1, nil, nil}
    attest.equal(#x, 2)
    attest.equal(x[1], nil)
    attest.equal(x[2], 1)
    attest.equal(x[3], nil)
]]
analyze[[
    local x = {1, nil, nil}
    attest.equal(#x, 1)
    attest.equal(x[1], 1)
    attest.equal(x[2], nil)
    attest.equal(x[3], nil)
]]
analyze[[
    local x = {nil, nil, nil}
    attest.equal(#x, 0)
]]
analyze[[
    local ipv4 = {(_  as string):match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")}
    attest.equal(ipv4[1], _ as string | nil)
    attest.equal(ipv4[2], _ as string | nil)
    attest.equal(ipv4[3], _ as string | nil)
    attest.equal(ipv4[4], _ as string | nil)
    attest.equal(ipv4[5], _ as nil)
]]
analyze[[

    local function test(tbl: ref {
        Foo = boolean,
        Bar = number,
        [string] = any,
    })
        attest.equal(tbl.Foo, _ as true)
        attest.equal(tbl.Bar, _ as 1337)
    
        tbl.NewField = 8888
        tbl.NewField2 = 9999
    
        attest.equal(tbl.NewField, 8888)
        attest.equal(tbl.NewField2, 9999)
    end
    
    local tbl = {Foo = true, Bar = 1337}
    
    test(tbl)
    
    attest.equal(tbl.Foo, _ as true)
    attest.equal(tbl.Bar, _ as 1337)
    attest.equal(tbl.NewField, 8888)
    attest.equal(tbl.NewField2, 9999)
    
]]
analyze[[
    local e = {}

    e.FOO = 1337
    
    if math.random() > 0.5 then
        e.FOO = 666
    end
    
    for k,v in pairs(e) do
        attest.equal(k, "FOO")
        attest.equal(v, _ as 666 | 1337)
    end
]]
analyze[[
    local META = {}

    function META:Test()

    end

    if not META["Foo"] then
        
    end

    §assert_diagnostic_count(analyzer, 1)
]]
analyze(
	[[
    local META = {} as {Test = function=(self)>(nil)}

    function META:Test()
    
    end
    
    if not META["Foo"] then
        
    end
]],
	"{no_key} \"Foo\""
)

if false then
	analyze[[
        local function tbl_get_foo(self)
            attest.equal(self.foo, 1337)
            return tbl.foo
        end

        local tbl = {}
        tbl.foo = 1337
        tbl.get_foo = tbl_get_foo
    ]]
end

analyze[[
    local function foo(tbl: {
        [number] = true,
        foo = true,
        bar = false,
    }) 
        local x = tbl[_ as number]
        local y = tbl[1]
        local z = tbl[_ as string]
        attest.equal(x,y)
        attest.equal(z, _ as nil | boolean)
    end
]]
analyze[[
    local lol: number
    local t = {}

    t[lol] = 1
    t[lol] = 2
    attest.equal(t[lol], 2)
]]
analyze(
	[[
    local RED = 1
    local BLUE = 2
    local GREEN: string
    local x: {[1 .. inf] = number} = {
        [RED] = 2,
        [BLUE] = 3,
        [GREEN] = 4,
    }
]],
	"{the_key} string {key_not_allowed}"
)
analyze[[
    local type Foo = { bar = 1337 }
    local type Bar = { foo = 8888 }
    attest.equal<|Foo + Bar, Foo & Bar|>
]]
analyze[[
    local tbl = {}
    tbl.foo = true
    tbl.bar = false

    local key = _ as "foo" | "bar"
    attest.equal<|tbl[key], true | false|>
]]
analyze[[
    local tbl = _ as {foo = true} | {foo = false}
    attest.equal<|tbl.foo, true | false|>
]]
analyze[[
    local analyzer function test(a: any, b: any)
        error_handling.ErrorIfFalse(analyzer, shared.IsSubsetOf(b, a))
    end
    
    test(_ as {foo = number}, _ as {foo = number, bar = nil | number})
]]
analyze(
	[[
    local t = {} as {
        foo = {foo = string}    
    }
    t.foo["test"] = true
]],
	"{no_key} \"test\""
)
analyze(
	[[
    local t = {} as {
        foo = {foo = string}    
    }
    t.bar = 1
]],
	"{no_key} \"bar\""
)
analyze([[
    local t = {} as {
        foo = {foo = string, [string] = string | nil}    
    }
    t.foo["test"] = "bar"
]])
analyze[[
    local t = {} as {[1 .. inf] = number}
    attest.equal(#t, _ as 1 .. 0x7ffffffc)
]]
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
analyze[[
    local function create_set(...)
        local res = {}
        for i = 1, select("#", ...) do
            res[ select(i, ...) ] = true
        end
        return res
    end
    
    local space_chars   = create_set(" ", "\t", "\r", "\n")
    attest.equal(space_chars, {
        [" "] = true,
        ["\t"] = true,
        ["\r"] = true,
        ["\n"] = true,
    })
]]
analyze[[
    local throw = function() error("!") end

    local map = {
        foo = function() if math.random() > 0.5 then throw() end return 1 end,
        bar = function() if math.random() > 0.5 then throw() end return 2 end,
    }

    local function main()
        local x = map[_ as string]
        if x then
            local val = x()
            return val
        end
        error("nope")
    end

    attest.equal(main(), _ as 1 | 2)
]]
analyze[[
    local tbl = {}
    table.insert(tbl, _ as number)
    table.insert(tbl, _ as string)
    attest.equal(tbl, {_ as number, _ as string})
]]
analyze[[
    local type t = {[any] = any}
    attest.equal(t["foo" as string], _ as any)
]]
analyze[[
    local type T = {
        foo = Table,
    }
    
    local x = {} as T
    
    x.foo.lol = true
    
    attest.equal(Table, _ as {[any] = any} )
]]
analyze[[
    
    local luadata = {}

    local type Context = {
        done = Table
    }
    function luadata.SetModifier(type: string, callback: function=(any, Context)>(nil), func: nil, func_name: nil)
    
    end
    
    luadata.SetModifier("table", function(tbl, context)
        context.done[tbl] = true
    
        attest.equal(Table, _ as {[any] = any})
    end)
]]
analyze[[
    local lookup = {
        [_ as 1 | 2] = "foo",
        [_ as 1337 | 155] = "bar",
    }
    
    attest.equal(lookup[_ as number], _ as "foo" | "bar" | nil)
]]
analyze[[
    local x = {666, foo = true}
    attest.equal(#x, 1)
]]
analyze[[
    local x = {[1] = 1, [2] = 1, [5] = 2}
    attest.equal(#x, 2)
]]
analyze[[
    local x = {[1 as number] = 1, [2] = 1}
    attest.equal(#x, _ as number)
]]
analyze[[
    local x = {666}

    if math.random() > 0.5 then
        table.insert(x, 1337)
    elseif math.random() > 0.5 then
        table.insert(x, 7777)
    elseif math.random() > 0.5 then
        table.insert(x, 555)
    end

    attest.equal(x[2], _ as 1337 | 7777 | 555 | nil)
]]
analyze[[
    local x: {[number] = 1337} = {1337}
    attest.equal(x[5], _ as 1337)
]]
analyze[[
    local x = {}
    x[_ as number] = 1337
    attest.equal(x[5], _ as nil | 1337)
]]
analyze[[
    local type_func_map = {
        [ "nil"     ] = true,
        [ "table"   ] = "lol",
        [ "string"  ] = 1337,
        [ "number"  ] = false,
        [ "boolean" ] = true,
    }
    
    attest.equal(type_func_map[_ as string], _ as true | "lol" | 1337 | false | nil)
]]
pending[[
    local operators: {[string] = function=(number, number)>(number)} = {
        ["+"] = function(l, r)
            return l + r
        end,
        ["-"] = function(l, r)
            return l - r
        end,
    }

    attest.equal<|operators["-"], function=(number, number)>(number)|>

    §assert_diagnostic_count(analyzer)
]]
analyze[[
    local type Lol = {}
    local function CreateLol()
        return { } as Lol
    end
    
    local type T = {
        foo = true,
    }
    local function lol()
    
        return CreateLol() as T
    end
    
    local x = lol()
    
    attest.expect_diagnostic("error", "{no_key}{any}bar")
    x.bar = false
    
    attest.equal(x, _ as {
        foo = true,
    })
    attest.equal(Lol, {})
    attest.equal(T, {foo = true})
]]
analyze[[
    local tbl = {
        foo = true,
        bar = true,
    }
    local key: string
    
    if tbl[key] then
        local key: string
        local xx = tbl[key]
        attest.equal(xx, _  as nil | true)
        local key2: string
        local xx = tbl[key2]
        attest.equal(xx, _  as nil | true)
    end
]]
analyze[[
    local tbl = {
        [1] = true,
        [2] = true,
    }
    local key: number
    
    if tbl[key] then
        local key: number
        local xx = tbl[key]
        attest.equal(xx, _  as nil | true)
        local key2: number
        local xx = tbl[key2]
        attest.equal(xx, _  as nil | true)
    end
]]

if jit then
	analyze[[
        local tbl = {
            foo = true,
            bar = true,
        }
        if tbl[_ as string] then
            local xx = tbl[_ as string]
            attest.equal(xx, _  as nil | true)
        end
    ]]
	analyze[[
        local tbl = {
            [1] = true,
            [2] = true,
        }
        if tbl[_ as number] then
            local xx = tbl[_ as number]
            attest.equal(xx, _  as nil | true)
        end
    ]]
end

analyze[[
    local tbl = {}
    tbl["@hello"] = true
    attest.equal(tbl, {["@hello"] = true})
]]
analyze(
	[[
    local tbl = {}
    type tbl["@hello"] = true
    attest.equal(tbl, {["@hello"] = true})
]],
	"special field .*hello.* {does_not_exist}"
)
analyze[[
    local tbl = {3, 2, 1}
    table.sort(tbl)
    attest.equal(tbl, {1, 2, 3})
]]
analyze[[
    local tbl = {1, 2, 3}

    table.sort(tbl, function(a, b)
        return a > b
    end)

    attest.equal(tbl, {3, 2, 1})
]]
analyze[[
    local tbl = {1, 3, 2}

    table.sort(tbl, function(a, b)
        return _ as boolean
    end)

    attest.equal(tbl, {1, 3, 2})
]]
analyze([[
    local x = {
        foo: string,
    }

    attest.equal(x.foo, _ as string)
]])
analyze(
	[[
    local x = {
        foo: string = 1337,
    }
]],
	"1337{any}{mismatch}{any}string"
)
analyze[[
    local x = {
        ["foo" .. "_" .. "bar"]: number
    }
    attest.equal(x.foo_bar, _ as number)  
]]
analyze(
	[[
    local x = {
        ["foo" .. "_" .. "bar"]: number = "test"
    }
    attest.equal(x.foo_bar, _ as number)  
]],
	"{any}{mismatch}{any}number"
)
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
analyze[[
    local tbl = {1, 2}
    local x = tbl[_ as any]
    attest.equal(x, _ as 1 | 2 | nil)
]]
analyze[[

local type Instruction = {[number] = number}
local type InstructionList = {[number] = Instruction}
local IRList = _ as InstructionList
local loopStart = _ as -inf .. inf
local i = 0
local curIR = assert(IRList[loopStart + i])[1]
attest.equal(curIR, _ as number)

]]
analyze[[
local analyzer function test(tbl: List<|any|>, pos_val: AllTypesUnion ~ nil, val_: AllTypesUnion) -- as a side effect, this also tests if AllTypesUnion ~ nil creates a new AllTypesUnion and doesn't mutate it
	
end

local function SplitHeader(header: string, ...: ...string)
	header = header:gsub("/%*.-%*/", "")
	local found = {}

	for _, what in ipairs({...}) do
		local _, stop_pos = header:find(".-" .. what)

		if stop_pos then
			stop_pos = stop_pos - #what
			test(found, stop_pos)
		end
	end
end

]]
analyze[[
local tbl = {"foo","bar","faz"}
attest.equal(#tbl, 3)
attest.equal(table.remove(tbl, 2), "bar")
attest.equal(tbl, {"foo", "faz"})
]]
analyze[[
local x = {
	foo: boolean = true,
	["bar"]: string = "hello",
}
attest.equal<|x, {foo = boolean, bar = string}|>
]]
analyze[[
local tbl = {
	callback = function(x) end,
	foo = 123,
	bar = true,
}
local type contract = {
	foo = number,
	callback = function=(self: self)>(number) | function=(self: self, n: number)>(number),
	bar = boolean,
}

local analyzer function test(tbl: any, contract: any)
	tbl:CopyLiteralness2(contract)

	for k, v in pairs(tbl:Get(types.LString("callback")):GetData()) do
		assert(v:GetInputSignature():GetWithNumber(1) == tbl)
	end
end

test<|tbl, contract|>
attest.equal(tbl, contract)
]]
analyze[[
attest.equal<|{test = nil | {string}} == {test = nil | {number}}, false|>
]]
analyze[[
local x = {"foo", "bar", "faz"}

for i, v in ipairs(x) do
	attest.subset_of(i, _ as number)
	x[v] = i
	x[i] = nil
end
attest.equal(x, _ as {foo = 1, bar = 2, faz = 3})
]]

test("repro number {mismatch} nil", function()
	analyze([=[
		local type TProfile = {
			_strings = {[number] = string | nil},
			_string_lookup = {[string] = number | nil},
			_string_count = number,
			_strings_flushed = number,
		}

		local function intern(self, s)
			self = self--[[# as TProfile]]
			s = s--[[# as string | nil]]
			if not s then return -1 end

			local sl = self._string_lookup
			local idx = sl[s]

			if idx then return idx end

			idx = self._string_count
			self._string_count = self._string_count + 1
			self._strings[idx] = s
			sl[s] = idx
			return idx
		end
	]=])
end)

analyze(
	[[
    -- a failing call as the last positional value in a table constructor should report the error
    local f = nil
    local t = {f()}
]],
	"{cannot_be_called}"
)
analyze(
	[[
    local t = {(5)()}
]],
	"{cannot_be_called}"
)

analyze(
	[[
    -- destructuring the result of a call that fails should report the error
    local f = nil
    local {a} = f()
]],
	"{cannot_be_called}"
)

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

analyze[[
    -- lazily creating tables with keys we know nothing about
    local cache = {}

    local function add(section: any, key: any, subkey: any)
        cache[section] = cache[section] or {}
        cache[section][key] = cache[section][key] or {}
        cache[section][key][subkey] = true
    end
]]
analyze[[
    local cache = {}
    local section = _ as any
    local key = _ as any
    cache[section] = {}
    attest.equal(cache[section], {})
    cache[section][key] = true
]]

analyze[[
    -- indexing a table that has a range as key with a number we know nothing about
    local type T = {[0 .. 9] = number}
    local type w = T[number]
    attest.equal<|w, nil | number|>
    local t = _ as {[1 .. inf] = string}
    attest.equal(t[_ as number], _ as nil | string)
]]

analyze[[
    -- t[k] is only known as long as k is the same variable with the same value
    local cache = {}
    local k = _ as any
    cache[k] = {}
    attest.equal(cache[k], {})
    k = _ as any
    attest.equal(cache[k], _ as nil | {})
]]
analyze[[
    local cache = {}
    local k = _ as any
    cache[k] = {}

    if _ as boolean then
        k = _ as any
    end

    attest.equal(cache[k], _ as nil | {})
]]
analyze[[
    local cache = {}
    local k = _ as any
    cache[k] = {}

    local function change()
        k = _ as any
    end

    change()
    attest.equal(cache[k], _ as nil | {})
]]
analyze[[
    -- narrowing the variable does not make it another key
    local cache = {}
    local k = _ as any
    cache[k] = {}

    if k then
        attest.equal(cache[k], {})
    end

    local s = _ as string | nil
    if s then
        cache[s] = 1
        if s ~= "a" then
            attest.equal(cache[s], 1)
        end
    end
]]
analyze[[
    -- writing and reassigning the key many times does not run into the mutation limit
    local cache = {}
    local k = _ as any

    for i = 1, 60 do
        k = _ as any
        cache[k] = i
    end
]]

-- reading with a string that is not the key that was written might not find anything
analyze[[
    local k = _ as string
    local k2 = _ as string
    local m = {a = "x"}
    m[k] = "y"
    attest.equal(m[k], "y")
    attest.equal(m[k2], _ as "y" | nil)
]]
analyze[[
    local quote = _ as string
    local map = {["\n"] = "\\n", [quote] = "\\" .. quote}
    local c = _ as string
    local found = map[c]
    attest.equal(found, _ as nil | string)
]]

-- assigning to a field of what a call returns
analyze[[
    local function get(): {x = number}
        return {x = 1}
    end

    get().x = 2
]]
analyze[[
    local function get(): any
        return 1
    end

    get().x = true
]]
analyze[[
    local t = {get = function() return {} as {x = number} end}

    t.get().x = 1
]]
analyze(
	[[
    local t = {get = function() return {} as {x = number} end}

    t.get().x = "a"
]],
	"\"a\" {mismatch} number"
)

-- a value that is set with a key that is one of several is set for one of them
analyze[[
    local function f(k: "a" | "b")
        local t = {}
        t[k] = true
        attest.equal(t.a, _ as true | nil)
        attest.equal(t.b, _ as true | nil)
    end
]]
analyze[[
    local function f(k: "a" | "b")
        local t = {a = 1, b = 2}
        t[k] = 5
        attest.equal(t.a, _ as 1 | 5)
        attest.equal(t.b, _ as 2 | 5)
    end
]]
analyze[[
    local function f(list: List<|"a" | "b"|>)
        local t = {}

        for _, k in ipairs(list) do
            t[k] = true
        end

        attest.equal(t.a, _ as true | nil)
    end
]]
-- one key is as it was
analyze[[
    local t = {}
    t.a = 1
    attest.equal(t.a, 1)
]]
analyze[[
    local k = "a" as "a"
    local t = {}
    t[k] = 1
    attest.equal(t.a, 1)
]]

-- a table that was made outside of a function, that the function fills in, has the key the next time it is called
analyze[[
    local cache = {}
    local function get(key: string)
        attest.equal(cache[key] == nil, _ as boolean)
        cache[key] = 1
    end
]]
analyze[[
    local cache = {}
    local function get(key: "a" | "b")
        attest.equal(cache[key] == nil, _ as boolean)
        cache[key] = false
    end
]]

-- t[k] with k being a union of keys is nil for the keys the table does not have
analyze[[
    local A = {a = 1, b = 2}
    local function f(key: "a" | "b" | "c")
        attest.equal(A[key], _ as 1 | 2 | nil)
    end
]]
analyze[[
    local A = {a = 1, b = 2}
    local B = {b = 1, c = 2}
    local function f(key: "a" | "b" | "c")
        if A[key] and not B[key] then
            attest.equal(key, _ as "a" | "b" | "c")
        end
    end
]]
analyze[[
    -- a value that is one of several is inserted once
    local t = {}
    table.insert(t, _ as "a" | "b")
    attest.equal(#t, 1)
    attest.equal(t[1], _ as "a" | "b")
]]
analyze[[
    -- a copy of a table is another table, what is written to one of them is not written to the other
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
analyze[[
    -- a table that is given where a table type is expected does not need the keys that can be nil, like one of any
    local function take(n: {a = number, b = any, c = nil | string}) end
    local t: {a = number} = {a = 1}
    take(t)
]]
analyze([[local type A = {a = number} & 1]], "cannot be extended with")
analyze(
	[[
    local type B = deferred
    local type A = {a = number} & B
    type B = {b = number}
]],
	"cannot be extended with"
)
analyze[[
    -- a table that is there already is seen through the contract, it may have more keys than it says
    local type Type = {typename = string}
    local type Record = Type & {declname = string}
    local r = _ as Record
    local t: Type = r
    local c: Type = {typename = "x", declname = "a"} as Record
    local d: Type = {typename = "x"}
    d = r
    attest.equal(t.typename, _ as string)
]]
analyze(
	[[
    local t: {typename = string} = {typename = "x"}
    t = {typename = "x", typo = 1}
]],
	"{the_key} \"typo\" {key_not_allowed}"
)
analyze(
	[[
    -- a field that can be nil does not have to be there, but is checked when it is
    local type N = {kind = string | nil}
    local ok: N = {}
    local ok2: N = {kind = "a"}
    local bad: N = {kind = 1}
]],
	"field \"kind\" does not match"
)
analyze(
	[[
    local function f(n: {kind = string | nil}) end
    f({kind = 1})
]],
	"does not match"
)
analyze[[
    -- an index whose value can be nil does not need entries, also in a table with fields
    local type Output = {[number] = string | nil, y = number | nil}
    local code: Output | nil
    code = {y = 1}
    local function f(o: Output) end
    f({y = 1})
]]
analyze([[local bad: {[number] = string, y = number} = {y = 1}]], "has no key number")

test("a key that is not known and is kept nowhere is not the same as another one", function()
	analyze[[
		local function f() return _ as number end
		local function g() return _ as number end
		local t = {}
		t[f()] = 1
		t[g()] = 2
		attest.equal(t[f()], _ as 1 | 2 | nil)
		local s = {}
		s[_ as string] = "a"
		attest.equal(s[g() .. ""], _ as "a" | nil)
	]]
end)
analyze[[
    -- every number is the same type object, a write of one in another branch does not say the first value was replaced
    local function f(a: number, b: number)
        local t = {}
        if math.random() > 0.5 then t.x = a end
        if math.random() > 0.5 then t.x = b end
        attest.equal(t.x, _ as nil | number)
    end
    f(1, 2)
]]
analyze[[
    -- a range key that is partly outside of a range key, or too long to look up key by key,
    -- has what the keys in it have
    local type T = {[0 .. 2] = number}
    attest.equal<|T[-inf .. 2], nil | number|>
    local type Big = {[0 .. 287] = string}
    attest.equal<|Big[0 .. 287], string|>
    attest.equal<|Big[0 .. 300], nil | string|>
    local type Lit = {[1] = "a", [500] = "b"}
    attest.equal<|Lit[0 .. 200], nil | "a"|>
]]
analyze[[
    -- a key that is one of several numbers is each of them
    local type U = {[0 | number] = string}
    attest.equal<|U[0 .. inf], nil | string|>
    attest.equal<|U[0 .. 300], string|>
]]
analyze[[
    -- a range is every number in it, so keys that are whole numbers do not cover it, a key between them is nil
    local map = {}
    local function a() return 1 end
    for i = 0, 255 do map[i] = a end
    local function byte(): 0 .. 255 return 1 end
    attest.equal(map[byte()], _ as nil | a)
    attest.equal(map[_ as 0.5 .. 1.5], _ as nil | a)

    -- ranges that are keys cover it when they have all of it between them
    local type R = {[0 .. 1] = string, [1 .. 3] = number, [3.5 .. 4] = boolean}
    attest.equal<|R[0 .. 3], number | string|>
    attest.equal<|R[0 .. 4], nil | boolean | number | string|>

    local partial = {}
    for i = 0, 254 do partial[i] = "x" end
    attest.equal(partial[byte()], _ as nil | "x")
]]
analyze[[
    -- what is written to t[i + 1] is what is read of t[i + 1], and t[i] is another field
    local function f(i: number)
        local t = {}
        t[i] = 1
        t[i + 1] = "x"
        attest.equal(t[i + 1], "x")
        attest.equal(t[i], 1)
    end
    f(_ as number)
]]

-- a call that gives one of several tuples is its first value in a table, and all of its values at the end of one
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

analyze[[
	local s = _ as string | "x"
	attest.equal((s:gsub("a", "b")), _ as string | "x")
]]

-- joining what is not a string or a number does not make the analyzer fail
analyze[[
	attest.expect_diagnostic("error", "{mismatch}")
	local x = table.concat({"a", {}, 1})
	attest.equal(table.concat({"a", "b", 1}, "-"), "a-b-1")
]]

-- one of several tuples that can go on without end does not make the table without end
analyze[[
	local function f(): (string, nil) | (number, ...any) return "a", nil end
	local t = {f()}
	attest.equal(t[1], _ as number | string)
]]
-- a cache that is made outside of the function has what an earlier call put there, also when its keys are tables
analyze(
	[[
    local type K = {name = string}
    local cache = {}

    local function get(k: K)
        if cache[k] then local x: number = "analyzed" end
        cache[k] = true
    end
]],
	"string.-does not match.-number"
)
analyze[[
    local type K = {name = string}

    local function get(k: K)
        local cache = {}
        attest.equal(cache[k], nil)
    end
]]
analyze(
	[[
    local type K = {name = string} | {id = number}
    local cache = {}

    local function get(k: K)
        if cache[k] then local x: number = "analyzed" end
        cache[k] = true
    end
]],
	"string.-does not match.-number"
)
analyze[[
    -- a map made outside of the function can have been given the key somewhere else
    local type A = {Type = "a", x = number}
    local type B = {Type = "b", y = number}
    local map: Map<|A | B, A | B|> = setmetatable({}, {__mode = "k"})
    local function set(k: A | B, v: A | B) map[k] = v end
    local function get(k: A | B) attest.equal(map[k], _ as nil | A | B) end
]]
analyze[[
    -- where a table is in the memory of the analyzer is not what the program sees
    attest.equal(tostring({}), "table: 0x000000000000")
    attest.equal(tostring(_ as 1 | true), _ as string)
]]
