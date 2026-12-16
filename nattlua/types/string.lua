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
--[[#local type TBaseType = TypeObject]]
META.Type = "string"
--[[#type META.@Name = "TString"]]
--[[#local type TString = META.@SelfArgument]]
--[[#type TString.Type = "string"]]
--[[#type TString.lua_compiler = false | string]]
-- where the text of a literal string is written: the token of it, or when it is made of the text of more, a list
-- of the tokens and the text that has no token (a number, or a string that was not written). It is what a name
-- that is built from strings is renamed by. It is not part of what a string is, which does not know about it when
-- it is compared
--[[#type TString.Provenance = false | any]]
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

function META:GetHashForMutationTracking()
	if self.Data then return self.Hash end

	local upvalue = self:GetUpvalue()

	if upvalue then return upvalue:GetHashForMutationTracking() end

	return self
end

function META:Copy()--[[#: TString]]
	local copy = new(self.Data or nil, self.PatternContract or nil, self.Hash)
	copy.MetaTable = self:GetMetaTable()
	copy:CopyInternalsFrom(self)
	copy.lua_compiler = self.lua_compiler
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
		Contract = false,
		MetaTable = false,
		Hash = hash or compute_hash(data, pattern),
		lua_compiler = false,
		Provenance = false,
	}
end

do
	META:GetSet("MetaTable", false--[[# as TBaseType | false]])

	function META:GetMetaTable()
		local contract = self:GetContract()

		if contract and contract.MetaTable then return contract.MetaTable end

		return self.MetaTable
	end
end

function META.New(data--[[#: string | nil]], pattern--[[#: string | nil]])
	local self = new(data, pattern)
	-- analyzer might be nil when strings are made outside of the analyzer, like during tests
	local analyzer = context:GetCurrentAnalyzer()

	if analyzer then
		self.MetaTable = analyzer.default_environment.typesystem.string_metatable
	end

	return self
end

function META:IsLiteral()
	return self.Data ~= false and self.PatternContract == false
end

function META:Widen()
	if self.PatternContract then return self end

	return META.New()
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
local function add_parts(obj--[[#: any]], text--[[#: string]], parts--[[#: List<|any|>]])
	local provenance = obj.Provenance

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

local cache--[[#: Map<|string, TBaseType|>]] = {}
return {
	TString = TString,
	String = function(data--[[#: string | nil]])
		return META.New()
	end,
	LString = function(str--[[#: string]])
		return META.New(str)
	end,
	StringPattern = function(str--[[#: string]])
		return META.New(nil, str)
	end,
	-- the string that is the text of two that are known, where the text of each is written is where it is of the new
	LStringConcat = function(l--[[#: any]], r--[[#: any]], left--[[#: string | number]], right--[[#: string | number]])
		local str = META.New(left .. right)

		if l.Provenance or r.Provenance then
			local parts = {}
			add_parts(l, left .. "", parts)
			add_parts(r, right .. "", parts)
			str.Provenance = parts
		end

		return str
	end,
	ConstString = function(str--[[#: string]])
		if cache[str] then return cache[str] end

		local obj = META.New(str)
		cache[str] = obj
		return obj
	end,
	-- the strings have the metatable of the analyzer they were made in, which they keep alive
	ClearConstStringCache = function()
		cache = {}
	end,
	LStringNoMeta = function(data--[[#: string]])
		return new(data)
	end,
}
