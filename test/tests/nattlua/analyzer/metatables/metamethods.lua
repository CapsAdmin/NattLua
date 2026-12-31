local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

test("calling an object calls __call with the arguments after self", function()
	local analyzer = analyze[[
        local META = {}
        META.__index = META

        function META:__call(a,b,c)
            return a+b+c
        end

        local obj = setmetatable({}, META)

        local lol = obj(100,2,3)
    ]]
	local obj = variables.GetLocalOrGlobalValue(analyzer, LString("obj"))
	equal(105, variables.GetLocalOrGlobalValue(analyzer, LString("lol")):GetData())
end)

test("calling what setmetatable returns right away does not mess with the scopes of __call", function()
	local analyzer = analyze[[
        local META = {}
        META.__index = META

        function META:__call(a,b,c)
            return a+b+c
        end

        local a = setmetatable({}, META)(100,2,3)
    ]]
	local a = variables.GetLocalOrGlobalValue(analyzer, LString("a"))
	equal(105, a:GetData())
end)

test("an __add that makes a new object by calling the class adds the literal fields of both objects", function()
	local analyzer = analyze[[
        local Vector = {}
        Vector.__index = Vector

        function Vector.__add(a, b)
            return Vector(a.x + b.x, a.y + b.y, a.z + b.z)
        end

        setmetatable(Vector, {
            __call = function(_, x,y,z)
                return setmetatable({x=x,y=y,z=z}, Vector)
            end
        })

        local v = Vector(1,2,3) + Vector(100,100,100)
        local x, y, z = v.x, v.y, v.z
    ]]
	local x = assert(variables.GetLocalOrGlobalValue(analyzer, LString("x")))
	local y = assert(variables.GetLocalOrGlobalValue(analyzer, LString("y")))
	local z = assert(variables.GetLocalOrGlobalValue(analyzer, LString("z")))
	equal(101, x:GetData())
	equal(102, y:GetData())
	equal(103, z:GetData())
end)

test("adding two objects of a class with declared number fields gives an object with number fields", function()
	analyze[[
		local Vector = {}
		Vector.__index = Vector

		type Vector.x = number
		type Vector.y = number
		type Vector.z = number

		function Vector.__add(a: Vector, b: Vector)
			return Vector(a.x + b.x, a.y + b.y, a.z + b.z)
		end

		setmetatable(Vector, {
			__call = function(_, x: ref number, y: ref number, z: ref number)
				return setmetatable({x=x,y=y,z=z}, Vector)
			end
		})

		local newvector = Vector(1,2,3) + Vector(100,100,100)
		attest.equal(newvector, _ as {x = number, y = number, z = number})
	]]
end)

test("adding a number to an object whose __add wants two objects is an error", function()
	analyze(
		[[
	    local Vector = {}
	    Vector.__index = Vector

	    type Vector.x = number
	    type Vector.y = number
	    type Vector.z = number

	    function Vector.__add(a: Vector, b: Vector)
	        return Vector(a.x + b.x, a.y + b.y, a.z + b.z)
	    end

	    setmetatable(Vector, {
	        __call = function(_, x: number, y: number, z: number)
	            return setmetatable({x=x,y=y,z=z}, Vector)
	        end
	    })

	    local new_vector = Vector(1,2,3) + 4

	    attest.equal(new_vector, _ as {x = number, y = number, z = number})
	]],
		"4{any}{mismatch}"
	)
end)

test("a type that is its own metatable can be added to and subtracted from with its __add and __sub", function()
	analyze[[
		local type code_ptr = {
			@Name = "codeptr",
			@MetaTable = self,
			[number] = number,
			__add = function=(self | number, number | self)>(self),
			__sub = function=(self | number, number | self)>(self)
		}

		local x: code_ptr
		local y = x + 50 - 1

		attest.equal(y, _ as code_ptr)
	]]
end)

test("a type can be called when its metatable has an analyzer function as __call", function()
	analyze[[
		local type tbl = {}
		type tbl.@Name = "blackbox"
		setmetatable<|tbl, {__call = analyzer function(self: typeof tbl, tbl: {foo = nil | number}) return tbl:Get(types.LString("foo")) end}|>

		local lol = tbl({foo = 1337})

		attest.equal(lol, 1337)
	]]
end)

test("a type that is set as its own metatable can be called with its own __call", function()
	analyze[[
		local type tbl = {}
		type tbl.__call = analyzer function(self: typeof tbl, tbl: {foo = nil | number}) return tbl:Get(types.LString("foo")) end
		setmetatable<|tbl, tbl|>

		local lol = tbl({foo = 1337})
		attest.equal(lol, 1337)
	]]
end)

