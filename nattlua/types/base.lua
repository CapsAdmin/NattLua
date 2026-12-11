--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--ANALYZE
local assert = _G.assert
local tostring = _G.tostring
local setmetatable = _G.setmetatable
local error_messages = require("nattlua.error_messages")
local shared = require("nattlua.types.shared")
local class = require("nattlua.other.class")
return function()
	local META = class.CreateTemplate("base")
	--[[#type META.Type = string]]
	--[[#type META.@SelfArgument = {
		Type = string,
	}]]
	--[[#local type TBaseType = META.@SelfArgument]]
	-- a type of any kind, which the kinds can't name as kinds.lua imports them
	--[[#local type TypeObject = any]]
	--[[#type META.Type = string]]
	-- only the kinds that are compared by what they are have a hash
	--[[#type TBaseType.Hash = string | false | nil]]
	--[[#type TBaseType.suppress_depth = number | nil]]

	function META:IsNil()--[[#: boolean]]
		return false
	end

	function META:CanBeNil()--[[#: boolean]]
		return false
	end

	function META:GetLuaType()--[[#: string]]
		return self.Type
	end

	META:GetSet("Data", false--[[# as any]])

	do
		META:GetSet("TruthyFalsy", false--[[# as "truthy" | "falsy" | "unknown"]])

		function META:IsTruthy()--[[#: boolean]]
			return self.TruthyFalsy == "truthy" or self.TruthyFalsy == "unknown"
		end

		function META:IsFalsy()--[[#: boolean]]
			return self.TruthyFalsy == "falsy" or self.TruthyFalsy == "unknown"
		end

		function META:IsUncertain()--[[#: boolean]]
			return self:IsTruthy() and self:IsFalsy()
		end

		function META:IsCertainlyFalse()--[[#: boolean]]
			return self:IsFalsy() and not self:IsTruthy()
		end

		function META:IsCertainlyTrue()--[[#: boolean]]
			return self:IsTruthy() and not self:IsFalsy()
		end

		function META:IsCertainlyNil()--[[#: boolean]]
			return false
		end

		function META:IsCertainlyNotNil()--[[#: boolean]]
			return not self:CanBeNil()
		end
	end

	do
		function META:Copy(map--[[#: Map<|any, any|> | nil]], copy_tables--[[#: boolean | nil]])--[[#: TBaseType]]
			return self
		end

		function META:CopyForReturn(map--[[#: Map<|any, any|> | nil]])--[[#: TBaseType]]
			return self
		end

		function META:CopyInternalsFrom(obj--[[#: TypeObject]])
			self:SetContract(obj:GetContract())
		end
	end

	do -- token, expression and statement association
		META:GetSet("Upvalue", false--[[# as false | TUpvalue]])
	end

	function META:GetHashForMutationTracking()--[[#: any]]
		return nil
	end

	do
		function META:IsLiteral()--[[#: boolean]]
			return false
		end

		function META:Widen()--[[#: TBaseType]]
			return self
		end

		function META:CopyLiteralness(obj--[[#: TypeObject | nil]], map--[[#: Map<|any, any|> | nil]])--[[#: TBaseType]]
			return self
		end
	end

	do -- operators
		function META:Set(key--[[#: TypeObject | nil]], val--[[#: TypeObject | nil]])--[[#: false, Reason]]
			return false, error_messages.undefined_set(self, key)
		end

		function META:Get(key--[[#: TypeObject]])--[[#: false, Reason]]
			return false, error_messages.undefined_get(self, key)
		end
	end

	do -- contract
		META:GetSet("Contract", false--[[# as TypeObject | false]])
	end

	function META:GetFirstValue()--[[#: TBaseType]]
		-- for tuples, this would return the first value in the tuple
		return self
	end

	function META:IsNumeric()--[[#: boolean]]
		return false
	end

	function META:IsNan()--[[#: boolean]]
		return false
	end

	-- the table and key that a union or table was read from, which a condition on it narrows the field of.
	-- A value of another kind is narrowed as it is
	function META:GetParentTable()--[[#: false | {table = TypeObject, key = TypeObject}]]
		return false
	end

	function META:SetParentTable(tbl--[[#: TypeObject]], key--[[#: TypeObject]])--[[#: nil]]
		return nil
	end

	-- only a table and a string (through the string library) have a metatable
	function META:GetMetaTable()--[[#: TypeObject | false]]
		return false
	end

	function META:PushSuppress()--[[#: nil]]
		self.suppress_depth = (self.suppress_depth or 0) + 1
	end

	function META:PopSuppress()--[[#: nil]]
		self.suppress_depth = assert(self.suppress_depth) - 1
	end

	function META:IsSuppressed()--[[#: boolean]]
		return (self.suppress_depth or 0) > 0
	end

	return META
end
