--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
local setmetatable = _G.setmetatable
local getmetatable = _G.getmetatable
local shared = require("nattlua.types.shared")
local tostring = _G.tostring
local META = require("nattlua.types.base")()
-- a type of any kind, which the code tells apart by its Type
--[[#local type { TypeObject, CopyMap } = import("~/nattlua/types/type_object.lua")]]
--[[#local type TBaseType = TypeObject]]
--[[#type META.@Name = "TDeferred"]]
--[[#local type TDeferred = META.@SelfArgument]]
--[[#type TDeferred.Type = "deferred"]]
META:GetSet("Reference", false--[[# as false | TBaseType]])

-- it is resolved only by its declaration being assigned (see assignment.lua), not by the variable it is held in:
-- given to a type function it is held by that function's argument, which is not the type it is the reference of
function META:Unwrap()--[[#: TypeObject]]
	local ref = self:GetReference()

	if not ref or ref == self then return self end

	if ref.Type == "deferred" then return ref:Unwrap() end

	return ref
end

function META:IsResolved()--[[#: boolean]]
	local ref = self:GetReference()
	return ref and ref ~= self or false
end

function META:IsTruthy()--[[#: boolean]]
	local unwrapped = self:Unwrap()

	if unwrapped == self then return true end

	return unwrapped:IsTruthy()
end

function META:IsFalsy()--[[#: boolean]]
	local unwrapped = self:Unwrap()

	if unwrapped == self then return false end

	return unwrapped:IsFalsy()
end

function META:IsCertainlyTrue()--[[#: boolean]]
	local unwrapped = self:Unwrap()

	if unwrapped == self then return true end

	return unwrapped:IsCertainlyTrue()
end

function META:IsCertainlyFalse()--[[#: boolean]]
	local unwrapped = self:Unwrap()

	if unwrapped == self then return false end

	return unwrapped:IsCertainlyFalse()
end

function META:__tostring()--[[#: string]]
	local unwrapped = META.Unwrap(self)

	if unwrapped == self then return "deferred reference*" end

	return tostring(unwrapped)
end

function META:GetLuaType()--[[#: string]]
	local unwrapped = self:Unwrap()

	if unwrapped == self then return "deferred" end

	return unwrapped:GetLuaType()
end

function META:IsNil()--[[#: boolean]]
	local unwrapped = self:Unwrap()

	if unwrapped == self then return false end

	return unwrapped:IsNil()
end

function META:CanBeNil()--[[#: boolean]]
	local unwrapped = self:Unwrap()

	if unwrapped == self then return true end -- assume nil if not resolved?
	return unwrapped:CanBeNil()
end

function META:IsCertainlyNil()--[[#: boolean]]
	local unwrapped = self:Unwrap()

	if unwrapped == self then return false end

	return unwrapped:IsCertainlyNil()
end

function META:IsCertainlyNotNil()--[[#: boolean]]
	local unwrapped = self:Unwrap()

	if unwrapped == self then return false end

	return unwrapped:IsCertainlyNotNil()
end

-- once it is known what it is, it is that. Before that every copy is the same reference, so that resolving it resolves
-- what was made with it
function META:Copy(map--[[#: CopyMap | nil]], copy_tables--[[#: boolean | nil]])--[[#: TypeObject]]
	local unwrapped = self:Unwrap()

	if unwrapped ~= self then return unwrapped:Copy(map, copy_tables) end

	return self
end

function META:CopyForReturn(map--[[#: CopyMap | nil]])--[[#: TypeObject]]
	local unwrapped = self:Unwrap()

	if unwrapped ~= self then return unwrapped:CopyForReturn(map) end

	return self
end

function META:GetFirstValue()--[[#: TypeObject]]
	local unwrapped = self:Unwrap()

	if unwrapped ~= self then return unwrapped:GetFirstValue() end

	return self
end

function META:IsLiteral()--[[#: boolean]]
	local unwrapped = self:Unwrap()

	if unwrapped ~= self then return unwrapped:IsLiteral() end

	return false
end

function META:Widen()--[[#: TypeObject]]
	local unwrapped = self:Unwrap()

	if unwrapped ~= self then return unwrapped:Widen() end

	return self
end

function META:CopyLiteralness(obj--[[#: TypeObject]], map--[[#: CopyMap | nil]])--[[#: TypeObject]]
	local unwrapped = self:Unwrap()

	if unwrapped ~= self then return unwrapped:CopyLiteralness(obj, map) end

	return self
end

function META:Set(key--[[#: TBaseType]], val--[[#: TBaseType]])--[[#: (true, nil) | (false, Reason)]]
	local unwrapped = self:Unwrap()

	if unwrapped == self then
		return false, {"cannot set on unresolved deferred reference"}
	end

	return unwrapped:Set(key, val)
end

function META:Get(key--[[#: TBaseType]])--[[#: (TBaseType, nil) | (false, Reason)]]
	local unwrapped = self:Unwrap()

	if unwrapped == self then
		return false, {"cannot get from unresolved deferred reference"}
	end

	return unwrapped:Get(key)
end

-- analyzed for each key, so that a method of it is that method
function META:__index(key--[[#: ref any]])
	if key == "Type" then
		local unwrapped = META.Unwrap(self)

		if unwrapped ~= self then return unwrapped.Type end

		return "deferred"
	end

	if META[key] then return META[key] end

	local unwrapped = META.Unwrap(self)

	-- a method of the kind it refers to is given this and not what it refers to, which the self of it does not say
	if unwrapped ~= self then return (unwrapped--[[# as any]])[key] end
end

function META.New(name--[[#: string | nil]])--[[#: TDeferred]]
	-- it has none of the fields that a type has, what it is to be is read from what it refers to
	return META.NewObject(
		{
			Type = "deferred",
			Reference = false,
			Upvalue = false,
			DerivedKey = false,
		}--[[# as any]]
	)
end

return {
	TDeferred = TDeferred,
	Deferred = META.New,
}
