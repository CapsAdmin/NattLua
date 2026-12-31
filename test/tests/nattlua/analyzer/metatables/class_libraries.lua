test("a GetSet helper that adds a field to @SelfArgument gives a getter and a field of the widened default", function()
	analyze[[
		local function GetSet(tbl: ref any, name: ref string, default: ref any)
			tbl[name] = default as NonLiteral<|default|>
			type tbl.@SelfArgument[name] = tbl[name]

			tbl["Set" .. name] = function(self: tbl.@SelfArgument, val: typeof tbl[name])
				self[name] = val
			end

			tbl["Get" .. name] = function(self: tbl.@SelfArgument): typeof tbl[name]
				return self[name]
			end
		end

		local META = {}
		META.__index = META
		type META.@SelfArgument = {@MetaTable = META,@Contract = self,}

		GetSet(META, "Foo", true)

		local self = setmetatable({} , META)
		self:SetFoo(true)
		local b = self:GetFoo()
		attest.equal<|b, boolean|>
		attest.equal<|self.Foo, boolean|>
	]]
end)

test("classes from a class function that copies its base inherit and override methods and know what they are", function()
	analyze[[
		local function class(base: ref any, init: ref any)
			local c = {}    -- a new class instance
			if not init and type(base) == 'function' then
			   init = base
			   base = nil
			elseif type(base) == 'table' then
			 -- our new class is a shallow copy of the base class!
			   for i,v in pairs(base) do
				  c[i] = v
			   end
			   c._base = base
			end
			-- the class will be the metatable for all its objects,
			-- and they will look up their methods in it.
			c.__index = c

			-- expose a constructor which can be called by <classname>(<args>)
			local mt = {}
			mt.__call = function(class_tbl, ...)
				local obj = {}
				setmetatable(obj,c)
				if init then
					init(obj,...)
				else
				-- make sure that any stuff from the base class is initialized!
				if base and base.init then
				base.init(obj, ...)
				end
				end
				return obj
			end
			c.init = init
			c.is_a = function(self: ref any, klass: ref any)
			   local m = getmetatable(self)
			   while m do
				  if m == klass then return true end
				  m = m._base
			   end
			   return false
			end
			setmetatable(c, mt)
			return c
		 end


		local Animal = class(function(a: ref any,name: ref any)
			a.name = name
		end)

		function Animal:__tostring(): ref string -- we have to say that it's a literal string, otherwise the test won't work
			return self.name..': '..self:speak()
		end

		local Dog = class(Animal)

		function Dog:speak()
			return 'bark'
		end

		local Cat = class(Animal, function(c: ref any,name: ref any,breed: ref any)
			Animal.init(c,name)  -- must init base!
			c.breed = breed
		end)

		function Cat:speak()
			return 'meow'
		end

		local Lion = class(Cat)

		function Lion:speak()
			return 'roar'
		end

		local fido = Dog('Fido')
		local felix = Cat('Felix','Tabby')
		local leo = Lion('Leo','African')

		attest.equal(leo:is_a(Animal), true)
		attest.equal(leo:is_a(Cat), true)
		attest.equal(leo:is_a(Dog), false)
		attest.equal(leo:__tostring(), "Leo: roar")
		attest.equal(leo:speak(), "roar")
	]]
end)

test("an object of a class.CreateTemplate class has the fields from GetSet, @SelfArgument and initializers", function()
	pending[[
		local class = require("nattlua.other.class")
		local META = class.CreateTemplate("Animal")
		type META.@SelfArgument = {
			Foo = true,
			callback = nil | function=(self: self)>(number),
		}
		META:GetSet("Name", "Unknown")

		function META:Test()
			self.test = self.test + 1
			return self.test
		end

		META:AddInitializer(function(init)
			init.test = 1337 as number
		end)

		function META:Call()
			if self.callback then return self:callback() end

			return _ as number
		end

		local cb = function(self: META.@SelfArgument)
			attest.equal(self.Name, _ as string)
			return 1
		end
		local obj = META.NewObject({Name = "Dog", Foo = true, callback = cb})
		attest.equal(obj.Name, _ as string)
		attest.equal(obj.test, _ as number)
		attest.equal(obj.Foo, true)
		attest.equal(obj:Test(), _ as number)
		attest.equal(obj:Call(), _ as number)
	]]
end)

