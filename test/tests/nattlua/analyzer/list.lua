local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString
local check = function(analyzer, to)
	equal(
		to:gsub("%s+", " "),
		tostring(variables.GetLocalOrGlobalValue(analyzer, LString("a"))):gsub("%s+", " "),
		2
	)
end
analyze[[
        -- can be simple
        local x = {1, 2, 3}
        x[2] = 10

        attest.equal(x[2], 10)
    ]]
analyze[[
        -- can be sparse
        local x = {
            [2] = 2,
            [10] = 3,
        }

        attest.equal(x[10], 3)
    ]]
analyze[[
        -- can be indirect
        local RED = 1
        local BLUE = 2
        local x = {
            [RED] = 2,
            [BLUE] = 3,
        }
        attest.equal(x[RED], 2)
    ]]
-- {[number]: any}
check(analyze[[local a: {[number] = any} = {[1] = 1}]], "{ [number] = number as any }")
analyze([[local a: {[number] = any} = {foo = 1}]], [[{the_key} "foo" {key_not_allowed}]])
-- {[1 .. inf]: any}
check(
	analyze[[local a: {[1 .. inf] = any} = {[1234] = 1}]],
	"{ [1234 as 1..inf] = number as any }"
)
check(
	analyze([[local a: {["a" | "b" | "c"] = 1 | 2 | 3} = {a = 2}]]),
	[[{ ["a" as "a" | "b" | "c"] = 2 as 1 | 2 | 3 }]]
)
analyze([[local a: {[1 .. inf] = any} = {[-1234] = 1}]], [[{the_key} %-1234 {key_not_allowed}]])
analyze[[
        -- traditional array
        local function Array<|T: any, L: number|>
            return {[1 .. L] = T}
        end

        local list: Array<|number, 3|> = {1, 2, 3}
    ]]
analyze(
	[[
        local function Array<|T: any, L: number|>
            return {[1 .. L] = T}
        end

        local list: Array<|number, 3|> = {1, 2, 3, 4}
    ]],
	"{the_key} 4 {key_not_allowed}"
)
analyze[[
    local a: {1,2,3} = {1,2,3}
    attest.equal(a[1], 1)
]]
analyze[[
    local a: {[number]=string}
    attest.equal(a[1], _ as string)
]]
analyze[[
    -- a table with fields and a list part is a list to what takes a list
    local type Node = {kind = string, [number] = number}
    local n: Node = {kind = "a", 1}
    table.insert(n, 2)

    local function first(list: {[number] = any}) return list[1] end
    first(n)

    for i, v in ipairs(n) do
        attest.equal(i, _ as number)
        attest.equal(v, _ as number)
    end
]]
analyze(
	[[
    local function first(list: {[number] = any}) return list[1] end
    first(_ as {kind = string})
]],
	"has no key number"
)
