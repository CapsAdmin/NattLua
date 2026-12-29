analyze[[
    local function foo(): number, number
        if math.random() > 0.5 then
            return foo()
        end
        return 2, 1
    end
    local x, y = foo()
    attest.equal(x, _ as number)
    attest.equal(y, _ as number)
]]
analyze(
	[[
    local function foo(): number, number
        if math.random() > 0.5 then
            return foo()
        end
        return nil, 1
    end
]],
	"nil{any}{mismatch}{any}number"
)
analyze[[
    local type Json = string | number | boolean | nil | {[string] = CurrentType<|"union", 2|>} | {[number] = CurrentType<|"union", 1|>}
    -- TODO, when we want to get the current union, we have to get it 1 level above the current because of how the union operator is evaluated

    local json: Json = {
        foo = {1, 2, 3},
        bar = true,
        faz = {
            asdf = true,
            bar = false,
            foo = {1,2,3},
            lol = {},
        }
    }
]]
analyze(
	[[
    local type Json = string | number | boolean | {[string] = CurrentType<|"union"|>}

    local json: Json = {
        foo = {1, 2, 3},
        bar = true,
        faz = {
            asdf = true,
            [2] = false,
            foo = {1,2,3},
            lol = {},
        }
    }
]],
	"2{any}{mismatch}{any}string"
)
analyze[[
    local type VirtualNode = string | {string, {[string] = any}, [3 .. inf] = CurrentType<|"union"|>}
    local myNode: VirtualNode = {
        "div",
        {id = "parent"},
        {"div", {id = "first-child"}, "I'm the first child"},
        {"div", {id = "second-child"}, "I'm the second child"},
    }
]]
pending(
	[[
    local type VirtualNode = string | {string, {[string] = any}, [3 .. inf] = CurrentType<|"union"|>}
    local myNode: VirtualNode = {
        "div",
        {id = "parent"},
        {"div", {id = "first-child"}, "I'm the first child"},
        {"div", {1,id = "second-child"}, "I'm the second child"},
    }
]],
	"1{any}{mismatch}{any}string"
)
analyze[[
    -- the name of the type that is assigned is that type, also in a table in it
    local type Node = {kind = string, exps = {[number] = Node}, m = {[string] = {x = Node}}}
    local function f(n: Node)
        attest.equal(n.exps[1].kind, _ as string)
        attest.equal(n.m["a"].x.kind, _ as string)
    end
]]
analyze[[
    -- a generic function that calls itself with a field of a type that refers to itself stops like other functions
    local type Type = {typename = string | nil, t = Type | nil}

    local function unwrap<|T: Type|>(t: T): Type | nil
        if t.typename == "generic" and t.t then return unwrap(t.t) end

        return t
    end

    unwrap({typename = "generic"})
]]
analyze[[
    -- a generic function that calls itself gets what it says it returns for the type arguments of the call
    local type Type = {name = string, t = Type | nil}

    local function unwrap<|T: Type|>(t: T): T | nil
        if t.t then
            local inner = unwrap(t.t)
            attest.equal(inner, _ as Type | nil)
        end

        return t
    end

    unwrap({name = "a", t = {name = "b", t = {name = "c"}}})
]]
analyze[[
    -- a function with typed arguments and no return type that calls itself does not know yet what it returns
    local function f(depth: number)
        local x = 1
        if depth < 4 then
            x = x + f(depth + 1)
        end
        return x
    end
    attest.equal(f(_ as number), _ as 1 | any)
]]
analyze[[
    -- a call that gives a function no more than a call of it that is being analyzed was given is not analyzed again,
    -- as it would only repeat that one until the recursion limit
    local count = 0
    local function walk(node, depth)
        count = count + 1
        if node.parent then return walk(node.parent, depth + 1) end
        return depth
    end
    attest.equal(walk(_ as {parent = any}, _ as number), _ as any | number)
    attest.equal(count, 1)
]]
analyze[[
    -- in a union that is assigned the name is the union, not the table it is written in
    local type T = {kind = "a", name = string} | {kind = "wrap", inner = T}
    local type D = deferred
    type D = {kind = "a", name = string} | {kind = "list", items = {[number] = D | nil}} | nil

    local function f(t: T, d: D)
        local wrapped: T = {kind = "wrap", inner = t}

        if t.kind == "wrap" then
            local inner = t.inner

            if inner.kind == "a" then attest.equal(inner.name, _ as string) end
        end

        local list: D = {kind = "list", items = {d}}
    end
]]
do
	local find = [[
    local type Node = {kind = string, children = List<|self|>}
    local function find(node: Node, what: string, out: ref List<|Node|>): List<|Node|>
        for _, child in ipairs(node.children) do
            if child.kind == what then table.insert(out, child) else find(child, WHAT, out) end
        end
        return out
    end
    local function use(n: Node)
        attest.equal(find(n, "x", {}), _ as List<|Node|>)
    end
	]]
	-- a function that takes something by ref is analyzed for each call, one of itself that is given nothing more precise
	-- returns what the function is declared to return
	equal(#diagnose((find:gsub("WHAT", "what"))), 0)
	-- the body sees what is declared of what is not a ref, also when it is given something more precise
	equal(#diagnose((find:gsub("WHAT", '"y"'))), 0)
	-- which is still checked
	assert(diagnose((find:gsub("WHAT", "1")))[1].msg:find("does not match", nil, true))
end
