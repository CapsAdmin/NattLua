local node_results = require("nattlua.analyzer.base.node_results")
local variables = require("nattlua.analyzer.base.variables")

test("a call with a literal only returns from the branch that the literal leads to", function()
	analyze([[
		local a = 1
		local function b(lol)
			if lol == 1 then return "foo" end
			return lol + 4, true
		end
		local d = b(2)
		attest.equal(d, 6)
		local d = b(a)
		attest.equal(d, "foo")
	]])
end)

test("each call with another literal returns from another of several ifs, or past all of them", function()
	analyze[[
		local function test(i)
			if i == 20 then
				return false
			end

			if i == 5 then
				return true
			end

			return "lol"
		end

		local a = test(20) -- false
		local b = test(5) -- true
		local c = test(1) -- "lol"

		attest.equal(a, false)
		attest.equal(b, true)
		attest.equal(c, "lol")
	]]
end)

test("comparing two numbers that are not known runs both the if and the else once", function()
	_G.lol = nil
	analyze([[
        local type hit = analyzer function()
            _G.lol = (_G.lol or 0) + 1
        end

        local a: number
        local b: number

        if a == b then
            hit()
        else
            hit()
        end
    ]])
	equal(2, _G.lol)
	_G.lol = nil
end)

test("comparing two variables of the same literal type only runs the if", function()
	analyze([[
		local a: 1
		local b: 1

		local c = 0

		attest.expect_diagnostic("warning", "if condition is always true")
		if a == b then
			c = c + 1
		else
			c = c - 1
		end

		attest.equal(c, 1)
	]])
end)

test("comparing two numbers that are not known leaves what either branch counted to", function()
	analyze([[
		local a: number
		local b: number

		local c = 0

		if a == b then
			c = c + 1
		else
			c = c - 1
		end

		attest.equal(c, _ as -1 | 1)
	]])
end)

test("not on a table type is always false and only runs the else", function()
	analyze([[
		local type a = {}

		attest.expect_diagnostic("warning", "else part of if condition is always true")
		attest.expect_diagnostic("warning", "if condition is always false")
		if not a then
			-- shouldn't reach
			attest.equal(1, 2)
		else
			attest.equal(1, 1)
		end
	]])
end)

test("a literal assigned in an if that runs makes the next if on that literal run", function()
	analyze([[
		local x = 1

		attest.expect_diagnostic("warning", "if condition is always true")
		if x == 1 then
			x = 2
		end

		attest.expect_diagnostic("warning", "if condition is always true")
		if x == 2 then
			x = 3
		end

		attest.equal<|x, 3|>
	]])
end)

test("the else of an if false runs, and a local in it is known in a block inside it", function()
	analyze[[
		attest.expect_diagnostic("warning", "else part of if condition is always true")
		attest.expect_diagnostic("warning", "if condition is always false")
		if false then
		else
			local x = 1
			do
				attest.equal(x, 1)
			end
		end
	]]
end)

test("a function assigned in the else of an if false is certain and can call a local function of that else", function()
	analyze[[
		local bar

		attest.expect_diagnostic("warning", "else part of if condition is always true")
		attest.expect_diagnostic("warning", "if condition is always false")
		if false then
		else
			local function foo()
				return 1
			end

			bar = function()
				return foo() + 1
			end
		end

		attest.equal(bar(), 2)
	]]
end)

test("an argument that is declared as true is reported as a condition that is always true", function()
	analyze(
		[[
	    local function foo(b: true)
	        if b then

	        end
	    end
	    §analysis.AnalyzeUnreachableCode(analyzer)
	]],
		nil,
		"if condition is always true"
	)
end)

test("a parameter that is declared as false is reported as a condition that is always false", function()
	analyze(
		[[
	    local function foo(b: false)
	        if b then

	        end
	    end
	    §analysis.AnalyzeUnreachableCode(analyzer)
	]],
		nil,
		"if condition is always false"
	)
end)

test("the else of an argument that is declared as false is reported as always true", function()
	analyze(
		[[
	    local function foo(b: false)
	        if b then

	        else

	        end
	    end
	    §analysis.AnalyzeUnreachableCode(analyzer)
	]],
		nil,
		"else part of if condition is always true"
	)
end)

test("a condition that is true in one call of a function and false in another is not reported", function()
	analyze[[
		local function foo(b: ref boolean)
			if b then

			end
		end

		foo(true)
		foo(false)

		§assert_diagnostic_count(analyzer)
	]]
end)

test("comparing ffi.os in ifs does not decide the same comparison after them", function()
	analyze[[
		--local type print = any
		local ffi = require("ffi")

		do
			local C

			if ffi.os == "Windows" then
				C = assert(ffi.load("ws2_32"))
			else
				C = ffi.C
			end

			if ffi.os == "OSX" then
			elseif ffi.os == "Windows" then
			else -- posix
			end

			attest.equal(ffi.os == "Windows", _ as true | false)
		end
	]]
end)

test("an elseif chain where false, true and nil each take their own branch in different calls is not reported", function()
	analyze[[
		local function generic_function(size_error_handling: ref (nil | boolean))
			if size_error_handling == false then
			elseif size_error_handling then
			else
			end
		end

		generic_function(false)
		generic_function(true)
		generic_function()

		§assert_diagnostic_count(analyzer)
	]]
end)