test("an __add type function that raises a type error makes adding to the object an error", function()
	analyze(
		[[

	    local type meta = {}
	    type meta.@SelfArgument = {
	        pointer = boolean,
	        ffi_name = string,
	        fields = {[string] = number | self | string},
	        @MetaTable = meta,
	    }

	    function meta:__index<|key: string|>
	        local type val = rawget<|self, key|>

	        if val then return val end

	        type_error<|("%q has no member named %q"):format(self.ffi_name, key), 2|>
	    end

	    function meta:__add<|other: number|>
	        if self.pointer then return self end

	        type_error<|("attempt to perform arithmetic on %q and %q"):format(self.ffi_name, TypeName<|other|>), 2|>
	    end

	    function meta:__sub<|other: number|>
	        if self.pointer then return self end

	        type_error<|("attempt to perform arithmetic on %q and %q"):format(self.ffi_name, TypeName<|other|>), 2|>
	    end

	    function meta:__len<||>
	        type_error<|("attempt to get length of %q"):format(self.ffi_name), 2|>
	    end

	    local function CData<|data: Table, name: string, pointer: boolean|>
	        local type self = setmetatable<|{
	            pointer = pointer,
	            ffi_name = name,
	            fields = data,
	        }, meta|>
	        return self
	    end

	    local x = _ as CData<|{foo = number}, "struct 66", false|>
	    local y = x + 2

	]],
		"attempt to perform arithmetic on"
	)
end)

test("an object with type functions as metamethods records the keys, writes and calls it is used with", function()
	analyze[[
		local type meta = {}
		type meta.__index = meta
		type meta.@SelfArgument = {value = {[any] = any}, @MetaTable = meta}

		function meta:__index<|key: any|>
			local obj = setmetatable<|{value = {[any] = any}}, meta|>
			self.value[key] = obj | self.value[key]
			return obj | any
		end

		function meta:__newindex<|key: any, val: any|>
			self.value[key] = self.value[key] | val
		end

		function meta:__add<|other: any|>
			return Widen(other)
		end

		function meta:__concat<|other: any|>
			return Widen(other)
		end

		function meta:__len<||>
			return number
		end

		function meta:__unm<||>
			return any
		end

		function meta:__bnot<||>
			return any
		end

		function meta:__sub<|b: any|>
			return Widen(b)
		end

		function meta:__mul<|b: any|>
			return Widen(b)
		end

		function meta:__div<|b: any|>
			return Widen(b)
		end

		function meta:__idiv<|b: any|>
			return Widen(b)
		end

		function meta:__mod<|b: any|>
			return Widen(b)
		end

		function meta:__pow<|b: any|>
			return Widen(b)
		end

		function meta:__band<|b: any|>
			return Widen(b)
		end

		function meta:__bor<|b: any|>
			return Widen(b)
		end

		function meta:__bxor<|b: any|>
			return Widen(b)
		end

		function meta:__shl<|b: any|>
			return Widen(b)
		end

		function meta:__shr<|b: any|>
			return Widen(b)
		end

		function meta:__eq<|b: any|>
			return boolean
		end

		function meta:__lt<|b: any|>
			return Widen(b)
		end

		function meta:__le<|b: any|>
			return Widen(b)
		end

		function meta:__call<|...: ...any|>
			local ret = setmetatable<|{value = {[any] = any}}, meta|>
			self.value = function=((...))>((ret)) | self.value
			return ret
		end

		local function InferenceObject<||>
			return setmetatable<|{value = {[any] = any}}, meta|>
		end

		local type lib = InferenceObject<||>
		lib.foo.bar = true
		lib.foo(1, 2, 3)
		attest.equal<|
			lib,
			{
				["value"] = {
					[any] = any,
					["foo"] = any | {
						["value"] = {
							[any] = any,
							["bar"] = any | true,
						} as {[any] = any},
					} | {
						["value"] = {
							[any] = any,
							["value"] = any | self | function=(1)>({["value"] = {[any] = any}}),
						} as {[any] = any},
					},
				} as {[any] = any},
			}
		|>
	]]
end)

test("an __add that returns a new object of the class gives the sum its methods", function()
	analyze[[
		local META = {}
		META.__index = META


		function META.__add(a, b)
			return setmetatable({x = a.x + b.x, y = a.y + b.y}, META)
		end

		function META:GetX()
			return self.x
		end

		local a = setmetatable({x = 1, y = 2}, META)
		local b = setmetatable({x = 10, y = 20}, META)
		local c = a + b
		attest.equal(c:GetX(), 11)
	]]
end)

