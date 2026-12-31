test("a method called on a union of classes is called with the method of each class", function()
	analyze[[
		local function make_base()
			local META = {}
			META.__index = META
			type META.@SelfArgument = {Type = string}

			function META:GetLuaType(): string
				return self.Type
			end

			return META
		end

		local A = make_base()
		type A.@SelfArgument.Type = "a"
		type A.@SelfArgument.a_field = number

		function A:OnlyA(): number
			return self.a_field
		end

		local B = make_base()
		type B.@SelfArgument.Type = "b"

		local function f(x: A.@SelfArgument | B.@SelfArgument)
			attest.equal(x:GetLuaType(), _ as string)

			if x.Type == "a" then attest.equal(x:OnlyA(), _ as number) end
		end

		f(setmetatable({Type = "a", a_field = 1}, A))
	]]
end)

test("what a method of a union of classes returns is all of what it returns", function()
	analyze[[
		local A = {}
		A.__index = A
		type A.@SelfArgument = {Type = "a"}
		function A:Get(): (number, nil) | (false, string) return 1, nil end
		local B = {}
		B.__index = B
		type B.@SelfArgument = {Type = "b"}
		function B:Get(): (number, nil) | (false, string) return false, "no" end
		local function need(s: string) end
		local function f(x: A.@SelfArgument | B.@SelfArgument)
			local val, err = x:Get()
			if not val then need(err) end
		end
		f(setmetatable({Type = "a"}, A))
	]]
end)

test("the arguments of a method called on a union are analyzed once, not once for each member", function()
	analyze[[
		local A = {}
		A.__index = A
		function A:Get(x: number): number return x end
		local B = {}
		B.__index = B
		function B:Get(x: number): number return x end

		local count = 0
		local obj = math.random() > 0.5 and setmetatable({a = 1}, A) or setmetatable({b = 1}, B)
		obj:Get((function()
			count = count + 1
			return 1
		end)())
		attest.equal(count, 1)
	]]
end)

test("a method of one class whose self is typed by it is called once for a union of its objects", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {Type = string}
		local count = 0

		function META:GetType()
			count = count + 1
			attest.equal<|self, META.@SelfArgument|>
			return self.Type
		end

		local obj = math.random() > 0.5 and setmetatable({Type = "a"}, META) or setmetatable({Type = "b"}, META)
		attest.equal(obj:GetType(), _ as "a" | "b")
		attest.equal(count, 1)
	]]
end)
