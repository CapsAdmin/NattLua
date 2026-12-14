--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
local table = _G.table
local ipairs = ipairs
local AnalyzeStatements = require("nattlua.analyzer.control_flow").AnalyzeStatements
local ClearBreak = require("nattlua.analyzer.control_flow").ClearBreak
local DidCertainBreak = require("nattlua.analyzer.control_flow").DidCertainBreak
local DidUncertainBreak = require("nattlua.analyzer.control_flow").DidUncertainBreak
local PopConditionalScope = require("nattlua.analyzer.control_flow").PopConditionalScope
local PushConditionalScope = require("nattlua.analyzer.control_flow").PushConditionalScope
local Assert = require("nattlua.analyzer.base.error_handling").Assert
local AssertWithNode = require("nattlua.analyzer.base.error_handling").AssertWithNode
local Error = require("nattlua.analyzer.base.error_handling").Error
local CreateAndPushScope = require("nattlua.analyzer.base.scopes").CreateAndPushScope
local CreateLocalValue = require("nattlua.analyzer.base.variables").CreateLocalValue
local PopScope = require("nattlua.analyzer.base.scopes").PopScope
local Tuple = require("nattlua.types.tuple").Tuple
local Union = require("nattlua.types.union").Union
local Nil = require("nattlua.types.symbol").Nil
local Any = require("nattlua.types.any").Any
local error_messages = require("nattlua.error_messages")
local math_huge = math.huge
return {
	AnalyzeGenericFor = function(self--[[#: Analyzer]], statement--[[#: Nodes["statement_generic_for"] ]])
		local args = self:AnalyzeExpressions(statement.expressions)
		local callable_iterator = table.remove(args, 1)--[[# as TypeObject | nil]]

		if not callable_iterator then return end

		if callable_iterator.Type == "tuple" then
			callable_iterator = callable_iterator:GetWithNumber(1)

			if not callable_iterator then return end
		end

		local returned_key = nil--[[# as TypeObject | nil]]
		local first_arg = args[1]--[[# as TypeObject | nil]]
		local one_loop = callable_iterator and
			callable_iterator.Type == "any" or
			first_arg and
			first_arg.Type == "any"
		local uncertain_break = nil
		local uncertain_end = false
		ClearBreak(self)

		for i = 1, 1000 do
			local values = AssertWithNode(self, 
				statement.expressions[1],
				self:Call(callable_iterator, Tuple(args), statement.expressions[1])
			)

			-- a call that was reported gives any and not a tuple
			if values.Type == "any" then
				-- what the variables are is not known, so the body is analyzed as it is with anything for them
				values = Tuple():AddRemainder(Tuple({Any()}):SetRepeat(math_huge))
				one_loop = true
			end

			if values.Type == "tuple" and values:HasOneValue() then
				values = values:GetWithNumber(1) or values
			end

			if values.Type == "union" then
				local tup = Tuple()
				local max_length = 0

				for i, v in ipairs(values:GetData()) do
					if v.Type == "tuple" and v:GetElementCount() > max_length then
						max_length = v:GetElementCount()
					end
				end

				if max_length ~= math_huge then
					for i = 1, max_length do
						-- GetAtTupleIndex returns nothing if every possible tuple is nil at this index
						tup:Set(i, values:GetAtTupleIndex(i) or Nil())
					end

					values = tup
				end
			end

			if values.Type ~= "tuple" then values = Tuple({values}) end

			local first_val = values:GetWithNumber(1)

			if not first_val then break end

			if first_val.Type == "symbol" and first_val:IsNil() then break end

			if i == 1 then
				local key = first_val

				if not key:IsLiteral() then key = Union({Nil(), key}) end

				returned_key = key
				PushConditionalScope(self, statement, key:IsTruthy(), key:IsFalsy()):SetLoopScope(true)
				self:PushUncertainLoop(false)
				-- if the iterator may or may not end, we don't know how many times the body runs
				uncertain_end = key:IsTruthy() and key:IsFalsy()
			end

			local brk = false

			for i, identifier in ipairs(statement.identifiers) do
				local obj = Assert(self, values:GetWithNumber(i))

				if self:IsRuntime() then
					if obj.Type == "union" then obj = obj:Copy():RemoveType(Nil()) end
				end

				if uncertain_break then
					obj = obj:Widen()
					brk = true
				end

				local upvalue = CreateLocalValue(self, identifier.value:GetValueString(), obj)
				upvalue:SetFromForLoop(true)
				identifier:AssociateType(obj)
			end

			local inner_scope = CreateAndPushScope(self)
			inner_scope:SetLoopIteration(i)
			inner_scope:SetLoopScope(true)

			-- If we can't tell when the iterator ends, the number of iterations is unknown. The first
			-- iteration is analyzed as is to get precise values, but what the following ones mutate
			-- is widened like in a while loop with an uncertain condition. Otherwise a counter ends
			-- up as 0 | 1 | 2 after the loop instead of any number.
			local widen = uncertain_end and i >= 2

			if widen then
				inner_scope.AnyNumberOfTimes = true
				self:PushUncertainLoop(inner_scope)
			end

			AnalyzeStatements(self, statement.statements)

			if widen then self:PopUncertainLoop() end

			PopScope(self)

			if self._continue_ then self._continue_ = nil end

			if DidCertainBreak(self) then
				brk = true
				ClearBreak(self)
			elseif DidUncertainBreak(self) then
				uncertain_break = true
				ClearBreak(self)
			end

			-- actually, loop twice so that all upvalues have the chance to get bound
			if one_loop and i == 3 then break end

			-- the times after the first one were analyzed with what they write widened, more of them is the same
			if uncertain_end and i >= 2 then break end

			if brk then break end

			if i == (self.max_iterations or 1000) and self:IsRuntime() then
				Error(self, error_messages.too_many_iterations())
			end
		end

		if returned_key then
			PopConditionalScope(self)
			self:PopUncertainLoop()
		end
	end,
}
