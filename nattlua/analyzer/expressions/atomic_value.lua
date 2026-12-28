--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local node_results = require("nattlua.analyzer.base.node_results")
local current_environment = require("nattlua.analyzer.base.current_environment")
local error_handling = require("nattlua.analyzer.base.error_handling")
local variables = require("nattlua.analyzer.base.variables")
local scopes = require("nattlua.analyzer.base.scopes")
local runtime_syntax = require("nattlua.syntax.runtime")
local LString = require("nattlua.types.string").LString
local LNumber = require("nattlua.types.number").LNumber
local LNumberFromString = require("nattlua.types.number").LNumberFromString
local integer = require("nattlua.types.integer")
local Any = require("nattlua.types.any").Any
local True = require("nattlua.types.symbol").True
local False = require("nattlua.types.symbol").False
local Nil = require("nattlua.types.symbol").Nil
local LStringOfToken = require("nattlua.types.string").LStringOfToken
local String = require("nattlua.types.string").String
local Number = require("nattlua.types.number").Number
local Boolean = require("nattlua.types.union").Boolean
local Deferred = require("nattlua.types.deferred").Deferred
local table = _G.table
local math_abs = math.abs
local math_huge = math.huge
local error_messages = require("nattlua.error_messages")

local function lookup_value(self--[[#: Analyzer]], tk--[[#: Token]])
	local key = LString(tk:GetValueString())
	local upvalue = variables.FindLocalUpvalue(self, key)

	if upvalue then node_results.AssociateType(self, tk, upvalue) end

	local obj, err = variables.GetLocalOrGlobalValue(self, key)

	-- a type that was declared before what it is (local type T = deferred) is what it is when it is known
	if obj and obj.Type == "deferred" and obj:IsResolved() then obj = obj:Unwrap() end

	if current_environment.IsTypesystem(self) then
		-- we fallback to runtime if we can't find the value in the typesystem
		if not obj then
			current_environment.PushAnalyzerEnvironment(self, "runtime")
			obj, err = variables.GetLocalOrGlobalValue(self, key)

			if obj then
				obj = variables.GetTypesystemView(self, obj, variables.FindLocalUpvalue(self, key))
			end

			current_environment.PopAnalyzerEnvironment(self, "runtime")
		end

		if not obj then
			error_handling.Error(self, error_messages.undefined_identifier(tk:GetValueString(), true))
			-- any instead of nil so the missing type doesn't also cause a mismatch where it is used
			return Any()
		end
	else
		if not obj or (obj.Type == "symbol" and obj:IsNil()) then
			current_environment.PushAnalyzerEnvironment(self, "typesystem")
			local objt, errt = variables.GetLocalOrGlobalValue(self, key)
			current_environment.PopAnalyzerEnvironment(self)

			if objt then obj, err = objt, errt end
		end

		if not obj then
			local msg = error_messages.undefined_identifier(tk:GetValueString(), false)

			if self.config.allow_global_lookup == true then
				error_handling.Warning(self, msg)
			else
				error_handling.Error(self, msg)
			end

			obj = Any()--[[# as TypeObject]]
		end
	end

	if obj:GetUpvalue() then scopes.GetScope(self):AddDependency(obj:GetUpvalue()) end

	return obj
end

local function is_primitive(tk--[[#: Token]])
	return tk.sub_type == (
			"string"
		)
		or
		tk.sub_type == (
			"number"
		)
		or
		tk.sub_type == (
			"boolean"
		)
		or
		tk.sub_type == (
			"true"
		)
		or
		tk.sub_type == (
			"false"
		)
		or
		tk.sub_type == (
			"nil"
		)
end

-- the object of each integer literal node, kept out of the node as expression_value is kept at 16 fields
local integer_literals = setmetatable({}, {__mode = "k"})--[[# as Map<|Node, TypeObject|>]]

return {
	LookupValue = lookup_value,
	AnalyzeAtomicValue = function(self--[[#: Analyzer]], node--[[#: Nodes["expression_value"] ]])--[[#: TypeObject]]
		local tk = node.value

		if tk.sub_type == "nil" then
			return Nil()
		elseif tk.sub_type == "true" then
			return True()
		elseif tk.sub_type == "false" then
			return False()
		elseif tk.type == "number" then
			local str = tk:GetValueString()
			local num = LNumberFromString(str)

			if not num then
				error_handling.Error(self, error_messages.invalid_number(str))
				num = Number()
			end

			-- an integer literal is a constant object of the function it is in, see TInteger.Identity
			if num.Type == "integer" and current_environment.IsRuntime(self) then
				local obj = integer_literals[node]

				if not obj then
					obj = integer.Fresh(num)
					integer_literals[node] = obj
				end

				return obj
			end

			return num
		elseif tk.type == "string" then
			return LStringOfToken(tk:GetStringValue(), tk)
		end

		if node.force_upvalue then
			return lookup_value(self, tk)
		elseif tk.sub_type == "..." then
			return lookup_value(self, tk)
		elseif tk.type == "letter" then
			if node.standalone_letter then
				-- standalone_letter means it's the first part of something, either >true<, >foo<.bar, >foo<()
				if current_environment.IsTypesystem(self) then
					local current_table = analyzer_state.GetCurrentType(self, "table")

					if current_table then
						if tk.sub_type == "self" then
							return current_table
						elseif
							self.left_assigned and
							self.left_assigned.Type == "string" and
							tk:GetValueString() == self.left_assigned:GetData() and
							not is_primitive(tk)
						then
							-- in type T = {x = T} | nil it is the union, which is not made yet
							if self.left_assigned_union then
								local declared = variables.GetLocalOrGlobalValue(self, LString(tk:GetValueString()))

								if declared and declared.Type == "deferred" and not declared:IsResolved() then
									return declared
								end

								self.left_assigned_reference = self.left_assigned_reference or Deferred()
								return self.left_assigned_reference
							end

							-- the table that is assigned, not one in it like the list of {items = {[number] = T}}
							return self.current_types.table[self.left_assigned_depth + 1] or current_table
						end
					end

					if tk.sub_type == ("any") then
						return Any()
					elseif tk.sub_type == ("inf") then
						return LNumber(math_huge)
					elseif tk.sub_type == ("nan") then
						return LNumber(math_abs(0 / 0))
					elseif tk.sub_type == ("string") then
						return String()
					elseif tk.sub_type == ("number") then
						return Number()
					elseif tk.sub_type == ("boolean") then
						return Boolean()
					elseif tk:ValueEquals("deferred") then
						return Deferred()
					end
				end

				return lookup_value(self, tk)
			else
				return LString(tk:GetValueString())
			end
		end

		error_handling.FatalError(self, "unhandled value type " .. tk.type .. " " .. node:Render())
	end,
}
