analyze[[
    local i = 1

    while true do
        i = i + 1
        if i >= 10 then break end
    end

    attest.equal(i, 10)
]]
analyze[[
    local i = 1 as number
    local o = 1

    while true do
        o = o + 1
        i = i + 1
        if i >= 10 then break end
    end

    attest.equal(o, _ as 2 | number) -- it is incremented in a loop that goes around a number of times that is not known
]]
analyze[[
    local a = 1
    repeat
        attest.equal(a, 1)
    until true
]]
analyze[[
    local a = 0
    while false do
        a = 1
    end
    attest.equal(a, 0)
]]
analyze[[
    local a = 1
    while true do
        a = a + 1
        break
    end
    local b = a

    repeat
        b = b + 1
    until true

    local c = b
]]
analyze[[

    local a = 0
    while _ as boolean do
        a = a + 1
    end
    attest.equal(a, _ as number | 0)

]]
analyze[[
    local x: nil | number

    while x ~= nil do
        attest.equal(x, _ as number)
        x = x + 1
        attest.equal(x, _ as number)
        attest.equal(x>10, _ as true | false)
        if x > 10 then break end
    end
]]
analyze[[
	attest.expect_diagnostic<|"warning", "always false"|>

	while false do

	end
]]
analyze[[

	attest.expect_diagnostic<|"warning", "while loop only executed once"|>

	while true do
		break
	end
]]
analyze[[
	local i = 0
	attest.expect_diagnostic<|"warning", "while loop only executed once"|>
	attest.expect_diagnostic<|"warning", "if condition is always true"|>

	while true do
		if i == 0 then break end
	end
]]
analyze[[

    local x = 1

    -- TODO: this was expected to be a warning ("while loop only executed once"), it is not

    while x > 0 do
        x = 0
    end
]]
pending[[
	attest.expect_diagnostic<|"warning", "while loop only executed once"|>

	while true do
		return
	end
]]
analyze[[
local arr = {1, 2, 3}

while #arr > 0 do
	arr = {} 
end

]]
analyze[[
    -- a loop that is left with a break that might not happen can go around any number of times
    local t = {}
    local i = 0

    while true do
        table.insert(t, 1)
        i = i + 1

        if math.random() > 0.5 then break end
    end

    attest.equal(#t, _ as 1 .. 0x7ffffffc)
    attest.equal(t[1], 1)
    attest.equal(i, _ as 1 | number)
]]
analyze[[
    -- a loop with a condition that is not known can run no times
    local t = {}

    while math.random() > 0.5 do
        table.insert(t, 1)
    end

    attest.equal(#t, _ as 0 .. 0x7ffffffc)
]]
analyze[[
    -- the body of a repeat is run at least once
    local t = {}

    repeat
        table.insert(t, 1)
    until math.random() > 0.5

    attest.equal(#t, _ as 1 .. 0x7ffffffc)
    attest.equal(t[1], 1)
]]
analyze[[
    -- a loop that goes over all of its keys writes all of them
    local tbl = {}

    for i = 1, 10000 do
        tbl[i] = i
    end

    attest.equal(tbl[20], _ as 1 .. 10000)
]]
analyze[[
    -- a loop that is followed for more iterations than the analyzer follows can still be left by its break
    local tokens = {}
    for i = 1, 100 do tokens[i] = "x" end
    tokens[101] = "$EOF$"
    local function find_end()
        local i = 1
        attest.expect_diagnostic("warning", "too many iterations")

        while true do
            if tokens[i] == "$EOF$" then break end

            i = i + 1
        end

        return i
    end

    attest.subset_of(find_end(), _ as number)
]]
analyze[[
    -- a repeat loop that is followed for more iterations than the analyzer follows can still end by its condition
    local tokens = {}
    for i = 1, 100 do tokens[i] = "x" end
    tokens[101] = "$EOF$"
    local i = 1
    attest.expect_diagnostic("warning", "too many iterations")

    repeat
        i = i + 1
    until tokens[i] == "$EOF$"

    attest.subset_of(i, _ as number)
]]

do
	-- a loop in the body after a break that may happen does not hide that break from the loop it is in
	local error_handling = require("nattlua.analyzer.base.error_handling")

	for _, inner in ipairs({
		"for _, x in ipairs(list) do end",
		"while n > i do n = n - 1 end",
		"repeat n = n - 1 until n < i",
		"for j = 1, n do end",
	}) do
		local analyzer = analyze([[
            local function read(tokens: {[number] = "a" | "$EOF$"}, list: {[number] = number}, n: number)
                local i = 1

                while true do
                    if tokens[i] == "$EOF$" then break end
                    ]] .. inner .. [[
                    i = i + 1
                end

                attest.subset_of(i, _ as number)
            end
        ]])
		local diagnostics = error_handling.GetDiagnostics(analyzer)
		assert(#diagnostics == 0, inner .. ": " .. tostring(diagnostics[1] and diagnostics[1].msg))
	end
end

test("the condition of a loop is constant when it is for every time the loop is analyzed", function()
	equal(#diagnose[[
		local function f(x: ref number)
			while x > 5 do x = x - 1 end
		end
		f(10)
		f(1)
		local function g(x: ref number)
			repeat x = x - 1 until x < 5
		end
		g(10)
		g(1)
	]], 0)
end)

-- the condition is true each time around, also when what it is about was written to in the loop
analyze[[
	local type Node = {name = nil | string, parent = false | self}
	local function visit(start: Node)
		local node = start
		while node do
			attest.equal(node.name, _ as nil | string)
			node = node.parent
		end
	end
	local function find(start: Node): string | nil
		local node = start
		while node do
			if node.name then return node.name end
			node = node.parent
		end
	end
	local function broken(start: Node)
		local node = start
		while node do
			if math.random() > 0.5 then break end
			node = node.parent
		end
	end
]]

-- a loop with a condition that is not known might not be entered, also when nothing in it changes the condition
for _, body in ipairs({
	"while a do end",
	"while a do return 1 end",
	"while a do if b then return 1 end end",
	"while a do if b then return 1 else return 2 end end",
}) do
	analyze(
		"local function f(a: boolean, b: boolean): number " .. body .. " return nil + 1 end",
		"nil %+ 1 is not a valid binary operation"
	)
end

-- one that is always true and has no break never ends
analyze("local function f(b: boolean): number while true do if b then return 1 end end return nil + 1 end")
