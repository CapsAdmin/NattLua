local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString
analyze[[
local   a,b,c = 1,2,3
        d,e,f = 4,5,6

attest.equal(a, 1)
attest.equal(b, 2)
attest.equal(c, 3)

attest.equal(d, 4)
attest.equal(e, 5)
attest.equal(f, 6)

local   vararg_1 = ... as any
        vararg_2 = ... as any

attest.equal(vararg_1, _ as any)
attest.equal(vararg_2, _ as any)

local function test(...)
    return a,b,c, ...
end

A, B, C, D = test(), 4

attest.equal(A, 1)
attest.equal(B, 4)
attest.equal<|typeof C, nil|>
attest.equal<|typeof D, nil|>

local z,x,y,æ,ø,å = test(4,5,6)
local novalue

attest.equal(z, 1)
attest.equal(x, 2)
attest.equal(y, 3)
attest.equal(æ, 4)
attest.equal(ø, 5)
attest.equal(å, 6)

A, B, C, D = nil, nil, nil, nil

]]
analyze(
	[[
    local type Foo = {
        a = 1,
        b = 2,
    }

    local a: Foo = { a = 1 }    
]],
	" {mismatch} "
)
analyze(
	[[
    local type Person = unique {
        id = number,
        name = string,
    }
    
    local type Pet = unique {
        id = number,
        name = string,
    }
    
    local dog: Pet = {
        id = 1,
        name = "pete"
    }
    
    local human: Person = {
        id = 6,
        name = "persinger"
    }
    
    local c: Pet = human    
]],
	"is not the same unique type as"
)
analyze([[
    local type test = unique 1
]], "must be a table")
analyze[[
    local <const> a = 1
    attest.equal(a, 1)
]]
analyze([[
    local <const> a = 1
    a = 2
]], "cannot assign to const variable")
analyze[[
    local ref = 1
    attest.equal(ref, 1)
]]
analyze[[
    local ref a = 1
    a = 2
    attest.equal(a, 2)
]]
analyze[[
    local literal a = 1
    attest.equal(a, 1)
]]

test("runtime reassignment", function()
	local v = variables.GetLocalOrGlobalValue(analyze[[
        local a = 1
        do
            a = 2
        end
    ]], LString("a"))
	equal(v:GetData(), 2)
	local v = variables.GetLocalOrGlobalValue(analyze[[
        local a = 1
        if true then
            a = 2
        end
    ]], LString("a"))
	equal(v:GetData(), 2)
end)

analyze([[
    local x <const> = 1
    x = 2
]], "cannot assign to const variable")
analyze[[
local analyzer function normalize(obj: any)
	local temp = {}
	for i = 1, 10 do
		local v = obj:GetAtTupleIndex(i)

		if not v then break end

		temp[i] = v
	end

	return types.Tuple(temp)
end

attest.equal<|
	normalize<|(1, 2, 3, (nil, false, "foo") | 1337) | (nil, false, "bar")|>,
	(1 | nil, 2 | false, "bar" | 3, 1337 | nil, false | nil, "foo" | nil)
|>
attest.equal<|normalize<|((1, nil, 2))|>, (1, nil, 2)|>
attest.equal<|normalize<|((1, number, 2) | (string,))|>, (1 | string, nil | number, 2 | nil)|>
attest.equal<|normalize<|((1, 2) | (string,))|>, (1 | string, nil | 2)|>
attest.equal<|normalize<|((1, 2) | string)|>, (1 | string, nil | 2)|>
attest.equal<|normalize<|((1, 2) | (nil, nil))|>, (1 | nil, nil | 2)|>
attest.equal<|normalize<|((1, 2, 3) | (nil, nil))|>, (1 | nil, nil | 2, 3 | nil)|>
attest.equal<|normalize<|((1) | (2))|>, (1 | 2)|>
attest.equal<|normalize<|((1) | ())|>, (1 | nil)|>
attest.equal<|normalize<|(() | ())|>, ()|>
attest.equal<|normalize<|(1 | (2) | (3))|>, (1 | 2 | 3)|>
attest.equal<|normalize<|(1 | (2 | (3, 4)) | (3))|>, (1 | 2 | 3, nil | 4)|>
attest.equal<|normalize<|()|>, ()|>
attest.equal<|normalize<|((1, 2) * 2)|>, (1, 2, 1, 2)|>
attest.equal<|normalize<|(1, 2, (number,) * 2)|>, (1, 2, number, number)|>
]]
analyze[[
local function foo(...)
	attest.equal<|..., (1,2,((any,)*inf,))|>
end

local function bar(...)
	foo(1,2,...)
end
]]
analyze[[
local type IToken = {type = string}

local analyzer function test(x: any) end

local analyzer function lol(x: any) end

local function Token<||>
	local x = IToken
	attest.equal<|x, {type = string}|>
	attest.equal<|IToken, {type = string}|>
end

test<|{Token<||>}|>
]]

