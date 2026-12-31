local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString

test("an __index function that returns a literal gives that literal for a missing key", function()
	local analyzer = analyze[[
        -- index function
        local t = setmetatable({}, {__index = function(self, key) return 1 end})
        local a = t.lol
    ]]
	local a = variables.GetLocalOrGlobalValue(analyzer, LString("a"))
	equal(1, a:GetData())
end)

test("a field declared in the type of a metatable whose __index is itself is read through the object", function()
	analyze[[
		local meta = {} as {num = number, __index = self}

		local a = setmetatable({}, meta)

		attest.equal(a.num, _ as number)
	]]
end)

test("a __newindex function is called with the key that is written and can raise an error for it", function()
	analyze(
		[[
	        -- error on newindex

	        local type error = analyzer function(msg: string)
	            assert(type(msg:GetData()) == "string", "msg has no key a string?")
	            error(msg:GetData())
	        end

	        local META = {}
	        META.__index = META

	        function META:__newindex(key, val)
	            if key == "foo" then
	                error("cannot use " .. key)
	            end
	        end

	        local self = setmetatable({}, META)

	        self.foo = true

	        -- should error
	        self.bar = true
	    ]],
		"cannot use foo"
	)
end)

test("an __index function that compares the key is only used for keys the table does not have", function()
	analyze[[
		mytable = setmetatable({key1 = "value1"}, {
			__index = function(mytable, key)
				attest.expect_diagnostic("warning", "if condition is always true")
				if key == "key2" then
					return "metatablevalue"
				else
					return mytable[key]
				end
			end
		})

		attest.equal(mytable.key1, "value1")
		attest.equal(mytable.key2, "metatablevalue")
	]]
end)

test("a new key is written to the __newindex table and a key that the table has to the table itself", function()
	analyze[[
		mymetatable = {}
		mytable = setmetatable({key1 = "value1"}, { __newindex = mymetatable })

		attest.equal(mytable.key1, "value1")

		mytable.newkey = "new value 2"
		attest.equal(mytable.newkey, nil)
		attest.equal(mymetatable.newkey, "new value 2")

		mytable.key1 = "new value 1"
		attest.equal(mytable.key1, "new value 1")
		attest.equal(mymetatable.key1, nil)
	]]
end)

test("rawget does not look in the __index table and rawset writes to the table itself", function()
	analyze[[
		local a = setmetatable({c = true}, {
			__index = {
				foo = true,
				bar = 2,
			}
		})

		attest.equal(rawget(a, "bar"), nil)
		attest.equal(rawget(a, "foo"), nil)
		attest.equal(rawget(a, "c"), true)

		rawset(a, "foo", "hello")
		attest.equal(rawget(a, "foo"), "hello")
	]]
end)

test("a key is looked up through an __index table that has an __index table of its own", function()
	analyze[[
		local self = setmetatable({}, {
			__index = setmetatable({foo = true}, {
				__index = {
					bar = true,
				}
			})
		})

		attest.equal(self.foo, true)
		attest.equal(self.bar, true)
	]]
end)

test("an __index type function can return a method for a key that the type does not have", function()
	analyze[[
		local type IPlayer = {}
		do
			type IPlayer.@MetaTable = IPlayer
			type IPlayer.@Name = "IPlayer"
			type IPlayer.__index = function<|self: IPlayer, key: string|>
				if key == "IsVisible" then
					return _ as function=(IPlayer, IPlayer)>(1337)
				end
			end

			type IPlayer.GetName = function=(IPlayer)>(string)

			type IPlayer.@Contract = IPlayer
		end

		local type Player = function=(entityIndex: number)>(IPlayer)

		do
			local ply = Player(1337)
			ply:GetName()
			attest.equal(ply:IsVisible(ply), 1337)
		end
	]]
end)

