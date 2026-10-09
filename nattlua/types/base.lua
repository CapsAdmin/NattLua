--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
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
	--[[#type META.TBaseType = TBaseType]]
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

		function META:CopyInternalsFrom(obj--[[#: TBaseType]])
			self:SetContract(obj:GetContract())
		end
	end

	do -- token, expression and statement association
		META:GetSet("Upvalue", false--[[# as false | any]])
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

		function META:CopyLiteralness(obj--[[#: TBaseType | nil]], map--[[#: Map<|any, any|> | nil]])--[[#: TBaseType]]
			return self
		end
	end

	do -- operators
		function META:Set(key--[[#: TBaseType | nil]], val--[[#: TBaseType | nil]])--[[#: false, Reason]]
			return false, error_messages.undefined_set(self, key, val, self.Type)
		end

		function META:Get(key--[[#: TBaseType]])--[[#: false, Reason]]
			return false, error_messages.undefined_get(self, key, self.Type)
		end
	end

	do -- contract
		META:GetSet("Contract", false--[[# as TBaseType | false]])
	end

	function META:GetFirstValue()--[[#: TBaseType]]
		-- for tuples, this would return the first value in the tuple
		return self
	end

	function META:IsNumeric()--[[#: boolean]]
		return false
	end

	-- the count is only on the objects that are suppressed, assigning it here as the kind it is would
	-- add it to what that kind is for everything that uses it
	function META:PushSuppress()--[[#: nil]]
		local this = self--[[# as any]]
		this.suppress_depth = (this.suppress_depth or 0) + 1
	end

	function META:PopSuppress()--[[#: nil]]
		local this = self--[[# as any]]
		this.suppress_depth = this.suppress_depth - 1
	end

	function META:IsSuppressed()--[[#: boolean]]
		return (self.suppress_depth or 0) > 0
	end

	return META
end
