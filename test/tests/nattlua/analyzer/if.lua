local node_results = require("nattlua.analyzer.base.node_results")
analyze([[
    local a = 1
    local function b(lol)
        if lol == 1 then return "foo" end
        return lol + 4, true
    end
    local d = b(2)
    attest.equal(d, 6)
    local d = b(a)
    attest.equal(d, "foo")
]])
analyze[[
    local function test(i)
        if i == 20 then
            return false
        end

        if i == 5 then
            return true
        end

        return "lol"
    end

    local a = test(20) -- false
    local b = test(5) -- true
    local c = test(1) -- "lol"

    attest.equal(a, false)
    attest.equal(b, true)
    attest.equal(c, "lol")
]]
analyze[[
    local function test(max)
        for i = 1, max do
            if i == 20 then
                return false
            end

            if i == 5 then
                return true
            end
        end
    end

    local a = test(20)
    attest.equal(a, _ as true | false)
]]
analyze[[
    local x = 0
    local MAYBE: true | false
    local MAYBE2 = Any()

    if MAYBE then
        x = 1
    end

    if MAYBE2 then
        attest.equal<|x, 0 | 1|>
        x = 2
    end

    if MAYBE then
        attest.equal<|x, 1 | 2|>
    end

]]
analyze([[
    -- assigning a value inside an uncertain branch
    local a = false

    if _ as any then
        attest.equal(a, false)
        a = true
        attest.equal(a, true)
    end
    attest.equal(a, _ as false | true)
]])
analyze([[
    -- assigning in uncertain branch and else part
    local a = false

    if _ as any then
        attest.equal(a, false)
        a = true
        attest.equal(a, true)
    else
        attest.equal(a, false)
        a = 1
        attest.equal(a, 1)
    end

    attest.equal(a, _ as true | 1)
]])
analyze([[
    local a: nil | 1

    if a then
        attest.equal(a, _ as 1)
    end

    attest.equal(a, _ as 1 | nil)
]])
analyze([[
    local a: nil | 1

    if a then
        attest.equal(a, _ as 1)
    else
        attest.equal(a, _ as nil)
    end

    attest.equal(a, _ as 1 | nil)
]])
analyze([[
    local a = 0

    if Any() then
        a = 1
    end
    attest.equal(a, _ as 0 | 1)
]])
analyze([[
    local a: nil | 1

    if not a then
        attest.equal(a, _ as nil)
    end

    attest.equal(a, _ as 1 | nil)
]])
analyze[[
    local a: true | false

    if not a then
        attest.equal(a, false)
    else
        attest.equal(a, true)
    end
]]
analyze([[
    local a: number | string

    if type(a) == "number" then
        attest.equal(a, _ as number)
    end

    attest.equal(a, _ as number | string)
]])
analyze[[
    local a: 1 | false | true

    if type(a) == "boolean" then
        attest.equal(a, _ as boolean)
    end

    if type(a) ~= "boolean" then
        attest.equal(a, 1)
    else
        attest.equal(a, _ as boolean)
    end
]]

do
	_G.lol = nil
	analyze([[
        local type hit = analyzer function()
            _G.lol = (_G.lol or 0) + 1
        end

        local a: number
        local b: number

        if a == b then
            hit()
        else
            hit()
        end
    ]])
	equal(2, _G.lol)
	_G.lol = nil
end

