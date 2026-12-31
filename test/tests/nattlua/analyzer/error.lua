analyze[[
    local function foo()
        local x = _ as boolean
        if not x then
            error("!")
        end
        return x
    end
    
    local y = foo()
    attest.equal(y, true)
]]
analyze[[
    local function throw()
        error("lol")
    end
    
    local x = tonumber(_ as string)
    attest.equal(x, _ as nil | number)
    if not x then
        throw()
    end
    attest.equal(x, _ as number)
]]
analyze[[
    local x = ("lol"):byte(1,1 as 1 | 0)
    if not x then 
        error("lol")
    end

    attest.equal(x, 108)
]]
analyze[[
    local a: 1 | nil

    if not a then
        assert(false)
    end

    attest.equal(a, 1)
]]
analyze[[
    local a = assert(_ as 1 | nil)
    --attest.equal(a, 1)
]]
analyze[[
    local function foo(input)
        local x = tonumber(input)
        if not x then
            error("!")
        end
        return x
    end
    
    local y = foo(_ as string)
    attest.equal<|y, number|>
]]
analyze[[
    local a: 1 | nil

    if not a then
        error("!")
    end

    attest.equal(a, 1)
]]
analyze[[
    local a = true

    if Any() then
        error("!")
    end

    attest.equal(a, true)
]]
analyze[[
    local function foo()
        local x = math.random() > 0.5
        if x then
            return 1
        end
    
        error("nope")
    end
]]
analyze[[
    local function throw()
        error("nope")
    end
    
    local function foo()
        local x = math.random() > 0.5
        if x then
            return 1
        end
    
        throw()
    end
]]
analyze[[
    local function throw()
        error("nope")
    end
    
    local function foo(): number
        local x = math.random() > 0.5
        if x then
            return 1
        end
        
        throw()
    end
]]
analyze[[
    local function foo(): number
        local x = math.random() > 0.5
        if x then
            return 1
        end
    
        error("nope")
    end

    local x = foo()

    attest.equal(x, _ as number)
]]
analyze[[
    local function foo(): number
        local x = math.random() > 0.5
        if x then
            error("nope")
        end
        
        return 1
    end
]]
analyze[[
    local function throw()
        error("nope")
    end
    
    local function foo(): number
        local x = math.random() > 0.5
        if x then
            throw()
        end
        
        return 1
    end
    
    attest.equal(foo(), _ as number)
]]
analyze[[
    local function throw()
        error("!")
    end

    do
        local function bar()
            throw()
        end

        local function foo()
            bar()
        end

        local function test()
            if Any() then return 1 end 
            foo()
            return 2
        end

        attest.equal(test(), 1)
    end
]]
analyze[[
    local map = {
        --foo = function(x: nil | number) if math.random() > 0.5 then throw() end return 1 end,
        bar = function() 
            if math.random() > 0.5 then
                error("!")
            end
            return 2 
        end,
    }
    
    local function main()
        local x = map[_ as string]
        if x then
            local val = x()
            --attest.equal(x, _ as function=()>())
            return val
        end
        error("nope")
    end
    
    attest.equal(main(), 2)
]]
analyze[[
    local function codepoint_to_utf8(n: number): ref string
        --§assert(control_flow.IsDefinetlyReachable(analyzer))
        -- if called from parse_unicode_escape then it's not nessecearily reachable here

        if math.random() > 0.5 then
            §assert(not control_flow.IsDefinetlyReachable(analyzer))
            return "foo"
        end
        §assert(not control_flow.IsDefinetlyReachable(analyzer))
        error("no!")
    end
    
    
    local function parse_unicode_escape(s: string): ref string
        §assert(control_flow.IsDefinetlyReachable(analyzer))
        local n1 = 1 as nil | number
        §assert(control_flow.IsDefinetlyReachable(analyzer))
        if not n1 then 
            error("failed to parse unicode escape")
        end
        §assert(not control_flow.IsDefinetlyReachable(analyzer))
        local x = codepoint_to_utf8(n1)
        §assert(not control_flow.IsDefinetlyReachable(analyzer))
        attest.equal(x, "foo")
        return x
    end
    
    local x = parse_unicode_escape("lol")
    attest.equal(x, "foo")
]]
analyze[[
    local map = {
        foo = function()
            if math.random() > 0.5 then
                return "str", 1
            end
            do
                error("lol")
            end
        end,
    }
    
    local function parse(): string, number
        local f = map[_ as string]
        if f then
            local x,y = f()
            return x,y
        end
        error("lol")
    end
    
    parse()    
]]
analyze[[
    local function foo()
        local x = _ as 1 | 2 | 3
    
        if x == 1 then
            error("nope")
        end
    
        if x == 2 then
            error("nope")
        end
    
        attest.equal(x, 3)
    end
]]
analyze(
	[[
local analyzer function test()
	---
	--
	--
	error("test throw error")
end

local function utf8_char(c: number)
	if c <= 0x7f then attest.equal(test(), nil) end
end


]],
	"test%(%).+%s+^^^^^^%s+.+test throw error"
)
analyze(
	[[
local utf8_char

if _ as boolean then
	function utf8_char(c: number) end
else
	function utf8_char(c: number) end
end

local function decode_unicode_escape(s: string): string
	return utf8_char(tonumber(s, 16))
end
]],
	"tonumber.+%s+^^^^^^^^^^^^^^^%s+11"
)
analyze[[
local m = function()
	return _ as false | 1
end
local x = m() or error("never")
local y = x + 1
attest.equal(y, 2)
]]
analyze[[
    -- what was expected is not reported again when the same code reports it twice
    local t = {}
    attest.expect_diagnostic<|"error", "{cannot_be_called}"|>
    t:Missing()
]]
-- a function that is called on the right side of an or throws when it does, whatever the left side is
analyze[[
local function get(t: Map<|string, string|>, key: string): string
	local value = t[key]
	if not value then error("no value") end
	attest.equal(value, _ as string)
	return value
end

local x = (_ as string | nil) or get({} as Map<|string, string|>, _ as string)
attest.equal(x, _ as string)
]]
analyze[[
local function fail() error("always") end

local x = (_ as string | nil) or fail()
attest.equal(x, _ as string)
local function f(y: string | nil)
	y = y or fail()
	return y
end
attest.equal(f(_ as string | nil), _ as string)
]]
-- a call that always throws in a branch does not make the function throw when the branch is not run
analyze[[
local function fail() error("always") end

local function f(y: string | nil)
	if not y then fail() end
	return y
end
attest.equal(f(_ as string | nil), _ as string)
]]
-- a function that always throws is only wrong when it is called
analyze[[
    local M = {}
    function M.fatal(msg: string)
        error(msg, 2)
    end
    function M.missing()
        error("not implemented")
    end
    return M
]]
analyze(
	[[
    local function fatal(msg: string)
        error(msg, 2)
    end
    fatal(_ as string)
]],
	"error thrown from expression"
)