test("an optional boolean argument that is nil, true and false in different calls is not reported as a condition", function()
	analyze([[
		local function foo(x: ref (nil | boolean))
			if x then

			end
		end

		foo()
		foo(true)
		foo(false)

		§assert_diagnostic_count(analyzer)
	]])
end)

test("comparing an argument with false is not reported when it is nil, true and false in different calls", function()
	analyze[[
		local function foo(x: ref (nil | boolean))
			if x == false then

			end
		end

		foo()
		foo(true)
		foo(false)

		§assert_diagnostic_count(analyzer)
	]]
end)

test("an elseif chain on false, true and nothing is not reported when calls pass nil, true and false", function()
	analyze[[
		local function foo(x: ref (nil | boolean))
			if x == false then

			elseif x then

			else

			end
		end

		foo()
		foo(true)
		foo(false)

		§assert_diagnostic_count(analyzer)
	]]
end)

test("comparing the counter of a numeric for with one of its values is not reported", function()
	analyze[[
		for i = 1, 10 do
			if i == 1 then

			end
		end

		§assert_diagnostic_count(analyzer)
	]]
end)

test("comparing the key of a pairs loop with one of the keys of the table is not reported", function()
	analyze[[
		local tbl = {foo = true, bar = false}

		for k,v in pairs(tbl) do
			if k == "foo" then
			end
		end

		§assert_diagnostic_count(analyzer)
	]]
end)

test("a branch that runs in one of the times around a loop is not marked unreachable", function()
	local analyzer, ast, _, _ = analyze[[
	local s = nil

	for i = 1, 2 do
	if i == 2 then
		local xxx = s
	end

	if i == 1 then s = "lol" end
	end
	]]

	for i = 1, 2 do
		for _, statements in ipairs(ast.statements[2].statements[i].statements) do
			for _, node in ipairs(statements) do
				assert(node_results.GetUnreachable(analyzer, node) == false)
			end
		end
	end
end)

test("a branch that runs in none of the times around a loop is marked unreachable", function()
	local analyzer, ast, _, _ = analyze[[
	local s = nil

	for i = 1, 2 do
	if i == 11 then
		local xxx = s
		print(s)
	end

	if i == 11 then s = "lol" end
	end
	]]

	for i = 1, 2 do
		for _, statements in ipairs(ast.statements[2].statements[i].statements) do
			for _, node in ipairs(statements) do
				assert(node_results.GetUnreachable(analyzer, node) == true)
			end
		end
	end
end)

test("the last elseif that says what is left is not reported as always true", function()
	analyze[[
		-- the last elseif says what is left, for readability, it is not a mistake
		local x = _ as "a" | "b" | "c"

		if x == "a" then
			print(1)
		elseif x == "b" then
			print(2)
		elseif x == "c" then
			print(3)
		end
	]]
end)

test("an if inside an else that compares with the only value left is reported as always true", function()
	analyze[[
		local x = _ as "a" | "b"

		if x == "a" then
			print(1)
		else
			attest.expect_diagnostic<|"warning", "always true"|>
			if x == "b" then print(2) end
		end
	]]
end)

test("an else that one time around a loop runs is not unreachable when another time does not run it", function()
	local analyzer = analyze[[
        local r = {}
        for n = 0, 3 do
            local c = n
            if c % 2 ~= 0 then
                c = c + 10
            else
                c = c + 100
            end
            r[n] = c
        end
    ]]
	local root = analyzer.compiler.SyntaxTree
	local if_statement = root.statements[2].statements[2]
	assert(if_statement.Type == "statement_if")

	for _, block in ipairs(if_statement.statements) do
		for _, statement in ipairs(block) do
			assert(not node_results.GetUnreachable(analyzer, statement), "marked unreachable: " .. statement:Render())
		end
	end
end)

test("a condition on what is read with a key that is one of several keeps the key that passes it", function()
	analyze[[
		local A = {a = 1, b = 2}
		local B = {b = 1, c = 2}
		local function f(key: "a" | "b" | "c")
			if A[key] and not B[key] then
				attest.superset_of(key, "a")
			end
		end
	]]
end)

test("a call after x == 1 and is given x as 1", function()
	analyze[[
		local function lol(x)
			attest.equal(x, 1)
		end

		local x: 1 | "STRING"
		local z = x == 1 and lol(x)
	]]
end)

test("a comparison that is only stored in a local does not narrow what is given to a call after it", function()
	analyze[[
		local function lol(x)
			attest.equal(x, _ as 1 | "STRING")
		end

		local x: 1 | "STRING"
		local a = x == 1
		local z = lol(x)
	]]
end)

test("the first branch that is certainly true decides what a function returns, not the elseif or the code after it", function()
	analyze[[
		local function lol(a,b,c)
			attest.expect_diagnostic("warning", "if condition is always true")
			if true then
				return a+b+c
			elseif true then
				return true
			end
			a = 0
			return a
		end
		local a = lol(1,2,3)

		attest.equal(a, 6)
	]]
end)

test("a condition on what is read with a key that is one of several narrows the key", function()
	pending[[
		local A = {a = 1, b = 2}
		local B = {b = 1, c = 2}
		local function f(key: "a" | "b" | "c")
			if A[key] and not B[key] then attest.equal(key, "a") end
		end
	]]
end)

test("a condition that is always true in a function that is called twice is reported", function()
	pending[[
		local function f(x: ref number)
			local yes = true
			attest.expect_diagnostic("warning", "if condition is always true")
			if yes then return x end
		end
		f(1)
		f(2)
	]]
end)
