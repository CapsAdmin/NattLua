local setmetatable = _G.setmetatable
local error_messages = require("nattlua.error_messages")
local shared = require("nattlua.types.shared")
local META = require("nattlua.types.base")()
-- a type of any kind, which the code tells apart by its Type
--[[#local type { TypeObject } = import("~/nattlua/types/type_object.lua")]]
--[[#local type TBaseType = TypeObject]]
--[[#type META.@Name = "TAny"]]
--[[#local type TAny = META.@SelfArgument]]
--[[#type TAny.Type = "any"]]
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
	copy:CopyInternalsFrom(self)
	return copy
end

-- An unknown key can't be tracked by its value, but writes and reads through the same variable
-- (t[k] = t[k] or {}; t[k][x] = 1) are still the same key.
function META:GetHashForMutationTracking()
	local upvalue = self:GetUpvalue()

	if upvalue then return upvalue:GetHashForMutationTracking() end
end

function META:__tostring()
	return "any"
end

function META:IsNil()
	return false
end

function META:CanBeNil()
	return true
end

function META:IsLiteral()
	return false
end

function META.New()--[[#: TAny]]
	return META.NewObject{
		Type = "any",
		TruthyFalsy = "unknown",
		Data = false,
		Upvalue = false,
		Contract = false,
	}
end

return {
	TAny = TAny,
	Any = META.New,
}
