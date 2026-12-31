test("a method that reads a field missing from the declared type of its class is an error", function()
	analyze(
		[[
	    local meta = {} as {
	        __index = self,
	        Test = function=(self)>(string)
	    }
	    meta.__index = meta

	    function meta:Test()
	        return self.foo
	    end

	    local obj = setmetatable({
	        foo = 1
	    }, meta)

	    obj:Test()
	]],
		"foo.- {mismatch}"
	)
end)

test("an intersection with @SelfArgument has the fields of both", function()
	analyze[[
		local META =  {}
		META.__index = META

		type META.@SelfArgument = {
			foo = true,
		}

		local function test(x: META.@SelfArgument & {bar = false})
			attest.superset_of<|x, {foo = true, bar = false}|>
			attest.superset_of<|META.@SelfArgument, {foo = true}|>
		end
	]]
end)

test("intersecting @SelfArgument with a table type gives a new type and does not change @SelfArgument", function()
	analyze[[
		local META =  {}
		META.__index = META

		type META.@SelfArgument = {
			foo = true,
		}

		local type x = META.@SelfArgument & {bar = false}
		attest.equal<|x, {foo = true, bar = false}|>
		attest.equal<|META.@SelfArgument, _ as {foo = true}|>
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a table with a reference to itself fits a @SelfArgument with a field of its own type", function()
	analyze[[
		local META = {}
		META.Type = "table"
		type META.@SelfArgument = {}
		type META.@SelfArgument.literal_data_cache = META.@SelfArgument
		type META.@Name = "TTable"
		function META.Foo(visited: META.@SelfArgument)
		visited = visited
		end
		local v = {}
		v.literal_data_cache = v
		META.Foo(v)
	]]
end)

test("an object fits an intersection of its @SelfArgument and an optional field it does not have", function()
	analyze[[
		local meta = {}
		meta.__index = meta
		type meta.@SelfArgument = {foo = number}

		local function test(tbl: meta.@SelfArgument & {bar = string | nil})
			attest.equal(tbl.bar, _ as nil | string)
			return tbl:Foo() + 1
		end

		function meta:Foo()
			attest.equal<|self.foo, number|>
			return 1336
		end

		local obj = setmetatable({
			foo = 1
		}, meta)

		attest.equal(obj:Foo(), 1336)
		attest.equal(test(obj), 1337)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("self can be given to a function that takes the class with an extra optional field and writes to it", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {
			Position = number,
			@MetaTable = META,
		}
		local type Lexer = META.@SelfArgument

		function META:IsString()
			return true
		end

		local function ReadCommentEscape(lexer: Lexer & {comment_escape = boolean | nil})
			lexer:IsString()
			lexer.comment_escape = true
		end

		function META:Read()
			ReadCommentEscape(self)
		end
	]]
end)

test("a write to a class type can't add a key to it or change the type of one", function()
	analyze[[
		local t = {Type = "foo"}
		§ env.runtime.t:SetSelfArgument(env.runtime.t)
		attest.expect_diagnostic<|"error", "{no_key}"|>
		t.Other = 1
		attest.expect_diagnostic<|"error", "{mismatch}"|>
		t.Type = "bar"
		§ assert(not env.runtime.t:FindKeyValExact(require("nattlua.types.string").LString("Other")))
	]]
end)

test("an instance of a class type is not the class, it has the class as its self argument", function()
	analyze[[
		local t = {Type = "foo"}
		§ env.runtime.t:SetSelfArgument(env.runtime.t)
		§ local instance = env.runtime.t:NewInstance() assert(not instance:IsClassType()) assert(instance:GetSelfArgument() == env.runtime.t)
	]]
end)

test("a write to a class type that is its own contract is known where it is written and does not change the class", function()
	analyze[[
		local t = {x = _ as number | nil}
		§ env.runtime.t:SetSelfArgument(env.runtime.t) env.runtime.t:SetContract(env.runtime.t) env.runtime.t:SetMetaTable(require("nattlua.types.table").Table())
		t.x = 1
		attest.equal(t.x, 1)
		§ assert(env.runtime.t:FindKeyValExact(require("nattlua.types.string").LString("x")).val:CanBeNil())
	]]
end)

test("writing to self in a method of a self type that is one of several tables does not change the type", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {@MetaTable = META, kind = "a", cache = nil | List<|number|>} | {@MetaTable = META, kind = "b", cache = nil | List<|number|>}

		-- the methods that are not called are analyzed from the last, this is after Fill
		function META:Check()
			attest.equal<|META.@SelfArgument.cache, nil | List<|number|>|>
		end

		function META:Fill()
			self.cache = {}
			self.cache[1] = 1
		end
	]]
end)

test("the @MetaTable of a type made with & gives its values the methods of the class", function()
	analyze[[
		local META = {}
		META.__index = META
		function META:Get(): number return 1 end
		local type Base = {start = number}
		local type T = Base & {@Name = "T", @MetaTable = META, value = string}
		local x = _ as T
		attest.equal(x:Get(), _ as number)
		attest.equal(x.start, _ as number)
	]]
end)

test("what a table has through the __index of its metatable is what it has when it is checked against a type", function()
	analyze[[
		local type R = {x = number | nil, get = function=(R)>(number)}
		local META = {}
		function META.get(self: R): number return 1 end
		local function new(): R
			local self = {x = 1}
			return setmetatable(self, {__index = META})
		end
	]]
end)

test("a table without a metatable does not fit a type with a method that it does not have", function()
	analyze(
		[[
	    local type R = {x = number | nil, get = function=(R)>(number)}
	    local function bad(): R return {x = 1} end
	]],
		"has no key \"get\""
	)
end)

test("an instance has the methods of a class of a declared type through __index, before they are assigned", function()
	analyze[[
		local type Db = {
			name = string,
			new = function=()>(Db),
			get = function=(self: Db)>(string),
		}
		local Db = {} as Db

		function Db.new(): Db
			local self = {name = "x"}
			setmetatable(self, {__index = Db})
			return self
		end

		function Db:get()
			return self.name
		end
	]]
end)

test("only an object whose metatable is that of the class or falls back to it is an instance of the class", function()
	analyze(
		[[
	    -- an instance of a class is only one whose metatable is that of the class or falls back to it
	    local ENTITY = {}
	    ENTITY.__index = ENTITY
	    type ENTITY.@SelfArgument = {}
	    function ENTITY:GetPos() return 1 end

	    local PLAYER = setmetatable({}, {__index = ENTITY})
	    PLAYER.__index = PLAYER
	    type PLAYER.@SelfArgument = {}
	    function PLAYER:Nick() return "" end

	    local VECTOR = {}
	    VECTOR.__index = VECTOR
	    type VECTOR.@SelfArgument = {}

	    local e = setmetatable({}, ENTITY)
	    local p = setmetatable({}, PLAYER)
	    local v = setmetatable({}, VECTOR)
	    attest.equal(p:GetPos(), 1)
	    local function take_entity(x: typeof e) return x:GetPos() end
	    take_entity(e)
	    take_entity(p)
	    take_entity(v)
	]],
		"because its metatable is not the one of"
	)
end)

test("an object with an __index function fits any class with the same fields, as the lookup may go anywhere", function()
	analyze[[
		local A = {}
		A.__index = A
		type A.@SelfArgument = {}
		local B = {}
		B.__index = function(_, key) return A[key] end
		type B.@SelfArgument = {}
		local function take_a(x: typeof setmetatable({}, A)) end
		take_a(setmetatable({}, B))
	]]
end)

test("a type made with the metatable of a class keeps fields that are more precise than those of self", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {Type = string, x = number}
		local type A = setmetatable<|{Type = "a", x = number}, META|>

		local function f(e: {d = A | nil}, g: {d = A})
			local d = g.d
			attest.equal(d.Type, "a")
			local n = e.d
			attest.equal(n and n.Type, _ as "a" | nil)
		end
	]]
