local current_environment = require("nattlua.analyzer.base.current_environment")
local environment = require("nattlua.analyzer.base.environment")
local scopes = require("nattlua.analyzer.base.scopes")
local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString
-- check that type assert works
analyze("attest.equal(1, 2)", "expected.-2 got 1")
analyze("attest.equal(nil as 1|2, 1)", "expected.-1")
analyze("attest.equal<|string, number|>", "expected number got string")
analyze("attest.equal(not true, false)")
analyze("attest.equal(not 1, false)")
analyze("attest.equal(nil == nil, true)")

test("declaring base types", function()
	analyze[[
        local type Symbol = analyzer function(T: string)
            return types.Symbol((loadstring or load)("return " .. T:GetData())(), true)
        end
        
        -- primitive types
        local type Nil = Symbol("nil")
        local type True = Symbol("true")
        local type False = Symbol("false")
        local type Boolean = True | False
        local type Number = -inf .. inf | nan
        local type String = $".-"
        
        -- the any type is all types, but we need to add function and table later
        local type Any = Number | Boolean | String | Nil
        local type Function = function=(...Any)>(...Any)
        local type Table = {[Any] = Any}
        
        local analyzer function AddToUnion(union: any, what: any)
            -- this modifies the existing type rather than creating a new one
            union:AddType(what)
        end
        AddToUnion<|Any, Table|>
        AddToUnion<|Any, Function|>

        -- if the union sorting algorithm changes, we probably need to change this
        local analyzer function check()
            local a = tostring(env.typesystem.Any)
            local b = "$\".-\" | -inf..inf | false | function=((current_union,)*inf,)>((current_union,)*inf,) | nan | nil | true | { [current_union] = current_union }"
            if a ~= b then
                print(a)
                print(b)
                error("signatures dont' match!")
            end
        end
        check<||>
        

        local str: String = "asdasdawd"
        local b: Boolean = true
        local b: Boolean = false

        local tbl: Table = {
            foo1 = true,
            bar = false,
            asdf = "asdf",
            --[{foo2 = "bar"}] = "aaaaa",
            --[{foo3 = "bar"}] = {[{1}] = {}},
        }

        local type Foo = Symbol("asdf")
        attest.equal<|Foo == "asdf", false|>
    ]]
end)