analyze([[
    local a: 1
    local b: 1

    local c = 0

    if a == b then
        c = c + 1
    else
        c = c - 1
    end

    attest.equal(c, 1)
]])
analyze([[
    local a: number
    local b: number

    local c = 0

    if a == b then
        c = c + 1
    else
        c = c - 1
    end

    attest.equal(c, _ as -1 | 1)
]])
analyze[[
    local a = false

    attest.equal(a, false)

    if Any() then
        a = true
        attest.equal(a, true)
    end

    attest.equal(a, _ as true | false)
]]
analyze[[
    local a: true | false

    if a then
        attest.equal(a, true)
    else
        attest.equal(a, false)
    end

    if not a then
        attest.equal(a, false)
    else
        attest.equal(a, true)
    end

    if not a then
        if a then
            attest.equal("this should never be reached")
        end
    else
        if a then
            attest.equal(a, true)
        else
            attest.equal("unreachable code!!")
        end
    end
]]
analyze[[
    local a: nil | 1
        
    if a then
        attest.equal(a, _ as 1)
        if a then
            if a then
                attest.equal(a, _ as 1)
            end
            attest.equal(a, _ as 1)
        end
    end

    attest.equal(a, _ as 1 | nil)
]]
analyze[[
    local x: false | 1
    assert(not x)
    attest.equal(x, false)
]]
analyze[[
    local x: true | nil 
    attest.equal(assert(x), true)
    attest.equal(x, true)
]]
analyze[[
    local x: false | 1
    assert(x)
    attest.equal(x, 1)
]]
analyze[[
    local x: true | false
    
    if x then return end
    
    attest.equal(x, false)
]]
analyze[[
    local x: true | false
    
    if not x then return end
    
    attest.equal(x, true)
]]
analyze[[
    local c = 0

    if Any() then
        c = c + 1
    else
        c = c - 1
    end

    attest.equal(c, _ as -1 | 1)
]]
analyze([[
    local a: nil | 1
    if not a then return end
    attest.equal(a, 1)
]])
analyze([[
    local a: nil | 1
    if a then return end
    attest.equal(a, nil)
]])
analyze[[
    local a = true

    while Any() do
        a = false
    end

    attest.equal(a, _ as true | false)
]]
analyze[[
    local a = true

    for i = 1, 10 do
        a = false
    end

    attest.equal(a, _ as false)
]]
analyze[[
    local a = true

    for i = 1, _ as number do
        a = false
    end

    attest.equal(a, _ as true | false)
]]
analyze[[
    local a: {[string] = number}
    local b = true

    for k,v in pairs(a) do
        attest.equal(k, _ as string)
        attest.equal(v, _ as number)
        b = false
    end

    attest.equal(b, _ as true | false)
]]
analyze[[
    local a: {foo = number}
    local b = true

    for k,v in pairs(a) do
        b = false
    end

    attest.equal(b, _ as false)
]]
analyze([[
    local type a = {}

    if not a then
        -- shouldn't reach
        attest.equal(1, 2)
    else
        attest.equal(1, 1)
    end
]])
analyze([[
    local type a = {}
    if not a then
        -- shouldn't reach
        attest.equal(1, 2)
    end
]])
analyze[[
    local a: true | false | number | "foo" | "bar" | nil | 1

    if a then
        attest.equal(a, _ as true | number | "foo" | "bar" | 1)
    else
        attest.equal(a, _ as false | nil)
    end

    if not a then
        attest.equal(a, _ as false | nil)
    end

    if a == "foo" then
        attest.equal(a, "foo")
    end
]]
analyze[[
    local x: nil | true

    if not x then
        return
    end

    do
        do
            attest.equal(x, true)
        end
    end
]]
analyze[[
    local function parse_unicode_escape(s: string)
        local n = tonumber(s:sub(1, 1))
        
        if not n then
            return
        end
        
        if true then
            return n + 1
        end
    end
]]
analyze[[
    local function parse_unicode_escape(s: string)
        local n = tonumber(s:sub(1, 1))
        
        if not n then
            return
        end
        
        if true then
            local a = n
            return a + 1
        end
    end
]]
analyze[[
    do
        local s: string
        local _1337_false: false | 1337
        local _7777_false: false | 7777
    
        if not _1337_false then
            return
        end
    
        if not _7777_false then
            return
        end
    
        if _7777_false then
            return _1337_false - 1
        end
    end
]]
analyze[[
    local maybe: function=()>(boolean)
    local x = 0
    if maybe() then x = x + 1 end -- 1
    if maybe() then x = x - 1 end -- -1 | 0
    attest.equal(x, _ as -1 | 0 | 1)
]]
analyze[[
    local x = 0
    if Any() then
        x = 1
    else
        x = -1
    end
    attest.equal(x, _ as -1 | 1)
]]
analyze[[
    local x = 0
    if Any() then
        x = 1
    end
    attest.equal(x, _ as 0 | 1)
]]
analyze[[
    x = 1

    if Any() then
        x = 2
    end

    if Any() then
        x = 3
    end

    attest.equal(x, _ as 1|2|3)

    x = nil
]]
analyze[[
    local foo = false

    if Any() then
        foo = true
    end

    if true then
        foo = true
    end

    attest.equal(foo, true)
]]
analyze[[
    local x = 1

    if Any() then
        if true then
            x = 2
        end
    end

    attest.equal(x, _ as 1 | 2)
]]
analyze[[
    local x = 1

    if false then
        
    else
        x = 2
    end

    attest.equal(x, _ as 2)
]]
analyze[[
    local x = 1

    if Any() then
        x = 2
    end

    if Any() then
        x = 3
    end

    attest.equal(x, _ as 1 | 2 | 3)
]]
analyze[[
    --DISABLE_CODE_RESULT

    local x = 1

    if Any() then
        attest.equal<|x, 1|>
        x = 2
        attest.equal<|x, 2|>
    elseif Any() then
        attest.equal<|x, 1|>
        x = 3
        attest.equal<|x, 3|>
    elseif Any() then
        attest.equal<|x, 1|>
        x = 4
        attest.equal<|x, 4|>
    end

    attest.equal<|x, 1 | 2 | 3 | 4|>
]]
analyze[[
    local foo = false

    if Any() then
        foo = true
    end
    if not foo then
        return
    end

    attest.equal(foo, true)
]]
analyze[[
    local x = 1
    attest.equal<|x, 1|>
]]
analyze[[
    local x = 1
    do
        attest.equal<|x, 1|>
    end
]]
analyze[[
    local x = 1
    x = 2
    attest.equal<|x, 2|>
]]
analyze[[
    local x = 1
    if true then
        x = 2
    end
    attest.equal<|x, 2|>
]]
analyze[[
    local x = 1
    if Any() then
        x = 2
    end
    attest.equal<|x, 1 | 2|>
]]
analyze[[
    local x = 1
    if Any() then
        attest.equal<|x, 1|>
        x = 2
        attest.equal<|x, 2|>
    end
    attest.equal<|x, 1|2|>
]]
analyze[[
    local x = 1

    if math.random() > 0.5 then
        x = 2
        attest.equal<|x, 2|>
    else
        attest.equal<|x, 1|>
        x = 3
    end
    attest.equal<|x, 2 | 3|>
]]
analyze[[
    local x = 1

    if math.random() > 0.5 then
        x = 2
    elseif math.random() > 0.5 then
        x = 3
    elseif math.random() > 0.5 then
        x = 4
    end

    attest.equal<|x, 1|2|3|4|>
]]
analyze[[
    local x = 1

    if Any() then
        x = 2
    elseif Any() then
        x = 3
    elseif Any() then
        x = 4
    else
        x = 5
    end

    attest.equal<|x, 5|2|3|4|>
]]
analyze([[
    local x = 1

    if x == 1 then
        x = 2
    end

    if x == 2 then
        x = 3
    end

    attest.equal<|x, 3|>
]])
analyze[[
    local function test(LOL)
        attest.equal(LOL, "str")
    end
    
    local x: 1 | "str"
    if x == 1 or test(x) then
    
    end
]]
analyze[[
    local function test(LOL)
        attest.equal(LOL, 1)
    end
    
    local x: 1 | "str"
    if x ~= 1 or test(x) then
    
    end
]]
analyze[[
    local function test(LOL)
        return LOL
    end
    
    local x: 1 | "str"
    local y = x ~= 1 or test(x)
    
    attest.equal<|y, 1 | true|>
]]
analyze[[
    local a = {}
    if Any() then
        a.lol = true
        attest.equal(a.lol, true)
    end
    attest.equal(a.lol, _ as nil | true)
]]
analyze[[
    if _ as boolean then
        local function foo() 
            local c = {}
            c.foo = true
            
            if _ as boolean then
                local function test()
                    local x = c.foo
                    attest.equal(x, true)
                end
                test()
            end
        end
        foo()
    end
]]
analyze[[
    local tbl = {foo = 1}

    if Any() then
        tbl.foo = 2
        attest.equal(tbl.foo, 2)
    end
    
    attest.equal(tbl.foo, _ as 1 | 2)
]]
analyze[[
    local tbl = {foo = {bar = 1}}

    if Any() then
        tbl.foo.bar = 2
        attest.equal(tbl.foo.bar, 2)
    end

    attest.equal(tbl.foo.bar, _ as 1 | 2)
]]
analyze[[
    local x: {
        field = number | nil,
    } = {}
    
    if Any() then
        x.field = nil
        attest.equal(x.field, nil)
    end
    attest.equal(x.field, _ as number | nil)
]]
analyze[[
    local x = { lol = _ as false | 1 }
    if not x.lol then
        if Any() then
            x.lol = 1 
        end
    end
    attest.equal(x.lol, _ as false | 1)
]]
analyze[[
    assert(Any())

    local y = 1

    local function foo()
        local x = 1
        return 1
    end    

    attest.equal(foo(), 1)
]]
analyze[[
    local function lol()
        if Any() then
            return 1
        end
    end
    
    local x = lol()
    
    attest.equal<|x, 1 | nil|>
]]
analyze[[
    --DISABLE_CODE_RESULT

    local type HeadPos = {
        findheadpos_head_bone = number | false,
        findheadpos_head_attachment = number | nil,
        findheadpos_last_mdl = string | nil,
        @Name = "BlackBox",
    }

    local function FindHeadPosition(ent: HeadPos)
        
        if Any() then
            ent.findheadpos_head_bone = false
        end
        
        if ent.findheadpos_head_bone then

        else
            if not ent.findheadpos_head_attachment then
                ent.findheadpos_head_attachment = _ as nil | number 
            end

            attest.equal<|ent.findheadpos_head_attachment, nil | number|>
        end
    end
]]
analyze[[
    local function test()
        if Any() then
            return "test"
        else
            return "foo"
        end
    end
    
    local x = test()
    
    attest.equal(x, _ as "test" | "foo")
]]
analyze[[
    local x: {foo = nil | 1}

    if x.foo then
        attest.equal(x.foo, 1)
    end
]]
analyze[[
    local MAYBE1: boolean
    local MAYBE2: boolean

    local x =  1

    if MAYBE1 then
        x = 2
    else
        if MAYBE2 then
            x = 3
        else
            x = 4
        end
    end

    attest.equal(x, _ as 2 | 3 | 4)
]]
analyze[[
    local MAYBE1: boolean
    local MAYBE2: boolean

    local x

    if MAYBE1 then
        x = function() return 1 end
    else
        if MAYBE2 then
            x = function() return 2 end
        else
            x = function() return 3 end
        end
    end
    
    -- none of the functions are called anywhere when looking x up, so x becomes just "function()" from the union's point of view
    -- this ensures that they are inferred before being added
    attest.equal(x(), _ as 1 | 2 | 3)
]]
analyze[[
    local x

    if _ as boolean then
        x = 1
    else
        x = 2
    end

    attest.equal(x, _ as 1 | 2)

    local function lol()
        attest.equal(x, _ as 1 | 2)
    end

    lol()
]]
analyze[[
    if math.random() > 0.5 then
        FOO = 1
    
        attest.equal(FOO, 1)
        
        do
            attest.equal(FOO, 1)
        end
    end
]]
analyze[[
    assert(math.random() > 0.5)

    LOL = true

    if math.random() > 0.5 then end

    attest.equal(LOL, true)
]]
analyze[[
    local foo = {}
    assert(math.random() > 0.5)

    foo.bar = 1

    if math.random() > 0.5 then end

    attest.equal(foo.bar, 1)
]]
analyze[[
    local foo = 1

    assert(_ as boolean)

    if _ as boolean then
        foo = 2

        if _ as boolean then
            local a = 1
        end

        attest.equal(foo, 2)
    end
]]
analyze[[
    local foo = 1

    assert(_ as boolean)

    if _ as boolean then
        foo = 2

        if _ as boolean then
            local a = 1
        else

        end

        attest.equal(foo, 2)
    end
]]
analyze[[
    local function test(x: ref any)
        attest.equal(x, true)
        return true
    end
    
    local function foo(x: {foo = boolean | nil}) 
        if x.foo and test(x.foo) then
            attest.equal(x.foo, true)
        end
    end
]]
analyze[[
    local maybe: boolean

    x = 1

    if maybe then
        x = 2
    end

    if maybe then
        x = 3
    end

    -- anything can happen in a global environment
    attest.equal(x, _ as 1|2|3)

    x = nil
]]
analyze[[
    local x = 1

    do
        assert(math.random() > 0.5)

        x = 2
    end

    attest.equal(x, 2)
]]
analyze[[
    if false then
    else
        local x = 1
        do
            attest.equal(x, 1)
        end
    end
]]
analyze[[
    local bar

    if false then
    else
        local function foo()
            return 1
        end

        bar = function()
            return foo() + 1
        end
    end

    attest.equal(bar(), 2)
]]
analyze[[
    local tbl = {} as {field = nil | {foo = true | false}}

    if tbl.field and tbl.field.foo then
        attest.equal(tbl.field, _ as { foo = false | true })
    end
]]
analyze[[
    local type T = {
        config = {
            extra_indent = nil | {
                [string] = "toggle"|{to=string},
            },
            pretty_print = boolean | nil,
        }
    }

    local x = _ as string
    local t = {} as T


    if t.config.extra_indent then
        local lol = t.config.extra_indent
        attest.equal(t.config.extra_indent[x], lol[x])
    end
]]
analyze[[
    local x = _ as 1 | 2 | 3
    if x == 1 then return end
    attest.equal(x, _ as 2 | 3)
    if x ~= 3 then return end
    attest.equal(x, _ as 3)
    if x == 3 then return end
    error("dead code")
]]
analyze[[
    local x = _ as 1 | 2

    if x == 1 then
        attest.equal(x, 1)
        return
    else
        attest.equal(x, 2)
        return
    end
    
    error("shouldn't happen")
]]
analyze[[
    local lol
    if true then
        lol = {}
    end

    do
        if _ as boolean then
            lol.x = 1
        else
            lol.x = 2
        end

        local function get_files()
            attest.equal(lol.x, _ as 1 | 2)
        end
    end
]]
analyze[[
    -- mutation tracking for wide key
    local operators = {
        ["+"] = 1,
        ["-"] = -1,
        [">"] = 1,
        ["<"] = -1
    }
    local i = 0
    local op = "" as string

    if operators[op] then
        attest.equal(operators[op], _ as -1 | 1)
        i = operators[op]
    end

    attest.equal(i, _ as -1 | 0 | 1)
]]
analyze[[
    local function foo(x: any)
        if type(x) == "string" then
            § SCOPE1 = scopes.GetScope(analyzer)
            x = 1
        elseif type(x) == "number" then
            § assert(not scopes.GetScope(analyzer):IsCertainFromScope(SCOPE1))
            x = 2
        elseif type(x) == "table" then
            § assert(not scopes.GetScope(analyzer):IsCertainFromScope(SCOPE1))
            x = 3
        end
    
        § SCOPE1 = nil
    end
]]
analyze[[
    local ffi = require("ffi")
    local val: any

    if type(val) == "boolean" then
        val = ffi.new("int[1]", val and 1 or 0)
    elseif type(val) == "number" then
        val = ffi.new("int[1]", val)
    elseif type(val) ~= "cdata" then
        error("uh oh")
    end
    
    -- any, or the cdata one of the branches made
    local c = ffi.new("int[1]", 0)
    attest.equal(val, _ as any | typeof c)
]]
analyze(
	[[
    local function foo(b: true)
        if b then
    
        end
    end
    §analysis.AnalyzeUnreachableCode(analyzer)
]],
	nil,
	"if condition is always true"
)
analyze(
	[[
    local function foo(b: false)
        if false then
    
        end
    end
    §analysis.AnalyzeUnreachableCode(analyzer)
]],
	nil,
	"if condition is always false"
)
analyze(
	[[
    local function foo(b: false)
        if b then
    
        else
    
        end
    end
    §analysis.AnalyzeUnreachableCode(analyzer)
]],
	nil,
	"else part of if condition is always true"
)
analyze[[
    local function foo(b: ref boolean)
        if b then

        end
    end

    foo(true)
    foo(false)

    §assert_diagnostic_count(analyzer)
]]
analyze[[
    --local type print = any
    local ffi = require("ffi")

    do
        local C

        if ffi.os == "Windows" then
            C = assert(ffi.load("ws2_32"))
        else
            C = ffi.C
        end

        if ffi.os == "OSX" then
        elseif ffi.os == "Windows" then
        else -- posix
        end

        attest.equal(ffi.os == "Windows", _ as true | false)
    end
]]
analyze[[
    local function generic_function(size_error_handling: ref (nil | boolean))
        if size_error_handling == false then
        elseif size_error_handling then
        else
        end
    end

    generic_function(false)
    generic_function(true)
    generic_function()

    §assert_diagnostic_count(analyzer)
]]
analyze([[
    local function foo(x: ref (nil | boolean))
        if x then
    
        end
    end
    
    foo()
    foo(true)
    foo(false)

    §assert_diagnostic_count(analyzer)
]])
analyze[[
    local function foo(x: ref (nil | boolean))
        if x == false then
    
        end
    end
    
    foo()
    foo(true)
    foo(false)

    §assert_diagnostic_count(analyzer)
]]
analyze[[
    local function foo(x: ref (nil | boolean))
        if x == false then
    
        elseif x then
    
        else
    
        end
    end
    
    foo()
    foo(true)
    foo(false)

    §assert_diagnostic_count(analyzer)
]]
analyze[[
    local test
    local function foo()
        test()
    end

    test = function()
        if jit.os == "Linux" then
            return true
        end
    end
]]
analyze[[
    local x: string | {} | nil

    if x then
        if type(x) == "table" then
            attest.equal(x, {})
        end
    end
]]
analyze[[
    local x: -3 | -2 | -1 | 0 | 1 | 2 | 3

    if x >= 0 then
        attest.equal<|x, 0|1|2|3|>
        if x >= 1 then
            attest.equal<|x, 1|2|3|>
        end
    end
]]
analyze[[
    for i = 1, 10 do
        if i == 1 then
            
        end
    end

    §assert_diagnostic_count(analyzer)
]]
analyze[[
    local tbl = {foo = true, bar = false}

    for k,v in pairs(tbl) do
        if k == "foo" then
        end
    end

    §assert_diagnostic_count(analyzer)
]]
analyze[[
    local type AddressInfo = {
        addrinfo = 1337
    }
    local function connect(host: string | AddressInfo)
        if type(host) == "table" and host.addrinfo then
        else
            attest.equal(host, _ as string)
        end
    end
]]
analyze[[
    local function last_error()
        if math.random() > 0.5 then return "hello" end
    end
    
    if math.random() > 0.5 then return end
    
    local str = last_error()
    attest.equal(str, _  as nil | "hello")
]]

