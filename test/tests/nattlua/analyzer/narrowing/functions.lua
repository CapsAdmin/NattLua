local dir = "test/tests/nattlua/analyzer/file_importing/assert_narrowing/"

test("assert of not x leaves only the falsy part of x", function()
	analyze[[
		local x: false | 1
		assert(not x)
		attest.equal(x, false)
	]]
end)

test("assert returns its argument without nil and removes nil from the variable", function()
	analyze[[
		local x: true | nil
		attest.equal(assert(x), true)
		attest.equal(x, true)
	]]
end)

test("assert of x leaves only the truthy part of x", function()
	analyze[[
		local x: false | 1
		assert(x)
		attest.equal(x, 1)
	]]
end)

test("a field written before an uncertain branch keeps its value in a closure called in that branch", function()
	analyze[[
		if _ as boolean then
			local function foo()
				local c = {}
				c.foo = true

				if _ as boolean then
					local function test()
						local x = c.foo
						attest.equal(x, true)
					end
					test()
				end
			end
			foo()
		end
	]]
end)

test("an assert of a value that is not known does not make the result of a later call uncertain", function()
	analyze[[
		assert(Any())

		local y = 1

		local function foo()
			local x = 1
			return 1
		end

		attest.equal(foo(), 1)
	]]
end)

test("a function that only returns in an uncertain branch can also return nil", function()
	analyze[[
		local function lol()
			if Any() then
				return 1
			end
		end

		local x = lol()

		attest.equal<|x, 1 | nil|>
	]]
end)

test("a function that returns in both the if and the else returns either value", function()
	analyze[[
		local function test()
			if Any() then
				return "test"
			else
				return "foo"
			end
		end

		local x = test()

		attest.equal(x, _ as "test" | "foo")
	]]
end)

test("a library function used inside an assert in a block is still truthy after the block", function()
	if jit then
		analyze[[
	        local ffi = require("ffi")

	        do
	            assert(ffi.sizeof("int") == 4)
	        end

	        attest.truthy(ffi.sizeof)
	    ]]
	end
end)

test("a call of a function that may error does not change what the caller returns", function()
	analyze[[
		local function check()
			return _ as boolean or error("hello")
		end

		local function test()
			local x = 1
			check()
			return x
		end

		local y = test()
		attest.equal(y, 1)
	]]
end)

test("assert removes nil from locals and from string.match results in a function that is called in a loop", function()
	analyze[[
		local function disass_ins()
			local opat = _ as nil | string
			assert(opat)
			attest.equal(opat, _ as string)
			local name, pat = string.match(opat, "^([a-z0-9]*)(.*)")
			assert(name)
			assert(pat)
			attest.equal(name, _ as string)
			attest.equal(pat, _ as string)
			attest.equal(string.sub(pat, 1, 1), _ as string)
		end

		while _ as boolean do
			disass_ins()
		end
	]]
end)

test("the condition a function is called in does not change how the body of that function narrows", function()
	analyze[[
		local function walk(callback: nil | function=(string)>(boolean | nil))
			if not callback or callback("x") ~= false then end
			return 1
		end

		local function get()
			attest.expect_diagnostic("warning", "if condition is always true")
			if walk(nil) then return nil end
		end
	]]
end)

test("a function called with nil in a not condition still narrows its argument on the right side of an and", function()
	analyze[[
		local function check(value: nil | string)
			if value and #value > 0 then return true end
			return false
		end

		local function get()
			if not check(nil) then return 1 end
			return 2
		end
	]]
end)

test("a function called on the right side of an and sees the upvalue on the left side as not nil", function()
	analyze[[
		local x: number | nil
		local function check_x()
			attest.equal(x, _ as number)
		end
		local res = x and check_x()
	]]
end)

test("a function called on the right side of an or sees the upvalue on the left side as false", function()
	analyze[[
		local x: number | false
		local function check_x()
			attest.equal(x, false)
		end
		local res = x or check_x()
	]]
end)

test("a function called last in a chain of and sees all the upvalues before it as not nil", function()
	analyze[[
		local a: number | nil
		local b: string | nil
		local function check()
			attest.equal(a, _ as number)
			attest.equal(b, _ as string)
		end
		local res = a and b and check()
	]]
end)

