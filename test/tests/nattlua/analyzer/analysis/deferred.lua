local index_operator = require("nattlua.analyzer.operators.index")

test("tables that refer to a union declared after them with deferred can be linked and narrowed by their Type", function()
	analyze[[
		local type TAnyObject = deferred -- Use the reserved "deferred" for forward declaration

		local type TObjectA = { Type = "A", Value = number, Next = TAnyObject | nil }
		local type TObjectB = { Type = "B", Flag = boolean, Parent = TObjectA | nil }
		local type TObjectC = { Type = "C", Children = { [number] = TAnyObject } }

		-- Patches the reference. All structures above now refer to this full union.
		type TAnyObject = TObjectA | TObjectB | TObjectC

		-- Verify the reference resolves correctly
		attest.subset_of<| TObjectA, { Type = "A", Value = number, Next = TAnyObject | nil } |>
		attest.subset_of<| TAnyObject, TObjectA | TObjectB | TObjectC |>

		-- 2. Narrowing Verification function
		local function process(obj: TAnyObject)
			if obj.Type == "A" then
				attest.subset_of<| obj, TObjectA |>
			elseif obj.Type == "B" then
				attest.subset_of<| obj, TObjectB |>
			elseif obj.Type == "C" then
				attest.subset_of<| obj, TObjectC |>
			end
		end

		-- 3. Usage with recursive links
		local obj_a: TObjectA = {
			Type = "A",
			Value = 1,
			Next = nil
		}
		local obj_b: TObjectB = {
			Type = "B",
			Flag = true,
			Parent = obj_a
		}
		obj_a.Next = obj_b

		local obj_c: TObjectC = {
			Type = "C",
			Children = { [1] = obj_a, [2] = obj_b }
		}

		-- 4. Run verification
		process(obj_a)
		process(obj_b)
		process(obj_c)
	]]
end)

-- TODO: looks off, only the field that the condition compares is attested, not that v.a is a number in the branch
test("a copy of a union with a deferred type in it has the members of what that is, which narrow by their fields", function()
	analyze[[
		local type T = deferred
		local type U = false | T
		type T = {Type = "a", a = number} | {Type = "b", b = string}

		local function f(x: {field = U})
			local v = x.field

			if v and v.Type == "a" then
				attest.equal(v.Type, "a")
			end
		end
	]]
end)

-- TODO: looks off, the values are only checked to be strings, not that they are a and b
test("a deferred type in a union is what it refers to when the union is indexed", function()
	local Union = require("nattlua.types.union").Union
	local Deferred = require("nattlua.types.deferred").Deferred
	local Table = require("nattlua.types.table").Table
	local LString = require("nattlua.types.string").LString
	local analyzer = analyze[[]]
	local a, b = Table(), Table()
	a:Set(LString("Type"), LString("a"))
	b:Set(LString("Type"), LString("b"))
	local d = Deferred()
	d:SetReference(Union({a, b}))
	local union = Union({a})
	table.insert(union.Data, d)
	equal(#union:GetResolvedData(), 3)
	local val = index_operator.IndexOperator(analyzer, union, LString("Type"))
	equal(val.Type, "union")

	for _, v in ipairs(val:GetData()) do
		equal(v.Type, "string")
	end
end)

test("a field declared as a deferred type is narrowed by a field of it like a field of what it is", function()
	analyze[[
		local type T = deferred
		local type Entry = {key = T}
		type T = {Type = "a", a = number} | {Type = "b", b = string}

		local function f(list: List<|Entry|>)
			for _, e in ipairs(list) do
				if e.key.Type == "a" then
					attest.equal(e.key.a, _ as number)
				end
			end
		end
	]]
end)

test("a deferred type given to a type function is the type it is declared as once that is known", function()
	analyze[[
		local type Point = deferred
		local type Wrapper = {list = List<|Point|>, map = Map<|string, Point|>, direct = Point}
		type Point = {x = number}
		local w = _ as Wrapper
		attest.equal(w.direct, _ as {x = number})
		attest.equal(w.list[1], _ as {x = number} | nil)
		attest.equal(w.map.foo, _ as {x = number} | nil)
	]]
end)

test("a global deferred type is the type it is declared as later, also in a list", function()
	analyze[[
		type GPoint = deferred
		type GWrapper = {list = List<|GPoint|>, direct = GPoint}
		type GPoint = {x = number}
		local w = _ as GWrapper
		attest.equal(w.direct, _ as {x = number})
		attest.equal(w.list[1], _ as {x = number} | nil)
		type GPoint = nil
		type GWrapper = nil
	]]
end)

test("a deferred type that is a field of a table is the union that is assigned to the field later", function()
	analyze[[
		local types = {}
		type types.Type = deferred
		type types.TupleType = {typename = "tuple", tuple = List<|types.Type|>}
		type types.StringType = {typename = "string"}
		type types.Type = types.TupleType | types.StringType
		local t = _ as types.TupleType
		attest.equal(t.tuple[1], _ as types.TupleType | types.StringType | nil)
	]]
end)