if jit then
	analyze[[
        local ffi = require("ffi")

        do
            assert(ffi.sizeof("int") == 4)
        end

        attest.truthy(ffi.sizeof)
    ]]
end

analyze[[
    local x = {}

    if math.random() > 0.5 then
        x.foo = true
        x.bar = {}

        do
            x.bar.lol = true
        end
    end

    attest.equal(x.bar, _  as nil | {lol = true})
]]
analyze[[
    local x = {}

    if math.random() > 0.5 then x.foo = "no!" end

    if math.random() > 0.4 then attest.equal(x.foo, _ as nil | "no!") end
]]
analyze[[
    local x = {lol = math.random()}
    if x.lol > 0.5 then x.foo = "no!" end
    if x.lol > 0.4 then attest.equal(x.foo, _ as nil | "no!") end
]]
analyze[[
    local x = {lol = math.random()}

    if x.lol > 0.5 then
        x.foo = "no!"

        do
            x.bar = "true"
            x.tbl = {}

            if math.random() > 0.5 then
                x.tbl.bar = true

                if math.random() > 0.5 then
                    x.tbl.foo = {}

                    if math.random() > 0.5 then
                        x.tbl.foo.test = 1337
                        x.tbl.foo.test2 = x
                    end
                end
            end
        end
    end

    local analyzer function GetMutatedFromScope(x: Table)
        return x:GetMutatedFromScope(scopes.GetScope(analyzer))
    end

    attest.equal<|GetMutatedFromScope<|x|>, {
        ["tbl"] = nil | {
                ["foo"] = nil | {
                        ["test2"] = CurrentType<|"table"|> | nil,
                        ["test"] = 1337 | nil
                },
                ["bar"] = nil | true
        },
        ["foo"] = "no!" | nil,
        ["lol"] = number,
        ["bar"] = "true" | nil
    }|>
]]
analyze[[
    do
        local x: {foo = nil | true}
    
        if x.foo == nil then
        return
        end
    
        attest.equal(x.foo, true)
    end
]]
analyze[[
    local x: true | false | 2 | 1

    if x then
        attest.equal(x, _  as true | 2 | 1)
        x = 1
    end

    attest.equal(x, _  as false | 1)
]]
analyze[[

    local x = 1
    local maybe = math.random() > 0.5
    
    if maybe then
        attest.equal<|x, 1|>
        x = 1.5
        attest.equal<|x, 1.5|>
        x = 1.75
        attest.equal<|x, 1.75|>
    
        if maybe then
            x = 2
    
            if maybe then x = 2.5 end
    
            attest.equal<|x, 2.5|>
        end
    
        x = 3
        attest.equal<|x, 3|>
    end
    
    attest.equal<|x, 1 | 3|>
]]
analyze[[
    local x = 1

    if math.random() > 0.5 then
        if math.random() > 0.5 then x = 3 end

        x = 4
    end

    attest.equal(x, _  as 1 | 4)
]]
analyze[[
    local x = 1

    if math.random() > 0.5 then
        if true then
            do
                x = 1337
            end
        end
        attest.equal<|x, 1337|>
        x = 2
        attest.equal<|x, 2|>
    else
        attest.equal<|x, 1|>
        x = 66
    end
    
    attest.equal<|x, 2 | 66|>
]]
analyze[[
    local x = 1

    if Any() then
        x = 2

        if Any() then x = 1337 end

        x = 0 -- the last one counts
    elseif Any() then
        x = 3
    elseif Any() then
        x = 4
    end

    attest.equal<|x, 0 | 1 | 3 | 4|>
]]
analyze[[
    local a: boolean

    if not a or a then attest.equal(a, _  as boolean) end

    if not a then attest.equal(a, false) end

    if a then attest.equal(a, true) end
]]
analyze[[
    local type Shape = { kind = "circle", radius = number } | { kind = "square", sideLength = number }

    local function area(shape: Shape)
        if shape.kind == "circle" then 
            attest.equal(shape.kind, "circle")
        else
            attest.equal(shape.kind, "square")
        end 
    end
]]
analyze[[
    local a = _  as 1 | 2
    local b = a == 1

    if b then attest.equal(a, 1) else attest.equal(a, 2) end
]]
analyze[[
    local a = _  as 1 | 2
    local b = a ~= 1

    if b then attest.equal(a, 2) else attest.equal(a, 1) end
]]
analyze[[
    local x: 1 | "1"
    local y = type(x) == "number"
    if y then
        attest.equal(x, 1)
    else
        attest.equal(x, "1")
    end
]]
analyze[[
    local x: 1 | "1"
    local y = type(x) ~= "number"
    if y then
        attest.equal(x, "1")
    else
        attest.equal(x, 1)
    end
]]
analyze[[
    local x: 1 | "1"
    local t = "number"
    local y = type(x) ~= t
    if y then
        attest.equal(x, "1")
    else
        attest.equal(x, 1)
    end
]]
analyze[[
    local ipv4 = {[1] = _  as string | nil, [2] = _  as string | nil}

    if ipv4[1] and ipv4[2] then
        local a = assert(tonumber(ipv4[1]))
        attest.equal(ipv4[1], _  as string)
        attest.equal(ipv4[2], _  as string)
        attest.equal(a, _  as number)
    end
]]
analyze[[
local ipv4 = {["test"] = _  as string | nil}

if ipv4.test then
	local a = assert(tonumber(ipv4.test))
    attest.equal(ipv4.test, _  as string)
    attest.equal(a, _ as number)
end]]
analyze[[
local function IsString(offset: number | nil)
	offset = 1
	return true
end

local self = _  as {comment_escape = false | string, test = string}

if self.comment_escape and IsString() then local x = #self.comment_escape end
]]
analyze[[
    local A = _ as true | false
    local B = _ as true | false
    local C = _ as true | false

    if A then
        attest.equal(A, true)
        attest.equal(B, _ as true | false)
        attest.equal(C, _ as true | false)
    elseif B then
        attest.equal(A, false)
        attest.equal(B, true)
        attest.equal(C, _ as true | false)
    elseif C then
        attest.equal(A, false)
        attest.equal(B, false)
        attest.equal(C, true)
    end
]]
analyze[[
local value
local x = _ as 1 | 2 | 3

if x == 1 then value = "1" elseif x == 2 then value = "2" end

if x == 1 then attest.equal(value, _ as "1" | "2") end
]]
local a = analyze[[
local t = {}
local type keys

for i = 1, 10 do
	t[i] = function()
		for i = 1, _ as number do
			t[keys]()
			t[keys]()
			t[keys]()
			t[keys]()
		end
	end
end

type keys = keysof<|t|>

§analysis.AnalyzeUnreachableCode(analyzer)
--§ assert(analyzer.check_count < 100)
]]
analyze[[

local x = _ as {type = "number"} | {type = "symbol"}

if x.type ~= "number" then return end

attest.equal(x.type, "number")
]]
analyze[[
local function check()
	return _ as boolean or error("hello")
end

local function test()
	local x = 1
	check()
	return x
end

local y = test()
attest.equal(y, 1)
]]
analyze[[
	local path

	if _ as boolean then
		path = _ as nil | string

		if path then
			attest.equal(path, _ as string)
			return
		end

		attest.equal(path, _ as nil)
	end

	attest.equal(path, _ as nil)
]]
analyze[[
	local path

	while _ as boolean do
		path = _ as nil | string

		if path then
			attest.equal(path, _ as string)
			break
		end

		attest.equal(path, _ as nil)
	end

	attest.equal(path, _ as nil | string)
]]
analyze[[

local x

while _ as boolean do
	while _ as boolean do
		x = _ as string

		if x then
			attest.equal(x, _ as string)

			break
		end

		attest.equal(x, _ as nil)
	end

	attest.equal(x, _ as nil | string)

	if x then
		attest.equal(x, _ as string)

		break
	end

	attest.equal(x, _ as nil)
end

attest.equal(x, _ as nil | string)

]]
analyze[[
local function disass_ins()
	local opat = _ as nil | string
	assert(opat)
	attest.equal(opat, _ as string)
	local name, pat = string.match(opat, "^([a-z0-9]*)(.*)")
	assert(name)
	assert(pat)
	attest.equal(name, _ as string)
	attest.equal(pat, _ as string)
	attest.equal(string.sub(pat, 1, 1), _ as string)
end

while _ as boolean do
	disass_ins()
end

]]

