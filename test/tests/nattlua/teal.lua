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

-- analyzes the translated Teal code with the NattLua code after it
local function teal(code, nattlua_code)
	return analyze(translate(code) .. "\n" .. nattlua_code)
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
    attest.equal<|tl.load_envs, Map<|Map<|any, any|>, string|>|>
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
    attest.equal(x, _ as List<|string|>)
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
    attest.equal(res, _ as Map<|string, List<|{count = number, color = string}|>|>)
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
]],
	[[
    attest.equal(n, _ as number)
    attest.equal(s, _ as string)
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
	assert(code:find("s.kind == \"shape\"", 1, true), code)
	assert(code:find("not (math.type(s) == \"integer\")", 1, true), code)
	assert(not code:find("Shape", 1, true), code)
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
