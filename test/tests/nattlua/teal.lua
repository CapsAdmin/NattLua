local nl = require("nattlua")

-- the NattLua code Teal code translates to
local function translate(code)
	local c = nl.Compiler(code, "teal", {parser = {teal = true}})
	assert(c:Parse())
	return c:Emit({type_annotations = true})
end

local function runtime(code)
	local c = nl.Compiler(code, "teal", {parser = {teal = true}})
	assert(c:Parse())
	return c:Emit({type_annotations = false, omit_invalid_code = true})
end

-- analyzes the translated Teal code with the NattLua code after it, with nil unchecked as in Teal
local function teal(code, nattlua_code)
	return analyze("§analyzer.config.unchecked_nil = true\n" .. translate(code) .. "\n" .. nattlua_code)
end

teal(
	[[
    local record tl
        enum LoadMode
            "b"
            "t"
            "bt"
        end
        lol: LoadMode
        load_envs: { {any:any} : string }
    end
]],
	[[
    -- tl is not used as a value, so what is declared in it is beside it
    attest.equal<|tl__LoadMode, "b" | "bt" | "t"|>
    attest.equal<|tl.lol, "b" | "bt" | "t" | nil|>
    attest.equal<|tl.load_envs, {[{[any] = any}] = string | nil} | nil|>
]]
)
teal(
	[[
    local record VisitorCallbacks<N, T>
        foo: N
        bar: T
    end
    local x: VisitorCallbacks<string, number> = {foo = "hello", bar = 42}
]],
	[[
    attest.equal(x.foo, "hello")
    attest.equal(x.bar, 42)
    attest.equal<|VisitorCallbacks<|string, number|>, {foo = string | nil, bar = number | nil}|>
]]
)
teal(
	[[
    local x: {string}
    local y: {string, number, boolean}
    local type LoadFunction = function(...:any): any...
]],
	[[
    attest.equal(x, _ as {[number] = string | nil} | nil)
    attest.equal(y, _ as {string, number, boolean} | nil)
    attest.equal<|LoadFunction, Function|>
]]
)
teal(
	[[
    local type Color = string
    local record BagData
        count: number
        color: Color
    end
    local type DirectGraph = {Color:{BagData}}
    local function parse_line(_line: string): Color, {BagData}
        return "teal", {}
    end
    local M = {}
    function M.parse_input(): DirectGraph
        local r = {}
        for _, line in ipairs({"a", "b"}) do
            local color, data = parse_line(line)
            r[color] = data
        end
        return r
    end
    local res = M.parse_input()
]],
	[[
    local type BagData = {count = number | nil, color = string | nil}
    attest.equal(res, _ as {[string] = {[number] = BagData | nil} | nil} | nil)
]]
)
teal(
	[[
    -- a record that is used before it is declared
    local record A
        b: B
    end
    local record B
        a: A
    end
    local x: A
]],
	[[
    attest.equal(x.b.a.b.a, _ as A | nil)
]]
)
teal(
	[[
    local function id<T>(x: T): T
        return x
    end
    local n = id(1)
    local s = id("a")
    -- what is read from an array can be nil
    local function first<T>(list: {T}): T
        return list[1]
    end
    local f = first({true})
]],
	[[
    attest.equal(n, _ as number | nil)
    attest.equal(s, _ as string | nil)
    attest.equal(f, _ as boolean | nil)
]]
)

teal(
	[[
    local record Node
        kind: string
    end
    local record ast
        -- the Node outside of the record
        type Node = Node
        -- extends what is declared after it
        record Leaf
            is Base
            value: number
        end
        interface Base
            kind: string
        end
    end
    local n: ast.Node
    local l: ast.Leaf
]],
	[[
    attest.equal(n.kind, _ as string | nil)
    attest.equal(l.kind, _ as string | nil)
    attest.equal(l.value, _ as number | nil)
]]
)

