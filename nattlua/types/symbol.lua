local type = type
local tostring = tostring
local setmetatable = _G.setmetatable
local error_messages = require("nattlua.error_messages")
local shared = require("nattlua.types.shared")
local META = require("nattlua.types.base")()
-- a type of any kind, which the code tells apart by its Type
--[[#local type { TypeObject } = import("~/nattlua/types/type_object.lua")]]
--[[#local type { MutationKey } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type TBaseType = TypeObject]]
-- what a symbol of the language has as its data, which is also the key that it is tracked by
local TRUE = {Type = "true"}
local FALSE = {Type = "false"}
local NIL = {Type = "nil"}
--[[#type META.@Name = "TSymbol"]]
--[[#local type TSymbol = META.@SelfArgument]]
--[[#type TSymbol.Type = "symbol"]]
META.Type = "symbol"
META:GetSet("Data", false--[[# as TRUE | FALSE | NIL | string]])
META:GetSet("Hash", ""--[[# as string]])

-- it is not allowed, and it is not an error of the analysis that this function throws when it is called
function META:SetData()
	(error--[[# as any]])("cannot mutate data")
end

function META:GetData()
	if self.Data == NIL then return nil end

	if self.Data == TRUE then return true end

	if self.Data == FALSE then return false end

	return self.Data--[[# as string]]
end

do
	local symbol_to_type = {
		[TRUE] = "boolean",
		[FALSE] = "boolean",
		[NIL] = "nil",
	}

	function META:GetLuaType()
		return symbol_to_type[self.Data] or type(self.Data)
	end
end

function META:__tostring()
	return tostring(self:GetData())
end

function META:GetHashForMutationTracking()--[[#: MutationKey | nil]]
	return self.Data
end

function META:Copy()--[[#: TSymbol]]
	local copy = self.New(self.Data)
	return copy
end

function META:IsNil()--[[#: boolean]]
	return self.Data == NIL
end

function META:CanBeNil()--[[#: boolean]]
	return self.Data == NIL
end

function META:IsCertainlyNil()--[[#: boolean]]
	return self.Data == NIL
end

function META:IsCertainlyNotNil()
	return self.Data ~= NIL
end

function META:IsBoolean()
	return self.Data == TRUE or self.Data == FALSE
end

function META:IsTrue()
	return self.Data == TRUE
end

function META:IsFalse()
	return self.Data == FALSE
end

function META:IsLiteral()--[[#: boolean]]
	return true
end

-- what Nil(), True() and False() give is one of each, which nothing writes to: a variable is given a copy of its own
-- (see TUpvalue:Mutate)
local shared_nil--[[#: TSymbol]]
local shared_true--[[#: TSymbol]]
local shared_false--[[#: TSymbol]]

function META:IsShareable()--[[#: boolean]]
	return self == shared_nil or self == shared_true or self == shared_false
end

function META.New(data--[[#: true | false | nil | TSymbol.Data]])
	if data == nil then data = NIL end

	if data == true then data = TRUE end

	if data == false then data = FALSE end

	local self = META.NewObject{
		Type = META.Type,
		Data = data,
		TruthyFalsy = (
				data == NIL or
				data == FALSE
			)
			and
			"falsy" or
			data == TRUE and
			"truthy" or
			"unknown",
		Upvalue = false,
		DerivedKey = false,
		Hash = data == NIL and
			"nil" or
			data == TRUE and
			"true" or
			data == FALSE and
			"false" or
			tostring(data),
	}
	return self
end

local Symbol = META.New
shared_nil = Symbol(NIL)
shared_true = Symbol(TRUE)
shared_false = Symbol(FALSE)
return {
	Symbol = Symbol,
	Nil = function()--[[#: TSymbol]]
		return shared_nil
	end,
	True = function()--[[#: TSymbol]]
		return shared_true
	end,
	False = function()--[[#: TSymbol]]
		return shared_false
	end,
	TSymbol = TSymbol,
}
