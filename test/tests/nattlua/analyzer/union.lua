local current_environment = require("nattlua.analyzer.base.current_environment")
local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

do -- smoke
	local a = analyze[[local type a = 1337 | 8888]]
	current_environment.PushAnalyzerEnvironment(a, "typesystem")
	local union = variables.GetLocalOrGlobalValue(a, LString("a"))
	current_environment.PopAnalyzerEnvironment(a)
	equal(2, union:GetCardinality())
	equal(1337, union:GetData()[1]:GetData())
	equal(8888, union:GetData()[2]:GetData())
end

do -- leading pipe smoke
	local a = analyze[[local type a = | 1337 | 8888]]
	current_environment.PushAnalyzerEnvironment(a, "typesystem")
	local union = variables.GetLocalOrGlobalValue(a, LString("a"))
	current_environment.PopAnalyzerEnvironment(a)
	equal(2, union:GetCardinality())
	equal(1337, union:GetData()[1]:GetData())
	equal(8888, union:GetData()[2]:GetData())
end

do -- empty union smoke
	local a = analyze[[local type a = |]]
	current_environment.PushAnalyzerEnvironment(a, "typesystem")
	local union = variables.GetLocalOrGlobalValue(a, LString("a"))
	current_environment.PopAnalyzerEnvironment(a)
	equal(union.Type, "union")
	equal(0, union:GetCardinality())
end

do -- union operator
	local a = analyze[[
        local type a = 1337 | 888
        local type b = 666 | 777
        local type c = a | b
    ]]
	current_environment.PushAnalyzerEnvironment(a, "typesystem")
	local union = variables.GetLocalOrGlobalValue(a, LString("c"))
	current_environment.PopAnalyzerEnvironment(a)
	equal(4, union:GetCardinality())
end

analyze[[
        --union + object
        local a = _ as (1 | 2) + 3
        attest.equal(a, _ as 4 | 5)
    ]]
analyze[[
        --union + union
        local a = _ as 1 | 2
        local b = _ as 10 | 20

        attest.equal(a + b, _ as 11 | 12 | 21 | 22)
    ]]
analyze[[
        --union.foo
        local a = _ as {foo = true} | {foo = false}

        attest.equal(a.foo, _ as true | false)
    ]]
analyze[[
        --union.foo = bar
        local type a = { foo = 4 } | { foo = 1|2 } | { foo = 3 }
        attest.equal<|a.foo, 1 | 2 | 3 | 4|>
    ]]

do --is literal
	local a = analyze[[
        local type a = 1 | 2 | 3
    ]]
	current_environment.PushAnalyzerEnvironment(a, "typesystem")
	assert(variables.GetLocalOrGlobalValue(a, LString("a")):IsLiteral() == true)
	current_environment.PopAnalyzerEnvironment(a)
end

do -- is not literal
	local a = analyze[[
        local type a = 1 | 2 | 3 | string
    ]]
	current_environment.PushAnalyzerEnvironment(a, "typesystem")
	assert(variables.GetLocalOrGlobalValue(a, LString("a")):IsLiteral() == false)
	current_environment.PopAnalyzerEnvironment(a)
end

