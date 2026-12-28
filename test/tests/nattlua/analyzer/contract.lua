analyze(
	[[
    local type contract = {}
    type contract.test = function=(number)>(string)

    local lib = {} as contract

    function lib.unknown() 

    end
]],
	"{no_key} \"unknown\""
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
	"1{any}{mismatch}{any}string"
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
-- what is not a table cast to a table type is a new value of it, writing to it does not change the type
analyze[[
    local type T = {mods = false | {[number] = string}}
    local a = _ as T
    a.mods = {} as {[number] = string}
    local b = _ as T
    attest.equal(b.mods, _ as false | {[number] = string})
]]
analyze[[
    local META = {}
    META.__index = META
    type META.@SelfArgument = {mods = false | {[number] = string}}

    function META:SetMod(i: number, s: string)
        local map = self.mods or {} as {[number] = string}
        self.mods = map
        map[i] = s
    end

    local typed = _ as META.@SelfArgument
    typed:SetMod(1, "a")
    local function take(o: META.@SelfArgument) end
    take(setmetatable({mods = false}, META))
]]
-- what is assigned to a variable that was narrowed is checked against what it was declared as
analyze([[
    local function f(x: number | {a = number})
        if type(x) == "number" then x = "str" end
    end
    f(1)
]], "string {mismatch}")
analyze([[
    local y: number | nil = _ as number | nil
    if y then y = "bad" end
]], "string {mismatch}")
-- any assigned to a variable with a type is a value of that type
analyze[[
    local function get(): any return 1 end
    local function f(x: number | string)
        x = get()
        attest.equal(x, _ as number | string)
    end
    f(1)
    local y: number = get()
    attest.equal(y, _ as number)
]]

-- a table that is assigned to what is declared as a union of tables follows the one of them it is
analyze[[
	local type A = {Type = "a", fa = number}
	local type B = {Type = "b", fb = number}

	local function reassign(x: A | B, y: A)
		x = y
		attest.equal(x.Type, "a")
	end

	local function declare(y: A)
		local z: A | B = y
		attest.equal(z.Type, "a")
	end
]]
analyze[[
    -- in the typesystem a table that was given a type is that type, like a module that is a table cast to its types
    local type env = {}
    type env.E = {loaded = number}

    local function module()
        return {E = {}} as env
    end

    local type m = module()
    attest.equal<|m.E, {loaded = number}|>
]]
analyze[[
    -- a field of a value a function returns is a value of the field's type, writing to it does not change the type
    local type Rec = {[number] = Rec | nil, child = Rec | nil, flag = boolean | nil}
    local function make(): Rec | nil return {} end
    local function f()
        local x = make()
        if x and x.child then x.child.flag = true end
        if x and x[1] then x[1].flag = true end
    end
    f()
    attest.equal<|Rec.flag, boolean | nil|>
]]
analyze[[
    -- a table read from a field declared as T | nil is a table of T, and what is inferred from it is T
    local type Prios = {[string] = number | nil}
    local function copy<|T: any|>(t: T): T
        return t
    end
    local m = {} as {prios = Prios | nil}
    m.prios = {a = 1}
    local c = copy(m.prios)
    c["unknown"] = -10
]]
analyze[[
    -- a field of a value of a type is a value of its type when the type was declared before what it is, a write to
    -- it is not a write to the type
    local type Operator = deferred
    local type Node = {}
    type Node.op = Operator | nil
    type Operator = {arity = integer | nil}

    local function convert(node: Node)
        local op = node.op

        if op then
            op.arity = 2
            attest.equal<|Operator.arity, integer | nil|>
        end
    end
]]
analyze(
	[[
    -- a write is to a key that the contract has, a key that is wider is not one of them
    local type Name = "a" | "b"
    local m: Map<|Name, number|> = {}
    m[_ as Name] = 1
    m.a = 2
    local rec: {x = number, y = number} = {x = 1, y = 2}
    rec[_ as "x" | "y"] = 3
    m[_ as string] = 1
]],
	"has no key string"
)
analyze(
	[[
    local r: {[1 .. 4] = number | nil} = {}
    r[_ as 1 .. 3] = 1
    r[_ as number] = 1
]],
	"has no key number"
)
-- the keys that the type of a parameter has and a table does not are there after the call too when they are not known
analyze[[
    local function fill(names: Map<|string, true|>) names.foo = true end
    local function push(l: List<|string|>) table.insert(l, "a") end

    local function f()
        local t = {}
        fill(t)
        attest.equal(t.foo, _ as nil | true)
        attest.equal(next(t), _ as nil | string)
        fill(t)
        attest.equal(t.foo, _ as nil | true)
        local l = {}
        push(l)
        attest.equal(l[1], _ as nil | string)
        push(l)
        local k = {"x"}
        push(k)
        attest.equal(k[2], _ as nil | string)
        local same: List<|string|> = k
    end
]]
analyze(
	[[
    local function collect(list: List<|string|>, names: Map<|string, true|>)
        for _, s in ipairs(list) do names[s] = true end
    end

    local function f(lists: List<|List<|string|>|>)
        local names = {}
        for _, list in ipairs(lists) do collect(list, names) end
        if next(names) then local x: number = "analyzed" end
    end
]],
	"string.-does not match.-number"
)