-- a function that might throw an error does not say anything about the condition it was called under,
-- the code after it is reached when it did not throw
test("a function that might throw an error does not say anything about the condition it was called under", function()
	analyze[[
		local function check(x: boolean)
			if x then error("boom") end
		end

		local function f(a: string | nil)
			if a then
				check(_ as boolean)
				attest.equal(a, _ as string)
			end
		end
	]]
end)

-- one that does throw does say it, the code after it is not reached
test("a function that always throws an error narrows what comes after the if it is called in", function()
	analyze[[
		local function fail()
			error("boom")
		end

		local function f(a: string | nil)
			if not a then fail() end

			attest.equal(a, _ as string)
		end
	]]
end)

test("a condition with a call of a function whose body is not known says nothing", function()
	analyze[[
		local function f(x: string | nil, g: function=()>(boolean))
			if g() then attest.equal(x, _ as string | nil) end
		end
	]]
end)

test("a call of a function that returns a condition says what the condition says of what it is given", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {Data = string | false}

		function META:IsLiteral()
			return self.Data ~= false
		end

		local function is_string(x: any)
			return type(x) == "string"
		end

		local function f(s: META.@SelfArgument, v: string | number)
			if s:IsLiteral() then
				attest.equal(s.Data, _ as string)
			else
				attest.equal(s.Data, false)
			end

			if is_string(v) then
				attest.equal(v, _ as string)
			else
				attest.equal(v, _ as number)
			end
		end
	]]
end)

test("a function that returns its argument after narrowing a field of it gives a value with that field narrowed", function()
	analyze[[
		local type Info = {addr = nil | number}

		local function find(host: nil | string | Info)
			if type(host) == "table" then
				if not host.addr then return nil, "freed" end

				return host
			end

			return nil, "x"
		end

		local function connect(host: nil | string | Info, other: Info)
			local res, err = find(host)

			if not res then return res, err end

			attest.equal(res.addr, _ as number)
			-- the type is not narrowed, only the variable
			attest.equal(other.addr, _ as nil | number)
		end
	]]
end)

test("a call that gives what it is given is true when what it is given is", function()
	analyze[[
		local tbl = {} as {foo = nil | {bar = 1337 | false}}

		if tbl.foo and attest.equal(tbl.foo.bar, _ as 1337 | false) then
			attest.equal(tbl.foo.bar, 1337)
		end
	]]
end)

test("a comparison with a call that gives what it is given is a comparison with what it is given", function()
	analyze[[
		local function f(x: false | 1)
			if attest.equal(x, _ as false | 1) == false then
				attest.equal(x, false)
			else
				attest.equal(x, 1)
			end
		end
	]]
end)

-- a function that returns a condition says what that condition says of the tables it is given:
-- if x:IsLiteral() then is if x.Data ~= false then
test("a method that returns a condition says what that condition says of the tables it is given", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {Data = string | false}

		function META:IsLiteral()
			return self.Data ~= false
		end

		local function f(s: META.@SelfArgument)
			if s:IsLiteral() then
				attest.equal(s.Data, _ as string)
			else
				attest.equal(s.Data, false)
			end
		end
	]]
end)

test("not inverts what a call of a method that returns a condition says", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {Data = string | false}

		function META:IsLiteral()
			return self.Data ~= false
		end

		local function f(s: META.@SelfArgument)
			if not s:IsLiteral() then
				attest.equal(s.Data, false)
			else
				attest.equal(s.Data, _ as string)
			end
		end
	]]
end)

test("when a returned and is false, either side can be, so nothing is known of them", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {Data = string | false, Other = number | nil}

		function META:IsBoth()
			return self.Data ~= false and self.Other ~= nil
		end

		local function f(s: META.@SelfArgument)
			if s:IsBoth() then
				attest.equal(s.Data, _ as string)
				attest.equal(s.Other, _ as number)
			else
				attest.equal(s.Data, _ as string | false)
				attest.equal(s.Other, _ as number | nil)
			end
		end
	]]
end)

test("a function that can return something else first is not what its last return says", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {Data = string | false, Other = number | nil}

		function META:EarlyOut()
			if self.Other then return false end
			return self.Data ~= false
		end

		local function f(s: META.@SelfArgument)
			if s:EarlyOut() then
				attest.equal(s.Data, _ as string | false)
			end
		end
	]]