analyze(
	[[
    -- a failing call as the key of an index assignment should report the error
    local t = {}
    local f = nil
    t[f()] = 1
]],
	"{cannot_be_called}"
)
analyze[[
    -- a variable without a type is not declared as the class of the instance it was given
    local META = {}
    META.__index = META
    local type A = {@Name = "A", @MetaTable = META, kind = "a"}
    local type B = {@Name = "B", @MetaTable = META, kind = "b"}
    type META.@SelfArgument = A | B
    function META.NewA(): A return setmetatable({kind = "a"}, META) end
    function META.NewB(): B return setmetatable({kind = "b"}, META) end
    function META:Method() end

    local x = META.NewA()
    x:Method()
    x = META.NewB()
    local y

    if math.random() > 0.5 then y = META.NewA() else y = META.NewB() end
]]
analyze(
	[[
    local x: number = 1
    x = "a"
]],
	"string {mismatch} number"
)
analyze(
	[[
    local function f(p: number)
        p = "b"
    end
]],
	"string {mismatch} number"
)
analyze[[
    -- a value of a declared type that is narrower than the local it is assigned to is still of its own type
    local type Type = {typename = string | nil}
    local type TupleTableType = Type & {types = {[number] = Type | nil} | nil}

    local function f(x: TupleTableType)
        local t: Type | nil
        t = x
        attest.equal(t.types, _ as {[number] = Type | nil} | nil)
        local y: Type = x
        attest.equal(y.types, _ as {[number] = Type | nil} | nil)
        t.types = {}
    end
]]
analyze[[
	-- a branch that returns or throws does not get past the if, the value before it is not what it is after it
	local function returns(x: "a" | "b" | "c")
		local f

		if x == "a" then f = 1 else return end

		attest.equal(f, 1)
	end

	local function throws(x: "a" | "b" | "c")
		local f

		if x == "a" then f = 1 elseif x == "b" then f = 2 else error("no") end

		attest.equal(f, _ as 1 | 2)
	end

	local function loops(x: "a" | "b" | "c")
		local f

		if x == "a" then f = 1 else while true do end end

		attest.equal(f, 1)
	end
]]
analyze[[
	-- a branch that does not write keeps the value from before the if
	local x = _ as "a" | "b" | "c"
	local f

	if x == "a" then f = 1 elseif x == "b" then  else f = 2 end

	attest.equal(f, _ as 1 | 2 | nil)
]]
analyze[[
	-- a return in an else leaves the function only when the branches before it do too
	local function test(x: "a" | "b" | "c")
		local f

		if x == "a" then f = 1 else return "left" end

		return f
	end

	attest.equal(test(_ as "a" | "b" | "c"), _ as 1 | "left")
]]
analyze[[
    -- a variable can be given anything that it is declared as, also when its first value has a type of its own
    local type A = {Type = "a"}
    local type B = {Type = "b"}
    local a: function=()>(A)
    local b: function=()>(B)

    local x: A | B = a()
    x = b()
    attest.superset_of(x.Type, "b")

    local y: any = a()
    y = b()
    attest.equal(y.Type, "b")
]]
-- the values of a call that gives one of several tuples start where the call is
analyze[[
    local function f(): (1, 2) | ("a", "b")
        return _ as (1, 2) | ("a", "b")
    end

    local x, a, b = true, f()
    attest.equal(x, true)
    attest.equal(a, _ as 1 | "a")
    attest.equal(b, _ as 2 | "b")
    local c, d = f(), f()
    attest.equal(c, _ as 1 | "a")
    attest.equal(d, _ as 1 | "a")
]]
analyze[[
    local function f(m: any | {F = function=(number)>(string)})
        local a, b = m.F(1), m.F(2)
        attest.equal(a, b)
    end
]]
