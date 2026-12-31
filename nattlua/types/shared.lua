--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]

-- every kind of type is compared here and the kinds import this file, so they can't be imported
-- back. What is checked of them is their tag (.Type), after which the kind is what the code uses
--[[#local type { TypeObject, TTable, TUnion } = import("~/nattlua/types/type_object.lua")]]
--[[#local type TBaseType = TypeObject]]
-- the tables, tuples and unions that Equal is comparing
--[[#local type ComparedTypes = Map<|TBaseType, true|>]]
-- what a check found of the pairs it compared, true or why the first is not a subset of the second
--[[#local type ComparedPairs = Map<|TBaseType, Map<|TBaseType, true | Reason | string|>|>]]
local shared = {}
--[[#type shared.ComparedPairs = ComparedPairs]]
local error_messages = require("nattlua.error_messages")
local context = require("nattlua.analyzer.context")
local metatypes = require("nattlua.definitions.lua.ffi.metatypes")

-- while what values can be is compared (see IsValueSubsetOf), nil is only nil
local comparing_values = 0

-- whether a value that can be nil is taken where one that can not is expected, which is what an analyzer with the
-- unchecked_nil config says
function shared.IsNilUnchecked()--[[#: boolean]]
	if comparing_values > 0 then return false end

	local analyzer = context:GetCurrentAnalyzer()
	return analyzer and analyzer.config.unchecked_nil == true or false
end
local hashes_match = {
	number = "number hashes match",
	string = "string hashes match",
	range = "range hashes match",
	integer = "integer hashes match",
}--[[# as {[string] = string}]]
local hashes_differ = {
	number = "number hashes differ",
	string = "string hashes differ",
	range = "range hashes differ",
	integer = "integer hashes differ",
}--[[# as {[string] = string}]]

-- the same class, whether it is the one from before its file was analyzed again or after
local function is_same_class(a--[[#: TTable]], b--[[#: TTable]])--[[#: boolean]]
	return a == b or (a.Redefines or a) == (b.Redefines or b)
end

-- the type that a value has everything of, or the table itself. A pointer is also whether it is null
local function type_of_value(t--[[#: TTable]])--[[#: TTable]]
	local contract = t.is_value_of_type and t.shared_data and t:GetContract()

	if contract and contract.Type == "table" and t:GetLuaType() ~= "cdata" then return contract end

	return t
end

function shared.Equal(a--[[#: TBaseType]], b--[[#: TBaseType]], visited--[[#: ComparedTypes | nil]])--[[#: boolean, string]]
	if a == b then return true, "same object" end

	if a.Type == "deferred" then
		local unwrapped = a:Unwrap()

		if unwrapped == a then return false, "deferred type could not be unwrapped" end

		a = unwrapped
	end

	if b.Type == "deferred" then
		local unwrapped = b:Unwrap()

		if unwrapped == b then return false, "deferred type could not be unwrapped" end

		b = unwrapped
	end

	if a.Type == "union" and a:GetCardinality() == 1 and a.Data[1] then
		a = a.Data[1]
	end

	if b.Type == "union" and b:GetCardinality() == 1 and b.Data[1] then
		b = b.Data[1]
	end

	if a.Type ~= b.Type then return false, "types differ" end

	if a.Type == "number" or a.Type == "string" or a.Type == "range" or a.Type == "integer" then
		if a.Hash == b.Hash then return true, (hashes_match[a.Type]--[[# as string]]) end

		return false, (hashes_differ[a.Type]--[[# as string]])
	elseif a.Type == "symbol" then
		if a.Data == b.Data then return true, "symbol values match" end

		return false, "values are not equal"
	elseif a.Type == "any" then
		return true, "any matches anything"
	elseif a.Type == "table" and b.Type == "table" then
		if is_same_class(type_of_value(a), type_of_value(b)) then return true, "same class" end

		if a:IsUnique() then
			return a:GetUniqueID() == b:GetUniqueID(), "unique ids match"
		end

		do
			local contract = a:GetContract()

			if contract and contract.Type == "table" and contract.Name then
				-- a value of a named type is equal to the type itself, which has the name and no contract
				local b_contract = b:GetContract()
				local b_name = b_contract and b_contract.Type == "table" and b_contract.Name or b.Name

				if not b_name then return false, "contract name mismatch" end

				return contract.Name:GetData() == b_name:GetData(),
				"contract names match"
			end
		end

		if a.Name then
			if not b.Name then return false, "name property mismatch" end

			return a.Name:GetData() == b.Name:GetData(),
			"names match"
		end

		if visited then
			if visited[a] then return true, "circular reference detected" end

			visited[a] = true
		end

		local adata = a:GetData()
		local bdata = b:GetData()

		if #adata ~= #bdata then return false, "table size mismatch" end

		local b_literal = b.literal_data_cache

		-- a missing literal key is found without comparing the values, which can be large
		for i = 1, #adata do
			local hash = adata[i].key.Hash

			if hash and not b_literal[hash] then return false, "table key-value mismatch" end
		end

		-- most comparisons end above, the set of the tables that are being compared is only made for the values
		visited = visited or {[a] = true}
		local matched = false--[[# as false | {[number] = boolean | nil}]]

		for i = 1, #adata do
			local akv = adata[i]
			local hash = akv.key.Hash
			-- a literal key is found by it, the keys of a table are not the same
			local bkv = hash and b_literal[hash]

			if bkv then
				if not shared.Equal(akv.val, bkv.val, visited) then
					return false, "table key-value mismatch"
				end
			else
				local ok = false
				matched = matched or {}

				for j = 1, #bdata do
					if not matched[j] then -- Skip already matched entries
						if
							shared.Equal(akv.key, bdata[j].key, visited) and
							shared.Equal(akv.val, bdata[j].val, visited)
						then
							ok = true
							matched[j] = true

							break
						end
					end
				end

				if not ok then return false, "table key-value mismatch" end
			end
		end

		return true, "all table entries match"
	elseif a.Type == "tuple" then
		visited = visited or {}

		if visited[a] then return true, "circular reference detected" end

		if #a.Data ~= #b.Data then return false, "length mismatch" end

		visited[a] = true

		for i = 1, #a.Data do
			local ok, reason = shared.Equal(a.Data[i], b.Data[i], visited)

			if not ok then return false, reason end
		end

		return true, "all match"
	elseif a.Type == "union" then
		visited = visited or {}
		local b = b
		local len = #a.Data

		if len ~= #b.Data then return false, "length mismatch" end

		for i = 1, len do
			local a = assert(a.Data[i])
			local other = assert(b.Data[i])
			-- two versions of a union, like one before and after its file was analyzed again, have the same order
			local ok = a == other or a.Type == "table" and other.Type == "table" and is_same_class(a, other)

			if not ok then
				for j = 1, len do
					if shared.Equal(a, b.Data[j], visited) then
						ok = true

						break
					end
				end
			end

			if a.Type == "table" then visited[a] = true end

			if not ok then return false, "union value mismatch" end
		end

		return true, "all union values match"
	elseif a.Type == "function" then
		if a.FunctionBodyNode and b.FunctionBodyNode and a.FunctionBodyNode ~= b.FunctionBodyNode then
			return false, "different function bodies"
		end

		visited = visited or {}
		local a_input = a:GetInputSignature()
		local b_input = b:GetInputSignature()


		local ok, reason = shared.Equal(a_input, b_input, visited)

		if not ok then return false, "input signature mismatch: " .. reason end

		local a_output = a:GetOutputSignature()
		local b_output = b:GetOutputSignature()


		ok, reason = shared.Equal(a_output, b_output, visited)

		if not ok then return false, "output signature mismatch: " .. reason end

		return true, "ok"
	end

	return false, "nyi"
end

local function is_non_nullable(t--[[#: TBaseType]])--[[#: boolean]]
	if t.Type == "table" or t.Type == "union" then
		return t:GetNullPointer() == false
	end

	return false
end

-- a table that has a metatable, like an instance of a class, is only one whose lookup goes through that metatable,
-- like the instance of a subclass that has setmetatable(SUB, {__index = BASE}). A lookup that goes through what is
-- not a table, like an __index function, may go anywhere
do
	local function get_index(t--[[#: TTable]])--[[#: TypeObject | nil]]
		for _, kv in ipairs(t:GetData()) do
			if kv.key.Type == "string" and kv.key:GetData() == "__index" then return kv.val end
		end

		return nil
	end

	function shared.HasMetaTableOf(a--[[#: TTable]], b--[[#: TTable]])--[[#: boolean]]
		local b_meta = b:GetMetaTable()

		if not b_meta or b_meta.Type ~= "table" or b_meta == b then return true end

		local t = a:GetMetaTable()

		-- a table without one can still be given it, like self in a constructor before setmetatable(self, META)
		if not t then return true end

		for _ = 1, 32 do
			if t.Type ~= "table" then return true end

			-- the class table itself is the type of its instances where it is their metatable, as in a: Vector
			if is_same_class(t, b_meta) or is_same_class(t, b) then return true end

			local index = get_index(t)

			if not index or index == t then
				local up = t:GetMetaTable()

				if not up then return false end

				if up.Type ~= "table" or up == t then return true end

				index = get_index(up)

				if not index then return false end
			end

			t = index
		end

		return true
	end
end

-- what a table has through the __index table of its metatable, like the methods of an instance
local function find_in_index(a--[[#: TTable]], key--[[#: TBaseType]])--[[#: false | {key = TBaseType, val = TBaseType}]]
	local meta = a:GetMetaTable()

	if not meta or meta.Type ~= "table" then return false end

	for _, keyval in ipairs(meta:GetData()) do
		if keyval.key.Type == "string" and keyval.key:GetData() == "__index" then
			local index = keyval.val

			if index.Type ~= "table" or index == a then return false end

			local found = index:FindKeyValExact(key)

			if found then return found end

			-- a table of a declared type has what the type says, like a class whose methods are assigned after this
			local contract = index:GetContract()

			if contract and contract.Type == "table" and contract ~= a then
				return contract:FindKeyValExact(key) or false
			end

			return false
		end
	end

	return false
end

-- the T of a cdata, which is what its fields are read from. A ctype has one too, but no fields
local function get_cdata_type(obj--[[#: TBaseType]])--[[#: TBaseType | nil]]
	if obj.Type ~= "table" or obj:GetLuaType() ~= "cdata" then return nil end

	local T--[[#: TBaseType | nil]]

	for _, keyval in ipairs(obj:GetData()) do
		if keyval.key.Type == "string" then
			local name = keyval.key:GetData()

			if name == "__is_ctype" then return nil end

			if name == "T" then T = keyval.val end
		end
	end

	return T
end

-- what a cdata of a struct or of a pointer to one has, its fields and what ffi.metatype gave it (see __index of TCData)
function shared.FindInCData(a--[[#: TTable]], key--[[#: TBaseType]])--[[#: false | {key = TBaseType, val = TBaseType}]]
	local T = get_cdata_type(a)

	if not T or T.Type ~= "table" or a:GetNullPointer() == true then return false end

	local struct = key.Type == "string" and metatypes.GetPointedTo(T) or T
	local found = struct:FindKeyValExact(key)

	if found then return found end

	local _, meta = metatypes.Get(T)

	if not meta or meta.Type ~= "table" then return false end

	for _, keyval in ipairs(meta:GetData()) do
		if keyval.key.Type == "string" and keyval.key:GetData() == "__index" then
			return keyval.val.Type == "table" and keyval.val:FindKeyValExact(key) or false
		end
	end

	return false
end

local is_subset_of

-- a struct, array or pointer in a struct is only made a cdata when it is read, so it is compared with the T of one
function shared.IsCDataFieldSubsetOf(val--[[#: TBaseType]], b--[[#: TBaseType]], visited--[[#: ComparedPairs | nil]])--[[#: (true, string | nil) | (false, Reason | string)]]
	if val.Type == "table" then
		for _, member in ipairs(b.Type == "union" and b:GetData() or {b}) do
			local T = get_cdata_type(member)

			if T and shared.IsSubsetOf(val, T, visited) then return true end
		end
	end

	return shared.IsSubsetOf(val, b, visited)
end

-- the hash of the key that last told two tables apart by a different literal string, like the Type of a kind of node. It
-- is most often what tells the next ones apart too, and when it is not they are compared as usual
local tag_hash = false--[[# as false | string]]

-- false until two tables were told apart
function shared.GetTagHash()--[[#: false | string]]
	return tag_hash
end

-- whether that key tells the tables, and what the first is a value of, apart. Most checks of tables are of two kinds of
-- nodes, which this is a lot cheaper for than comparing them
local function has_other_tag(a--[[#: TTable]], b--[[#: TTable]])--[[#: boolean]]
	if not tag_hash then return false end

	local bkeyval = b.literal_data_cache[tag_hash]
	local bval = bkeyval and bkeyval.val

	if not bval or bval.Type ~= "string" or not bval:IsLiteral() then return false end

	for _ = 1, 10 do
		-- what is a subset whatever the fields are
		if a:IsSuppressed() or b:GetMetaTable() == a then return false end

		local akeyval = a.literal_data_cache[tag_hash]
		local aval = akeyval and akeyval.val

		if
			not aval or
			aval.Type ~= "string" or
			not aval:IsLiteral() or
			aval:GetData() == bval:GetData()
		then
			return false
		end

		local contract = a:GetContract()

		if not contract or contract == a then return true end

		if contract.Type ~= "table" then return false end

		a = contract
	end

	return false
end

-- tables and unions can be made of themselves, like a type whose fields are a union of it and others. A pair that
-- is being compared already is a subset where it comes up again, and what a check found is kept for the rest of
-- it, so it does not compare the same pairs over and over
local function subset_cached(
	a--[[#: TBaseType]],
	b--[[#: TBaseType]],
	visited--[[#: ComparedPairs | nil]],
	max_length--[[#: nil | number]]
)--[[#: (true, string | nil) | (false, Reason | string)]]
	if a == b then return true end

	if
		max_length or
		(
			a.Type ~= "table" and
			a.Type ~= "union"
		)
		or
		(
			b.Type ~= "table" and
			b.Type ~= "union"
		)
	then
		return is_subset_of(a, b, visited, max_length)
	end

	if
		error_messages.quiet and
		a.Type == "table" and
		b.Type == "table" and
		has_other_tag(a, b)
	then
		return false, error_messages.subset(a, b)
	end

	visited = visited or {}
	local results = visited[a]

	if not results then
		results = {}
		visited[a] = results
	end

	local result = results[b]

	if result == true then return true end

	if result ~= nil then return false, result end

	results[b] = true
	local ok, reason = is_subset_of(a, b, visited)

	if not ok then results[b] = reason end

	return ok, reason
end

do
	-- false outside of a check, "quiet" while a check runs without keeping reasons, "loud" while one that failed runs
	-- again for its reason
	local mode = false--[[# as false | "quiet" | "loud"]]

	-- a check runs quietly first, as most that fail are tries that are not reported (one member of a union among
	-- others, a narrowing that compares). One that fails runs again for the reason, which is then what it says
	function shared.IsSubsetOf(
		a--[[#: TBaseType]],
		b--[[#: TBaseType]],
		visited--[[#: ComparedPairs | nil]],
		max_length--[[#: nil | number]]
	)--[[#: (true, string | nil) | (false, Reason | string)]]
		if mode then return subset_cached(a, b, visited, max_length) end

		if a == b then return true end

		mode = "quiet"
		error_messages.quiet = true
		local ok, reason = subset_cached(a, b, visited, max_length)
		error_messages.quiet = false

		if ok then
			mode = false
			return ok, reason
		end

		mode = "loud"
		-- what the quiet check found of pairs has no reasons
		ok, reason = subset_cached(a, b, nil, max_length)
		mode = false
		return ok, reason
	end

	-- whether a is a subset of b, for a caller that does not say why it is not
	function shared.IsSubsetOfWithoutReason(a--[[#: TBaseType]], b--[[#: TBaseType]])--[[#: boolean]]
		if mode then return subset_cached(a, b) and true or false end

		if a == b then return true end

		mode = "quiet"
		error_messages.quiet = true
		local ok = subset_cached(a, b)
		error_messages.quiet = false
		mode = false
		return ok and true or false
	end

	-- whether what a can be is some of what b can be. unchecked_nil says what a type accepts, a value that is nil is
	-- still not a table, which is what the narrowing asks
	function shared.IsValueSubsetOf(a--[[#: TBaseType]], b--[[#: TBaseType]])--[[#: boolean]]
		comparing_values = comparing_values + 1
		local ok = shared.IsSubsetOfWithoutReason(a, b)
		comparing_values = comparing_values - 1
		return ok
	end
end

-- whether it is the type or a value of it
local function is_of_class(a--[[#: TBaseType]], b--[[#: TBaseType]])--[[#: boolean]]
	if a.Type ~= "table" or b.Type ~= "table" then return false end

	b = type_of_value(b)
	local contract = a:GetContract()
	return is_same_class(a, b) or
		contract and
		contract.Type == "table" and
		is_same_class(contract, b) or
		false
end

-- whether a is a subset of one of the members of the union. When it is not, the member that failed deepest is the one it
-- nearly was, the others only say that they differ. members is what GetResolvedData gives of the union, for one that
-- looks for many types in it, as it can be a new list each time. index is where it is in the union it is a member of, as two
-- versions of a union, like one before and after its file was analyzed again, have the same order
local function is_subset_of_member(
	a--[[#: TBaseType]],
	b--[[#: TUnion]],
	visited--[[#: ComparedPairs | nil]],
	members--[[#: List<|TBaseType|> | nil]],
	index--[[#: number | nil]]
)--[[#: (true, nil) | (false, Reason)]]
	-- a literal that the union has is found by its hash
	if a.Hash and b.literal_data_cache[a.Hash] ~= nil then return true end

	members = members or b:GetResolvedData()
	local same = index and members[index]

	if same and is_of_class(a, same) then return true end

	-- the same table, or the type that it is a value of, is often in both, and comparing it with the others before it is most
	-- of the work
	for _, obj in ipairs(members) do
		if obj == a then return true end
	end

	for _, obj in ipairs(members) do
		if is_of_class(a, obj) then return true end
	end

	-- a copy is most likely one of what it was copied from
	if a.Type == "table" then
		for _, obj in ipairs(members) do
			if
				obj.Type == "table" and
				a:GetOrigin() == obj:GetOrigin() and
				shared.IsSubsetOf(a, obj, visited)
			then
				return true
			end
		end
	end

	local closest--[[#: Reason | nil]]
	local closest_depth = 1

	for _, obj in ipairs(members) do
		local ok, reason = shared.IsSubsetOf(a, obj, visited)

		if ok then return true end

		if not error_messages.quiet then
			local depth = error_messages.ReasonDepth(reason)

			if depth > closest_depth then
				-- only a reason has a depth
				closest = reason--[[# as Reason]]
				closest_depth = depth
			end
		end
	end

	if closest then
		return false, error_messages.because(error_messages.subset(a, b), closest)
	end

	return false, error_messages.subset(a, b)
end

function is_subset_of(
	a--[[#: TBaseType]],
	b--[[#: TBaseType]],
	visited--[[#: ComparedPairs | nil]],
	max_length--[[#: nil | number]]
)--[[#: (true, string | nil) | (false, Reason | string)]]

	if b.Type == "deferred" then b = b:Unwrap() end

	if b.Type == "deferred" then
		local unwrapped = b:Unwrap()

		if unwrapped == b then return false, "deferred type could not be unwrapped" end

		b = unwrapped
	end

	if a.Type == "any" then return true end

	while b.Type == "tuple" and a.Type ~= "tuple" do
		local first = b:GetWithNumber(1)

		if not first then return false, error_messages.subset(a, b) end

		b = first
	end

	if b.Type == "any" then return true end

	if a.Type == "number" then
		if b.Type == "union" then return is_subset_of_member(a, b, visited) end

		if b.Type == "range" then
			if a.Data and a.Data >= b:GetMin() and a.Data <= b:GetMax() then
				return true
			end

			return false, error_messages.subset(a, b)
		end

		if b.Type ~= "number" then return false, error_messages.subset(a, b) end

		if not b.Data or a.Data == b.Data or a:IsNan() and b:IsNan() then return true end

		return false, error_messages.subset(a, b)
	end

	if a.Type == "deferred" then
		local unwrapped = a:Unwrap()

		if unwrapped == a then return false, "deferred type could not be unwrapped" end

		return shared.IsSubsetOf(unwrapped, b, visited)
	end

	if a.Type == "string" then
		if b.Type == "union" then return is_subset_of_member(a, b, visited) end

		if b.Type ~= "string" then return false, error_messages.subset(a, b) end

		if b.PatternContract then
			if not a.Data then
				-- TODO: this is not correct, it should be .Data but I have not yet decided this behavior yet
				if a.PatternContract == b.PatternContract then return true end

				return false, error_messages.string_pattern_type_mismatch(a)
			end

			if a.Data:find(b.PatternContract) then return true end

			return false, error_messages.string_pattern_match_fail(a, b.PatternContract)
		end

		if not b.Data or a.Data == b.Data then return true end

		return false, error_messages.subset(a, b)
	end

	if a.Type == "symbol" then
		if b.Type == "union" then
			local ok, reason = is_subset_of_member(a, b, visited)

			if not ok and a:IsNil() and shared.IsNilUnchecked() then return true end

			return ok, reason
		end

		if b.Type ~= "symbol" or a.Data ~= b.Data then
			if a:IsNil() and shared.IsNilUnchecked() then return true end

			return false, error_messages.subset(a, b)
		end

		return true
	end

	if a.Type == "table" then
		if a:IsSuppressed() then return true, "suppressed" end

		do
			local contract = a:GetContract()

			if contract and contract ~= a then
				if contract == b then return true, "same contract" end

				local ok, err = shared.IsSubsetOf(contract, b, visited, max_length)

				if ok then return true, "contract is subset" end
			end
		end

		do
			local a_lua_type = a.GetLuaType and a:GetLuaType()
			local b_lua_type = b.GetLuaType and b:GetLuaType()

			if a_lua_type == "cdata" and b_lua_type == "cdata" then
				local a_nullable = not is_non_nullable(a)
				local b_nullable = not is_non_nullable(b)

				-- b is explicitly non-nullable, a is nullable or unknown (defaults to nullable)
				if not b_nullable and a_nullable then
					return false, error_messages.subset(a, b)
				end
			end
		end

		if b.Type == "table" then
			if is_of_class(a, b) then return true, "same type" end

			local ok, err = a:IsSameUniqueType(b)

			if not ok then return ok, err end

			if b:GetMetaTable() and b:GetMetaTable() == a then
				return true, "same metatable"
			end

			if not shared.HasMetaTableOf(a, b) then
				return false, error_messages.metatable_subset(a, b)
			end

			if a:IsEmpty() then
				if b:CanBeEmpty() or shared.IsNilUnchecked() then
					return true, "can be empty"
				end

				for _, bkeyval in ipairs(b:GetData()) do
					if not bkeyval.val:CanBeNil() then
						local _, reason = a:FindKeyValExact(bkeyval.key)
						return false, error_messages.because(error_messages.subset(a, b), assert(reason))
					end
				end

				return false, error_messages.subset(a, b)
			end

			-- a field that both have as a different literal string, like the Type of a kind of node, tells most tables
			-- apart before every field is compared
			for _, bkeyval in ipairs(b:GetData()) do
				local bval = bkeyval.val

				if bval.Type == "string" and bval:IsLiteral() and bkeyval.key.Type == "string" then
					local akeyval = a:FindKeyValExact(bkeyval.key)
					local aval = akeyval and akeyval.val

					if aval and aval.Type == "string" and aval:IsLiteral() and aval:GetData() ~= bval:GetData() then
						tag_hash = bkeyval.key.Hash--[[# as false | string]]
						return false, error_messages.table_literal(akeyval.key, aval, bval)
					end
				end
			end

			for _, bkeyval in ipairs(b:GetData()) do
				-- Skip __may_be_null for all tables (cdata nullability is handled separately)
				if bkeyval.key:GetData() == "__may_be_null" then goto continue_field end

				do
					local akeyval, reason = a:FindKeyValExact(bkeyval.key)

					if not akeyval then akeyval = find_in_index(a, bkeyval.key) or akeyval end

					local in_cdata = not akeyval and shared.FindInCData(a, bkeyval.key)

					if in_cdata then akeyval = in_cdata end

					-- a key that can be nil does not have to be there, which is any key where nil is not checked
					if not akeyval then
						if bkeyval.val:CanBeNil() or shared.IsNilUnchecked() then goto continue_field end

						return false, error_messages.because(error_messages.subset(a, b), assert(reason))
					end

					a:PushSuppress()
					local ok, err

					if in_cdata then
						ok, err = shared.IsCDataFieldSubsetOf(akeyval.val, bkeyval.val, visited)
					else
						ok, err = shared.IsSubsetOf(akeyval.val, bkeyval.val, visited)
					end

					a:PopSuppress()

					if not ok then
						return false,
						error_messages.because(
							error_messages.table_subset(akeyval.key),
							err
						)
					end

					-- a key like number or string is the key of every entry it covers, except of the ones that b has a key
					-- of their own for
					if a:GetData()[2] and (bkeyval.key.Type == "union" or not bkeyval.key:IsLiteral()) then
						for _, other in ipairs(a:GetData()) do
							if
								other ~= akeyval and
								not (other.val.Type == "symbol" and other.val:IsNil()) and
								shared.IsSubsetOfWithoutReason(other.key, bkeyval.key) and
								b:FindKeyValWide(other.key) == bkeyval
							then
								a:PushSuppress()
								local ok, err = shared.IsSubsetOf(other.val, bkeyval.val, visited)
								a:PopSuppress()

								if not ok then
									return false,
									error_messages.because(error_messages.table_subset(other.key), err)
								end
							end
						end
					end
				end

				::continue_field::
			end

			if b:IsNumericallyIndexed() and not a:IsNumericallyIndexed() then
				-- a table that has a list part and fields too, like a node that is a list of nodes, is a list. What takes a
				-- list does not read the fields
				local list_part = false

				for _, akeyval in ipairs(a:GetData()) do
					if akeyval.key:IsNumeric() then
						list_part = true

						break
					end
				end

				if not list_part then
					for _, akeyval in ipairs(a:GetData()) do
						if not akeyval.key:IsNumeric() then
							return false,
							error_messages.because(error_messages.subset(a, b), error_messages.key_not_in_contract(akeyval.key, b))
						end
					end

					return false, error_messages.subset(a, b)
				end
			end

			return true, "all is equal"
		elseif b.Type == "union" then
			return is_subset_of_member(a, b, visited)
		end

		return false, error_messages.subset(a, b)
	end

	if a.Type == "tuple" then
		if a == b then return true end

		if a:IsSuppressed() then return true end

		if a.Remainder then
			local t = a:GetWithNumber(1)

			if t and t.Type == "any" and #a:GetData() == 0 then return true end
		end

		if b.Type == "union" then return is_subset_of_member(a, b, visited) end

		do
			local t = a:GetWithNumber(1)

			if t and t.Type == "any" and b.Type == "tuple" and b:IsEmpty() then
				return true
			end
		end

		if b.Type == "table" then
			if not b:IsNumericallyIndexed() then
				return false, error_messages.numerically_indexed(b)
			end
		end

		if b.Type ~= "tuple" then return false, error_messages.subset(a, b) end

		local len = max_length or math.max(a:GetMinimumLength(), b:GetMinimumLength())

		for i = 1, len do
			local a_val, err = a:GetWithNumber(i)

			if not a_val then return false, error_messages.subset(a, b, err) end

			local b_val, err = b:GetWithNumber(i)

			if not b_val and a_val.Type == "any" then break end

			if not b_val then
				return false, error_messages.because(error_messages.table_index(b, i), err)
			end

			a:PushSuppress()
			local ok, reason = shared.IsSubsetOf(a_val, b_val, visited)
			a:PopSuppress()

			if not ok then
				return false, error_messages.because(error_messages.subset(a_val, b_val), reason)
			end
		end

		return true
	end

	if a.Type == "union" then
		if a:IsSuppressed() then return true, "suppressed" end

		if a:IsEmpty() then
			return false,
			error_messages.because(error_messages.subset(a, b), {"union is empty"})
		end

		-- a union of functions is a set of overloads, a function of b's type when one of them is
		if b.Type == "function" or b.Type == "union" and b:HasType("function") then
			local overloads = true

			for _, a_val in ipairs(a:GetData()) do
				if a_val.Type ~= "function" then
					overloads = false

					break
				end
			end

			if overloads then
				local reasons = {}--[[# as Reason]]

				for _, a_val in ipairs(a:GetData()) do
					local ok, reason = shared.IsSubsetOf(a_val, b, visited)

					if ok then return true end

					table.insert(reasons, reason)
				end

				return false, error_messages.because(error_messages.subset(a, b), reasons)
			end
		end

		-- a deferred member is the members of what it refers to
		local members = b.Type == "union" and b:GetResolvedData() or nil

		for i, a_val in ipairs(a:GetResolvedData()) do
			a:PushSuppress()
			local ok, reason

			-- a deferred member that is not resolved yet is only found by being the same one
			if b.Type == "union" then
				ok, reason = is_subset_of_member(a_val, b, visited, members, i)
			else
				ok, reason = shared.IsSubsetOf(a_val, b, visited)
			end

			a:PopSuppress()

			if not ok then
				return false, error_messages.because(error_messages.subset(a_val, b), reason)
			end
		end

		return true
	end

	-- an integer is a cdata and never a number, int64_t and uint64_t are each the integers of their range
	if a.Type == "integer" then
		if b.Type == "union" then return is_subset_of_member(a, b, visited) end

		-- a box of a narrower type, uint8_t(3), is an int64 to everything but tostring
		if
			b.Type ~= "integer" or
			a.CType ~= b.CType and
			(
				b.CType ~= "int64" or
				a.CType == "uint64"
			)
		then
			return false, error_messages.subset(a, b)
		end

		if a.Min >= b.Min and a.Max <= b.Max then return true end

		return false, error_messages.subset(a, b)
	end

	if a.Type == "range" then
		if b.Type == "union" then return is_subset_of_member(a, b, visited) end

		if b.Type == "number" and not b.Data then return true end

		if b.Type ~= "range" then return false, error_messages.subset(a, b) end

		if a:GetMin() >= b:GetMin() and a:GetMax() <= b:GetMax() then return true end

		return false, error_messages.subset(a, b)
	end

	if a.Type == "function" then
		if b.Type == "union" then return is_subset_of_member(a, b, visited) end

		if b.Type ~= "function" then return false, error_messages.subset(a, b) end

		local a_input = a:GetInputSignature()
		local b_input = b:GetInputSignature()
		-- a function that takes fewer parameters ignores the rest of the arguments it is given
		local max_length = nil--[[# as nil | number]]

		if not a_input.Remainder and not a_input:HasVariadicElement() then
			local count = #a_input:GetData()

			if count < b_input:GetMinimumLength() or count < #b_input:GetData() then
				max_length = count
			end
		end

		local ok, reason = shared.IsSubsetOf(a_input, b_input, visited, max_length)

		if not ok then
			return false,
			error_messages.because(error_messages.subset(a_input, b_input), reason)
		end

		local a_output = a:GetOutputSignature()
		local b_output = b:GetOutputSignature()


		ok, reason = shared.IsSubsetOf(a_output, b_output, visited)

		if
			not ok and
			(
				(
					not b:IsCalled() and
					not b:IsExplicitOutputSignature()
				)
				or
				(
					not a:IsCalled() and
					not a:IsExplicitOutputSignature()
				)
			)
		then
			return true
		end

		if not ok then
			return false,
			error_messages.because(error_messages.subset(a_output, b_output), reason)
		end

		return true
	end

	do -- base
		return false, error_messages.subset(a, b)
	end
end

function shared.LogicalComparison(l--[[#: TBaseType]], r--[[#: TBaseType]], op--[[#: string]], env--[[#: nil | "runtime" | "typesystem"]])
	if l.Type == "any" then
		if op == "==" then return true -- TODO: should be nil (true | false)?
		end

		return false, error_messages.binary(op, l, r)
	end

	if l.Type == "function" then
		if op == "==" then
			local ok = shared.Equal(l, r)
			return ok
		end

		return false, error_messages.binary(op, l, r)
	end

	if l.Type == "symbol" then
		if op == "==" then return l.Data == r.Data end

		return false, error_messages.binary(op, l, r)
	end

	if l.Type == "string" then
		local a, b = l, r

		if b.Type ~= "string" then return false, error_messages.binary(op, a, b) end

		if not a.Data or not b.Data then return nil end -- undefined comparison, nil is the same as true | false
		if op == ">" then
			return a.Data > b.Data
		elseif op == "<" then
			return a.Data < b.Data
		elseif op == "<=" then
			return a.Data <= b.Data
		elseif op == ">=" then
			return a.Data >= b.Data
		elseif op == "==" then
			return a.Data == b.Data
		end

		return false, error_messages.binary(op, a, b)
	end

	if l.Type == "table" then
		if op == "==" then
			if env == "runtime" then
				if r.Type == "table" and l:GetReferenceId() and r:GetReferenceId() then
					return l:GetReferenceId() == r:GetReferenceId()
				end

				return nil
			elseif env == "typesystem" then
				return shared.IsSubsetOf(l, r) and shared.IsSubsetOf(r, l)
			end
		end

		return false, error_messages.binary(op, l, r)
	end

	return false, error_messages.binary(op, l, r)
end

return shared
