local setmetatable = _G.setmetatable
local error_messages = require("nattlua.error_messages")
local shared = require("nattlua.types.shared")
local META = require("nattlua.types.base")()
-- a type of any kind, which the code tells apart by its Type
--[[#local type { TypeObject } = import("~/nattlua/types/type_object.lua")]]
--[[#local type { MutationKey } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type TBaseType = TypeObject]]
--[[#type META.@Name = "TAny"]]
--[[#local type TAny = META.@SelfArgument]]
--[[#type TAny.Type = "any"]]
--[[#type TAny.FromError = boolean]]
META.Type = "any"

function META:Get(key--[[#: TBaseType]])--[[#: TBaseType]]
	return self
end

function META:Set(key--[[#: TBaseType]], val--[[#: TBaseType]])--[[#: true]]
	return true
end

-- an any of its own, which a variable can be narrowed through without narrowing others that had the same any
function META:Copy()--[[#: TAny]]
	local copy = META.New()
	copy.FromError = self.FromError
	return copy
end

-- what is left of an expression whose error was reported, so what is done with it does not report more
function META:IsFromError()--[[#: boolean]]
	return self.FromError
end

-- An unknown key can't be tracked by its value, but writes and reads through where it is kept are the same key
-- (t[k] = t[k] or {}; t[k][x] = 1), see TNumber:GetHashForMutationTracking
function META:GetHashForMutationTracking()--[[#: MutationKey | nil]]
	local upvalue = self:GetUpvalue()

	if upvalue then return upvalue:GetHashForMutationTracking() end

	if self:IsShareable() then return nil end

	return self
end

function META:__tostring()
	return "any"
end

function META:IsNil()--[[#: boolean]]
	return false
end

-- what Any() gives is one any, which nothing writes to: a variable is given a copy of its own (see TUpvalue:Mutate)
local shared_any--[[#: TAny]]
local error_any--[[#: TAny]]

function META:IsShareable()--[[#: boolean]]
	return self == shared_any or self == error_any
end

function META:CanBeNil()--[[#: boolean]]
	return true
end

function META:IsLiteral()--[[#: boolean]]
	return false
end

function META.New()--[[#: TAny]]
	return META.NewObject{
		Type = "any",
		TruthyFalsy = "unknown",
		Data = false,
		Upvalue = false,
		DerivedKey = false,
		FromError = false,
	}
end

shared_any = META.New()
error_any = META.New()
error_any.FromError = true

return {
	TAny = TAny,
	Any = function()--[[#: TAny]]
		return shared_any
	end,
	ErrorAny = function()--[[#: TAny]]
		return error_any
	end,
}
