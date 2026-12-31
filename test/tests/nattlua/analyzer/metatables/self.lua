local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

test("self has the fields of @SelfArgument and of the class, and can be passed where @SelfArgument is wanted", function()
	analyze[[
		local META = {}
		META.__index = META

		-- this is just a shorthand for the self argument
		type META.@SelfArgument = {
			foo = {[number] = string},
			i = number,
			@MetaTable = META,
		}

		local function test2(x: META)

		end

		local function test(x: META.@SelfArgument & {extra = boolean | nil})
			attest.equal(x.asdf, true) -- x.asdf will __index to META
			x.extra = true
			test2(x as META) -- x.extra should not be a valid field in test2
		end

		META.asdf = true

		-- self argument is applied here
		function META:Lol()
			attest.equal(self.asdf, true)
			attest.equal(self.i, _ as number)
			test(self)
		end

		-- the above is the same as this because of META.@SelfArgument
		function META.Lol(self: META.@SelfArgument)
			attest.equal(self.asdf, true)
			attest.equal(self.i, _ as number)
		end
	]]
end)

test("self without @SelfArgument has the literal field of the object the method is called on", function()
	analyze[[
		local meta = {}
		meta.__index = meta

		function meta:Test()
			return self.foo
		end

		local obj = setmetatable({
			foo = 1
		}, meta)

		attest.equal(obj:Test(), 1)
	]]
end)

test("a method that adds to a field of an object from a constructor returns the new literal", function()
	analyze([[
		local meta = {}
		meta.__index = meta

		function meta:foo()
			self.data = self.data + 1
			return self.data
		end

		local function foo()
			return setmetatable({data = 0}, meta)
		end

		local obj = foo()
		attest.equal(obj.data, 0)
		attest.equal(meta.data, nil)
		attest.equal(obj:foo(), 1)
	]])
end)

test("a method that nothing calls returns the field type of @SelfArgument and not the literals of constructors", function()
	analyze[[
		local meta = {}
		meta.__index = meta

		type meta.@SelfArgument = {
			foo = number,
			@MetaTable = meta,
		}

		local function ctor1()
			return setmetatable({foo = 1}, meta)
		end

		local function ctor2()
			return setmetatable({foo = 2}, meta)
		end

		§analysis.AnalyzeUnreachableCode(analyzer)

		function meta:Foo()
			return self.foo
		end

		§analysis.AnalyzeUnreachableCode(analyzer)

		local type ret = return_type<|meta.Foo|>[1]
		attest.equal<|ret, number|>
	]]
end)

test("a method that calls another method on self returns a literal only when the field of the object is one", function()
	analyze[[
		local META = {}
		META.__index = META

		type META.@SelfArgument = {
			Foo = number,
			@MetaTable = META,
		}

		function META:GetBar()
			return 1337
		end

		function META:GetFoo()
			return self.Foo + self:GetBar()
		end

		local s = setmetatable({Foo = 1337 as number}, META)
		attest.equal(s:GetFoo(), _ as number)

		local s = setmetatable({Foo = 1337}, META)
		attest.equal(s:GetFoo(), _ as 2674)
	]]
end)

test("a field of self is what was written in each branch, and either of them after the if", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {parent = number | nil, @MetaTable = META}
		function META:SetParent(parent : number | nil)
			if parent then
				self.parent = parent
				attest.equal(self.parent, _ as number)
			else
				self.parent = nil
				attest.equal(self.parent, _ as nil)
			end

		attest.equal(self.parent, _ as nil | number)
		end
	]]
end)

test("writing a value of the wrong type in a table field of a self with a contract is an error", function()
	analyze(
		[[
	    local META = {}
	    META.__index = META

	    type META.@SelfArgument = {
	        foo = {[number] = string},
	        i = number,
	        @MetaTable = META,
	        @Contract = self, -- makes the .foo type immutable
	    }

	    function META:Lol()
	        self.foo[self.i] = {"bad type"}
	    end
	]],
		"bad type{any}{mismatch} string"
	)
end)

test("a parameter typed with a field of self has the type of that field in @SelfArgument", function()
	analyze[[
		local meta = {}
		meta.__index = meta
		type meta.@SelfArgument = {
			type = number,
		}

		function meta:lol(foo: self.type)
			return foo + 1
		end

		local s = setmetatable({type = 1}, meta)
		attest.equal(s:lol(1), _  as number)
	]]
end)

-- TODO: might be a duplicate of "self without @SelfArgument has the literal field of the object the method is called on"
test("self is inferred from the table that setmetatable receives", function()
	analyze[[
		local META = {}
		META.__index = META

		function META:GetFoo()
			return self.foo
		end

		local obj = setmetatable({foo = 1}, META)
		attest.equal(obj:GetFoo(), 1)
	]]
end)

test("two getters each return their own literal field of the object", function()
	analyze[[
		local META = {}
		META.__index = META

		function META:GetX()
			return self.x
		end

		function META:GetY()
			return self.y
		end

		local obj = setmetatable({x = 1, y = 2}, META)
		attest.equal(obj:GetX(), 1)
		attest.equal(obj:GetY(), 2)
	]]
end)

test("a number field is still any number after a setter with a typed parameter wrote a literal to it", function()
	analyze[[
		local META = {}
		META.__index = META

		function META:SetFoo(val: number)
			self.foo = val
		end

		function META:GetFoo()
			return self.foo
		end

		local obj = setmetatable({foo = 0 as number}, META)
		obj:SetFoo(42)
		attest.equal(obj:GetFoo(), _ as number)
	]]
end)

