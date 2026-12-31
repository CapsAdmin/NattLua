--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--[[#local type { MutationKey } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type { TypeObject, CopyMap } = import("~/nattlua/types/type_object.lua")]]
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

	-- what the kind is made of, false for one that has nothing else to say
	--[[#type TBaseType.Data = false]]
	META.Data = false

	function META:GetData()
		return self.Data
	end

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
		function META:Copy(map--[[#: CopyMap | nil]], copy_tables--[[#: boolean | nil]])--[[#: TBaseType]]
			return self
		end

		function META:CopyForReturn(map--[[#: CopyMap | nil]])--[[#: TBaseType]]
			return self
		end
	end

	do -- token, expression and statement association
		META:GetSet("Upvalue", false--[[# as false | TUpvalue]])
		-- the key of a value that is a variable with a number added (i + 1), see TUpvalue:GetDerivedKey
		META:GetSet("DerivedKey", false--[[# as false | {Type = "derived", upvalue = TUpvalue, offset = number, name = string}]])
	end

	function META:GetHashForMutationTracking()--[[#: MutationKey | nil]]
		return nil
	end

	-- whether a value of the kind can be one that everything that asks for it is given (Any(), Nil()), which is not
	-- written to: what is of a variable or of an operation is a copy of it
	function META:IsShareable()--[[#: boolean]]
		return false
	end

	do
		function META:IsLiteral()--[[#: boolean]]
			return false
		end

		function META:Widen()--[[#: TBaseType]]
			return self
		end

		function META:CopyLiteralness(obj--[[#: TypeObject]], map--[[#: CopyMap | nil]])--[[#: TBaseType]]
			return self
		end
	end

	do -- operators
		function META:Set(key--[[#: TypeObject]], val--[[#: TypeObject | nil]])--[[#: false, Reason]]
			return false, error_messages.undefined_set(self--[[# as TypeObject]], key)
		end

		function META:Get(key--[[#: TypeObject]])--[[#: false, Reason]]
			return false, error_messages.undefined_get(self--[[# as TypeObject]], key)
		end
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
