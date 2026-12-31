local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

test("a function that nothing calls returns true, also when the file calls another function and returns nil", function()
	local foo = variables.GetLocalOrGlobalValue(analyze([[
        local function bar() end
        bar()
        
        function foo()
            a = 1
            return true
        end
        
        return nil
    ]]), LString("foo"))
	equal(foo:GetOutputSignature():GetWithNumber(1):GetData(), true)
end)

test("a function that is made in each call sees the ref string of the call that made it", function()
	analyze[[
		local tbl = {}

		local function add(
			name: ref string
		)
			tbl[name] = function(name2: ref string)
				attest.equal(name, name2)
			end
		end

		add("FooNumber")
		add("BarString")

		tbl.FooNumber("FooNumber")
		tbl.BarString("BarString")
	]]
end)

test("a function still sees the outer variables after a call of a value that can be nil", function()
	analyze[[
		local z = 2
		do
			local function WORD(low: number, high: number)
			end

			do
				local function WSAStartup(a: any,b: any) end
				local x = 1

				local wsa_data = _ as function=()>() | nil

				local function initialize()
					-- make sure  parent scope of initialize is preserved when scope is cloned
					§ analyzer.SuppressDiagnostics = true
					local data = wsa_data() -- scope clone occurs here because wsdata can be nil
					§ analyzer.SuppressDiagnostics = nil

					attest.equal(x, 1)
					attest.equal(z, 2)

					WSAStartup(WORD(2, 2), data)
				end
			end
		end
	]]
end)

-- TODO: looks off, analyze has already analyzed the functions that nothing calls, so the call of AnalyzeUnreachableCode after it does nothing
test("a function that nothing calls and the function inside of it are each analyzed once", function()
	local a = analyze[[
	    local type i = 0
	return function(n: string)
	        type i = i + 1
	        local function foo(n: number)
	            type i = i + 1
	        end
	    end
	]]
	require("nattlua.analyzer.base.analysis").AnalyzeUnreachableCode(a)
	local i = variables.GetLocalOrGlobalValue(a, LString("i"))
	equal(i:GetData(), 2)
end)

-- the body of a function that says what it takes is analyzed once, and not again with what a function that nothing calls gives it
test("a function with a typed vararg has any number of arguments, whatever a function that nothing calls gives it", function()
	analyze[[
		local t = {}

		function t.first()
			t.second("a", "b")
		end

		function t.second(...: ...any)
			local count = select("#", ...)
			attest.equal(count, _ as number)
		end
	]]
end)

test("a function can call a local that is given a function later, which returns only in a branch", function()
	analyze[[
		local test
		local function foo()
			test()
		end

		test = function()
			if jit.os == "Linux" then
				return true
			end
		end
	]]
end)

test("a function that is not given to a call has not been called by it", function()
	analyze[[
		local type Run = function=(f: function=()>(nil))>(nil)
		local function not_given(run: function=()>(nil))
			local n = 0
			local f = function() n = n + 1 end
			run()
			attest.equal(n, 0)
		end
	]]
end)

test("a list made of closures that share a table and a counter has every value that was added, in order", function()
	analyze[[
		local function list()
			local tbl
			local i

			local self = {
				clear = function(self)
					tbl = {}
					i = 1
				end,
				add = function(self, val)
					tbl[i] = val
					i = i + 1
				end,
				get = function(self)
					return tbl
				end
			}

			self:clear()

			return self
		end


		local a = list()
		a:add(1)
		a:add(2)
		a:add(3)
		attest.equal(a:get(), {1,2,3})
	]]
end)

-- TODO: looks off, the check that z1() is still 1 is commented out, but it passes
test("the function that the last call made sees the parameter of that call", function()
	analyze[[
		local z1, z2
		local function test(i)
			local function f() return i end
			z1 = z1 or f
			z2 = f
		end

		test(1)
		test(2)

		--attest.equal(z1(), 1)
		attest.equal(z2(), 2)
	]]
end)

test("a returned function still knows the local of the function that made it", function()
	analyze[[
		local func = function()
			local a = 1

			return function()
				return a
			end
		end

		local f = func()

		attest.equal(f(), 1)
	]]
end)