teal(
	[[
    local record Point
        x: number
    end
    local Point_mt: metatable<Point> = {__index = Point, __tostring = function(p: Point): string return "point" end}
    local p: Point = setmetatable({x = 1}, Point_mt)
]],
	[[
    attest.equal(p.x, _ as number)
    attest.equal(Point_mt.__tostring, _ as function=(Point)>(string | nil))
]]
)

teal(
	[[
    local interface Type
        where self.typename
        typename: string
    end
    local record FunctionType
        is Type
        where self.typename == "function"
        args: {Type}
    end
    local function count(t: Type): integer
        if t is FunctionType then
            return #t.args
        end
        if not t is FunctionType then return 0 end
        return #t.args
    end
]],
	[[
    attest.equal(count, _ as function=(Type)>(number | nil))
]]
)

teal(
	[[
    local record mod
        record Counter
            n: integer
        end
    end
    local Counter = mod.Counter
    do
        function Counter:inc(): integer
            self.n = self.n + 1
            return self.n
        end
    end
    function Counter:get(): integer
        return self.n
    end
]],
	[[
    attest.equal<|mod.Counter.inc, function=(self: mod.Counter)>(number | nil)|>
    attest.equal<|mod.Counter.get, function=(self: mod.Counter)>(number | nil)|>
]]
)

test("x is T becomes the check Teal makes of it", function()
	local code = runtime([[
        local interface Shape
            where self.kind == "shape"
            kind: string
        end
        local function f(s: string | number | Shape | nil): integer
            if s is string then
                return 1
            elseif s is number | nil then
                return 2
            elseif s is Shape then
                return 3
            end
            if not s is integer then return 4 end
        end
    ]])
	assert(code:find("type(s) == \"string\"", 1, true), code)
	assert(code:find("type(s) == \"number\" or s == nil", 1, true), code)
	assert(code:find("(s).kind == \"shape\"", 1, true), code)
	assert(code:find("not (math.type(s) == \"integer\")", 1, true), code)
	assert(not code:find("Shape", 1, true), code)
end)

test("x is T narrows x to T", function()
	local code = translate([[
        local interface Shape
            where self.kind == "shape"
            kind: string
        end
        local function f(s: Shape | string)
            if s is Shape then return end
        end
    ]])
	assert(code:find("((s--[[# as any]]).kind == \"shape\")--[[# as s is Shape]]", 1, true), code)
end)

test("macroexp calls are replaced by what they expand to", function()
	local code = runtime([[
        local macroexp twice(a: number): number
            return a + a
        end
        local n = twice(2)
    ]])
	assert(code:find("local n = (2 + 2)", 1, true), code)
	assert(not code:find("twice", 1, true), code)
end)

test("a ( on a new line starts a statement", function()
	local code = runtime([[
        local t = {}
        (t as {any:any}).x = 1
    ]])
	assert(code:find(";%s*%(t%)%.x = 1"), code)
end)

test("a record has a table only when its name is used as a value", function()
	local code = runtime([[
        local record Used
            x: number
        end
        local record Unused
            x: number
        end
        local u: Unused = {x = 1}
        return Used
    ]])
	assert(code:find("local Used = {}", 1, true), code)
	assert(not code:find("Unused =", 1, true), code)
end)

test("...: T is any number of T, which NattLua writes as ...: ...T", function()
	local code = translate([[
        local record R
            f: function<T>(x: T, ...: number): T
            g: function(...: string)
        end
        local function h(a: string, ...: number): number
            return select("#", ...)
        end
    ]])
	assert(code:find("(x: T, ...: ...number): T | nil end", 1, true), code)
	assert(code:find("function=(...string)>()", 1, true), code)
	assert(code:find("...--[[#: ...number]]", 1, true), code)
end)