do
	local analyzer, ast, _, _ = analyze[[
local s = nil

for i = 1, 2 do
	if i == 2 then
		local xxx = s
	end

	if i == 1 then s = "lol" end
end
]]

	for i = 1, 2 do
		for _, statements in ipairs(ast.statements[2].statements[i].statements) do
			for _, node in ipairs(statements) do
				assert(node_results.GetUnreachable(analyzer, node) == false)
			end
		end
	end
end

do
	local analyzer, ast, _, _ = analyze[[
local s = nil

for i = 1, 2 do
	if i == 11 then
		local xxx = s
		print(s)
	end

	if i == 11 then s = "lol" end
end
]]

	for i = 1, 2 do
		for _, statements in ipairs(ast.statements[2].statements[i].statements) do
			for _, node in ipairs(statements) do
				assert(node_results.GetUnreachable(analyzer, node) == true)
			end
		end
	end
end

-- the condition a function is called in does not change how the body of that function narrows
analyze[[
    local function walk(callback: nil | function=(string)>(boolean | nil))
        if not callback or callback("x") ~= false then end
        return 1
    end

    local function get()
        if walk(nil) then return nil end
    end
]]
analyze[[
    local function check(value: nil | string)
        if value and #value > 0 then return true end
        return false
    end

    local function get()
        if not check(nil) then return 1 end
        return 2
    end
]]