end)

test("what a method writes to a table in self is not written to the type of it", function()
	analyze[[
		local type Fact = {dead = boolean}
		local META = {}
		META.__index = META
		type META.@SelfArgument = {
			one = Fact,
			maybe = nil | Fact,
			list = List<|Fact|>,
			lists = Map<|string, List<|Fact|>|>,
			@MetaTable = META,
		}

		function META:One()
			self.one.dead = true
			attest.equal(self.one.dead, true)
		end

		function META:Maybe()
			local fact = self.maybe

			if fact then fact.dead = true end
		end

		function META:Index(i: number)
			local fact = self.list[i]

			if fact then fact.dead = true end
		end

		function META:Lists(key: string)
			local list = self.lists[key]

			if list then for _, fact in ipairs(list) do
				fact.dead = true
			end end
		end

		function META:New()
			local new: Fact = {dead = false}
			self.one = {dead = false}
			attest.equal(self.one.dead, false)
			return new
		end
	]]
end)

test("a method that writes a table to a field of self does not change what @SelfArgument allows there", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {mods = false | {[number] = string}}

		function META:SetMod(i: number, s: string)
			local map = self.mods or {} as {[number] = string}
			self.mods = map
			map[i] = s
		end

		local typed = _ as META.@SelfArgument
		typed:SetMod(1, "a")
		local function take(o: META.@SelfArgument) end
		take(setmetatable({mods = false}, META))
	]]
end)