test("setters and getters written by hand under string keys work on number and string fields", function()
	analyze[[
		local META = {}
		META.__index = META


		META.Foo = 0
		META["SetFoo"] = function(self, val: number)
			self.Foo = val
			return self
		end
		META["GetFoo"] = function(self): number
			return self.Foo
		end

		META.Bar = ""
		META["SetBar"] = function(self, val: string)
			self.Bar = val
			return self
		end
		META["GetBar"] = function(self): string
			return self.Bar
		end

		local obj = setmetatable({Foo = 0 as number, Bar = "" as string}, META)
		obj:SetFoo(42)
		attest.equal(obj:GetFoo(), _ as number)
		obj:SetBar("hello")
		attest.equal(obj:GetBar(), _ as string)
	]]
end)

test("a GetSet function outside of the class adds typed setters and getters to it", function()
	analyze[[
		local function GetSet(META: ref any, name: ref string, default: ref any)
			META[name] = default
			META["Set" .. name] = function(self, val: NonLiteral<|default|>)
				self[name] = val
				return self
			end
			META["Get" .. name] = function(self): NonLiteral<|default|>
				return self[name]
			end
		end

		local META = {}
		META.__index = META


		GetSet(META, "Health", 0 as number)
		GetSet(META, "Name", "" as string)

		local obj = setmetatable({Health = 0 as number, Name = "" as string}, META)
		obj:SetHealth(100)
		attest.equal(obj:GetHealth(), _ as number)
		obj:SetName("Bob")
		attest.equal(obj:GetName(), _ as string)
	]]
end)

-- TODO: might be a duplicate of "a vector class from a template factory with GetSet, initializers and NewObject has typed getters and methods"
test("a template factory with GetSet and NewObject makes a class with typed setters and getters", function()
	analyze[[
		local function CreateTemplate()
			local META = {}
			META.__index = META


			function META.GetSet(META: ref META, name: ref string, default: ref any)
				META[name] = default
				META["Set" .. name] = function(self, val: NonLiteral<|default|>)
					self[name] = val
					return self
				end
				META["Get" .. name] = function(self): NonLiteral<|default|>
					return self[name]
				end
			end

			function META.NewObject(init)
				return setmetatable(init, META)
			end

			return META
		end

		local META = CreateTemplate()
		META:GetSet("X", 0 as number)
		META:GetSet("Y", 0 as number)

		function META:Length()
			return (self.X * self.X + self.Y * self.Y) ^ 0.5
		end

		local v = META.NewObject({X = 3 as number, Y = 4 as number})
		attest.equal(v:GetX(), _ as number)
		attest.equal(v:GetY(), _ as number)
		v:SetX(10)
		attest.equal(v:GetX(), _ as number)
	]]
end)

test("a vector class from a template factory with GetSet, initializers and NewObject has typed getters and methods", function()
	analyze[[
		local class = {}

		function class.CreateTemplate(type_name: ref string)
			local META = {}
			META.Type = type_name
			META.__index = META


			function META.GetSet(META: ref META, name: ref string, default: ref any)
				META[name] = default
				META["Set" .. name] = function(self, val: NonLiteral<|default|>)
					self[name] = val
					return self
				end
				META["Get" .. name] = function(self): NonLiteral<|default|>
					return self[name]
				end
			end

			local on_initialize = {}

			function META.NewObject(init)
				for _, func in ipairs(on_initialize) do
					func(init)
				end
				return setmetatable(init, META)
			end

			function META.AddInitializer(_, func)
				table.insert(on_initialize, func)
			end

			return META
		end

		-- Create a Vector type using the class pattern
		local Vector = class.CreateTemplate("vector")
		Vector:GetSet("X", 0 as number)
		Vector:GetSet("Y", 0 as number)
		Vector:GetSet("Z", 0 as number)

		function Vector.New(x: number, y: number, z: number)
			return Vector.NewObject({
				Type = Vector.Type,
				X = x,
				Y = y,
				Z = z,
			})
		end

		function Vector:Length()
			return (self.X * self.X + self.Y * self.Y + self.Z * self.Z) ^ 0.5
		end

		function Vector:Scale(factor: number)
			self.X = self.X * factor
			self.Y = self.Y * factor
			self.Z = self.Z * factor
			return self
		end

		local v = Vector.New(1, 2, 3)
		attest.equal(v:GetX(), _ as number)
		attest.equal(v:GetY(), _ as number)
		attest.equal(v:GetZ(), _ as number)
		attest.equal(v:Length(), _ as number)
		v:SetX(10)
		attest.equal(v:GetX(), _ as number)
	]]
end)

