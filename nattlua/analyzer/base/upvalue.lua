--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]
--[[#local type { TypeObject, TTable } = import("~/nattlua/types/type_object.lua")]]
--[[#local type { Node, LexicalScope, VariableMutator, MutationKey, RefinementPath, TupleSource } = import("~/nattlua/analyzer/forward.lua")]]
local current_environment = require("nattlua.analyzer.base.current_environment")
local class = require("nattlua.other.class")
local tostring = _G.tostring
local assert = _G.assert
local table_insert = _G.table.insert
local table_remove = _G.table.remove
local setmetatable = _G.setmetatable
local META = class.CreateTemplate("upvalue")
--[[#type META.@Name = "TUpvalue"]]
--[[#type META.@SelfArgument = {
	Type = "upvalue",
	mutator = VariableMutator,
	-- the one that declares it
	statement = nil | false | Node,
	-- the tables that have a field that is keyed by the variable, and the key
	key_users = false | Map<|TTable, TypeObject|>,
	-- what refinement.lua keeps of the variable
	RefinementPath = false | RefinementPath,
	-- the any it was given when nothing was known of what a function assigned to it
	placeholders = false | Map<|TypeObject, true|>,
	-- how many times it was given a value, narrowing it is not one
	write_count = number,
}]]
--[[#local type TUpvalue = META.@SelfArgument]]
--[[#type META.TUpvalue = TUpvalue]]
-- the keys of what the variable is with a number added (i + 1, i - 1), until it is given another value
--[[#type TUpvalue.derived_keys = false | Map<|string, {Type = "derived", upvalue = TUpvalue, offset = number, name = string}|>]]
-- the value of a literal, the symbols as the tables that they are, and what an unknown key is kept in or itself
--[[#type MutationKey = string | number | {Type = "true" | "false" | "nil"} | TypeObject | TUpvalue | {
	Type = "derived",
	upvalue = TUpvalue,
	offset = number,
	name = string,
}]]
META:GetSet("Value", false--[[# as TypeObject]])
META:GetSet("Key", false--[[# as string]])
META:IsSet("Immutable", false--[[# as boolean]])
META:GetSet("Position", 0)
META:GetSet("Shadow", false--[[# as false | TUpvalue]])
META:GetSet("Scope", false--[[# as LexicalScope]])
META:GetSet("UseCount", 0)
META:GetSet("RuntimeUseCount", 0)
META:GetSet("TypesystemUseCount", 0)
-- what declares it, the name of a local function is a token
META:GetSet("Identifier", false--[[# as nil | false | Node | Token]])
-- the parameter that the variable is the value of while the function is analyzed for a call, as the
-- variable that is made for every call is another than the one of the parameter in its signature
META:GetSet("ParameterNode", false--[[# as false | Node]])
META:IsSet("FromForLoop", false--[[# as boolean]])
-- the type the variable is declared with, local x: T or a parameter x: T, which what is assigned to it is checked
-- against. The type of what it was last given is not, an instance of a class is not declared as the class
META:GetSet("DeclaredContract", false--[[# as false | TypeObject]])

function META:__tostring()
	return "[" .. tostring(self.Scope) .. ":" .. tostring(self.Position) .. ":" .. self.Key .. ":" .. tostring(self:GetValue()) .. "]"
end

function META:GetHashForMutationTracking()--[[#: TUpvalue]]
	return self
end

local context = require("nattlua.analyzer.context")

local function increment_use_count(self--[[#: TUpvalue]])
	self.UseCount = self.UseCount + 1
	local analyzer = context:GetCurrentAnalyzer()

	if analyzer then
		local env = current_environment.GetCurrentAnalyzerEnvironment(analyzer)

		if env == "runtime" then
			self.RuntimeUseCount = self.RuntimeUseCount + 1
		elseif env == "typesystem" then
			self.TypesystemUseCount = self.TypesystemUseCount + 1
		end
	end
end

function META:GetValue()--[[#: TypeObject]]
	increment_use_count(self)
	return self.Value
end

do
	-- Tables remember what they know about t[k] per key, and for a wide key (any, string, number)
	-- that is the variable k. Assigning to k makes it another key, so the tables that know something
	-- about t[k] have to be told that it no longer holds.
	function META:RegisterKeyUser(tbl--[[#: TTable]], key--[[#: TypeObject]])
		self.key_users = self.key_users or setmetatable({}--[[# as Map<|TTable, TypeObject|>]], {__mode = "k"})
		self.key_users[tbl] = key
	end

	function META:InvalidateKeyUsers(new_key--[[#: TypeObject]], scope--[[#: LexicalScope]])
		if not self.key_users then return end

		for tbl in pairs(self.key_users) do
			tbl:InvalidateKey(self, new_key, scope)
		end
	end

	-- t[i - 1] is the same field each time i - 1 is computed, until i is given another value
	function META:GetDerivedKey(offset--[[#: number]])
		self.derived_keys = self.derived_keys or {}
		local name = tostring(offset)
		local key = self.derived_keys[name]

		if not key then
			key = {
				Type = "derived",
				upvalue = self,
				offset = offset,
				name = tostring(self:GetKey()) .. (offset < 0 and " - " or " + ") .. math.abs(offset),
			}
			self.derived_keys[name] = key
		end

		return key
	end

	function META:GetMutatedValue(scope--[[#: LexicalScope]])--[[#: TypeObject | nil]]
		self.UseCount = self.UseCount + 1
		return self.mutator:Resolve(scope, self)
	end

	function META:IsNarrowedIn(scope--[[#: LexicalScope]])--[[#: boolean]]
		return self.mutator:IsNarrowed(scope, self)
	end

	function META:Mutate(
		val--[[#: TypeObject]],
		scope--[[#: LexicalScope]],
		from_tracking--[[#: boolean | nil]],
		tuple_source--[[#: TupleSource | nil]],
		ends_with_function--[[#: boolean | nil]],
		left_loop--[[#: LexicalScope | nil]]
	)
		local other = val:GetUpvalue()

		-- a value that is of another variable, like the any of a tuple that two are given, is one of its own for this one,
		-- what the other is narrowed to is not what this is. A table or a function is the same one for both. One that can
		-- be shared, like the any of Any(), is not written to. An unknown key is the key of where it is kept, and the one
		-- of a field (local k = s.i) is not the variable's (see TNumber:GetHashForMutationTracking)
		if
			other ~= self and
			(
				other or
				val:IsShareable() or
				(
					val.Type == "number" or
					val.Type == "string" or
					val.Type == "any"
				)
				and
				not val:IsLiteral()
			)
			and
			val.Type ~= "table" and
			val.Type ~= "function" and
			val.Type ~= "tuple"
		then
			if val.Type == "union" then
				local source = val:GetTupleSourceUnion()
				val = val:Copy()

				if source then val:SetTupleSourceUnion(source.union, source.index) end
			else
				val = val:Copy()
			end
		end

		local analyzer = context:GetCurrentAnalyzer()

		if analyzer and analyzer.left_behind then
			analyzer.left_behind.written[self] = true
		end

		val:SetUpvalue(self)
		self.mutator:Track{
			scope = scope,
			value = val,
			from_tracking = from_tracking,
			tuple_source = tuple_source,
			ends_with_function = ends_with_function,
			left_loop = left_loop,
		}

		-- what i - 1 was before i was given another value is not what it is now
		if not from_tracking then
			self.derived_keys = false
			self.write_count = self.write_count + 1
		end
	end
end

-- the variable is given a copy of an any
function META:SetLastAsPlaceholder()
	local mutations = assert(self.mutator:Get())
	local given = assert(mutations[#mutations]).value

	if given.Type == "any" then
		self.placeholders = self.placeholders or {}
		self.placeholders[given] = true
	end
end

function META:IsPlaceholder(val--[[#: TypeObject]])--[[#: boolean]]
	return self.placeholders and self.placeholders[val] or false
end

local id = 0

function META.New(obj--[[#: TypeObject]], key--[[#: string]], scope--[[#: LexicalScope]])
	local self = META.NewObject{
		Type = "upvalue",
		Value = obj,
		Key = key,
		FromForLoop = false,
		DeclaredContract = false,
		Immutable = false,
		Shadow = false,
		Position = 0,
		Scope = scope,
		ParameterNode = false,
		mutator = require("nattlua.analyzer.mutator").Linear(),
		UseCount = 0,
		RuntimeUseCount = 0,
		TypesystemUseCount = 0,
		statement = false,
		key_users = false,
		RefinementPath = false,
		derived_keys = false,
		placeholders = false,
		write_count = 0,
	}
	id = id + 1
	return self
end

return META
