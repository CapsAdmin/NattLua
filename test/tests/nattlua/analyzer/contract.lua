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
