test("an optional field is not nil inside an if on it", function()
	analyze[[
		local x: {foo = nil | 1}

		if x.foo then
			attest.equal(x.foo, 1)
		end
	]]
end)

test("a check of a field two levels down removes nil from the table it is in, but does not narrow that table's fields", function()
	analyze[[
		local tbl = {} as {field = nil | {foo = true | false}}

		if tbl.field and tbl.field.foo then
			attest.equal(tbl.field, _ as { foo = false | true })
		end
	]]
end)

test("a narrowed field and a local made from it give the same value for a key that is any string", function()
	analyze[[
		local type T = {
			config = {
				extra_indent = nil | {
					[string] = "toggle"|{to=string},
				},
				pretty_print = boolean | nil,
			}
		}

		local x = _ as string
		local t = {} as T


		if t.config.extra_indent then
			local lol = t.config.extra_indent
			attest.equal(t.config.extra_indent[x], lol[x])
		end
	]]
end)

test("an index with a key that is any string is not nil in an if of the same index", function()
	analyze[[
		local operators = {
			["+"] = 1,
			["-"] = -1,
			[">"] = 1,
			["<"] = -1
		}
		local i = 0
		local op = "" as string

		if operators[op] then
			attest.equal(operators[op], _ as -1 | 1)
			i = operators[op]
		end

		attest.equal(i, _ as -1 | 0 | 1)
	]]
end)

test("two number keys checked with and are not nil in the body, also after one is passed to a call in an assert", function()
	analyze[[
		local ipv4 = {[1] = _  as string | nil, [2] = _  as string | nil}

		if ipv4[1] and ipv4[2] then
			local a = assert(tonumber(ipv4[1]))
			attest.equal(ipv4[1], _  as string)
			attest.equal(ipv4[2], _  as string)
			attest.equal(a, _  as number)
		end
	]]
end)

test("a field that is checked is not nil in the body, also after it is passed to a call in an assert", function()
	analyze[[
		local ipv4 = {["test"] = _  as string | nil}

		if ipv4.test then
			local a = assert(tonumber(ipv4.test))
			attest.equal(ipv4.test, _  as string)
			attest.equal(a, _ as number)
		end
	]]
end)

test("a call in an and that writes to its own argument does not undo the narrowing of the field before it", function()
	analyze[[
		local function IsString(offset: number | nil)
			offset = 1
			return true
		end

		local self = _  as {comment_escape = false | string, test = string}

		if self.comment_escape and IsString() then local x = #self.comment_escape end
	]]
end)

test("if t.foo narrows the field to not nil", function()
	analyze[[
		local t: {foo = nil | number}
		if t.foo then
			attest.equal(t.foo, _ as number)
		end
	]]
end)

test("if t.foo ~= nil narrows the field to not nil", function()
	analyze[[
		local t: {foo = nil | number}
		if t.foo ~= nil then
			attest.equal(t.foo, _ as number)
		end
	]]
end)

test("a method of a table found in the __index of its metatable is a field it has", function()
	analyze[[
		local META = {}
		META.__index = META

		function META:Foo()
			return 1
		end

		local type T = {@MetaTable = META, x = number}

		local function f(o: T)
			if o.Foo then attest.equal(o.x, _ as number) end
		end
	]]
end)

test("t[k] is a path when the analysis gives k one value", function()
	analyze[[
		local t = {} as {[1] = string | nil, [2] = number | nil}
		local k = 1

		if t[k] then
			attest.equal(t[k], _ as string)
		end

	]]
end)

test("a field of a value that is its declared type is narrowed in the branch, and any to what it is compared with", function()
	analyze[[
		local function f(self: {a = number | nil}, x: any)
			if self.a then
				attest.equal(self.a, _ as number)
			end

			if type(x) == "boolean" then
				attest.equal(x, _ as boolean)
			end
		end
	]]
end)

