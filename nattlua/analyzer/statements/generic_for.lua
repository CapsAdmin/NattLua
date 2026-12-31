--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
local table = _G.table
local ipairs = ipairs
local analysis = require("nattlua.analyzer.base.analysis")
local node_results = require("nattlua.analyzer.base.node_results")
local current_environment = require("nattlua.analyzer.base.current_environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local control_flow = require("nattlua.analyzer.control_flow")
local error_handling = require("nattlua.analyzer.base.error_handling")
local scopes = require("nattlua.analyzer.base.scopes")
local variables = require("nattlua.analyzer.base.variables")
local Tuple = require("nattlua.types.tuple").Tuple
local Union = require("nattlua.types.union").Union
local Nil = require("nattlua.types.symbol").Nil
local Any = require("nattlua.types.any").Any
local error_messages = require("nattlua.error_messages")
local math_huge = math.huge
return {
	AnalyzeGenericFor = function(self--[[#: Analyzer]], statement--[[#: Nodes["statement_generic_for"] ]])
		local args = analysis.AnalyzeValues(self, statement.expressions)
		local last = args[#args]

		-- the values of the last expression are the iterator, its state and the first control value, like the
		-- function, the table and nil of pairs(t)
		if last and last.Type == "tuple" then
			table.remove(args)

			for j = 1, 3 - #args do
				local val = last:GetWithNumber(j)

				if not val then break end

				table.insert(args, val)
			end
		end

		local callable_iterator = table.remove(args, 1)--[[# as TypeObject | nil]]

		if not callable_iterator then return end

		local returned_key = nil--[[# as TypeObject | nil]]
		local first_arg = args[1]--[[# as TypeObject | nil]]
		local one_loop = callable_iterator and
			callable_iterator.Type == "any" or
			first_arg and
			first_arg.Type == "any"
		local uncertain_break = nil
		local uncertain_end = false
		control_flow.PutAsideOuterBreak(self)
		local iterated = assert(statement.expressions[1])

		for i = 1, 1000 do
			local values = error_handling.AssertWithNode(self, iterated, self:Call(callable_iterator, Tuple(args), iterated))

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
				control_flow.PushConditionalScope(self, statement, key:IsTruthy(), key:IsFalsy()):SetLoopScope(true)
				analyzer_state.PushUncertainLoop(self, false)
				-- if the iterator may or may not end, we don't know how many times the body runs
				uncertain_end = key:IsTruthy() and key:IsFalsy()
			end

			local brk = false

			for i, identifier in ipairs(statement.identifiers) do
				local obj = error_handling.Assert(self, values:GetWithNumber(i))

				if current_environment.IsRuntime(self) then
					if obj.Type == "union" then obj = obj:Copy():RemoveType(Nil()) end
				end

				if uncertain_break then
					obj = obj:Widen()
					brk = true
				end

				local upvalue = variables.CreateLocalValue(self, identifier.value:GetValueString(), obj, nil, identifier)
				upvalue:SetFromForLoop(true)
				node_results.AssociateType(self, identifier, obj)
			end

			-- the first time is certain but this one is not, like for a list that has one or two values
			local may_have_ended = i > 1 and not uncertain_end and first_val:CanBeNil()

			if may_have_ended then control_flow.PushConditionalScope(self, statement, true, true) end

			local inner_scope = scopes.CreateAndPushScope(self)
			inner_scope:SetLoopIteration(i)
			inner_scope:SetLoopScope(true)

			-- If we can't tell when the iterator ends, the number of iterations is unknown. The first
			-- iteration is analyzed as is to get precise values, but what the following ones mutate
			-- is widened like in a while loop with an uncertain condition. Otherwise a counter ends
			-- up as 0 | 1 | 2 after the loop instead of any number. The one after a break that might be taken is the
			-- last that is analyzed, it is all of the times that are left.
			local widen = uncertain_end and i >= 2 or uncertain_break

			if widen then
				inner_scope.AnyNumberOfTimes = true
				analyzer_state.PushUncertainLoop(self, inner_scope)
			end

			control_flow.AnalyzeStatements(self, statement.statements)

			if widen then analyzer_state.PopUncertainLoop(self) end

			scopes.PopScope(self)

			if may_have_ended then control_flow.PopConditionalScope(self) end

			-- the iterator is called with its state and the first value it gave the last time
			if args[1] then
				local control = first_val

				if control.Type == "union" then control = control:ShallowCopy():RemoveType(Nil()) end

				args[2] = uncertain_end and control:Widen() or control
			end

			if control_flow.DidCertainBreak(self) then
				brk = true
				control_flow.ClearBreak(self)
			elseif control_flow.DidUncertainBreak(self) then
				uncertain_break = true
				control_flow.ClearBreak(self)
			end

			-- actually, loop twice so that all upvalues have the chance to get bound
			if one_loop and i == 3 then break end

			-- the times after the first one were analyzed with what they write widened, more of them is the same
			if uncertain_end and i >= 2 then break end

			if brk then break end

			if i == 1000 and current_environment.IsRuntime(self) then
				error_handling.Error(self, error_messages.too_many_iterations())
			end
		end

		control_flow.RestoreOuterBreak(self)

		if returned_key then
			control_flow.PopConditionalScope(self)
			analyzer_state.PopUncertainLoop(self)
		end
	end,
}
