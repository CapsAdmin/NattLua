--ANALYZE
local tostring = tostring
local ipairs = _G.ipairs
local table = _G.table
local setmetatable = _G.setmetatable
local jit = _G.jit
--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
local error_messages = require("nattlua.error_messages")
local Number = require("nattlua.types.number").Number
local context = require("nattlua.analyzer.context")
local shared = require("nattlua.types.shared")
local META = require("nattlua.types.base")()
-- a type of any kind, which the code tells apart by its Type
--[[#local type { TypeObject } = import("~/nattlua/types/type_object.lua")]]
--[[#local type { MutationKey } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type TBaseType = TypeObject]]
--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]
META.Type = "string"
--[[#type META.@Name = "TString"]]
--[[#local type TString = META.@SelfArgument]]
--[[#type TString.Type = "string"]]
-- where the text of a literal string is written: the token of it, or when it is made of the text of more, a list
-- of the tokens and the text that has no token (a number, or a string that was not written). It is what a name
-- that is built from strings is renamed by. It is not part of what a string is, which does not know about it when
-- it is compared
--[[#type TString.Provenance = false | Token | List<|Token | string|>]]
META:GetSet("Data", false--[[# as string | false]])
META:GetSet("Hash", false--[[# as string]])
META:GetSet("PatternContract", false--[[# as false | string]])
local STRING_ID = "string"
local new

-- The hash is used as a key together with the hashes of other types (in unions and tables),
-- so it must not collide with the hash of a number, a symbol or a range.
-- Without the prefix "1", "true" and "nil" would have the same hash as 1, true and nil.
local function compute_hash(data--[[#: string | nil]], pattern--[[#: string | nil]])
	if pattern then return "$" .. pattern end

	if data then return "\"" .. data end

	return STRING_ID
end

function META:GetHashForMutationTracking()--[[#: MutationKey | nil]]
	if self.Data then return self.Hash end

	local upvalue = self:GetUpvalue()

	if upvalue then return upvalue:GetHashForMutationTracking() end

	-- an unknown string is the one value of where it is kept, see TNumber:GetHashForMutationTracking
	if self:IsShareable() then return nil end

	return self
end

function META:Copy()--[[#: TString]]
	local copy = new(self.Data or nil, self.PatternContract or nil, self.Hash)
	copy.Provenance = self.Provenance
	return copy
end

function META:__tostring()
	if self.PatternContract then return "$\"" .. self.PatternContract .. "\"" end

	if self.Data then return "\"" .. self.Data .. "\"" end

	return "string"
end

function META:Get(key--[[#: TBaseType]])--[[#: false, Reason]]
	return false, error_messages.index_string_attempt(self, key)
end

function new(data--[[#: string | nil]], pattern--[[#: string | nil]], hash--[[#: string | nil]])
	return META.NewObject{
		Type = "string",
		Data = data or false,
		PatternContract = pattern or false,
		TruthyFalsy = "truthy",
		Upvalue = false,
		DerivedKey = false,
		Hash = hash or compute_hash(data, pattern),
		Provenance = false,
	}
end

-- the methods of a string are the ones of the analyzer that asks for them, a string is not of an analyzer. One that
-- is asked outside of an analysis, like in a test, has none
function META:GetMetaTable()--[[#: TBaseType | false]]
	local analyzer = context:GetCurrentAnalyzer()
	return analyzer and analyzer.default_environment.typesystem.string_metatable or false
end

function META.New(data--[[#: string | nil]], pattern--[[#: string | nil]])
	return new(data, pattern)
end

-- what LString gives is one string for each text, which nothing writes to: a variable is given a copy of its own
-- (see TUpvalue:Mutate). A string that is written somewhere (Provenance) is one of its own
local literals = setmetatable({}--[[# as Map<|string, TString|>]], {__mode = "v"})
-- what String() gives is one string, like what LString gives
local shared_string = META.New()

function META:IsShareable()--[[#: boolean]]
	return self == shared_string or self.Data ~= false and literals[self.Data] == self
end

local function LString(str--[[#: string]])--[[#: TString]]
	local obj = literals[str]

	if obj then return obj end

	obj = META.New(str)
	literals[str] = obj
	return obj
end

function META:IsLiteral()--[[#: boolean]]
	return self.Data ~= false and self.PatternContract == false
end

function META:Widen()
	if self.PatternContract then return self end

	return shared_string
end

function META:CopyLiteralness(obj--[[#: TBaseType]])--[[#: TString]]
	local self = self:Copy()

	if obj.Type == "string" and obj.PatternContract then

	else
		if obj.Type == "union" then
			local str = obj:GetType("string")

			if str then if str.PatternContract then return self end end
		end

		if not obj:IsLiteral() then
			self.Data = false
			self.Provenance = false
			self.Hash = compute_hash(nil, self.PatternContract or nil)
		end
	end

	return self
end

-- the parts of the text of a string, which are the tokens it is written by when it is, and its text when it is not
local function add_parts(obj--[[#: TBaseType]], text--[[#: string]], parts--[[#: List<|Token | string|>]])
	-- a number has no place where its text is written as a string
	local provenance = obj.Type == "string" and obj.Provenance

	if not provenance then
		table.insert(parts, text)
	elseif provenance.is_token then
		table.insert(parts, provenance)
	else
		for _, part in ipairs(provenance) do
			table.insert(parts, part)
		end
	end
end

return {
	TString = TString,
	String = function()--[[#: TString]]
		return shared_string
	end,
	LString = LString,
	-- the string of the text of a token
	LStringOfToken = function(str--[[#: string]], token--[[#: Token]])
		local obj = META.New(str)
		obj.Provenance = token
		return obj
	end,
	StringPattern = function(str--[[#: string]])
		return META.New(nil, str)
	end,
	-- the string that is the text of two that are known, where the text of each is written is where it is of the new
	LStringConcat = function(l--[[#: TBaseType]], r--[[#: TBaseType]], left--[[#: string | number]], right--[[#: string | number]])
		if
			not (
				l.Type == "string" and
				l.Provenance
			)
			and
			not (
				r.Type == "string" and
				r.Provenance
			)
		then
			return LString(left .. right)
		end

		local str = META.New(left .. right)
		local parts = {}--[[# as List<|Token | string|>]]
		add_parts(l, left .. "", parts)
		add_parts(r, right .. "", parts)
		str.Provenance = parts
		return str
	end,
}