test("a field given another value is not what an or that it was a part of said of it", function()
	analyze[[
		local function f(a: nil | number, t: {x = nil | number})
			if a or t.x then
				if not a then attest.equal(t.x, _ as number) end

				t.x = _ as nil | number

				if not a then attest.equal(t.x, _ as nil | number) end
			end
		end
	]]
end)

test("t[k] where k is a variable is narrowed, and not when k is given another value", function()
	analyze[[
		local t = {} as {[string] = number | nil}

		local function f(k: string, j: string)
			if t[k] then
				attest.equal(t[k], _ as number)
				k = j
				attest.equal(t[k], _ as number | nil)
			end
		end
	]]
end)

test("t[s.i] where s.i is a field is narrowed, and not when s.i is given another value", function()
	analyze[[
		local t = {} as {[number] = string | nil}

		local function f(s: {i = number, j = number})
			if t[s.i] then
				attest.equal(t[s.i], _ as string)
				attest.equal(t[s.j], _ as string | nil)
				local alias = s
				attest.equal(t[alias.i], _ as string)
				s.i = s.j
				attest.equal(t[s.i], _ as string | nil)
			end
		end
	]]
end)

test("a variable given the value of a field is not the key of the field when it is given another value", function()
	analyze[[
		local t = {} as {[number] = string | nil}

		local function f(s: {i = number}, j: number)
			local k = s.i
			k = j

			if t[k] then
				attest.equal(t[k], _ as string)
				attest.equal(t[s.i], _ as string | nil)
			end
		end
	]]
end)

test("t[f()] is not narrowed, a call can give another value each time", function()
	analyze[[
		local t = {} as {[number] = string | nil}

		local function f(get: function=()>(number))
			if t[get()] then attest.equal(t[get()], _ as string | nil) end
		end
	]]
end)

test("a field of a cdata is narrowed as the condition read it, which reads it through __index", function()
	analyze[[
		local ffi = require("ffi")
		local str_v = ffi.new("const char *[?]", 1)

		if str_v[0] ~= nil then
			local x = str_v[0]
			§ assert(env.runtime.x:GetNullPointer() == false)
		end
	]]
end)

test("a field that is nil or any is narrowed by a condition like any other field", function()
	analyze[[
		local type T = {parent = nil | any}
		local function f(t: T)
			if t.parent and t.parent:IsStatement() then
				attest.equal(t.parent, _ as any)
			end
		end
	]]
end)

test("a field of a field of a typed table is narrowed by a condition that returns, like a field of the table", function()
	analyze[[
		local type T = {M = nil | Map<|number, Map<|string, number|>|>}

		local function read(self: T, index: number, modifier: string)
			if not self.M then return false end

			if not self.M[index] then return false end

			return self.M[index][modifier]
		end

		local function read_deep(self: T, index: number)
			if not self.M then return nil end

			local inner = self.M[index]

			if not inner then return nil end

			return inner
		end
	]]
end)

test("a key of a list that a condition says is there is not nil past its end", function()
	analyze[[
		local w = {[_ as number] = {x = 1}}
		local fact = {worlds = w}
		local y = fact.worlds[1] and fact.worlds[1].x

		if fact.worlds[1] and fact.worlds[1].x then
			attest.equal(fact.worlds[1].x, 1)
		end
	]]
end)

test("t[k] where k is a variable whose value is not known is narrowed by a condition, like a constant key", function()
	analyze[[
		local W = {} as any
		local function take(x: {[number] = any}) end

		local function read(alias: Map<|any, any|>)
			if alias[W] then take(alias[W]) end
		end
	]]
end)

test("t[k] where k is the key of a loop over a table is narrowed by a condition", function()
	analyze[[
		local function count(open: Map<|string, boolean|>)
			local diagnostics = {} as Map<|string, List<|number|>|>

			for name in pairs(open) do
				if diagnostics[name] and #diagnostics[name] == 0 then end
			end
		end
	]]
end)

