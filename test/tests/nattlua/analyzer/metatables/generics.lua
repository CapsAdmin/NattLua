-- TODO: looks off, the attests after do return end never run
test("a list class with a generic constructor has methods typed by the element type of each list", function()
	pending[[
		local list = {}
		list.__index = list
		type list.@SelfArgument = {
			[1..inf] = any,
		}

		function list:insert(val)
			table.insert(self, val)
		end

		function list:remove()
			return table.remove(self)
		end

		function list:move(a: number, b: number, c: number)
			return table.move(self, a, b, c)
		end

		function list:concat(sep: nil | string)
			return table.concat(self, sep)
		end

		function list:sort(comp: nil | function=(any, any)>(boolean))
			table.sort(self, comp)
			return self
		end

		function list:pairs()
			return ipairs(self)
		end

		function list:unpack()
			return table.unpack(self)
		end

		function list:uncalled()
			attest.equal(self[1], _ as nil | any)
		end

		function list:foo()
			return _ as self[number]
		end

		function list.new<|T: any|>(count: nil | number)
			local self = setmetatable({}, list)
			type self[number] = T
			type self.@Contract = self
			return self
		end

		do
			local test = list.new<|number|>()
			attest.expect_diagnostic<|"error", "{mismatch}"|>
			test:insert("a")
			do return end
			local val = test[1]
			attest.equal(val, _ as nil | number)
			local val = test:remove()
			attest.equal(val, _ as nil | number)
			local val = test:foo()
			attest.equal(val, _ as nil | number)
		end

		do
			local test = list.new<|string|>()
			list.new<|number|>() -- attempt to confuse
			test:insert("a")
			local val = test[1]
			attest.equal(val, _ as nil | string)
			local val = test:remove()
			attest.equal(val, _ as nil | string)
			local val = test:foo()
			attest.equal(val, _ as nil | string)
		end
	]]
end)

-- TODO: might be a duplicate of "a method can be called on what a generic constructor in a module table gives"
test("a method can be called on what a generic constructor gives", function()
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

		local function new_foo<|T: any|>(): Foo.@SelfArgument
			return setmetatable({value = 42} as Foo.@SelfArgument, Foo)
		end

		local f = new_foo<|string|>()
		local v = f:GetValue()
		attest.equal(v, _ as number)
	]]
end)

test("a method can be called on what a generic constructor called without type arguments gives", function()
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

		local function new_foo<|T: any|>(): Foo.@SelfArgument
			return setmetatable({value = 42} as Foo.@SelfArgument, Foo)
		end

		local f = new_foo()
		local v = f:GetValue()
		attest.equal(v, _ as number)
	]]
end)

test("a method can be called directly on the call of a generic constructor", function()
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

		local function new_foo<|T: any|>(): Foo.@SelfArgument
			return setmetatable({value = 42} as Foo.@SelfArgument, Foo)
		end

		local v = new_foo<|string|>():GetValue()
		attest.equal(v, _ as number)
	]]
end)

test("a method can be called on what a generic constructor makes from a typed local instead of a cast", function()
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

		local function new_foo<|T: any|>(): Foo.@SelfArgument
			local self: Foo.@SelfArgument = {
				value = 42,
			}
			setmetatable(self, Foo)
			return self
		end

		local f = new_foo<|string|>()
		local v = f:GetValue()
		attest.equal(v, _ as number)
	]]
end)

test("a method can be called on what a generic constructor in a module table gives", function()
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

		local M = {}
		local function new_foo<|T: any|>(): Foo.@SelfArgument
			return setmetatable({value = 42} as Foo.@SelfArgument, Foo)
		end
		M.new = new_foo

		local f = M.new<|string|>()
		local v = f:GetValue()
		attest.equal(v, _ as number)
	]]
end)