test("two classes from the same template factory can have a field of the same name with different types", function()
	analyze[[
		local class = {}

		function class.CreateTemplate(type_name: ref string)
			local META = {}
			META.Type = type_name
			META.__index = META


			function META.GetSet(META: ref META, name: ref string, default: ref any)
				META[name] = default
				META["Set" .. name] = function(self, val: NonLiteral<|default|>)
					self[name] = val
					return self
				end
				META["Get" .. name] = function(self): NonLiteral<|default|>
					return self[name]
				end
			end

			function META.NewObject(init)
				return setmetatable(init, META)
			end

			return META
		end

		-- Two independent types from the same factory
		local TNumber = class.CreateTemplate("number")
		TNumber:GetSet("Data", 0 as number)

		function TNumber.New(data: number)
			return TNumber.NewObject({Type = TNumber.Type, Data = data})
		end

		function TNumber:IsZero()
			return self.Data == 0
		end

		local TString = class.CreateTemplate("string")
		TString:GetSet("Data", "" as string)

		function TString.New(data: string)
			return TString.NewObject({Type = TString.Type, Data = data})
		end

		function TString:IsEmpty()
			return self.Data == ""
		end

		local n = TNumber.New(42)
		attest.equal(n:GetData(), _ as number)

		local s = TString.New("hello")
		attest.equal(s:GetData(), _ as string)
	]]
end)

-- TODO: might be a duplicate of "setters and getters written by hand under string keys work on number and string fields"
test("a getter written by hand with an Is prefix returns the boolean its setter writes", function()
	analyze[[
		local META = {}
		META.__index = META


		-- IsSet pattern: getter is "Is" prefix instead of "Get"
		META.Active = false
		META["SetActive"] = function(self, val: boolean)
			self.Active = val
			return self
		end
		META["IsActive"] = function(self): boolean
			return self.Active
		end

		META.Name = ""
		META["SetName"] = function(self, val: string)
			self.Name = val
			return self
		end
		META["GetName"] = function(self): string
			return self.Name
		end

		local obj = setmetatable({Active = false as boolean, Name = "" as string}, META)
		obj:SetActive(true)
		attest.equal(obj:IsActive(), _ as boolean)
		obj:SetName("test")
		attest.equal(obj:GetName(), _ as string)
	]]
end)

test("setters that return self can be chained", function()
	analyze[[
		local META = {}
		META.__index = META


		META.X = 0 as number
		META["SetX"] = function(self: META, val: number)
			self.X = val
			return self
		end
		META["GetX"] = function(self: META): number
			return self.X
		end

		META.Y = 0 as number
		META["SetY"] = function(self: META, val: number)
			self.Y = val
			return self
		end
		META["GetY"] = function(self: META): number
			return self.Y
		end

		local obj = setmetatable({X = 0 as number, Y = 0 as number}, META)
		local result = obj:SetX(10):SetY(20)
		attest.equal(result:GetX(), _ as number)
		attest.equal(result:GetY(), _ as number)
	]]
end)