test("t[k] is narrowed when k is one of several numbers", function()
	analyze[[
		local function f(k: 0 | number, op: 2)
			local t = {}
			if math.random() > 0.5 then t[k] = op end

			if t[k] then attest.equal(t[k], 2) end
		end
		f(_ as 0 | number, 2)
	]]
end)

test("t[k] is narrowed when k is a range, and only t[k] of that k", function()
	analyze[[
		local function h(t: {[number] = {[number] = number} | nil}, i: 1 .. inf, j: 1 .. inf)
			if t[i] then
				attest.equal(t[i], _ as {[number] = number})
				attest.equal(t[j], _ as nil | {[number] = number})
			end
		end
	]]
end)

test("t[i - 1] is a field of its own until i is given another value", function()
	analyze[[
		local type T = {[number] = number}
		local function f(t: {[number] = T | nil}, i: number, j: number)
			if t[i - 1] then
				attest.equal(t[i - 1], _ as T)
				attest.equal(t[-1 + i], _ as T)
				attest.equal(t[i + 1], _ as nil | T)
				attest.equal(t[i], _ as nil | T)
				attest.equal(t[j - 1], _ as nil | T)
				i = i + 1
				attest.equal(t[i - 1], _ as nil | T)
			end

			if t[1 + j] then attest.equal(t[j + 1], _ as T) end
		end
	]]
end)

test("the any of a field of one table of a union does not keep what the condition rules out of the field of the others", function()
	analyze[[
		local type A = {Type = "a", v = false | string}
		local type B = {Type = "b", v = any}
		local function f(x: A | B, y: {t = A | B})
			if x.v then attest.equal(x.v, _ as any | string) end

			if y.t.v then attest.equal(y.t.v, _ as any | string) end

			if x.v ~= false then attest.equal(x.v, _ as any | string) end
		end
	]]
end)

test("a key that is one of several tables is the variable that it is of, until that is given another value", function()
	analyze[[
		local type A = {kind = "a", x = number}
		local type B = {kind = "b", y = string}
		local type R = {n = number}
		local function cached(t: Map<|A | B, R|>, p: A | B): R
			if t[p] then return t[p] end
			t[p] = {n = 1}
			return assert(t[p])
		end
		local function returned(t: Map<|A | B, R|>, p: A | B)
			if not t[p] then return end
			attest.equal(t[p], _ as R)
		end
		local function other(t: Map<|A | B, R|>, p: A | B, q: A | B)
			if t[p] then attest.equal(t[q], _ as nil | R) end
		end
		local function reassigned(t: Map<|A | B, R|>, p: A | B, q: A | B)
			if t[p] then
				p = q
				attest.equal(t[p], _ as nil | R)
			end
		end
		local function entries(t: Map<|A | B, R|>, l: List<|A | B|>)
			local a = assert(l[1])
			local b = assert(l[2])
			if t[a] then attest.equal(t[b], _ as nil | R) end
		end
		local function removed(t: Map<|A | B, R|>, p: A | B)
			if t[p] then
				t[p] = nil
				attest.equal(t[p], _ as nil)
			end
		end
		local function in_loop(t: Map<|A | B, R|>, l: List<|A | B|>)
			for _, p in ipairs(l) do
				if t[p] then attest.equal(t[p], _ as R) end
				for _, q in ipairs(l) do
					if t[p] then attest.equal(t[q], _ as nil | R) end
				end
			end
		end
	]]
end)

-- what a call gives is still a value of its type after a field of it is narrowed, whose other fields are narrowed as before
test("other fields of what a call gives are narrowed as before after one field of it is narrowed", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {@MetaTable = META, kind = "a", parent = nil | {foo = number}} | {@MetaTable = META, kind = "b", parent = nil | {foo = number}}
		local type Hover = {obj = 1 | nil, token = META.@SelfArgument}
		local function get(): Hover | nil end
		local function test()
			local data = get()
			if not data or not data.obj then return end
			attest.equal(data.token.parent and data.token.parent.foo, _ as nil | number)
		end
	]]
end)

