--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TUnion, TTuple } = import("~/nattlua/types/kinds.lua")]]
local ipairs = _G.ipairs
local Union = require("nattlua.types.union").Union
local Nil = require("nattlua.types.symbol").Nil
local shallow_copy = require("nattlua.other.tablex").copy
local shared = require("nattlua.types.shared")
local mutator = require("nattlua.analyzer.mutator")
local META = {}
META.__index = META
--[[#type META.@Name = "NarrowingStore"]]
-- what a condition says about the variables and fields in it, which the code it holds for uses
--[[#type META.@SelfArgument = {
	tracked_objects = any,
	tracked_objects_done = any,
	track_stash = any,
	contexts = List<|{kind = "truthy" | "falsy", id = number}|>,
	context_count = number,
	inherited_context = any,
	-- the entries that are recorded from this on are of the body of the function, which the context it is called in is
	-- not the context of
	inherited_from = number,
	inverted_depth = number,
	not_negatable = boolean,
	partly_unknown = boolean,
	track_count = number,
	capture_parent = any,
	equalities = Map<|TUpvalue, List<|Equality|>|>,
	comparisons = Map<|any, Comparison|>,
	propagating_equality = boolean,
	refined = Map<|any, any|>,
	@MetaTable = META,
}]]
-- a variable, or a field of it when key is given
--[[#local type Side = {upvalue = TUpvalue, key = TypeObject | false}]]
-- two sides of x == y or x ~= y, which a condition can be
--[[#local type Comparison = {a = Side, b = Side, op = string}]]
-- that two sides are the same from where the scope starts, which is where it was known
--[[#local type Equality = {a = Side, b = Side, scope = LexicalScope, dead = boolean}]]
--[[#local type NarrowingStore = META.@SelfArgument]]

function META.new()
	return setmetatable(
		{
			tracked_objects = {},
			tracked_objects_done = {},
			track_stash = {},
			-- the parts of conditions that are analyzed, the innermost last, see context_of
			contexts = {}--[[# as List<|{kind = "truthy" | "falsy", id = number}|>]],
			-- how many parts were entered, which a tracked value knows the parts that came after it by
			context_count = 0--[[# as number]],
			-- the context a function is called in, "truthy" or "falsy", for its body to fall back on
			inherited_context = false,
			inherited_from = 0,
			inverted_depth = 0--[[# as number]],
			not_negatable = false--[[# as boolean]],
			partly_unknown = false--[[# as boolean]],
			-- how many times something was tracked, an expression that does not change it says nothing of what it is in
			track_count = 0--[[# as number]],
			-- the lists a return capture replaced, which what it analyzes still reads (see StartReturnCapture)
			capture_parent = false,
			-- the variables that are known to be the same as another, or a field of them, see AddEquality
			equalities = setmetatable({}, {__mode = "k"}),
			-- the comparisons of two variables that conditions are, by their node, see NoteComparison
			comparisons = setmetatable({}, {__mode = "k"}),
			propagating_equality = false--[[# as boolean]],
			-- the variables and fields of tables that the refinements say what they are of in the right side of an and or
			-- an or, which what is tracked of them does not say over (see refinement_shadow.lua ApplyExpression)
			refined = setmetatable({}, {__mode = "k"}),
		},
		META
	)
end

function META:PushTruthyExpressionContext()
	self.context_count = self.context_count + 1
	table.insert(self.contexts, {kind = "truthy", id = self.context_count})
end

function META:PopTruthyExpressionContext()
	table.remove(self.contexts)
end

-- the context of the body of a function is its own, what it is called in is only used for
-- upvalues it shares with the caller, as in x and check_x()
function META:IsTruthyExpressionContext()
	local context = self.contexts[#self.contexts]

	if context then return context.kind == "truthy" end

	return self.inherited_context == "truthy"
end

function META:PushFalsyExpressionContext()
	self.context_count = self.context_count + 1
	table.insert(self.contexts, {kind = "falsy", id = self.context_count})
end

function META:PopFalsyExpressionContext()
	table.remove(self.contexts)
end

function META:IsFalsyExpressionContext()
	local context = self.contexts[#self.contexts]

	if context then return context.kind == "falsy" end

	return self.inherited_context == "falsy"
end

-- what is known when a condition with an and is true can't be turned around to what is known when it
-- is false if the right side of the and can be false, as only one of the sides has to be false.
-- The and reports it here and the statement of the condition asks for it after analyzing it
function META:MarkNotNegatable()
	self.not_negatable = true--[[# as boolean]]
end

function META:TakeNotNegatable()
	local not_negatable = self.not_negatable
	self.not_negatable = false--[[# as boolean]]
	return not_negatable
end

-- a part of an and that says nothing that is tracked, like f() in f() and x, can be the part that is false,
-- so when the and is false nothing is known of the other parts, not even of them together
function META:MarkPartlyUnknown()
	self.partly_unknown = true--[[# as boolean]]
end

function META:TakePartlyUnknown()
	local partly_unknown = self.partly_unknown
	self.partly_unknown = false--[[# as boolean]]
	return partly_unknown
end

-- how many times each variable was tracked, see JoinConjunction
function META:GetStackHeights()--[[#: Map<|any, number|>]]
	local heights = {}

	for _, data in ipairs(self.tracked_objects) do
		if data.kind == "upvalue" then heights[data] = #data.stack end
	end

	return heights
end

-- the right side of an and is analyzed knowing the left side is true, so what it says of a variable the left
-- side also said something of is more than that: it is what the variable is when the and is true. When it is
-- false, the left side or the right side is. Without this the two are unioned like the sides of an or
function META:JoinConjunction(before--[[#: Map<|any, number|>]], middle--[[#: Map<|any, number|>]])
	for _, data in ipairs(self.tracked_objects) do
		if data.kind == "upvalue" then
			local stack = data.stack
			local from = (before[data] or 0) + 1
			local mid = middle[data] or 0

			if mid >= from and #stack > mid then
				local top = stack[#stack]
				local falsy = Union()

				for i = from, #stack do
					if stack[i].falsy then falsy:AddType(stack[i].falsy) end
				end

				for i = #stack, from, -1 do
					stack[i] = nil
				end

				stack[from] = {
					truthy = top.truthy,
					falsy = falsy,
					inverted = top.inverted,
					scope = top.scope,
					seq = top.seq,
					sibling = top.sibling,
				}
			end
		end
	end
end

-- an or is true when one of its sides is, so what one side says of a variable the other side does not say
-- anything of is not what it is when the or is true: if x == 1 or y == 2 then x can be anything, unless the other
-- side is never true. What it is when the or is false is still what that side says when it is false. When both
-- sides say something of it, it is what either says when the or is true, and what the right side says when false
function META:JoinDisjunction(before--[[#: Map<|any, number|>]], middle--[[#: Map<|any, number|>]], right_never_true--[[#: boolean]])
	for _, data in ipairs(self.tracked_objects) do
		if data.kind == "upvalue" then
			local stack = data.stack
			local from = (before[data] or 0) + 1
			local mid = middle[data] or 0
			local on_left = mid >= from
			local on_right = #stack > mid

			if on_left and on_right then
				local left, right = stack[mid], stack[#stack]
				local truthy = Union()

				if left.truthy then truthy:AddType(left.truthy) end

				if right.truthy then truthy:AddType(right.truthy) end

				for i = #stack, from, -1 do
					stack[i] = nil
				end

				stack[from] = {
					truthy = truthy,
					falsy = right.falsy,
					inverted = right.inverted,
					scope = right.scope,
					seq = left.seq,
					sibling = right.sibling,
				}
			elseif on_left ~= on_right and not (on_left and right_never_true) then
				local top = stack[#stack]
				local truthy = Union()

				if top.truthy then truthy:AddType(top.truthy) end

				if top.falsy then truthy:AddType(top.falsy) end

				for i = #stack, from, -1 do
					stack[i] = nil
				end

				stack[from] = {
					truthy = truthy,
					falsy = top.falsy,
					inverted = top.inverted,
					scope = top.scope,
					seq = top.seq,
					sibling = top.sibling,
				}
			end
		end
	end
end

-- The right side of an and or an or is analyzed knowing what the left side says, whatever the
-- expression is part of. In not (a and b) the b is still analyzed knowing a is true, only what is
-- known of the whole is turned around. Returns what to give to RestoreInversion
function META:ResetInversion()
	local depth = self.inverted_depth
	self.inverted_depth = 0--[[# as number]]
	return depth, #self.tracked_objects, self.tracked_objects
end

-- what the and or or said about the variables in it is not what is known when it is turned around
-- by a not, so it says nothing of them
function META:RestoreInversion(depth--[[#: number]], count--[[#: number]], list--[[#: List<|any|>]])
	self.inverted_depth = depth

	if depth % 2 == 1 and self.tracked_objects == list then
		for i = #list, count + 1, -1 do
			local data = list[i]
			list[i] = nil

			if data.kind == "upvalue" then
				self.tracked_objects_done[data.upvalue] = nil
			elseif data.kind == "table" then
				self.tracked_objects_done[data.tbl] = nil
			end
		end
	end
end

-- what a condition says is known is not what is known of a value that is looked up again to compare
-- it, like the field of an object in an or after a check of the object. Returns what to give to
-- ResumeExpressionContext
function META:SuspendExpressionContext()
	local saved = {self.contexts, self.inherited_context}
	self.contexts = {}
	self.inherited_context = false
	return saved
end

function META:ResumeExpressionContext(saved--[[#: any]])
	self.contexts, self.inherited_context = saved[1], saved[2]
end

function META:PushInvertedExpressionContext()
	self.inverted_depth = self.inverted_depth + 1
end

function META:PopInvertedExpressionContext()
	self.inverted_depth = self.inverted_depth - 1
end

local function swap_if_inverted(store--[[#: NarrowingStore]], a--[[#: TypeObject]], b--[[#: TypeObject]])
	return store.inverted_depth % 2 == 1 and b or a,
	store.inverted_depth % 2 == 1 and a or b
end

function META:TrackUpvalueUnion(obj--[[#: TypeObject]], truthy_union--[[#: TypeObject]], falsy_union--[[#: TypeObject]], inverted--[[#: boolean | nil]], analyzer--[[#: Analyzer]], upvalue--[[#: TUpvalue | false | nil]])
	-- the value of an upvalue can be a copy that doesn't know which upvalue it is the value of
	upvalue = upvalue or obj:GetUpvalue()

	if not upvalue then return false, "no upvalue" end

	local scope = analyzer:GetScope()

	local data = self.tracked_objects_done[upvalue]

	if not data then
		data = {kind = "upvalue", upvalue = upvalue, stack = {}}
		table.insert(self.tracked_objects, data)
		self.tracked_objects_done[upvalue] = data
	end

	table.insert(
		data.stack,
		{
			truthy = swap_if_inverted(self, truthy_union, falsy_union),
			falsy = swap_if_inverted(self, falsy_union, truthy_union),
			inverted = inverted,
			scope = scope,
			seq = self.context_count,
		}
	)
	self.track_count = self.track_count + 1

	local equalities = self.equalities[upvalue]

	if equalities and not self.propagating_equality then
		self:TrackEqualUpvalues(equalities, upvalue, truthy_union, falsy_union, inverted, analyzer)
	end

	return true
end

do
	local function members(obj--[[#: TypeObject]])--[[#: List<|TypeObject|>]]
		return obj.Type == "union" and obj:GetData() or {obj}
	end

	-- what the side is of one of the values a variable can be, false when it is not known
	local function side_of(member--[[#: TypeObject]], key--[[#: TypeObject | false]])--[[#: TypeObject | false]]
		if not key then return member end

		if member.Type ~= "table" then return false end

		return member:Get(key) or false
	end

	local function can_be_equal(a--[[#: TypeObject]], b--[[#: TypeObject]])
		return shared.IsSubsetOf(a, b) or shared.IsSubsetOf(b, a)
	end

	-- the values of the variable whose side can be the same as the side of one of the narrowed values of the other
	local function matching(narrowed--[[#: TypeObject]], from--[[#: Side]], current--[[#: TypeObject]], to--[[#: Side]])--[[#: TUnion]]
		local sides = {}

		for _, member in ipairs(members(narrowed)) do
			local side = side_of(member, from.key)

			if not side then return Union(members(current)) end

			table.insert(sides, side)
		end

		local out = Union()

		for _, member in ipairs(members(current)) do
			local side = side_of(member, to.key)

			if side then
				for _, other in ipairs(sides) do
					if can_be_equal(side, other) then
						out:AddType(member)

						break
					end
				end
			else
				out:AddType(member)
			end
		end

		return out
	end

	-- a variable that is the same as another is narrowed with it, by the same condition
	function META:TrackEqualUpvalues(equalities--[[#: List<|Equality|>]], upvalue--[[#: TUpvalue]], truthy_union--[[#: TypeObject]], falsy_union--[[#: TypeObject]], inverted--[[#: boolean | nil]], analyzer--[[#: Analyzer]])
		local scope = analyzer:GetScope()
		self.propagating_equality = true

		for _, equality in ipairs(equalities) do
			if
				not equality.dead and
				(
					equality.scope == scope or
					equality.scope:Contains(scope)
				)
			then
				local from, to = equality.a, equality.b

				if from.upvalue ~= upvalue then from, to = to, from end

				local current = analyzer:GetMutatedUpvalue(to.upvalue)

				if current and current.Type == "union" then
					self:TrackUpvalueUnion(
						current,
						matching(truthy_union, from, current, to),
						matching(falsy_union, from, current, to),
						inverted,
						analyzer,
						to.upvalue
					)
				end
			end
		end

		self.propagating_equality = false
	end
end

-- two sides are the same in the scope and the scopes in it, until one of the variables is given another value
function META:AddEquality(scope--[[#: LexicalScope]], comparison--[[#: Comparison]])
	local equality = {a = comparison.a, b = comparison.b, scope = scope, dead = false}

	for _, side in ipairs({comparison.a, comparison.b}) do
		local list = self.equalities[side.upvalue]

		if not list then
			list = {}
			self.equalities[side.upvalue] = list
		end

		table.insert(list, equality)
	end
end

-- the variable is given a value, what was known to be the same as it is not anymore
function META:ForgetEqualities(upvalue--[[#: TUpvalue]])
	local list = self.equalities[upvalue]

	if not list then return end

	for _, equality in ipairs(list) do
		equality.dead = true
	end

	self.equalities[upvalue] = nil
end

do
	-- a variable, or a field of a variable read with a constant key
	local function side_of_value(obj--[[#: TypeObject]])--[[#: Side | false]]
		local lr = obj.Type == "union" and obj:GetLeftRightSource()

		if lr then
			if lr.op ~= "." then return false end

			local key = lr.right.Type == "union" and lr.right:Simplify() or lr.right
			local upvalue = lr.left:GetUpvalue()

			if upvalue and key:IsLiteral() then return {upvalue = upvalue, key = key} end

			return false
		end

		local parent = obj:GetParentTable()

		if parent then
			local upvalue = parent.table:GetUpvalue()

			if upvalue and parent.key:IsLiteral() then
				return {upvalue = upvalue, key = parent.key}
			end

			return false
		end

		local upvalue = obj:GetUpvalue()

		if upvalue then return {upvalue = upvalue, key = false} end

		return false
	end

	-- x == y that is the condition of an if, which knows where it is true
	function META:NoteComparison(node--[[#: any]], l--[[#: TypeObject]], r--[[#: TypeObject]], op--[[#: string]])
		local a = side_of_value(l)
		local b = a and side_of_value(r)

		if not a or not b or a.upvalue == b.upvalue then return end

		self.comparisons[node] = {a = a, b = b, op = op}
	end

	function META:TakeComparison(node--[[#: any]])--[[#: Comparison | nil]]
		local comparison = self.comparisons[node]
		self.comparisons[node] = nil
		return comparison
	end
end

function META:TrackTableIndex(tbl--[[#: TypeObject]], key--[[#: TypeObject]], val--[[#: TypeObject]], analyzer--[[#: Analyzer]])
	val:SetParentTable(tbl, key)
	local truthy_union = (val--[[# as TUnion]]):GetTruthy()
	local falsy_union = (val--[[# as TUnion]]):GetFalsy()
	self:TrackTableIndexUnion(val, truthy_union, falsy_union, true, analyzer)
end

function META:TrackTableIndexUnion(obj--[[#: TypeObject]], truthy_union--[[#: TypeObject]], falsy_union--[[#: TypeObject]], truthy_falsy--[[#: boolean | nil]], analyzer--[[#: Analyzer]])
	local tbl_key = obj:GetParentTable()

	if not tbl_key then return end

	local tbl, key = tbl_key.table, tbl_key.key
	local hash = key:GetHashForMutationTracking()

	if hash == nil then return end

	local scope = analyzer:GetScope()
	local data = self.tracked_objects_done[tbl]

	if not data then
		data = {kind = "table", tbl = tbl}
		table.insert(self.tracked_objects, data)
		self.tracked_objects_done[tbl] = data
	end

	data.stack = data.stack or {}

	if not data.stack[hash] then
		data.stack[hash] = {}
		data.stacki = data.stacki or {}
		table.insert(data.stacki, data.stack[hash])
	end

	falsy_union:SetParentTable(tbl, key)
	truthy_union:SetParentTable(tbl, key)

	for i = #data.stack[hash], 1, -1 do
		local tracked = data.stack[hash][i]

		if tracked.truthy_falsy then table.remove(data.stack[hash], i) end
	end

	table.insert(
		data.stack[hash],
		{
			key = key,
			truthy = swap_if_inverted(self, truthy_union, falsy_union),
			falsy = swap_if_inverted(self, falsy_union, truthy_union),
			inverted = false,
			truthy_falsy = truthy_falsy,
			scope = scope,
			seq = self.context_count,
		}
	)
	self.track_count = self.track_count + 1
end

do
	local function members_in(narrowed--[[#: TUnion]], field--[[#: TypeObject]])--[[#: TUnion]]
		local out = Union()

		for _, v in ipairs(field.Type == "union" and field:GetData() or {field}) do
			if shared.IsSubsetOf(v, narrowed) then out:AddType(v) end
		end

		return out
	end

	-- t.x where t is a union of tables is made of the x of each of them, which a narrowing of t.x narrows
	function META:TrackFieldOfUnionIndex(obj--[[#: TUnion]], truthy_union--[[#: TUnion]], falsy_union--[[#: TUnion]], analyzer--[[#: Analyzer]])
		local lr = obj:GetLeftRightSource()

		if not lr or lr.op ~= "." then return end

		local tables = lr.left

		if tables.Type ~= "union" then return end

		local key = lr.right.Type == "union" and lr.right:Simplify() or lr.right

		for _, tbl in ipairs(tables:GetData()) do
			if tbl.Type == "table" then
				local saved = self:SuspendExpressionContext()
				local field = analyzer:IndexOperator(tbl, key)
				self:ResumeExpressionContext(saved)

				if field and field:GetParentTable() then
					local truthy = members_in(truthy_union, field)
					local falsy = members_in(falsy_union, field)

					if not truthy:IsEmpty() or not falsy:IsEmpty() then
						self:TrackTableIndexUnion(field, truthy, falsy, nil, analyzer)
					end
				end
			end
		end
	end
end

do
	local function collect(branch--[[#: List<|TTuple|>]], idx--[[#: number]])
		local vals = {}

		for _, b in ipairs(branch) do
			table.insert(vals, b:GetWithNumber(idx) or Nil())
		end

		return #vals > 0 and Union(vals) or Union({Nil()})
	end

	local function within(values--[[#: TUnion]], current--[[#: TypeObject]])--[[#: TUnion]]
		local out = Union()

		for _, v in ipairs(values:GetData()) do
			if shared.IsSubsetOf(v, current) then out:AddType(v) end
		end

		return out
	end

	local function track_tuple_sibling_narrowing(self--[[#: NarrowingStore]], checked_upvalue--[[#: TUpvalue]], checked_val--[[#: TUnion]], analyzer--[[#: Analyzer]])
		local source_info = checked_val:GetTupleSourceUnion()

		if not source_info then return end

		local source_union, checked_index = source_info.union, source_info.index

		-- one tuple says nothing of which values go together
		if not source_union:GetData()[2] then return end

		local truthy_branches, falsy_branches = {}, {}

		for _, obj in ipairs(source_union:GetData()) do
			if obj.Type == "tuple" then
				local v = obj:GetWithNumber(checked_index)

				if v then
					if v:IsTruthy() then table.insert(truthy_branches, obj) end

					if v:IsFalsy() then table.insert(falsy_branches, obj) end
				else
					table.insert(falsy_branches, obj)
				end
			end
		end

		local scope = analyzer:GetScope()
		local merged = mutator.IsMergedTupleSource(source_union)

		for _, upv in ipairs(scope:GetAllUpvaluesInScope()) do
			if upv ~= checked_upvalue then
				local sib_val = upv:GetValue()

				if merged then sib_val = upv:GetMutatedValue(scope) end

				if sib_val and sib_val.Type == "union" then
					local sib_source = sib_val:GetTupleSourceUnion()

					if sib_source and sib_source.union == source_union then
						-- what a condition before this one narrowed the sibling to still holds
						local current = upv:GetMutatedValue(scope)
						self:TrackUpvalueUnion(
							sib_val,
							within(collect(truthy_branches, sib_source.index), current),
							within(collect(falsy_branches, sib_source.index), current),
							nil,
							analyzer,
							upv
						)
						-- it is what the checked value says, not a part of the condition of its own
						local stack = self.tracked_objects_done[upv].stack
						stack[#stack].sibling = true
					end
				end
			end
		end
	end

	function META:TrackDependentUpvalues(obj--[[#: TypeObject]], follow_intermediate--[[#: boolean | nil]], analyzer--[[#: Analyzer]], visited--[[#: any]])
		-- the left/right sources of a union can lead back to a union we already visited
		-- (e.g. `x = x and a or b` when x is reassigned), so remember what we have seen
		visited = visited or {}

		if visited[obj] then return end

		visited[obj] = true
		local upvalue = obj:GetUpvalue()

		if not upvalue then
			if follow_intermediate and obj.Type == "union" then
				local stored_tf = obj:GetStoredTruthyFalsy()

				if stored_tf and obj:GetParentTable() then
					self:TrackTableIndexUnion(obj, stored_tf.truthy, stored_tf.falsy, nil, analyzer)
				end

				local lr = obj:GetLeftRightSource()

				if lr then
					self:TrackDependentUpvalues(lr.left, true, analyzer, visited)
					self:TrackDependentUpvalues(lr.right, true, analyzer, visited)
				end
			end

			return
		end

		local val = upvalue:GetValue()
		local tf = upvalue:GetTruthyFalsyUnion()

		-- what an earlier comparison of this upvalue gave only applies when this was reached from
		-- a value derived from it (local ok = x == y). if x then, after if x == y then, is just x
		if tf and follow_intermediate then
			self:TrackUpvalueUnion(val, tf.truthy, tf.falsy, nil, analyzer)
		end

		if val.Type == "union" and val:GetParentTable() then
			local stored = val:GetStoredTruthyFalsy()
			self:TrackTableIndexUnion(
				val,
				stored and stored.truthy or val:GetTruthy(),
				stored and stored.falsy or val:GetFalsy(),
				nil,
				analyzer
			)
		end

		if obj.Type == "union" and obj:GetTupleSourceUnion() then
			track_tuple_sibling_narrowing(self, upvalue, obj, analyzer)
		end

		if val.Type == "union" then
			local lr = val:GetLeftRightSource()

			if lr then
				self:TrackDependentUpvalues(lr.left, true, analyzer, visited)
				self:TrackDependentUpvalues(lr.right, true, analyzer, visited)
			end
		end
	end
end

do
	-- what is known of a tracked value is said by the part of a condition that was entered after it was tracked,
	-- the outermost of them: in a and (b or c), a is true in c and b is false in it. When none was, it is the part
	-- it was tracked in, as an or enters its left part before it analyzes it. A function body has its own parts, and
	-- what its caller was in when there are none
	local function context_of(store--[[#: NarrowingStore]], seq--[[#: number]])--[[#: "truthy" | "falsy" | false]]
		local contexts = store.contexts

		if not contexts[1] then
			if seq >= store.inherited_from then return false end

			return store.inherited_context
		end

		for _, context in ipairs(contexts) do
			if context.id > seq then return context.kind end
		end

		return contexts[#contexts].kind
	end

	-- the value of a variable is given the variable, upvalue, as what it was read from
	local function resolve_tracked_value(store--[[#: NarrowingStore]], stack--[[#: any]], upvalue--[[#: TUpvalue | nil]])
		local top = stack[#stack]
		local context = context_of(store, top.seq or 0)

		if context == "truthy" then
			local val = top.truthy

			if upvalue then val:SetUpvalue(upvalue) end

			return val
		elseif context == "falsy" then
			local union = top.falsy

			if union.Type == "union" and union:GetCardinality() == 0 then
				union = Union()

				for _, entry in ipairs(stack) do
					union:AddType(entry.falsy)
				end
			end

			if upvalue then union:SetUpvalue(upvalue) end

			return union
		end
	end

	-- what is tracked of it, also what was before a return capture
	local function find_tracked(store--[[#: NarrowingStore]], obj--[[#: any]])--[[#: any]]
		local data = store.tracked_objects_done[obj]
		local parent = store.capture_parent

		while not data and parent do
			data = parent[2][obj]
			parent = parent[5]
		end

		return data
	end

	function META:GetTrackedUpvalue(obj--[[#: TypeObject]])
		local upvalue = obj:GetUpvalue()

		if not upvalue or self.refined[upvalue] then return end

		local stack = find_tracked(self, upvalue)

		if not stack then return end

		stack = stack.stack

		if not stack then return end

		return resolve_tracked_value(self, stack, upvalue)
	end

	function META:GetTrackedTableWithKey(tbl--[[#: TypeObject]], key--[[#: TypeObject]])
		local hash = key:GetHashForMutationTracking()

		if not hash then return end

		local refined = self.refined[tbl]

		if refined and refined[hash] then return end

		local data = find_tracked(self, tbl)

		if not data or not data.stack then return end

		local stack = data.stack[hash]

		if not stack then return end

		return resolve_tracked_value(self, stack, nil)
	end
end

function META:GetTrackedObjects(old_upvalues--[[#: any]], scope--[[#: LexicalScope | nil]], analyzer--[[#: Analyzer]])
	scope = scope or analyzer:GetScope()
	local objects, translate = {}, nil

	if old_upvalues then
		translate = {}

		for i, upvalue in ipairs(scope.upvalues.runtime.list) do
			translate[old_upvalues[i]] = upvalue
		end
	end

	for _, data in ipairs(self.tracked_objects) do
		if data.kind == "upvalue" then
			local upvalue = translate and translate[data.upvalue] or data.upvalue

			if upvalue and data.stack then
				table.insert(objects, {kind = "upvalue", upvalue = upvalue, stack = shallow_copy(data.stack)})
			end
		elseif data.kind == "table" and data.stack then
			for _, stack in ipairs(data.stacki) do
				table.insert(
					objects,
					{
						kind = "table",
						obj = data.tbl,
						key = stack[#stack].key,
						stack = shallow_copy(stack),
					}
				)
			end
		end
	end

	return objects
end

function META:ClearTracked()
	self.tracked_objects_done = {}
	self.tracked_objects = {}
end

function META:StashTrackedChanges()
	local stash = self.track_stash--[[# as List<|any|>]]
	stash[#stash + 1] = {
		self.tracked_objects,
		self.tracked_objects_done,
		self.contexts,
		self.inherited_context,
		self.inverted_depth,
		#self.tracked_objects,
		self.inherited_from,
	}

	if (self:IsTruthyExpressionContext()--[[# as boolean]]) then
		self.inherited_context = "truthy"
	elseif (self:IsFalsyExpressionContext()--[[# as boolean]]) then
		self.inherited_context = "falsy"
	end

	self.contexts = {}
	-- what is recorded after this is of the body, what was recorded before is what the caller knows
	self.context_count = self.context_count + 1
	self.inherited_from = self.context_count
	-- not f() inverts what f returns, not the conditions in the body of f
	self.inverted_depth = 0--[[# as number]]
end

function META:PopStashedTrackedChanges()
	local stash = self.track_stash--[[# as List<|any|>]]
	-- what is in it is what StashTrackedChanges put there
	local t = stash[#stash]--[[# as any]]
	stash[#stash] = nil--[[# as any]]
	self.tracked_objects, self.tracked_objects_done = t[1], t[2]
	self.contexts, self.inherited_context, self.inverted_depth = t[3], t[4], t[5]
	self.inherited_from = t[7]
	-- what was tracked while it was stashed was added to these lists, and is not what the caller knows when it is back
	-- (the body clears its own lists when it is done with a statement, that are these as long as it did not)
	local list = self.tracked_objects--[[# as List<|any|>]]

	for i = #list, t[6] + 1, -1 do
		local data = list[i]
		list[i] = nil

		if data.kind == "upvalue" then
			self.tracked_objects_done[data.upvalue] = nil
		elseif data.kind == "table" then
			self.tracked_objects_done[data.tbl] = nil
		end
	end
end

-- a function that returns a condition says what that condition says of the tables it was given, as they are the
-- tables of the caller: if x:IsLiteral() then is if x.Data ~= false then. What the returned expression tracks is
-- collected on lists of its own, and kept by the function for the arguments it was given (see call_body)
function META:StartReturnCapture()--[[#: any]]
	local saved = {
		self.tracked_objects,
		self.tracked_objects_done,
		self.not_negatable,
		self.partly_unknown,
		self.capture_parent,
	}
	self.capture_parent = saved
	self.tracked_objects = {}
	self.tracked_objects_done = {}
	self.not_negatable = false--[[# as boolean]]
	self.partly_unknown = false--[[# as boolean]]
	return saved
end

function META:StopReturnCapture(saved--[[#: any]])--[[#: any]]
	local tables = {}

	for _, data in ipairs(self.tracked_objects) do
		if data.kind == "table" and data.stack then table.insert(tables, data) end
	end

	-- an and in it is not something its falsy side can be said of, the caller's condition needs to know that
	local captured = {tables = tables, not_negatable = self.not_negatable, partly_unknown = self.partly_unknown}
	self.tracked_objects, self.tracked_objects_done = saved[1], saved[2]
	self.capture_parent = saved[5]
	self.not_negatable = saved[3] or self.not_negatable
	self.partly_unknown = saved[4] or self.partly_unknown
	return captured
end

do
	-- what the field is where it is called that the returned condition allows, which keeps what the caller knows
	-- of it that the function does not
	local function filter(current--[[#: TypeObject]], allowed--[[#: TypeObject]])--[[#: TypeObject]]
		local out = Union()

		for _, member in ipairs(current.Type == "union" and current:GetData() or {current}) do
			if shared.IsSubsetOf(member, allowed) then out:AddType(member) end
		end

		return out
	end

	-- predicate is what a call of the function recorded, the indexes of the tables in it are of the arguments
	-- like a condition it is tracked where it is, what reads it knows if it is in the true or false part of one
	function META:ApplyReturnedNarrowing(predicate--[[#: any]], arguments--[[#: List<|TypeObject|>]], analyzer--[[#: Analyzer]])
		for _, item in ipairs(predicate.tables) do
			local tbl = arguments[item.index]

			if tbl and tbl.Type == "table" then
				for _, stack in ipairs(item.stacki) do
					local top = stack[#stack]
					local current = analyzer:GetMutatedTableValue(tbl, top.key)

					if current then
						local truthy = filter(current, top.truthy)
						-- an and that is false is not known to be false in a part of it, so nothing is known then
						local falsy = predicate.not_negatable and current or filter(current, top.falsy)
						truthy:SetParentTable(tbl, top.key)
						self:TrackTableIndexUnion(truthy, truthy, falsy, nil, analyzer)
					end
				end
			end
		end

		if predicate.not_negatable then self:MarkNotNegatable() end

		if predicate.partly_unknown then self:MarkPartlyUnknown() end
	end
end

-- what was narrowed by ApplyMutationsInIfElse for a scope that is over is not needed any more
function META:RemoveNarrowingOfScope(blocks--[[#: any]], scope--[[#: LexicalScope]])
	for _, block in ipairs(blocks) do
		for _, data in ipairs(block.tracked_objects or {}) do
			local obj = (data.kind == "upvalue" and data.upvalue or data.obj)

			;(obj.mutator.RemoveScope--[[# as function=(any, any)>(nil)]])(obj.mutator, scope)
		end
	end
end

function META:ClearScopedTrackedObjects(scope--[[#: LexicalScope]])
	for _, obj in ipairs(scope.TrackedObjects) do
		-- the mutator is not typed (it is a linear or a hashed one), it does not change the scope
		obj.mutator:ClearTracked(scope--[[# as any]])
	end
end

-- what a return said was known after it, in the scopes of the function, is not known of what is shared
-- with the function when it is done
function META:RemovePersistentNarrowing(function_scope--[[#: LexicalScope]])
	for _, entry in ipairs(function_scope.persistent_narrowing or {}) do
		entry.obj.mutator:RemoveScope(entry.scope)
	end

	function_scope.persistent_narrowing = nil
end

do
	local function collect_values(stack--[[#: any]], field--[[#: string]], skip_applied--[[#: boolean | nil]])
		if not stack or #stack == 0 then return end

		local values = {}--[[# as List<|any|>]]

		for _, entry in ipairs(stack) do
			local v = entry[field]

			if skip_applied and entry.applied then goto continue end

			if v then table.insert(values, v) end

			::continue::
		end

		if #values == 0 then return end

		if #values == 1 then return values[1] end

		return Union(values)
	end

	function META:ApplyMutationsInIf(tracked_objects--[[#: any]], analyzer--[[#: Analyzer]])
		if not tracked_objects then return end

		for _, data in ipairs(tracked_objects) do
			local stack = data.stack
			local obj

			-- Range types are returned directly without collection
			if
				stack and
				#stack > 0 and
				stack[#stack].truthy and
				stack[#stack].truthy.Type == "range"
			then
				obj = stack[#stack].truthy:Copy()
			else
				obj = collect_values(stack, "truthy", true)
			end

			if not obj then goto continue end

			if data.kind == "upvalue" then
				(obj--[[# as any]]):SetUpvalue(data.upvalue)
				analyzer:MutateUpvalue(data.upvalue, obj, true)
			elseif data.kind == "table" then
				analyzer:MutateTable(data.obj, data.key, obj, true)
			end

			self:ApplyImplications(data, obj, analyzer)

			::continue::
		end
	end

	-- what a condition was true for is not what the value is when it was not, but one that it can also be false for
	-- is, like string after s == "x"
	local function remove_truthy(union--[[#: TUnion]], entry--[[#: any]])
		local falsy = entry.falsy

		for _, member in ipairs(entry.truthy.Type == "union" and entry.truthy:GetData() or {entry.truthy}) do
			local also_falsy = false

			for _, v in ipairs(falsy and (falsy.Type == "union" and falsy:GetData() or {falsy}) or {}) do
				if v == member or shared.Equal(v, member) then
					also_falsy = true

					break
				end
			end

			if not also_falsy then union:RemoveType(member) end
		end
	end

	function META:ApplyMutationsInIfElse(blocks--[[#: any]], analyzer--[[#: Analyzer]])
		for _, block in ipairs(blocks) do
			if not block.tracked_objects or block.negatable == false then
				goto continue_block
			end

			for _, data in ipairs(block.tracked_objects) do
				if not data.stack then goto continue end

				if data.kind == "upvalue" then
					local union = analyzer:GetMutatedUpvalue(data.upvalue)

					if union and union.Type == "union" then
						for _, v in ipairs(data.stack) do
							remove_truthy(union, v)
						end

						union:SetUpvalue(data.upvalue)
					end

					local top_falsy = data.stack[#data.stack].falsy

					if
						top_falsy and
						(
							top_falsy.Type == "range" or
							(
								union and
								union.Type == "union" and
								union:IsEmpty()
							)
						)
					then
						local falsy = collect_values(data.stack, "falsy")

						if falsy then analyzer:MutateUpvalue(data.upvalue, falsy, true) end
					elseif union then
						analyzer:MutateUpvalue(data.upvalue, union, true)
					end
				elseif data.kind == "table" then
					local union = analyzer:GetMutatedTableValue(data.obj, data.key)

					if union then
						if union.Type == "union" then
							for _, v in ipairs(data.stack) do
								remove_truthy(union, v)
							end
						end

						if union.Type == "union" and union:IsEmpty() then
							local falsy = collect_values(data.stack, "falsy")
							analyzer:MutateTable(data.obj, data.key, falsy or union, true)
						else
							analyzer:MutateTable(data.obj, data.key, union, true)
						end
					end
				end

				::continue::
			end

			::continue_block::
		end
	end
end

do
	-- What an and says when it is false, and the code that follows only runs if it is. a and not b returning is that a is not
	-- there or b is, so b is there when a is. It is known where a is narrowed to what it was in the condition, as long as neither
	-- of them was written to since.
	local function same_target(a--[[#: any]], b--[[#: any]])
		if a.kind ~= b.kind then return false end

		if a.kind == "upvalue" then return a.upvalue == b.upvalue end

		local ka, kb = a.key--[[# as any]], b.key--[[# as any]]
		return a.obj == b.obj and ka:GetHashForMutationTracking() == kb:GetHashForMutationTracking()
	end

	-- how many times it was written to, what is narrowed is not a write
	local function write_count(data--[[#: any]])
		local mutator = (data.kind == "upvalue" and data.upvalue or data.obj).mutator
		local count = 0
		local mutations = mutator:Get()

		if not mutations then return 0 end

		if data.kind == "table" then
			mutations = mutations[(data.key--[[# as any]]):GetHashForMutationTracking()]

			if not mutations then return 0 end
		end

		for _, mut in ipairs(mutations--[[# as List<|any|>]]) do
			if not mut.from_tracking and not mut.initial then count = count + 1 end
		end

		return count
	end

	function META:RegisterImplications(tracked_objects--[[#: any]], analyzer--[[#: Analyzer]])
		local entries = {}--[[# as List<|any|>]]

		for _, data in ipairs(tracked_objects or {}) do
			local top = data.stack and data.stack[#data.stack]

			-- what is told by a comparison, like ~=, is told the other way around
			if not top or not top.truthy or not top.falsy or top.inverted then return end

			if top.sibling then goto continue end

			-- a variable that is not in the scope that the condition is in, like one of a type function that was called in it, is not
			-- what it says anything of
			local visible = true

			if data.kind == "upvalue" then
				local declared_in = data.upvalue.Scope--[[# as LexicalScope | false]]
				local here = analyzer:GetScope()
				visible = not declared_in or declared_in == here or declared_in:Contains(here)
			end

			-- the same value can be tracked more than once, it is what it is said to be the first time
			local known = not visible

			for _, entry in ipairs(entries) do
				if same_target(entry.data, data) then
					known = true

					break
				end
			end

			if not known then
				table.insert(entries, {data = data, truthy = top.truthy, falsy = top.falsy})
			end

			::continue::
		end

		-- it is only known of two, when one is as it is in the condition the other is not
		if #entries ~= 2 then return end

		local scope = analyzer:GetScope()
		scope.implications = scope.implications or {}

		for i = 1, 2 do
			local ante, cons = entries[i]--[[# as any]], entries[3 - i]--[[# as any]]
			table.insert(
				scope.implications,
				{
					ante = ante.data,
					ante_set = ante.truthy,
					cons = cons.data,
					cons_set = cons.falsy,
					ante_writes = write_count(ante.data),
					cons_writes = write_count(cons.data),
				}
			)
		end
	end

	function META:ApplyImplications(data--[[#: any]], narrowed--[[#: TypeObject]], analyzer--[[#: Analyzer]])
		local scope = analyzer:GetScope()
		local scopes = {scope}--[[# as List<|LexicalScope|>]]

		for _, parent in ipairs(scope.ParentList) do
			table.insert(scopes, parent)
		end

		for _, s in ipairs(scopes) do
			for _, implication in ipairs(s.implications or {}) do
				if
					same_target(implication.ante, data) and
					write_count(implication.ante) == implication.ante_writes and
					write_count(implication.cons) == implication.cons_writes and
					shared.IsSubsetOf(narrowed, implication.ante_set)
				then
					local val = implication.cons_set

					if not (val.Type == "union" and val:IsEmpty()) then
						if implication.cons.kind == "upvalue" then
							(val--[[# as any]]):SetUpvalue(implication.cons.upvalue)
							analyzer:MutateUpvalue(implication.cons.upvalue, val, true)
						else
							analyzer:MutateTable(implication.cons.obj, implication.cons.key, val, true)
						end
					end
				end
			end
		end
	end
end

do
	local function solve(data--[[#: any]], scope--[[#: LexicalScope]], negate--[[#: boolean]])
		local stack = data.stack

		if not stack or #stack == 0 then return end

		local val = (
				negate and
				not scope:IsElseConditionalScope()
				and
				not stack[#stack].inverted
			)
			and
			stack[#stack].falsy or
			stack[#stack].truthy

		if not val then return end

		if val.Type == "union" and val:IsEmpty() then return end

		if val.Type == "union" and #val:GetData() == 1 then val = val:GetData()[1] end

		return val
	end

	-- persistent says the narrowing of a variable is told as a value that was given, so it is part of what the
	-- value is after the scope it is made in, where the ways to get there are joined, and it is not only so
	-- inside of that scope. What is known of a field is only known inside of the scope
	function META:ApplyMutationsAfterStatement(scope--[[#: LexicalScope]], negate--[[#: boolean]], tracked_objects--[[#: any]], analyzer--[[#: Analyzer]], persistent--[[#: boolean | nil]])
		if not tracked_objects then return end

		if negate and not scope:GetNarrowingsNegatable() then
			-- one of the parts of an and is not true, it is not known which, but it is known of them together
			if not scope:GetNarrowingsPartlyUnknown() then
				self:RegisterImplications(tracked_objects, analyzer)
			end

			return
		end

		for _, data in ipairs(tracked_objects) do
			local val = solve(data, scope, negate)

			if not val then goto continue end

			if data.kind == "upvalue" then
				(val--[[# as any]]):SetUpvalue(data.upvalue)
				analyzer:MutateUpvalue(data.upvalue, val, not persistent, persistent)
			elseif data.kind == "table" then
				analyzer:MutateTable(data.obj, data.key, val, true)
			end

			self:ApplyImplications(data, val, analyzer)

			if persistent and data.kind == "upvalue" then
				-- it is not cleared with the narrowing of a scope, so it is removed when the function is done
				local function_scope = analyzer:GetScope():GetNearestFunctionScope()
				function_scope.persistent_narrowing = function_scope.persistent_narrowing or {}
				table.insert(function_scope.persistent_narrowing, {obj = data.upvalue, scope = analyzer:GetScope()})
			end

			if data.stack and #data.stack > 0 then
				local entry = data.stack[#data.stack]
				-- what a function that is called in a condition looks at of the condition is not for it to say that it is applied
				local function_scope = analyzer:GetScope():GetNearestFunctionScope()

				if not entry.scope or entry.scope == function_scope or function_scope:Contains(entry.scope) then
					entry.applied = true
				end
			end

			::continue::
		end
	end
end

function META:DumpUpvalueTracking(obj--[[#: TypeObject]])
	local upvalue = obj:GetUpvalue()

	if not upvalue then return "no upvalue" end

	local data = self.tracked_objects_done[upvalue]

	if not data or not data.stack then return "no tracking data" end

	local str = tostring(data.upvalue) .. "\n"

	for _, v in ipairs(data.stack) do
		str = str .. "T=" .. tostring(v.truthy:Simplify()) .. " F=" .. tostring(v.falsy:Simplify()) .. "\n"
	end

	print(str)
end

return META