teal(
	[[
    local record Errors
        name: string
    end
    function Errors:invalid_at(msg: string, ...: number): number
        return select("#", ...)
    end
    local function test(e: Errors): number
        return e:invalid_at("m", 1, 2, 3)
    end
]],
	""
)
test("nil is in the types of fields, items, returns and locals without a value", function()
	local code = translate([[
        local record R
            a: string
            b: {number}
            c: {string: R}
        end
        local record Output is {string}
            y: integer
        end
        local o: Output = {y = 1}
        local function f(x: R, y?: number): R, string
            local found: string
            local given: string = "a"
            return x, found
        end
    ]])
	assert(code:find("{a = string | nil, b = {[number] = number | nil} | nil, c = {[string] = R | nil} | nil}", 1, true), code)
	assert(code:find("(x--[[#: R]], y--[[#: number | nil]])--[[#: R | nil, string | nil]]", 1, true), code)
	assert(code:find("local found--[[#: string | nil]]", 1, true), code)
	assert(code:find("local given--[[#: string]] =", 1, true), code)
	assert(code:find("{[number] = string | nil, y = integer | nil}", 1, true), code)
end)
teal(
	[[
    -- the types declared in a record of values are not fields of its values
    local record Node
        record ExpectedContext
            name: string
        end
        expected_context: Node.ExpectedContext
        kind: string
    end
    local record block
        record Block
            record ExpectedContext
                kind: string
            end
            e: ExpectedContext
        end
    end
    local function f(n: Node): Node return n end
    local n = f({kind = "a"})
    local c: block.Block.ExpectedContext = {kind = "b"}
    local b: block.Block = {e = c}
    local m = block
]],
	[[
    attest.equal(n.expected_context, _ as {name = string | nil} | nil)
    attest.equal<|block.Block.e, {kind = string | nil} | nil|>
]]
)
teal(
	[[
    -- the field of a where can be left out of a value, which is how a value is made before the field is set
    local interface Type
        typename: string
    end
    local record FunctionType
        is Type
        where self.typename == "function"
        min_arity: integer
    end
    local record TupleType
        is Type
        where self.typename == "tuple"
        size: integer
    end
    local function a_function(t: FunctionType): FunctionType
        t.typename = "function"
        return t
    end
    local f = a_function({min_arity = 1})
    local function arity(t: FunctionType | TupleType): integer
        if t is FunctionType then
            return t.min_arity
        end
        return t.size
    end
]],
	[[
    attest.equal<|FunctionType.typename, "function" | nil|>
]]
)
do
	-- the types of the standard library of Teal are those of NattLua, a type of the code of that name is its own
	local code = translate([[
        local function hook(event: debug.HookEvent, f: FILE, t: os.DateTable, cmp: table.SortFunction<integer>) end
        local record shadow
            enum HookEvent
                "x"
            end
        end
        local function own(event: shadow.HookEvent) end
    ]])
	for _, str in ipairs({": DebugHookEvent]]", ": File]]", ": OsDateTable]]", ": function=(integer, integer)>(boolean)]]", ": shadow__HookEvent]]"}) do
		assert(code:find(str, 1, true), str .. " is not in " .. code)
	end
end
-- Teal resolves type V = other.V in a record where it is declared, the errors after it is not seen yet
teal(
	[[
    local record errors
        record Error
            msg: string
        end
    end
    local record v2
        type Error = errors.Error
        type errors = string
    end
    local used = v2
]],
	[[
    local e: v2.Error = {msg = "x"}
    attest.equal<|v2.Error.msg, string | nil|>
    attest.equal<|v2.errors, string|>
]]
)
-- global x: T declares the global that global function x defines
teal(
	[[
    global is_positive: function(n: number): boolean
    global count: integer = 0
    global function is_positive(n: number): boolean
        return n > 0
    end
]],
	[[
    attest.equal<|_G.is_positive, function=(n: number)>(boolean | nil)|>
    attest.expect_diagnostic<|"error", "{mismatch}"|>
    count = "a"
    type _G.is_positive = nil
    type _G.count = nil
]]
)

-- a type is only given to the names that have one
assert(not translate("local a, b: number = 1, 2"):find("b%s*:"))