-- an or inside the right side of an and still sees what the left side narrowed
analyze[[
    local path = _ as string | nil

    if path and (path:find("a") or path:find("b")) then
        attest.equal(path, _ as string)
    end

    local found = path and (path:find("a") or path:find("b"))
]]
analyze[[
    -- the last elseif says what is left, for readability, it is not a mistake
    local x = _ as "a" | "b" | "c"

    if x == "a" then
        print(1)
    elseif x == "b" then
        print(2)
    elseif x == "c" then
        print(3)
    end
]]
analyze[[
    local x = _ as "a" | "b"

    if x == "a" then
        print(1)
    else
        attest.expect_diagnostic<|"warning", "always true"|>
        if x == "b" then print(2) end
    end
]]
-- a table that was not made in the code (here by an analyzer function) had what it has before a write in a branch
analyze[[
    analyzer function make()
        local t = types.Table()
        t:Set(types.LString("flag"), types.False())
        return t
    end

    local s = make()

    if math.random() > 0.5 then
        s.flag = true
    end

    attest.equal(s.flag, _ as boolean)
]]
test("an else that one time around a loop runs is not unreachable when another time does not run it", function()
	local analyzer = analyze[[
        local r = {}
        for n = 0, 3 do
            local c = n
            if c % 2 ~= 0 then
                c = c + 10
            else
                c = c + 100
            end
            r[n] = c
        end
    ]]
	local root = analyzer.compiler.SyntaxTree
	local if_statement = root.statements[2].statements[2]
	assert(if_statement.Type == "statement_if")

	for _, block in ipairs(if_statement.statements) do
		for _, statement in ipairs(block) do
			assert(not node_results.GetUnreachable(analyzer, statement), "marked unreachable: " .. statement:Render())
		end
	end
end)

