-- x is T: a boolean that says that x is a T when it is true
analyze[[
    local type A = {kind = "a", a = number}
    local type B = {kind = "b", b = string}

    -- a function that returns a guard narrows what it is given
    local function is_a(x: A | B): x is A
        return x.kind == "a"
    end

    local function f(x: A | B)
        if is_a(x) then
            attest.equal(x, _ as A)
        else
            attest.equal(x, _ as B)
        end
    end
]]
analyze[[
    local type Shape = {kind = string}
    local type Circle = Shape & {radius = number}

    -- a condition cast to a guard narrows to a type that is more than what the value was declared as
    local function f(s: Shape)
        if (s.kind == "circle") as s is Circle then
            attest.equal(s.radius, _ as number)
        end

        if not ((s.kind == "circle") as s is Circle) then return end

        attest.equal(s.radius, _ as number)
    end
]]
analyze[[
    local type Shape = {kind = string}
    local type Circle = Shape & {radius = number}

    -- nil is not what the guard says, also when nil is unchecked
    local function f(s: nil | Shape)
        §analyzer.config.unchecked_nil = true

        if s and (s.kind == "circle") as s is Circle then
            attest.equal(s, _ as Circle)
        end
    end
]]
analyze[[
    local META = {}
    META.__index = META
    local type A = {kind = "a"}
    local type B = {kind = "b"}

    -- self of a method is what is narrowed by a call of it
    function META.IsA(self: A | B): self is A
        return self.kind == "a"
    end

    local function f(x: A | B)
        if META.IsA(x) then attest.equal(x, _ as A) end
    end
]]
analyze(
	[[
    local type Shape = {kind = string}
    local type Circle = Shape & {radius = number}

    local function f(s: Shape)
        if (s.kind ~= "circle") as s is Circle then return end

        local r = s.radius
    end
]],
	"has no key \"radius\""
)
analyze[[
    -- each is a subset of the other when the fields can be nil, the guard is what has more of them
    local type Type = {typename = string | nil}
    local type Record = Type & {fields = {[string] = Type | nil} | nil}

    local function f(t: Type)
        if (t as any).fields as t is Record then
            attest.equal(t.fields, _ as {[string] = Type | nil} | nil)
        end
    end
]]
analyze[[
    -- what a parameter is of a union is values of its types, a guard of one of the types is not what the others are
    local type F = {typename = "function" | nil, min_arity = number | nil}
    local type T = {typename = "tuple" | nil, size = number | nil}

    local function arity(t: F | T)
        if ((t as any).typename == "function") as t is F then return t.min_arity end

        return t.size
    end
]]
analyze[[
    -- a local of a declared type that holds a table written in the code is seen as the guarded type, and can be
    -- given its fields
    local type Type = {typename = string | nil}
    local type GenericType = Type & {typename = "generic" | nil, t = Type | nil}
    local val: Type = {}
    val.typename = "generic"

    if (val.typename == "generic") as val is GenericType then
        val.t = {}
        local t: Type | nil = val.t
    end
]]
analyze[[
    -- a guard of a union whose members are subsets of the guarded type and the other way around, as fields that can
    -- be nil make them, is the guarded type for each of them
    local type Type = {typename = string | nil}
    local type GenericType = Type & {typename = "generic" | nil, typeargs = {[number] = Type | nil} | nil}
    local type RecordLikeType = Type & {fields = {[string] = Type | nil} | nil, meta_fields = {[string] = Type | nil} | nil}

    local function f(rec: GenericType | Type)
        if (rec as any).fields as rec is RecordLikeType then
            attest.equal(rec.meta_fields, _ as {[string] = Type | nil} | nil)
        end
    end
]]
analyze[[
    -- what is written to a value the guard narrows is not written to the guarded type, which other values of it are
    local type Type = {typename = "array" | "map" | nil}
    local type ArrayLikeType = Type & {elements = Type | nil, inferred_len = number | nil}

    local function f(a: {typename = "array"}, b: Type)
        local x: Type = a
        local t = math.random() > 0.5 and b or x

        if (t as any).elements as t is ArrayLikeType then
            t.inferred_len = nil
            attest.equal(t.inferred_len, nil)
        end
    end

    attest.equal<|ArrayLikeType.inferred_len, number | nil|>
]]
analyze[[
    -- the right side of and sees what a guard of a union on its left side says
    local type Type = {typename = string | nil}
    local type GenericType = Type & {typename = "generic" | nil, typeargs = {[number] = Type | nil} | nil}
    local type RecordLikeType = Type & {fields = {[string] = Type | nil} | nil, meta_fields = {[string] = Type | nil} | nil}

    local function f(rec: GenericType | Type)
        local x = ((rec as any).fields as rec is RecordLikeType) and rec.meta_fields
    end
]]
analyze[[
    local META = {}
    META.__index = META
    local type A = {kind = "a", x = number, @MetaTable = META}
    local type B = {kind = "b", y = string, @MetaTable = META}
    local type C = {kind = "c", @MetaTable = META}

    -- the types of a union share the method, and what it is called on is self however the method is written
    function META.IsAB(self: A | B | C): self is (A | B)
        return self.kind == "a" or self.kind == "b"
    end

    function META:IsKind(kind: string)
        return self.kind == kind
    end

    function META.IsOne(self: A | B | C, n: number)
        return n == 1
    end

    local function f(x: A | B | C, n: 1 | 2)
        if x:IsAB() then
            attest.equal(x.kind, _ as "a" | "b")
        else
            attest.equal(x.kind, "c")
        end

        if x:IsKind("b") then attest.equal(x.y, _ as string) end

        if x:IsOne(n) then attest.equal(n, 1) else attest.equal(n, 2) end
    end
]]
analyze[[
    local type A = {kind = "a", x = number}
    local type B = {kind = "b", y = string}
    local type C = {kind = "c", z = string}

    local function is_a(x: A | B | C): x is A
        return x.kind == "a"
    end

    -- a B is never an A, it is still a B in a condition with the guard in it
    local function f(x: B | C, q: boolean)
        if is_a(x) and q then
            attest.equal(x.kind, _ as "b" | "c")
        else
            attest.equal(x.kind, _ as "b" | "c")
        end
    end
]]