test("a method can write its typed parameter to a field of self and return self", function()
	analyze[[
		local META = {}
		META.__index = META

		function META:SetX(x: number)
			self.x = x
			return self
		end

		function META:GetX()
			return self.x
		end

		local obj = setmetatable({x = 0 as number, y = 0 as number}, META)
		obj:SetX(5)
		attest.equal(obj:GetX(), _ as number)
	]]
end)

test("a method without typed parameters sees the literal field of its object and not the type in @SelfArgument", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {foo = number, @MetaTable = META}

		function META:GetFoo()
			return self.foo
		end

		local obj = setmetatable({foo = 42}, META)
		attest.equal(obj:GetFoo(), 42)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a method can call optional callbacks in @SelfArgument and methods that are defined after it", function()
	analyze[[
		local meta = {}
		meta.__index = meta
		type meta.@SelfArgument = {
			on_close = nil | function=(self)>(),
			on_receive = nil | function=(self, string, number, number)>(),
			@Name = "TSocket",
			@MetaTable = meta,
		}

		local function create()
			return setmetatable({}, meta)
		end

		function meta:close()
			if self.on_close then self:on_close() end
		end

		function meta:receive_from(size: number)
			return self:receive(size)
		end

		function meta:receive(size: number)
			if self.on_receive then return self:on_receive("hello", 1, size) end

			if math.random() > 0.5 then self:close() end
		end
	]]
end)

test("self has no mutations yet when a method first writes to a field made by GetSet", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.Type = string
		type META.@SelfArgument = {}
		local type BaseType = META.@SelfArgument

		function META.GetSet(tbl: ref any, name: ref string, default: ref any)
			tbl[name] = default as NonLiteral<|default|>
			type tbl.@SelfArgument[name] = tbl[name]
			tbl["Set" .. name] = function(self: tbl.@SelfArgument, val: typeof tbl[name] )
				self[name] = val
				return self
			end
			tbl["Get" .. name] = function(self: tbl.@SelfArgument): typeof tbl[name]
				return self[name]
			end
		end

		do
			META:GetSet("UniqueID", false as false | number)
			local ref = 0

			function META:MakeUnique(b: boolean)
				if b then
					§assert(not env.runtime.self.mutator:HasMutations())
					self.UniqueID = ref
					ref = ref + 1
				else
					self.UniqueID = false
				end

				return self
			end

			function META:DisableUniqueness()
				self.UniqueID = false
			end
		end
	]]
end)

test("methods can be called on self before they are defined and when nothing called the method", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {value = number}

		function META:A()
			return self:B() + 1
		end

		function META:B()
			return self.value
		end

		function META:C()
			local value = self:B()
			attest.equal(value, _ as number)
			return self:A()
		end
	]]
end)

test("self can be one of several tables that each have the methods, and is narrowed by a field", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {@MetaTable = META, value = false | string, lexer = number} | {@MetaTable = META, value = string, lexer = nil}

		function META:A(): string
			return "a"
		end

		function META:B()
			attest.equal(self:A(), _ as string)
		end

		function META:GetValue(): string
			if self.value then return self.value end

			attest.equal(self.lexer, _ as number)
			return "read"
		end
	]]
end)

-- the body of a typed method is analyzed once for all of its calls, so it does not see more of what it is called on than
-- what self is declared as, also when that is not held in a variable or is one of several tables
test("the body of a typed method does not see more of what it is called on than what self is declared as", function()
	local class = [[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {Type = string, fd = nil | number}

		function META:Count(): number
			attest.equal(self.Type, _ as string)
			if self.Type == "many" then return 1 end
			return 2
		end

		local type A = {Type = "one", fd = nil | number}
		local type B = {Type = "two", fd = nil | number}
		setmetatable<|A, META|>
		setmetatable<|B, META|>
	]]
	analyze(class .. [[
		local function f(x: {node = A}): nil
			attest.equal(x.node:Count(), _ as number)
			attest.equal(x.node.Type, "one")
		end
	]])
	analyze(class .. [[
		local function f(x: A | B): nil
			attest.equal(x:Count(), _ as number)
			attest.equal(x.Type, _ as "one" | "two")
		end
	]])
	-- a method that is not called still knows what it has checked of self after it calls something else
	analyze(class .. [[
		local function other(x: nil | string)
			return nil as nil | {foo = number}, "x"
		end

		function META:Bind(x: nil | string)
			if not self.fd then return nil end
			if x == "*" then x = nil end
			local a, b = other(x)
			attest.equal(self.fd, _ as number)
		end
	]])
end)

test("the self argument in the signature of a method can be a table", function()
	local analyzer = analyze([[
        local meta = {}
        function meta:Foo(b)

        end
        local a = meta.Foo
    ]])
	local self = variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetInputSignature():GetWithNumber(1):GetType("table")
	equal("table", self.Type)
end)

test("self in a method that is copied to another table is the table it is called on", function()
	analyze[[
		local A = {kind = "a"}
		function A:Foo()
			return self.kind
		end

		local B = {kind = "b"}
		function B:Bar()
			return self.kind
		end

		local C = {kind = "c"}
		C.Foo = A.Foo
		C.Bar = B.Bar

		attest.equal(C:Foo(), "c")
		attest.equal(C:Bar(), "c")

		attest.equal(A:Foo(), "a")
		attest.equal(B:Bar(), "b")
	]]
end)

test("self is the table that a method is called on, and the method can assign to a local outside of it", function()
	analyze[[
		local a = {}
		a.foo = {}

		local c = 0

		function a:bar()
			attest.equal(self, a)
			c = 1
		end

		a:bar()

		attest.equal(c, 1)
	]]
end)

test("a method can add its argument to a field of self that was given in the constructor", function()
	analyze[[
		local foo = {lol = 30}
		function foo:bar(a)
			return a+self.lol
		end

		attest.equal(foo:bar(20), 50)
	]]
end)
