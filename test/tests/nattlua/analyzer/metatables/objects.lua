local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

test("a method reads a field of the object before the field of the class with the same name", function()
	local analyzer = analyze[[
        local META = {}
        META.__index = META

        META.Foo = 2
        META.Bar = 0 as number

        function META:Test(v)
            return self.Bar + v, META.Foo + v
        end

        local obj = setmetatable({Bar = 1}, META)
        local a, b = obj:Test(1)
    ]]
	local obj = variables.GetLocalOrGlobalValue(analyzer, LString("obj"))
	local a = variables.GetLocalOrGlobalValue(analyzer, LString("a"))
	local b = variables.GetLocalOrGlobalValue(analyzer, LString("b"))
	equal(2, a:GetData())
	equal(3, b:GetData())
end)

-- TODO: might be a duplicate of "an __add that makes a new object by calling the class adds the literal fields of both objects" in metamethods.lua
test("a class called through the __call of its metatable returns an object with the literal it was given", function()
	local analyzer = analyze[[
        local Vector = {}
        Vector.__index = Vector

        setmetatable(Vector, {
            __call = function(_, a)
                return setmetatable({lol = a}, Vector)
            end
        })

        local v = Vector(123).lol
    ]]
	local v = variables.GetLocalOrGlobalValue(analyzer, LString("v"))
	equal(123, v:GetData())
end)

test("an object from a constructor with typed parameters has fields of those types", function()
	analyze[[
		local META = {}
		META.__index = META


		function META.New(x: number, y: number)
			return setmetatable({x = x, y = y}, META)
		end

		function META:GetX()
			return self.x
		end

		local obj = META.New(1, 2)
		attest.equal(obj:GetX(), _ as number)
	]]
end)

test("an object has the methods of its class when it has no fields of its own", function()
	analyze[[
		local META = {}
		META.__index = META


		function META:Foo()
			return 1
		end

		function META:Bar()
			return 2
		end

		local obj = setmetatable({}, META)
		attest.equal(obj:Foo(), 1)
		attest.equal(obj:Bar(), 2)
	]]
end)

test("the same getter can be called on two objects of a class with a number field", function()
	analyze[[
		local META = {}
		META.__index = META


		function META:GetData()
			return self.data
		end

		function META:SetData(val: number)
			self.data = val
		end

		local a = setmetatable({data = 10 as number}, META)
		local b = setmetatable({data = 20 as number}, META)
		attest.equal(a:GetData(), _ as number)
		attest.equal(b:GetData(), _ as number)
	]]
end)

-- TODO: might be a duplicate of "an object has the methods of its class when it has no fields of its own"
test("a method can be called on an object made from an empty table", function()
	analyze[[
		local META = {}
		META.__index = META


		function META:Hello()
			return "hello"
		end

		local obj = setmetatable({}, META)
		attest.equal(obj:Hello(), "hello")
	]]
end)

test("two objects of one class can have different fields and methods read those of their own object", function()
	analyze[[
		local META = {}
		META.__index = META


		function META:GetA()
			return self.a
		end

		function META:GetB()
			return self.b
		end

		local obj1 = setmetatable({a = 1}, META)
		local obj2 = setmetatable({a = 2, b = 3}, META)
		attest.equal(obj1:GetA(), 1)
		attest.equal(obj2:GetB(), 3)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("an object that may be nil has its methods once it is checked, also when one of them returns a new object", function()
	analyze[[
		local socket = {}

		function socket.create()
			if _  as boolean then return nil, "test" end

			return _  as number
		end

		local M = {}

		do
			local meta = {}
			meta.__index = meta
			type meta.@SelfArgument = {hello = boolean}

			function M.create(family: string)
				local fd, err, num = socket.create()

				if not fd then return fd, err, num end

				return setmetatable({hello = true}, meta)
			end

			function meta:accept()
				if math.random() > 0.5 then
					local client = setmetatable({hello = false}, meta)
					return client
				end
			end

			function meta:read()
				return "foo"
			end
		end

		local client = M.create("info.family")

		if client then
			local other = assert(client:accept())
			local test = client:read()
		end
	]]
end)

test("every object made by a constructor has the metatable, not just the first one", function()
	analyze[[
		local META = {}
		META.__index = META

		function META:Lex()
			return 1
		end

		local function New(code: string)
			return setmetatable({Code = code}, META)
		end

		local a = New("x")
		local b = New("y")
		local c = New("z")
		attest.equal(a:Lex(), 1)
		attest.equal(b:Lex(), 1)
		attest.equal(c:Lex(), 1)
	]]
end)

test("a method that may have been replaced on the instance is the one of the class when it was not", function()
	analyze[[
		local META = {}
		META.__index = META

		function META:Foo(): 1
			return 1
		end

		local obj = setmetatable({}, META)

		if _ as boolean then obj.Foo = function(self: any): 2
			return 2
		end end

		attest.equal(obj:Foo(), _ as 1 | 2)
		obj.Foo = nil
		attest.equal(obj:Foo(), 1)
		attest.equal(rawget(obj, "Foo"), nil)
	]]
end)

test("getmetatable gives the metatable, nil for a table without one and any for any", function()
	analyze[[
		local meta = {}
		local function f(t: any) attest.equal(getmetatable(t), _ as any) end
		attest.equal(getmetatable({}), nil)
		attest.equal(getmetatable(setmetatable({}, meta)), meta)
	]]
end)

test("a method can be called on what a constructor that returns the self argument of the class gives", function()
	analyze[[
		local Foo = {}
		Foo.__index = Foo
		type Foo.@Name = "Foo"
		type Foo.@SelfArgument = {
			["value"] = number,
			@MetaTable = Foo,
		}

		function Foo:GetValue(): number
			return self.value
		end

		local function new_foo(): Foo.@SelfArgument
			return setmetatable({value = 42} as Foo.@SelfArgument, Foo)
		end

		local f = new_foo()
		local v = f:GetValue()
		attest.equal(v, _ as number)
	]]
end)

test("a method can be called directly on the call of a constructor", function()
	analyze[[
		local Foo = {}
		Foo.__index = Foo
		type Foo.@Name = "Foo"
		type Foo.@SelfArgument = {
			["value"] = number,
			@MetaTable = Foo,
		}

		function Foo:GetValue(): number
			return self.value
		end

		local function new_foo(): Foo.@SelfArgument
			return setmetatable({value = 42} as Foo.@SelfArgument, Foo)
		end

		local v = new_foo():GetValue()
		attest.equal(v, _ as number)
	]]
end)