-- a block in an if of the same condition is in the branch too
analyze[[
    local c: boolean
    local x: 1 | nil = nil
    if c then do do x = 1 end end end
    if c then
        do attest.equal(x, 1) end
    end
]]
analyze[[
    local c: boolean
    local x: 1 | nil = nil
    if c then for i = 1, _ as number do x = 1 end end
    if c then do attest.equal(x, _ as 1 | nil) end end
]]
analyze[[
    local c: boolean
    local x: 1 | nil = nil
    if c then local function f() x = 1 end end
    if c then do attest.equal(x, nil) end end
]]
-- an if of the same variable is of another condition when it is given another value
analyze[[
    local c: boolean
    local x: 1 | nil = nil
    if c then x = 1 end
    c = _ as boolean
    if c then attest.equal(x, _ as 1 | nil) end
]]
analyze[[
    local c: boolean
    local x: 1 | nil = nil
    if c then x = 1 end
    if c then
        c = _ as boolean
        attest.equal(x, 1)
    end
]]
analyze[[
    -- a branch is not run for every value its condition allows when it also asks for something else
    local type S = "error" | "warning"
    local function also(s: S, r: boolean) if s == "error" and r then s = "warning" end attest.equal(s, _ as S) end
    local function earlier(s: S, r: boolean) if r then elseif s == "error" then s = "warning" end attest.equal(s, _ as S) end
    local function earlier_returns(s: S, r: boolean) if r then return elseif s == "error" then s = "warning" end attest.equal(s, _ as "warning") end
    local function each(s: S, r: boolean) if s == "error" and r then s = "warning" elseif s == "error" then s = "warning" end attest.equal(s, _ as "warning") end
    local function with_else(s: S, r: boolean) if s == "error" and r then s = "warning" else local x = 1 end attest.equal(s, _ as S) end
    local function only(s: S, r: boolean) if s == "error" then s = "warning" elseif r then local x = 1 end attest.equal(s, _ as "warning") end
    local function missing(x: number | nil, r: boolean) if not x and r then x = 1 end attest.equal(x, _ as number | nil) end
    local function missing_or(x: number | nil, r: boolean) if not x or r then x = 1 end attest.equal(x, _ as number) end
    local function is_table(x: {a = 1} | nil, r: boolean) if x and r then x = nil end attest.equal(x, _ as {a = 1} | nil) end
    local function field(t: {f = number | nil}, r: boolean) if not t.f and r then t.f = 1 end attest.equal(t.f, _ as number | nil) end
    local function field_only(t: {f = number | nil}) if not t.f then t.f = 1 end attest.equal(t.f, _ as number) end
]]
analyze[[
    -- what an if assigned is known in another one when all of what the first asks for is so in it
    local type S = string | nil
    local type O = {p = boolean, q = boolean}
    local function same(x: S) local y: S if x then y = "a" as string end if x then attest.equal(y, _ as string) end end
    local function both(x: S, r: S) local y: S if x and r then y = "a" as string end if x and r then attest.equal(y, _ as string) end end
    local function one_of_two(x: S, r: S) local y: S if x and r then y = "a" as string end if x then attest.equal(y, _ as S) end end
    local function more(x: S, r: S) local y: S if x then y = "a" as string end if x and r then attest.equal(y, _ as string) end end
    local function other_value(x: string) local y: S if x ~= "a" then y = "a" as string end if x ~= "b" then attest.equal(y, _ as S) end end
    local function call(x: S, f: function=()>(boolean)) local y: S if x and f() then y = "a" as string end if x then attest.equal(y, _ as S) end end
    local function either(x: S, p: S, q: S) local y: S if x and (p or q) then y = "a" as string end if x then attest.equal(y, _ as S) end end
    local function after_another(x: S, r: S) local y: S if r then elseif x then y = "a" as string end if x then attest.equal(y, _ as S) end end
    local function in_another(x: S, q: boolean) local y: S if q then if x then y = "a" as string end end if x then attest.equal(y, _ as S) end end
    local function field(o: O) local y: S if o.p then y = "a" as string end if o.p then attest.equal(y, _ as string) end end
    local function one_of_two_fields(o: O) local y: S if o.p and o.q then y = "a" as string end if o.p then attest.equal(y, _ as S) end end
    local function written_field(o: O, b: boolean)
        local y: S
        o.p = b
        if o.p then y = "a" as string end
        o.p = b == false
        if o.p then attest.equal(y, _ as S) end
    end
    local function any_field(o: Map<|string, any|>) local y: S if o.p then y = "a" as string end if o.p then attest.equal(y, _ as string) end end
]]