test("a class whose metatable has __call can be called to construct an object", function()
	analyze[[
		local META = {}
		META.__index = META


		function META:GetLol()
			return self.lol
		end

		setmetatable(META, {
			__call = function(self, val: number)
				return setmetatable({lol = val}, META)
			end,
		})

		local obj = META(123)
		attest.equal(obj:GetLol(), _ as number)
	]]
end)

test("tostring returns what __tostring returns for the fields of the object", function()
	analyze[[
		local META = {}
		META.__index = META


		function META.__tostring(self)
			return "MyObj(" .. tostring(self.x) .. ")"
		end

		function META:GetX()
			return self.x
		end

		local obj = setmetatable({x = 42}, META)
		attest.equal(tostring(obj), "MyObj(42)")
		attest.equal(obj:GetX(), 42)
	]]
end)

test("the length of an object is what __len returns", function()
	analyze[[
		local META = {}
		META.__index = META


		function META.__len(self)
			return self.size
		end

		local obj = setmetatable({size = 10}, META)
		attest.equal(#obj, 10)
	]]
end)

test("a __concat that returns a new object of the class gives the result its methods", function()
	analyze[[
		local META = {}
		META.__index = META


		function META.__concat(a, b)
			return setmetatable({val = a.val .. b.val}, META)
		end

		function META:GetVal()
			return self.val
		end

		local a = setmetatable({val = "hello"}, META)
		local b = setmetatable({val = "world"}, META)
		local c = a .. b
		attest.equal(c:GetVal(), "helloworld")
	]]
end)

test("comparing two objects with == gives what __eq returns", function()
	analyze[[
		local META = {}
		META.__index = META


		function META.__eq(a, b)
			return a.id == b.id
		end

		local a = setmetatable({id = 1}, META)
		local b = setmetatable({id = 1}, META)
		attest.equal(a == b, true)
	]]
end)

-- a __tostring that is not a literal string must not leave the table suppressed, which makes it a subset of anything
test("a __tostring that gives a string that is not known does not leave the table suppressed", function()
	local analyzer = analyze[[
		local META = {}
		META.__index = META

		function META.__tostring(self)
			return self.name
		end

		local obj = setmetatable({name = _ as string}, META)
		local text = tostring(obj)
	]]
	local obj = variables.GetLocalOrGlobalValue(analyzer, LString("obj"))
	local _ = tostring(obj)
	equal(false, obj:IsSuppressed())
end)

-- TODO: looks off, the expected error is only "name", which other messages have in them too
test("a __tostring that gives a string that is not known shows the table as a table in an error", function()
	analyze(
		[[
			local META = {}
			META.__index = META

			function META.__tostring(self)
				return self.name
			end

			local obj = setmetatable({name = _ as string}, META)
			local n: number = obj
		]],
		"name"
	)
end)

test("assert can be an operator, where it has no arguments in the code", function()
	analyze[[
		local t = setmetatable({}, {__add = assert})
		local x = t + 1
		attest.equal(x, t)
	]]
end)

test("the prefix operators -, ~ and # give what __unm, __bnot and __len return", function()
	analyze[[
		local x = setmetatable({}, {
			__unm = function(self: any)
				return 42
			end,
			__bnot = function(self: any)
				return 43
			end,
			__len = function(self: any)
				return 44
			end,
		})

		attest.equal(-x, 42)
		attest.equal(~x, 43)
		attest.equal(#x, 44)
	]]
end)

test("what __tostring writes to self is not written to the type that it gives the text of", function()
	analyze[[
		local META = {}
		META.__index = META
		function META:__tostring()
			local node = self
			node.x = "written"
			return "A"
		end
		local analyzer function with_meta(tbl: Table, meta: Table)
			tbl:SetMetaTable(meta)
			return tbl
		end
		local type A = with_meta<|{x = false | string | number}, META|>
		local type B = {left = List<|A|>}
		§assert(tostring(env.typesystem.A) == "A")
		local function f(b: B, i: number)
			if b.left[i] then b.left[i].x = "s" end
		end
		f(_ as any, _ as any)
		attest.equal<|A.x, false | string | number|>
	]]
end)

-- the text of a type is what its __tostring gives, which does not make what is wrong in it and what it calls unreported
-- TODO: looks off, the text that tostring gives is not checked, only that the error in GetName is reported. The wording of the message is written out instead of with a placeholder
test("an error in a method that __tostring calls is reported, also when the text of the type was made before", function()
	analyze(
		[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {kind = string}
		function META:GetName(): string
			return 1
		end
		function META:__tostring()
			return self:GetName()
		end
		§tostring(env.typesystem.META)
		local type T = META.@SelfArgument
		local a: T = _ as T
		§tostring(env.runtime.a)
	]],
		"1 does not match string"
	)
end)
