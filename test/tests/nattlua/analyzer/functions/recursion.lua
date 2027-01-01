-- it is not a nested tuple
test("a function that only returns a call of itself is a superset of a function that returns any", function()
	analyze[[
        local function foo()
            return foo()
        end
        
        foo()

        attest.superset_of(foo, nil as function=()>(any))
    ]]
end)

test("three functions that only return calls of each other return any", function()
	analyze[[
		function faz(a)
			attest.expect_diagnostic("warning", "recursion limit reached")
			return foo(a + 1)
		end

		function bar(a)
			return faz(a + 1)
		end

		function foo(a)
			return bar(a + 1)
		end

		attest.equal(foo(1), _ as any)
	]]
end)

test("methods that call unknown methods of self can be analyzed after their table is given to an unknown function", function()
	local analyzer = analyze[[
		-- passing a table to an unknown function makes every key match, so the methods end up calling
		-- themselves through different copies of the same function, with two calls this was exponential
		local unknown = _ as any
		local PANEL = {}

		function PANEL:Init()
			self:A()
			self:B()
		end

		unknown(PANEL)
	]]
	assert(analyzer.check_count < 200, analyzer.check_count)
end)

test("functions in a table that call each other by any of its keys in loops can be analyzed without being called", function()
	local a = analyze[[
	local t = {}
	local type keys

	for i = 1, 10 do
		t[i] = function()
			for i = 1, _ as number do
				t[keys]()
				t[keys]()
				t[keys]()
				t[keys]()
			end
		end
	end

	type keys = keysof<|t|>

	§analysis.AnalyzeUnreachableCode(analyzer)
	§assert(analyzer.check_count < 2000)
	]]
end)

test("a function that returns a call of itself gives what it is declared to return", function()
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
end)

test("a function that returns a call of itself is still checked for the other values it returns", function()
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
end)

test("a generic function that calls itself with a field of a type that refers to itself stops like other functions", function()
	analyze[[
		local type Type = {typename = string | nil, t = Type | nil}

		local function unwrap<|T: Type|>(t: T): Type | nil
			if t.typename == "generic" and t.t then return unwrap(t.t) end

			return t
		end

		unwrap({typename = "generic"})
	]]
end)

test("a generic function that calls itself gets what it says it returns for the type arguments of the call", function()
	analyze[[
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
end)

test("a function with typed arguments and no return type that calls itself does not know yet what it returns", function()
	analyze[[
		local function f(depth: number)
			local x = 1
			if depth < 4 then
				x = x + f(depth + 1)
			end
			return x
		end
		attest.equal(f(_ as number), _ as 1 | any)
	]]
end)

test("a call of itself that is given no more than the call being analyzed is not analyzed again", function()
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
end)

test("a function with a ref parameter that calls itself returns what it is declared to, and its arguments are checked", function()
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
end)

-- recursive function with conditional insert and bounded reverse for
-- Regression test combining both fixes:
-- 1. The == comparison on non-literal unions must not produce empty unions in else
-- 2. The reverse for loop over #rev_diff must not add nil to elements
test("a recursive diff that inserts into a list in its branches can be analyzed, and the list read in reverse", function()
	analyze[[
		local function get_diff(rev_diff, old, new, i, j)
			local old_i = old[i]
			local new_j = new[j]
			if i >= 1 and j >= 1 and old_i == new_j then
				if old_i then table.insert(rev_diff, {old_i, "same"}) end
				return get_diff(rev_diff, old, new, i - 1, j - 1)
			else
				if j >= 1 then
					table.insert(rev_diff, {new_j, "in"})
					return get_diff(rev_diff, old, new, i, j - 1)
				elseif i >= 1 then
					table.insert(rev_diff, {old_i, "out"})
					return get_diff(rev_diff, old, new, i - 1, j)
				end
			end
		end

		local function build(old: {[number] = string}, new: {[number] = string})
			local rev_diff = {}
			get_diff(rev_diff, old, new, #old, #new)
			local diff = {}
			for i = #rev_diff, 1, -1 do
				attest.equal(rev_diff[i][1], _ as nil | string)
				table.insert(diff, rev_diff[i])
			end
			return diff
		end
	]]
end)
test("each of the entries that a recursive function inserts into a list in its branches can be read after it", function()
	pending[[
		local function get_diff(rev_diff, old, new, i, j)
			local old_i = old[i]
			local new_j = new[j]
			if i >= 1 and j >= 1 and old_i == new_j then
				if old_i then table.insert(rev_diff, {old_i, "same"}) end
				return get_diff(rev_diff, old, new, i - 1, j - 1)
			else
				if j >= 1 then
					table.insert(rev_diff, {new_j, "in"})
					return get_diff(rev_diff, old, new, i, j - 1)
				elseif i >= 1 then
					table.insert(rev_diff, {old_i, "out"})
					return get_diff(rev_diff, old, new, i - 1, j)
				end
			end
		end

		local function build(old: {[number] = string}, new: {[number] = string})
			local rev_diff = {}
			get_diff(rev_diff, old, new, #old, #new)
			local diff = {}
			for i = #rev_diff, 1, -1 do
				attest.equal(rev_diff[i][2], _ as "in" | "out" | "same")
				table.insert(diff, rev_diff[i])
			end
			return diff
		end
	]]
end)

test("a function that only returns a call of itself with a higher number returns any", function()
	analyze[[
		local function test(a)
			--if a > 10 then return a end
			attest.expect_diagnostic("warning", "recursion limit reached")
			return test(a+1)
		end

		attest.equal(test(1), nil as any)
	]]
end)

test("a function that calls itself with a higher number until a condition returns the number it is declared to", function()
	analyze[[
		local function test(a): number
			if a > 10 then return a end
			return test(a+1)
		end

		attest.equal(test(1), nil as number)
	]]
end)