test("escape comments", function()
	analyze[=[
        local a = --[[# 1 ^ ]] --[[# -1]] * 3 + 1 --[[# * 1]]
        local b = 1 ^ -1 * 3 + 1 * 1
        attest.equal(a, b)
    ]=]
	analyze([=[
        local function foo(
            a --[[#: string]], 
            b --[[#: number]], 
            c --[[#: string]]) 
        end
        attest.equal<|argument_type<|foo, 1|>[1], string|>
        attest.equal<|argument_type<|foo, 2|>[1], number|>
        attest.equal<|argument_type<|foo, 3|>[1], string|>
    ]=])
	analyze[=[
        --[[# local type a = 1 ]]
        attest.equal(a, 1)
    ]=]
end)

test("runtime scopes", function()
	local v = variables.GetLocalOrGlobalValue(analyze("local a = 1"), LString("a"))
	equal(true, v.Type == "number")
end)

test("default declaration is literal", function()
	analyze([[
        local a = 1
        local t = {k = 1}
        local b = t.k

        attest.literal<|a|>
        attest.literal<|b|>
    ]])
end)

test("runtime block scopes", function()
	local analyzer = analyze("do local a = 1 end")
	equal(false, (environment.GetDefaultEnvironment(analyzer, "runtime"):Get(LString("a"))))
	equal(
		1,
		scopes.GetScope(analyzer):GetChildren()[1]:GetUpvalues("runtime")[1]:GetValue():GetData()
	)
	local v = variables.GetLocalOrGlobalValue(analyze[[
        local a = 1
        do
            local a = 2
        end
    ]], LString("a"))
	equal(v:GetData(), 1)
end)

test("typesystem differs from runtime", function()
	local analyzer = analyze[[
        local a = 1
        local type a = 2
    ]]
	current_environment.PushAnalyzerEnvironment(analyzer, "runtime")
	equal(variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetData(), 1)
	current_environment.PopAnalyzerEnvironment(analyzer)
	current_environment.PushAnalyzerEnvironment(analyzer, "typesystem")
	equal(variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetData(), 2)
	current_environment.PopAnalyzerEnvironment(analyzer)
end)

test("global types", function()
	local analyzer = analyze[[
        do
            type a = 2
        end
        local b: a
        type a = nil
    ]]
	equal(2, variables.GetLocalOrGlobalValue(analyzer, LString("b")):GetData())
end)

test("constant types", function()
	local analyzer = analyze[[
        local a: 1
        local b: number
    ]]
	equal(true, variables.GetLocalOrGlobalValue(analyzer, LString("a")):IsLiteral())
	equal(false, variables.GetLocalOrGlobalValue(analyzer, LString("b")):IsLiteral())
end)

-- literal + vague = vague
test("1 + number = number", function()
	local analyzer = analyze[[
        local a: 1
        local b: number
        local c = a + b
    ]]
	local v = variables.GetLocalOrGlobalValue(analyzer, LString("c"))
	equal(true, v.Type == ("number"))
	equal(false, v:IsLiteral())
end)

test("1 + 2 = 3", function()
	local analyzer = analyze[[
        local a = 1
        local b = 2
        local c = a + b
    ]]
	local v = variables.GetLocalOrGlobalValue(analyzer, LString("c"))
	equal(true, v.Type == ("number"))
	equal(3, v:GetData())
end)

test("function return value", function()
	local analyzer = analyze[[
        local function test()
            return 1+2+3
        end
        local a = test()
    ]]
	local v = variables.GetLocalOrGlobalValue(analyzer, LString("a"))
	equal(6, v:GetData())
end)

do -- multiple function return values
	local analyzer = analyze[[
        local function test()
            return 1,2,3
        end
        local a,b,c = test()
    ]]
	equal(1, variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetData())
	equal(2, variables.GetLocalOrGlobalValue(analyzer, LString("b")):GetData())
	equal(3, variables.GetLocalOrGlobalValue(analyzer, LString("c")):GetData())
end

do -- scopes shouldn't leak
	local analyzer = analyze[[
        local a = {}
        function a:test(a, b)
            return nil, a+b
        end
        local _, a = a:test(1, 2)
    ]]
	equal(3, variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetData())
end

analyze[[
        -- explicitly annotated variables need to be set properly
        local a: number | string = 1
    ]]

do -- functions can modify parent scope
	local analyzer = analyze[[
        local a = 1
        local c = a
        local function test()
            a = 2
        end
        test()
    ]]
	equal(2, variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetData())
	equal(1, variables.GetLocalOrGlobalValue(analyzer, LString("c")):GetData())
end

do -- uncalled functions should be called
	local analyzer = analyze[[
        local lib = {}

        function lib.foo1(a, b)
            return lib.foo2(a, b)
        end

        function lib.main()
            return lib.foo1(1, 2)
        end

        function lib.foo2(a, b)
            return a + b
        end
    ]]
	local lib = variables.GetLocalOrGlobalValue(analyzer, LString("lib"))
	equal(
		"number",
		assert(lib:Get(LString("foo1")):GetInputSignature():GetWithNumber(1):GetType("number")).Type
	)
	equal(
		"number",
		assert(lib:Get(LString("foo1")):GetInputSignature():GetWithNumber(2):GetType("number")).Type
	)
	equal(
		"number",
		assert(lib:Get(LString("foo1")):GetOutputSignature():GetWithNumber(1)).Type
	)
	equal(
		"number",
		lib:Get(LString("foo2")):GetInputSignature():GetWithNumber(1):GetType("number").Type
	)
	equal(
		"number",
		lib:Get(LString("foo2")):GetInputSignature():GetWithNumber(2):GetType("number").Type
	)
	equal(
		"number",
		lib:Get(LString("foo2")):GetOutputSignature():GetWithNumber(1):GetType("number").Type
	)
end

analyze[[
    -- when setting a to nil in the typesystem we want to delete it
    type a = nil
    local a = 1
    attest.equal<|a, 1|>
]]
analyze[[
    local num = 0b01 -- binary numbers
    attest.equal(num, 1)
]]
analyze([[
    local a: UNKNOWN_GLOBAL = true
]], 'type "UNKNOWN_GLOBAL" {not_defined}')
analyze([[
    unknown_type_function<|1,2,3|>
]], 'type "unknown_type_function" {not_defined}')
analyze(
	[[
    local type should_error = function()
        error("the error")
    end

    should_error()
]],
	"the error"
)
analyze[[
    local function list()
        local tbl
        local i

        local self = {
            clear = function(self)
                tbl = {}
                i = 1
            end,
            add = function(self, val)
                tbl[i] = val
                i = i + 1
            end,
            get = function(self)
                return tbl
            end
        }

        self:clear()

        return self
    end


    local a = list()
    a:add(1)
    a:add(2)
    a:add(3)
    attest.equal(a:get(), {1,2,3})
]]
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
analyze[[
    local type Foo = {
        x = number,
        y = self,
    }

    local x = {} as Foo

    attest.equal(x.y.y.y.x, _ as number)
]]
analyze[[
    local type Foo = {
        x = number,
        y = Foo,
    }

    local x = {} as Foo

    attest.equal(x.y.y.y.x, _ as number)
]]

test("forward declare types", function()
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

analyze([[type_error("hey over here")]], "hey over here")
analyze([[
local a    
local b    
§error("LOL")
local c    
]], [[§error%("LOL"%)]])
analyze(
	[[
    local foo = function() return "hello" end

    local function test(cb: function=()>(number))

    end

    test(foo)
]],
	"hello{any}{mismatch}{any}number"
)
analyze(
	[[
    local function area(): number,string
        local foo = 1
    end
]],
	"nil {mismatch} number"
)
analyze[[
    return function()

        local function foo(x)
            return x+3
        end
    
        local function bar(x)
            return foo(3)+x
        end
    
        local function faz(x)
            return bar(2)+x
        end
    
        attest.equal(faz(1), 9)
    end
]]
analyze[[
    local type Boolean = true | false
    local type Number = -inf .. inf | nan
    local type String = $".*"
    local type Any = Number | Boolean | String | nil
    local type Table = {[exclude<|Any, nil|> | self] = Any | self}
    local type Function = function=(...Any)>(...Any)

    do
        -- At this point, Any does not include the Function and Table type.
        -- We work around this by mutating the type after its declaration

        local analyzer function extend_any(obj: any, func: any, tbl: any)
            obj:AddType(tbl)
            obj:AddType(func)
        end

        --extend_any<|Any, Function, Table|>
    end

    local a: Any
    local b: Boolean
    local a: String = "adawkd"

    local t: {
        [String] = Function,
    }

    local x,y,z = t.foo(a, b)
    
    attest.equal(x, _ as Any)
    attest.equal(y, _ as Any)
    attest.equal(z, _ as Any)
]]
analyze[[
    -- we should be able to initialize with no value if the value can be nil
    local x: { y = number | nil } = {}
]]
analyze([[
    local x: { y = number } = {}
]], "{mismatch}")
analyze[[
    local Foo = {Bar = {}}

    function Foo.Bar:init() end
]]
analyze[[
    local function test2(callback: function=(...any)>(...any))

    end

    test2(function(lol: boolean) 
    
    end)
]]
analyze[[
    local math = {}
    -- since math is defined explicitly as a local here
    -- it should not get its type from the base environment
    math = {}
]]
analyze[[
    local analyzer function nothing()
        return -- return nothing, not even nil
    end

    -- when using in a comparison, the empty tuple should become a nil value instead
    local a = nothing() == nil
    
    attest.equal(a, true)
]]
analyze[[
    a = {b = {c = {d = {lol = true}}}}
    function a.b.c.d:e()
        attest.equal(self.lol, true)
    end
    a.b.c.d:e()
    a = nil
]]
analyze[[
    local a = {b = {c = {d = {lol = true}}}}
    function a.b.c.d:e()
        return self.lol
    end
    attest.equal(a.b.c.d:e(), true)
]]
analyze[[
    type lib = {}
    type lib.myfunc = function=(number, string)>(boolean)

    local lib = {} as lib

    function lib.myfunc(a, b)
        return true
    end

    attest.equal(lib.myfunc, _ as function=(number, string)>(boolean))
    type lib = nil
]]
analyze[[
    local val: nan
    attest.equal(val, 0/0)
]]
analyze[[
    local val: nil
    attest.equal(val, nil)
]]
analyze[[
    local {Foo} = {}
    attest.equal(Foo, nil)
]]
analyze([[
    local type {Foo} = {}
]], "Foo {does_not_exist}")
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
analyze[[
    local type Shape = {
        Foo = number,
    }
    
    local function mutate(a: ref Shape)
        a.Foo = 5
    end
    
    local tbl = {Foo = 1}
    mutate(tbl)
    attest.equal<|tbl.Foo, 5|>
    
    local function mutate(a)
        a.Foo = 5
    end
    
    local tbl: Shape = {Foo = 1}
    mutate(tbl)
    attest.superset_of<|tbl.Foo, number|>
]]
analyze[[
    local T: (boolean,) | (1|2,)
    attest.equal<|T, (boolean,) | (1|2,)|>
]]
analyze[[
    local x = {foo = 1, bar = 2}
    x.__index = x
    x.func = _ as function=(lol: x | nil)>(x)
    x.bar = _ as function=(lol: x)>({lol = x})

    §assert(shared.Equal(env.runtime.x, env.runtime.x:Copy()))
]]
analyze[[
    -- this has to do with the analyzer 
    -- not calling analyzer:ClearError() when analyzing unreachable code

    local function build(name: string)
        return function()
            while math.random() > 0.5 do end
            attest.equal(name, _ as string)
        end
    end
    
    local foo = build("double")
    
    local function Read()    
        foo()
    end
]]
analyze[[
    local type test = function=(a: number, b: string)>(1)

    function test(a, b)
        return 1
    end
    
    test(1, "")
    
    test = nil
    
    local type test = function=(boolean, boolean)>(number)
    
    local a = test(true, true)
]]
analyze(
	[[
    local analyzer function test(foo: number): number
        return "foo"
    end
    
    local x = test(1)
]],
	[["foo"{any}{mismatch}{any}number]]
)
analyze(
	[[
    local analyzer function test(foo: number): number
        return 1, 2
    end
    
    local x = test(1)
]],
	[[index 2 {does_not_exist}]]
)
analyze[[
    local analyzer function test(foo: number)
        return 1, 2
    end
    
    local x = test(1)
]]
analyze[[
    local test = ReturnIfNonLiteral<|analyzer function(foo: number): number
        return 1
    end|>
    
    attest.equal(test(_ as number), _ as number)
]]
analyze[[
    local test = ReturnIfNonLiteral<|analyzer function(foo: number)
        return 1, 2
    end|>
    
    local x = test(1)
]]
analyze(
	[[
    local function foo(s: $".*")
        return s
    end
    
    foo(_ as string)    
]],
	"string must be a string literal"
)
analyze([[
local type a = (1, 2, 3, 4)
type a[4] = a
attest.equal<|a, (1, 2, 3, CurrentType<|"tuple"|>)|>

local type b = (1, 2, 3, 4)
attest.equal<|b[4], 4|>

]])
analyze[[
local x: {["a" | "b" | "c"] = 1 | 2 | 3} = {a = 2}
]]
analyze[[
local analyzer function test()
	return {1, 2, 3}
end

attest.equal(test()[2], 2)
]]
analyze[[
local x = setmetatable({}, {
	__unm = function(self: any)
		return 42
	end,
    __bnot = function(self: any)
		return 43
	end,
    __len = function(self: any)
		return 44
	end,
})

attest.equal(-x, 42)
attest.equal(~x, 43)
attest.equal(#x, 44)
]]
analyze[[
local x = _ as nil | function=()>(1)
attest.expect_diagnostic<|"error", "uncallable object nil"|>
local res = x()
attest.equal(res, 1)
]]
analyze[[

local x = _ as {foo = nil | function=()>(1)}
attest.expect_diagnostic<|"error", "uncallable object nil"|>
local res = x.foo()
attest.equal(res, 1)

]]
analyze[[

local x = _ as {foo = nil | function=(self: self)>(1)}
attest.expect_diagnostic<|"error", "uncallable object nil"|>
local res = x:foo()
attest.equal(res, 1)
]]
analyze[[
local x = io.popen("")
attest.expect_diagnostic("error", "{cannot_index} nil with")
local y = x:read("*all")
attest.equal(y, _ as nil | string)
]]
analyze[[
attest.equal(bit.tohex(_ as 1 | 2 | 3 | "4", 2), _ as "01" | "02" | "03" | "04")
]]
analyze[[
attest.equal(bit.tohex(_ as -65536 | 0 .. 255), _ as  "00000000" | "000000ff" | "ffff0000" | string)
]]
analyze[[
local name, pat = string.match(_ as string, "^([a-z0-9]*)(.*)")
assert(name)
assert(pat)
attest.equal(name, _ as string)
attest.equal(pat, _ as string)
]]
-- else branch narrowing does not produce empty union
-- Fix: when both sides of == are the same non-literal union (e.g. nil | string),
-- RemoveType(truthy) in the else branch used to remove ALL types leaving an empty union.
-- Now it falls back to falsy values instead.
analyze[[
    local function test(a: nil | string, b: nil | string)
        if a == b then
            -- truthy branch: a and b could be equal
        else
            -- else branch: a should still have a valid type, not an empty union
            attest.superset_of<|a, nil | string|>
            attest.superset_of<|b, nil | string|>
        end
    end
]]
--else branch narrowing preserves type for table values
-- Same fix but for table mutation tracking (data.kind == "table")
analyze[[
    local t = {x = _ as nil | string}
    local u = {y = _ as nil | string}
    if t.x == u.y then
    else
        attest.superset_of<|t.x, nil | string|>
    end
]]
-- bounded reverse for loop does not add nil to table access
-- Fix: for i = #t, 1, -1 do t[i] end should not produce nil | value
-- because the loop variable is bounded by the table's length.
analyze[[
    local t = {}
    table.insert(t, "a")
    table.insert(t, "b")
    table.insert(t, "c")
    local result = {}
    for i = #t, 1, -1 do
        table.insert(result, t[i])
    end
]]
-- bounded forward for loop does not add nil to table access
analyze[[
    local t = {}
    table.insert(t, "a")
    table.insert(t, "b")
    table.insert(t, "c")
    local result = {}
    for i = 1, #t do
        table.insert(result, t[i])
    end
]]
-- recursive function with conditional insert and bounded reverse for
-- Regression test combining both fixes:
-- 1. The == comparison on non-literal unions must not produce empty unions in else
-- 2. The reverse for loop over #rev_diff must not add nil to elements
analyze[[
    local function get_diff(rev_diff, old, new, i, j)
        local old_i = old[i]
        local new_j = new[j]
        if i >= 1 and j >= 1 and old_i == new_j then
            if old_i then table.insert(rev_diff, {old_i, "same"}) end
            return get_diff(rev_diff, old, new, i - 1, j - 1)
        else
            if j >= 1 then
                table.insert(rev_diff, {new_j, "in"})
                return get_diff(rev_diff, old, new, i, j - 1)
            elseif i >= 1 then
                table.insert(rev_diff, {old_i, "out"})
                return get_diff(rev_diff, old, new, i - 1, j)
            end
        end
    end

    local function build(old: {[number] = string}, new: {[number] = string})
        local rev_diff = {}
        get_diff(rev_diff, old, new, #old, #new)
        local diff = {}
        for i = #rev_diff, 1, -1 do
            table.insert(diff, rev_diff[i])
        end
        return diff
    end
]]
-- bounded for loop on List<|T|> should not include nil in element type
-- List<|number|> is defined as {[number] = number | nil}, but when iterating
-- with for i = 1, #t the access is bounded and nil should be stripped.
analyze[[
    local t = {} as List<|number|>
    for i = 1, #t do
        attest.equal<|t[i], number|>
    end
]]
-- same for reverse iteration on List<|T|>
analyze[[
    local t = {} as List<|string|>
    for i = #t, 1, -1 do
        attest.equal<|t[i], string|>
    end
]]

do -- print is the program's own and prints nothing while analyzing, attest.print prints what a value is there
	local written = {}
	local write = io.write
	io.write = function(...)
		for _, v in ipairs({...}) do
			table.insert(written, tostring(v))
		end
	end
	local ok, err = pcall(
		analyze,
		[[
		local t = {} as {f = nil | number}
		print(t.f)

		if t.f then attest.print(t.f) end
	]]
	)
	io.write = write
	assert(ok, err)
	local out = table.concat(written)
	assert(out:find("number", 1, true), out)
	assert(not out:find("nil", 1, true), out)
end

do -- attest.print_runtime<|true|> makes the print and io.write of the program print while it is analyzed, in that analysis
	local written = {}
	local write = io.write
	io.write = function(...)
		for _, v in ipairs({...}) do
			table.insert(written, tostring(v))
		end
	end
	local ok, err = pcall(function()
		analyze[[
			attest.print_runtime<|true|>
			print("from print")
			io.write("from io.write")
		]]
		analyze[[
			print("not printed")
		]]
	end)
	io.write = write
	assert(ok, err)
	local out = table.concat(written)
	assert(out:find("from print", 1, true), out)
	assert(out:find("from io.write", 1, true), out)
	assert(not out:find("not printed", 1, true), out)
end
