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

-- analyzes the translated Teal code with the NattLua code after it, with nil being a value of every type as in Teal
local function teal(code, nattlua_code)
	return analyze("§analyzer.config.implicit_nil = true\n" .. translate(code) .. "\n" .. nattlua_code)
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
    attest.equal<|tl.LoadMode, "b" | "bt" | "t"|>
    attest.equal<|tl.lol, "b" | "bt" | "t"|>
    attest.equal<|tl.load_envs, {[{[any] = any}] = string}|>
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
    attest.equal(x, _ as {foo = string, bar = number})
]]
)
teal(
	[[
    local x: {string}
    local y: {string, number, boolean}
    local type LoadFunction = function(...:any): any...
]],
	[[
    attest.equal(x, _ as {[number] = string})
    attest.equal(y, _ as {string, number, boolean})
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
    attest.equal(res, _ as {[string] = {[number] = {count = number, color = string}}})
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
    attest.equal(x.b.a.b.a, _ as A)
]]
)
teal(
	[[
    local function id<T>(x: T): T
        return x
    end
    local n = id(1)
    local s = id("a")
    -- what is read from an array is what it holds
    local function first<T>(list: {T}): T
        return list[1]
    end
    local f = first({true})
]],
	[[
    attest.equal(n, _ as number)
    attest.equal(s, _ as string)
    attest.equal(f, _ as boolean)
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
    attest.equal(n.kind, _ as string)
    attest.equal(l.kind, _ as string)
    attest.equal(l.value, _ as number)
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
    attest.equal(Point_mt.__tostring, _ as function=(Point)>(string))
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
    attest.equal(count, _ as function=(Type)>(number))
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
    attest.equal<|mod.Counter.inc, function=(self: mod.Counter)>(number)|>
    attest.equal<|mod.Counter.get, function=(self: mod.Counter)>(number)|>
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
	assert(code:find("(x: T, ...: ...number): T end", 1, true), code)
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