end)

test("a call that is not a condition narrows nothing", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {Data = string | false}

		function META:IsLiteral()
			return self.Data ~= false
		end

		local function f(s: META.@SelfArgument)
			local x = s:IsLiteral()
			attest.equal(s.Data, _ as string | false)
		end
	]]
end)

test("a function with a declared signature narrows in the calls after the first, and keeps what the caller knows", function()
	analyze[[
		-- a function with a declared signature is analyzed once, the calls after it narrow too, and what the
		-- caller knows of the field is kept
		local type T = {Data = string | false}

		local function is_literal(t: T)
			return t.Data ~= false
		end

		local function f(s: T)
			local x = is_literal(s)

			if is_literal(s) then
				attest.equal(s.Data, _ as string)
			end
		end

		local function g(s: {Data = "a" | "b" | false})
			if is_literal(s) then
				attest.equal(s.Data, _ as "a" | "b")
			end
		end
	]]
end)

test("returning the field is the field being true", function()
	analyze[[
		local type T = {Data = string | false}

		local function get_data(t: T)
			return t.Data
		end

		local function f(s: T)
			if get_data(s) then
				attest.equal(s.Data, _ as string)
			end
		end
	]]
end)

test("what is known where a function is called holds in its body when it is analyzed for that call", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {Data = string | false}

		function META:IsLiteral()
			return self.Data ~= false
		end

		function META:GetData()
			return self.Data
		end

		local function f(s: META.@SelfArgument)
			if s:IsLiteral() then
				attest.equal(s:GetData(), _ as string)
			end
		end
	]]
end)

test("what the first call of a function with a declared signature knew is not what it returns in other calls", function()
	analyze[[
		-- a function with a declared signature is analyzed once for all of its calls, which can't know what the first
		-- of them knew
		local type T = {x = string | false}

		local function g(t: T)
			return t.x
		end

		local function f(t: T)
			if t.x then
				local a = g(t)
			end

			attest.equal(g(t), _ as string | false)
		end
	]]
end)

test("the right side of an and knows what the call on the left side says, also in a function it calls", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {Data = string | false}

		function META:IsLiteral()
			return self.Data ~= false
		end

		function META:GetData()
			return self.Data
		end

		local function f(s: META.@SelfArgument)
			if s:IsLiteral() and s.Data:sub(1, 1) == "@" then end

			if s:IsLiteral() and s:GetData():sub(1, 1) == "@" then end
		end
	]]
end)

test("a function without a declared signature that is called many times is not analyzed again, it still narrows", function()
	analyze([[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {Data = string | false}

		function META:IsLiteral()
			return self.Data ~= false
		end

		local function f(s: META.@SelfArgument)
	]] .. string.rep("        local _ = s:IsLiteral()\n", 50) .. [[
	        attest.expect_diagnostic("warning", "further calls will use cached result")
	        local _ = s:IsLiteral()
	        attest.expect_diagnostic("warning", "further calls will use cached result")
	        if s:IsLiteral() then
	            attest.equal(s.Data, _ as string)
	        end
	    end
	]])
end)

test("a function that returns an and of a comparison and a field says nothing of the comparison when it is false", function()
	analyze[[
		-- a function that returns an and says nothing of the parts of it when it is false
		local type T = {Type = "a" | "b", lit = boolean}

		local function is_a_lit(t: T)
			return t.Type == "a" and t.lit
		end

		local function f(t: T)
			if not is_a_lit(t) then
				attest.equal(t.Type, _ as "a" | "b")
			end
		end
	]]
end)

-- a function that is made after an early return is analyzed later, and still reads what the variable is there
test("a function that is made after an early return still reads what the variable is there", function()
	analyze[[
		local function get(): {foo = number} | nil end
		local function test()
			local a = get()
			if not a then return end
			return function(n: number)
				attest.equal(a, _ as {foo = number})
				return a.foo
			end
		end
		test()
	]]
end)

test("what a variable from outside of the function was given is known after it, and not what it was narrowed to", function()
	analyze[[
		local function get(): {foo = number} | nil end
		local x: nil | number | {foo = number}
		local y: nil | number
		local function test()
			do
				y = _ as nil | number
				if not y then return end
				attest.equal(y, _ as number)
			end
			x = get()
			if not x then return end
			attest.equal(x, _ as {foo = number})
		end
		test()
		attest.equal(x, _ as nil | {foo = number})
		attest.equal(y, _ as nil | number)
	]]
end)

