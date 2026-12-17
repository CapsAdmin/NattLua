-- the implicit_nil config: nil is a value of every type, like in Teal
analyze[[
    §analyzer.config.implicit_nil = true
    local x: number = nil
    local s: string | boolean = nil
    local function f(n: number) return n end
    f(nil)
]]
analyze[[
    §analyzer.config.implicit_nil = true
    -- a table of a type can leave its fields out, what is read of them is what the type says
    local t: {a = number, b = string} = {a = 1}
    attest.equal(t.b, _ as string)
    local e: {a = number} = {}
    attest.equal(e.a, _ as number)
]]
analyze[[
    §analyzer.config.implicit_nil = true
    -- also a table that is given to a function
    local type Node = {f = string, kind = string}
    local function node_at(n: Node) return n end
    node_at({kind = "a"})
]]
analyze(
	[[
    §analyzer.config.implicit_nil = true
    local type Node = {f = string, kind = string}
    local function node_at(n: Node) return n end
    node_at({kind = 1})
]],
	"1 does not match string"
)
analyze[[
    §analyzer.config.implicit_nil = true
    -- a function can return fewer values than it says
    local function f(): (boolean, string)
        return true
    end
    local ok, s = f()
    attest.equal(s, _ as string)
]]
analyze(
	[[
    §analyzer.config.implicit_nil = true
    local x: number = "a"
]],
	"{mismatch}"
)
analyze(
	[[
    §analyzer.config.implicit_nil = true
    local t: {a = number} = {a = "a"}
]],
	"{mismatch}"
)
analyze([[local x: number = nil]], "{mismatch}")
analyze([[local t: {a = number, b = string} = {a = 1}]], "{mismatch}")
analyze[[
    §analyzer.config.implicit_nil = true
    local function f(): (string, number, {string})
        if math.random() > 0.5 then return "a", 1 end
        return "b"
    end
    local a, b, c = f()
    attest.equal(c, _ as {string})
]]
analyze[[
    §analyzer.config.implicit_nil = true
    -- each is a subset of the other when fields can be left out, the guard is what has more of them
    local type Type = {typename = string}
    local type Record = Type & {fields = {[string] = Type}}

    local function f(t: Type)
        if (t as any).fields as t is Record then
            attest.equal(t.fields, _ as {[string] = Type})
        end
    end
]]
analyze[[
    §analyzer.config.implicit_nil = true
    -- an empty list is a list, the index of a contract does not need entries either
    local function f(t: {[number] = string}): {[number] = string} return t end
    local tried: {[number] = string} = {}
    tried = f(tried)
    f({})
]]
analyze(
	[[
    §analyzer.config.implicit_nil = true
    local function f(t: {[number] = string}) end
    f({1})
]],
	"1 does not match string"
)
analyze[[
    §analyzer.config.implicit_nil = true
    -- what a type accepts is not what a value is, a value that is nil is not a table when narrowing
    local function f(t: {x = number} | nil, set: {[string] = boolean} | nil)
        if t and math.random() > 0.5 then return end
        if t then attest.equal(t, _ as {x = number}) end

        if set and set["a"] then return end
        if (not set) or set["b"] then return end
        attest.equal(set, _ as {[string] = boolean})
    end
]]