test("a class from a template factory can fall back to another one and use its getters", function()
	analyze[[
		local class = {}

		function class.CreateTemplate(type_name: ref string)
			local META = {}
			META.Type = type_name
			META.__index = META


			function META.GetSet(META: ref META, name: ref string, default: ref any)
				META[name] = default
				META["Set" .. name] = function(self, val: NonLiteral<|default|>)
					self[name] = val
					return self
				end
				META["Get" .. name] = function(self): NonLiteral<|default|>
					return self[name]
				end
			end

			function META.NewObject(init)
				return setmetatable(init, META)
			end

			return META
		end

		-- Base entity type
		local Entity = class.CreateTemplate("entity")
		Entity:GetSet("Pos", 0 as number)
		Entity:GetSet("Id", "" as string)

		function Entity.New(pos: number, id: string)
			return Entity.NewObject({Type = Entity.Type, Pos = pos, Id = id})
		end

		-- Player extends Entity
		local Player = class.CreateTemplate("player")
		Player:GetSet("Name", "" as string)
		Player:GetSet("Health", 0 as number)
		setmetatable(Player, {__index = Entity})

		function Player.New(pos: number, id: string, name: string, health: number)
			return Player.NewObject({Type = Player.Type, Pos = pos, Id = id, Name = name, Health = health})
		end

		function Player:IsAlive()
			return self.Health > 0
		end

		local p = Player.New(100, "p1", "Hero", 100)
		attest.equal(p:GetName(), _ as string)
		attest.equal(p:GetHealth(), _ as number)
		-- Should also access Entity methods via __index chain
		attest.equal(p:GetPos(), _ as number)
		attest.equal(p:GetId(), _ as string)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a GetSet method called on the class can add a field to the @SelfArgument of self", function()
	analyze[==[
		local class = {}
		function class.CreateTemplate(name)
			local META = {}
			META.Type = name
			META.__index = META
			--[[#type META.@SelfArgument = {}]]
			function META:GetSet(name, default)
				self[name] = default
				--[[#type self.@SelfArgument[name] = default ]]
			end
			return META
		end
		local T = class.CreateTemplate("test")
		T:GetSet("Value", nil)
	]==]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a GetSet function can add a field to @SelfArgument that is nil or the class itself", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {}

		function META.GetSet(name: ref string, default: ref any)
			META[name] = default
			type META.@SelfArgument[name] = META[name]
		end

		META.GetSet("Name", nil as nil | META.@SelfArgument)
		META.GetSet("Literal", false)

		function META:SetName(name: META.@SelfArgument)
			self.Name = name
		end
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a GetSet function can take the type of the field as a type argument", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {}

		function META.GetSet<|allowed: any|>(name: ref string, default: ref any)
			META[name] = default as allowed
			type META.@SelfArgument[name] = allowed
		end

		META.GetSet<|nil | META.@SelfArgument|>("Name", nil)
		META.GetSet<|boolean|>("Literal", false)

		function META:SetName(name: META.@SelfArgument)
			self.Name = name
		end
	]]
end)

-- TODO: looks off, Test is both a number field in @SelfArgument and a method
test("classes made from copies of a base class can each add their own fields to @SelfArgument", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {
			Foo = boolean,
			Bar = boolean,
			@MetaTable = self,
			@Contract = self,
		}

		local function get_base()
			local m = copy<|META|>
			m.@MetaTable = m
			m.@Contract = m
			return m
		end

		do
			local META = get_base()
			type META.@SelfArgument.Test = number
			type META.@SelfArgument.tbl = nil | List<|number|>

			local function New()
				return setmetatable({Foo = true, Bar = false, Test = 1}, META)
			end

			function META:Test()
				self.tbl = self.tbl or {}
				--attest.equal(self.tbl, _ as {} | List<|number|>)
			end

			function META:Test2()
				if self.tbl then return self.tbl end
				-- this shouldn't cause self.tbl to become nil, although it technically is below the return statement
				-- the contract should allow .tbl to be assigned to List<|number|> or nil
				self.tbl = {}
			end


			local obj = New()
			attest.equal<|obj, {
				Foo = true,
				Bar = false,
				Test = 1,
				tbl = nil, -- TODO?
			}|>
		end

		do
			local META = get_base()
			type META.@SelfArgument.Baz = number

			local function New()
				return setmetatable({Foo = true, Bar = false, Baz = 1}, META)
			end

			local obj = New()
			attest.equal<|obj, {
				Foo = true,
				Bar = false,
				Baz = 1,
			}|>
		end
	]]
end)

test("objects of classes made with CreateTemplate and GetSet are told apart by their Type", function()
	pending[==[
		local class = require("nattlua.other.class")

		-- 1. Create templates
		local A_META = class.CreateTemplate("A")
		local B_META = class.CreateTemplate("B")
		local C_META = class.CreateTemplate("C")

		-- 2. Define the union of all our 'type' objects
		--[[# type TAnyObject = A_META.@SelfArgument | B_META.@SelfArgument | C_META.@SelfArgument ]]

		-- 3. Define unique fields
		A_META:GetSet("Value", 0)
		B_META:GetSet("Flag", false)
		C_META:GetSet("Children", {}--[[# as List<|TAnyObject|>]])

		-- 4. Verification function with narrowing
		local function dispatch(obj--[[#: TAnyObject]])
			if obj.Type == "A" then
				-- This should narrow to A_META.@SelfArgument
				attest.equal(obj.Value, _ as number)
			elseif obj.Type == "B" then
				-- This should narrow to B_META.@SelfArgument
				attest.equal(obj.Flag, _ as boolean)
			elseif obj.Type == "C" then
				-- This should narrow to C_META.@SelfArgument
				attest.equal(obj.Children, _ as List<|TAnyObject|>)
			end
		end

		-- 5. Test instances
		local a = A_META.NewObject({Value = 1337})
		local b = B_META.NewObject({Flag = true})
		local c = C_META.NewObject({Children = {a, b}})

		dispatch(a)
		dispatch(b)
		dispatch(c)
	]==]
end)

test("a class that a function gives has a self argument of its own, also when a method of it was analyzed before", function()
	analyze[[
		local function base()
			local META = {}
			META.__index = META
			type META.@SelfArgument = {foo = number, @MetaTable = META}

			function META:Foo()
				return self.foo
			end

			return META
		end

		local META = base()
		type META.@SelfArgument.bar = nil | string

		function META:Bar()
			self.bar = "x"
			return self.foo
		end

		local OTHER = base()
		attest.equal<|OTHER.@SelfArgument.foo, number|>
		attest.equal<|META.@SelfArgument.bar, nil | string|>
	]]
end)
