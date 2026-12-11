analyze(
	[[
    local type contract = {}
    type contract.test = function=(number)>(string)

    local lib = {} as contract

    function lib.unknown() 

    end
]],
	"has no key \"unknown\""
)
analyze(
	[[
    local type contract = {}
    type contract.test = function=(number)>(string)

    local lib = {} as contract

    function lib.test(lol: string) 
        return 1,2,3
    end
]],
	"1.-is not a subset of.-string"
)
analyze[[
    local type contract = {}
    type contract.test = function=(number)>(string)

    local lib = {} as contract

    function lib.test(lol)
        attest.equal(lol, _ as number)
        return "test"
    end
]]
analyze[[
    local META = {} as {[string] = any}
    META.__index = META
    
    type META.i = number
    type META.code = string
    
    attest.equal(META.i, _ as number)
    attest.equal(META.code, _ as string)
    attest.equal(META.codeawdawd, _ as any) 
]]
analyze[[
    local META = {} as {[string] = any, i = number, code = string}
    META.__index = META

    attest.equal(META.i, _ as number)
    attest.equal(META.code, _ as string)
    attest.equal(META.codeawdawd, _ as any)
]]
analyze[[
    local type Node = {
        type = any,
        kind = any,
    }
    local x: Node = {
        type = "lol",
    -- but no kind!
    }
]]
-- what is written to a field is widened to the contract, as it is for a local with a contract
analyze[[
    local t: {a = nil | number} = {}
    t.a = 1
    attest.equal(t.a, _ as number)
    local t2: {k = "a" | "b"} = {k = "a"}
    t2.k = "b"
    attest.equal(t2.k, "b")
]]
-- local b: T = a is the table that a is, seen through T
analyze[[
    local a = {x = 1}
    local b: {x = number} = a
    attest.equal(b.x, _ as number)
    b.x = 2
    attest.equal(a.x, 2)
    attest.equal(b.x, _ as number)
]]
analyze[[
    local a = {x = 1}
    local b: {x = number} = {x = 0}
    b = a
    b.x = 4
    attest.equal(a.x, 4)
]]
-- a new table gets the contract itself, nothing else has it
analyze[[
    local c: {x = number} = {x = 1}
    attest.equal(c.x, 1)
]]
-- a as T is a new value of the type, a keeps its own
analyze[[
    local a = {x = 1}
    local b = a as {x = number}
    attest.equal(b.x, _ as number)
    a.x = "s"
    attest.equal(a.x, "s")
]]
-- a function that is cast still has its body, with the types of the cast
analyze[[
    local f = (function(x) return x end) as function=(number)>(number)
    attest.equal(f(1), _ as number)
]]