-- what an assert says is true for the code after it in the function, also when the function was
-- written in another file than the code that calls it from somewhere that is not certain
test("an assert in a function of another file holds after it when the call is not certain to happen", function()
	analyze(
		[[
	    local lib = require("]] .. dir .. [[lib")

	    local function call(condition: boolean, x: nil | string)
	        if condition then
	            lib.only(x)
	            lib.sometimes(condition, x)
	        end
	    end

	    call(_ as boolean, _ as nil | string)
	]]
	)
end)

test("what a call that returns a value or nil and why gives to assert, is the value without the why", function()
	analyze[[
		local function f(): ErrorReturn<|List<|string|>|>
			if math.random() > 0.5 then return nil, "err" end

			return {"a"}
		end

		local values = {assert(f())}
		attest.equal(values, _ as {List<|string|>})

		for _, v in ipairs(assert(f())) do
			attest.equal(v, _ as string)
		end
	]]
end)

test("what a function narrowed of a value that it shares with others is not what the next function that is analyzed starts with", function()
	analyze[[
		local d = 0

		if _ as boolean then d = 16384 end

		local function a(flags: nil | number)
			flags = flags or d
			attest.equal(flags, _ as number | 0 | 16384)
		end

		local function b(flags: nil | number)
			flags = flags or d
			attest.equal(flags, _ as number | 0 | 16384)
		end
	]]
end)

test("what a called function narrowed of a table is not what the caller narrowed of it, a checked field is still checked", function()
	analyze[[
		local meta = {}
		meta.__index = meta
		type meta.@SelfArgument = {a = nil | number, b = nil | number, @MetaTable = meta}

		function meta:check()
			if not self.b then return nil end

			return 1
		end

		function meta:f()
			if self.a then
				self:check()
				attest.equal(self.a, _ as number)
			end
		end
	]]
end)

test("a function called in a condition that checks a field in an if does not take away what the condition says of the table", function()
	analyze[[
		local meta = {}
		meta.__index = meta
		type meta.@SelfArgument = {a = nil | number, b = nil | number, @MetaTable = meta}

		function meta:check()
			if self.b then return 1 end

			return nil
		end

		function meta:f()
			if self.a and self:check() then
				attest.equal(self.a, _ as number)
			end
		end
	]]
end)

test("a function called in a condition that returns when a field is nil does not take away what the condition says of the table", function()
	analyze[[
		local meta = {}
		meta.__index = meta
		type meta.@SelfArgument = {a = nil | number, b = nil | number, @MetaTable = meta}

		function meta:check()
			if not self.b then return nil end

			return 1
		end

		function meta:f()
			if self.a and self:check() then
				attest.equal(self.a, _ as number)
			end
		end
	]]
end)

test("a method called twice in an or condition can use its optional parameter in calls of its own", function()
	analyze[[
		local META = {}
		META.__index = META

		type META.@SelfArgument = {
			Position = number,
			@MetaTable = META,
		}

		local function GetStringSlice(start: number)
		end

		function META:IsString(str: string, offset: number | nil)
			offset = offset or 0
			GetStringSlice(self.Position + offset)
			GetStringSlice(self.Position)
			return math.random() > 0.5
		end


		local function ReadMultilineString(lexer: META.@SelfArgument)
			-- PushTruthy/FalsyExpressionContext leak to calls
			if lexer:IsString("[", 0) or lexer:IsString("[", 1) then
			end
		end
	]]
end)

test("a local checked in a condition is still narrowed after a call that assigns to its own parameter", function()
	analyze[[
		local function IsString(offset: number | nil)
			offset = 1
			return true
		end

		local comment_escape = _  as false | string

		if comment_escape and IsString() then local x = #comment_escape end
	]]
end)

test("what a function returns is narrowed when the return is a nil or a false that is cast", function()
	analyze[[
		local function a() return nil as nil | string end

		local x = a()

		if not x then return end

		attest.equal(x, _ as string)

		local function b() return false as false | string end

		local y = b()

		if y then attest.equal(y, _ as string) end
	]]
end)