test("an optional field of a table cast to its type is not nil in an if on it", function()
	analyze[[
		local tbl = {} as {foo = number | nil}

		if tbl.foo then
			attest.equal(tbl.foo, _ as number)
		end
	]]
end)

test("an optional field of a parameter is not nil in an if on it, in a function that is called", function()
	analyze[[
		local function test(value: {foo = number | nil})
			if value.foo then
				attest.equal(value.foo, _ as number)
			end
		end

		test({foo = 4})
	]]
end)

test("an optional field of a parameter is not nil in an if on it, in a function that is not called", function()
	analyze[[
		local function test(value: {foo = number | nil})
			if value.foo then
				attest.equal(value.foo, _ as number)
			end
		end
	]]
end)

test("checking a parameter does not narrow the field of self with the same name", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {parent = number | nil}
		function META:SetParent(parent : number | nil)
			if parent then
				self.parent = parent
			else
				-- test BaseType:UpvalueReference collision with object and upvalue
				attest.equal(self.parent, _ as nil | number)
			end
		end
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a field of self checked in a condition is still narrowed after a method call in the same condition", function()
	analyze[[
		local META = {}

		function META:__index(key)
			return META[key]
		end

		type META.@SelfArgument = {
			comment_escape = false | string,
			@MetaTable = META,
		}

		function META:IsString(str: string, offset: number | nil): boolean
			offset = offset or 0
			return _  as boolean
		end

		function META:ReadRemainingCommentEscape()
			if self.comment_escape and self:IsString(self.comment_escape) then
				local x = #self.comment_escape
			end

			return false
		end
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a field of self can be asserted again after a method call", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {
			comment_escape = false | string,
			@MetaTable = META,
		}

		function META:IsString(str: number) end

		local self = _  as META.@SelfArgument
		assert(self.comment_escape)
		self:IsString(1)
		assert(self.comment_escape)
	]]
end)

test("a narrowed field of self can be given what it is declared as", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {lists = Map<|string, List<|number|>|>, @MetaTable = META}

		function META:Forget(key: string)
			if self.lists[key] then self.lists[key] = nil end
		end

		function META:Both(key: string)
			self:Forget(key)
			self:Forget(key)
		end
	]]
end)

test("a narrowed field of self can't be given what it is not declared as", function()
	analyze(
		[[
		local META = {}
		META.__index = META
		type META.@SelfArgument = {lists = Map<|string, List<|number|>|>, @MetaTable = META}

		function META:Forget(key: string)
			if self.lists[key] then self.lists[key] = 1 end
		end

		function META:Both(key: string)
			self:Forget(key)
			self:Forget(key)
		end
	]],
		"1 does not match"
	)
end)

test("if t.foo and t.foo.bar narrows the field two levels down to the literal that is true", function()
	analyze[[
		local tbl = {} as {foo = nil | {bar = 1337 | false}}

		if tbl.foo and tbl.foo.bar then
			attest.equal(tbl.foo.bar, 1337)
		end
	]]
end)

test("what a field of a variable is narrowed to is not said of another value that it might be given", function()
	analyze[[
		local type T = {parent = false | self, other = boolean}

		local function f(t: T)
			if not t.parent then return end

			attest.equal(t.parent == false, false)

			if _ as boolean then t = _ as T end

			attest.equal(t.parent == false, _ as boolean)
		end

		local function g(t: T)
			for i = 1, 1000 do
				local parent = t.parent
				attest.equal(parent == false, _ as boolean)

				if not parent or parent.other then break end

				t = parent
			end
		end
	]]
end)

test("a field of a type is narrowed to all of the values that the condition says it can be", function()
	analyze[[
		local t = {x = _ as string}

		if t.x == "a" or t.x == "b" then attest.equal(t.x, _ as "a" | "b") end

		local n = {x = 0}

		if math.random() > 0.5 then n.x = 4 end

		if math.random() > 0.5 then n.x = _ as number end

		if n.x > 2 then attest.subset_of(_ as 4 | 66, n.x) end
	]]
end)