test("a missing global is what the __index function of the metatable of _G returns", function()
	analyze[[
		local FALLBACK = "lol"

		setmetatable(_G, {
			__index = function(t: ref any, n: ref any)
				return FALLBACK
			end
		})

		local x = NON_EXISTING_VARIABLE
		attest.equal(x, FALLBACK)

		setmetatable(_G)
	]]
end)

test("a __newindex function is called with the key and value that are written to an object", function()
	analyze[[
		local META = {}
		META.__index = META


		local storage = {}

		function META.__newindex(self, key, val)
			storage[key] = val
		end

		local obj = setmetatable({}, META)
		obj.foo = 123
		attest.equal(storage.foo, 123)
	]]
end)

-- TODO: looks off, call is never called and what it returns is not checked
test("a key that is any string can name a method that __index provides, so what is read is any", function()
	analyze[[
		local Class = {}
		Class.__index = Class

		function Class:hello()
			return "hi"
		end

		local obj = setmetatable({name = "x"}, Class)

		local function call(name: string)
			return obj[name](obj)
		end

		local name = _ as string
		attest.equal(obj[name], _ as any)
		local key = _ as any
		attest.equal(obj[key], _ as any)
	]]
end)

test("a key that is any number can't name a method, the elements of the object keep their type", function()
	analyze[[
		local List = {}
		List.__index = List

		function List:size()
			return 0
		end

		local l = setmetatable({"a", "b"}, List)
		local i = _ as number
		attest.equal(l[i], _ as "a" | "b" | nil)
	]]
end)

test("a key that is any string gives what the contract of the table says, also when it has a metatable with __index", function()
	analyze[[
		local Class = {}
		Class.__index = Class
		local obj: {[string] = number} = {a = 1}
		setmetatable(obj, Class)
		local name = _ as string
		attest.equal(obj[name], _ as number)
	]]
end)

test("a key that is any string gives a field or nil when the metatable has no __index", function()
	analyze[[
		local obj = setmetatable({a = 1}, {__add = function(a, b) return a end})
		local name = _ as string
		attest.equal(obj[name], _ as 1 | nil)
	]]
end)

test("a key that no metatable of the lookup has is one the indexed table does not have", function()
	analyze(
		[[
	    -- a key that no metatable of the lookup has is one the indexed table does not have
	    local type BASE = {}
	    type BASE.__index = BASE
	    type BASE.@Name = "BASE"
	    type BASE.Foo = function=(self: any)>()
	    local type SUB = setmetatable<|{}, {__index = BASE}|>
	    type SUB.__index = SUB
	    type SUB.@Name = "SUB"
	    type BASE.@Contract = BASE
	    type SUB.@Contract = SUB
	    local type Sub = setmetatable<|{}, SUB|>
	    type Sub.@Name = "Sub"
	    local s = _ as Sub
	    s:Foo()
	    s:Bar()
	]],
		"Sub has no key \"Bar\""
	)
end)

-- TODO: looks off, the object is declared with a num of its own, so it is not checked that num is read through __index
test("a field that both an object and its metatable declare as a number is a number", function()
	analyze[[
		local meta = {} as {num = number, __index = self}

		local a = setmetatable({} as {num = number}, meta)

		attest.equal(a.num, _ as number)
	]]
end)

test("a __newindex function is not called for a key that the table has", function()
	analyze[[
		local t = setmetatable({a = 1}, {
			__newindex = function(self, k, v)
				rawset(self, k, v .. "x")
			end,
		})
		t.a = 2
		attest.equal(t.a, 2)
		t.b = "q"
		attest.equal(t.b, "qx")
		t.b = "z"
		attest.equal(t.b, "z")
	]]
end)

test("a __newindex function might be called for a key that the table might have", function()
	analyze[[
		local t = setmetatable({}, {
			__newindex = function(self, k, v)
				rawset(self, k, "new")
			end,
		})

		if math.random() > 0.5 then rawset(t, "a", "old") end

		t.a = "written"
		attest.superset_of(t.a, _ as "new" | "written")
		attest.equal(t.a == nil, false)
	]]
end)