analyze[[
    local x: any | function=()>(boolean)
    x()
]]
analyze[[
    local function test(x: {}  | {foo = nil | 1})
        attest.equal(x.foo, _ as nil | 1)
        if x.foo then
            attest.equal(x.foo, 1)
        end
    end

    test({})
]]
analyze[[
    local type a = 1 | 5 | 2 | 3 | 4
    local type b = 5 | 3 | 4 | 2 | 1
    attest.equal<|a == b, true|>
]]
analyze[[
    local shapes = _ as {[number] = 1} | {[number] = 2} | {[number] = 3}
    attest.equal(shapes[0], _ as 1|2|3)
]]
analyze(
	[[
    local shapes = _ as {[number] = 1} | {[number] = 2} | {[number] = 3}| false
    local x = shapes[0]
]],
	"{cannot_index} false with 0"
)
analyze([[
    local a: nil | {}
    a.foo = true
]], "{cannot_index} nil with \"foo\"")
analyze(
	[[
    local b: nil | {foo = true}
    local c = b.foo
]],
	"{cannot_index} nil with \"foo\""
)
analyze([[
    local analyzer function test(a: any, b: any)
        local arg = types.Tuple()
        local ret = types.Tuple()
    
        for _, func in ipairs(a:GetData()) do
            if func.Type ~= "function" then return false end
    
            arg:Merge(func:GetInputSignature())
            ret:Merge(func:GetOutputSignature())
        end
    
        local f = types.Function(arg, ret)

        assert(shared.Equal(f, b))
    end
    local type A = function=(string)>(number)
    local type B = function=(number)>(boolean)
    local type C = function=(number | string)>(boolean | number)
    
    test<|A|B, C|>
]])
analyze[[
    local type a = |
    type a = a | 1
    type a = a | 2
    attest.equal<|a, 1|2|>
]]
analyze[[
    local type tbl = {[number] = string} | {}
    attest.equal<|tbl[1], string|>
]]
analyze[[
    local function test(foo: string)
    end
    
    local type t = | 
    
    attest.expect_diagnostic("error", "nil {mismatch} string")
    test(t)
]]
analyze[[
    local type s = _  as string | string
    string.reverse(s)
]]
analyze[[
table.remove(_ as {[number] = number}, _ as (-inf .. 2) | 1)
]]
analyze[[
table.remove(_ as {[number] = number}, _ as (-inf .. 2) | 1)
]]
analyze[[
local analyzer function test(x: number, b: boolean, x2: number)
    
	return x:IsLiteral() and math.abs(x:GetData()) or types.Number(), not b, x2:IsLiteral() and math.abs(x2:GetData()) or types.Number()
end

local x = _ as 1337 | 666 | (-10 .. -5)
local a, b, c = test(x, true, _ as x)
attest.equal(a, _ as 10 | 1337 | 5 | 666 | number)
attest.equal(b, false)
attest.equal(c, a)
]]
analyze[[
local pos = _ as number
local b0, b1, b2, b3 = string.byte(_ as string, pos + 1, pos + 4)
local op = bit.bor(bit.lshift(b3, 24), bit.lshift(b2, 16), bit.lshift(b1, 8), b0)
local cond = bit.rshift(op, 28)
-- a shift right by 28 leaves 4 bits
attest.equal(cond <= 15, true)
]]
analyze[[
    -- strings that look like numbers or symbols are different types from the number or symbol
    local type A = 1 | "1"
    local x: A = "1"
    local y: A = 1
    local type B = true | "true"
    local z: B = "true"
    local w: B = true
    local type C = nil | "nil"
    local v: C = "nil"
    local u: C = nil
]]
analyze(
	[[
    local type A = 1 | "1"
    local x: A = "2"
]],
	"{mismatch}"
)
analyze[[
    -- a method of a union of tables can give nothing or any number of values, an expression is the first of each
    local A = {a = 1}
    function A:GetData() end
    local B = {b = 1}
    function B:GetData() return (_ as any)() end
    local o = math.random() > 0.5 and A or B
    attest.equal((o:GetData()), _ as any | nil)
]]
analyze[[
    local A = {}
    function A:GetData() return 1 end
    local B = {}
    function B:GetData() return "b" end
    local x = _ as boolean and A or B
    attest.equal(x:GetData(), _ as 1 | "b")
]]

test("a table from one side of or that is the same as one from the other is not added twice", function()
	local analyzer = analyze[[
		local a = _ as {x = 1} | nil
		local b = _ as {x = 1} | {z = 3}
		local c = a or b
		local d = b or a
	]]
	equal(2, variables.GetLocalOrGlobalValue(analyzer, LString("c")):GetCardinality())
	equal(2, variables.GetLocalOrGlobalValue(analyzer, LString("d")):GetCardinality())
end)
-- the values that a function of a union is declared to give stay together
analyze[[
	local a = function(x: any): (boolean, ...any)
		return _ as boolean, _ as any
	end
	local b = _ as function=(x: any)>((true, number) | (false, string))
	local either = _ as boolean and a or b
	local ok, res = either(1)
	attest.equal(ok, _ as boolean)

	if ok then
		attest.equal(res, _ as any | number)
	else
		attest.equal(res, _ as any | string)
	end
]]
-- a function of a union that was called before gives what it is known to give, it is not a call in itself
analyze[[
	local a = function(x: number)
		if _ as boolean then return true, 1 end

		return false, "a"
	end
	local b = function(x: number)
		if _ as boolean then return true, 2 end

		return false, "b"
	end
	a(1)
	b(1)
	local either = _ as boolean and a or b

	for _ = 1, 2 do
		local ok, res = either(1)
		attest.equal(ok, _ as boolean)

		if ok then
			attest.equal(res, _ as 1 | 2)
		else
			attest.equal(res, _ as "a" | "b")
		end
	end
]]
