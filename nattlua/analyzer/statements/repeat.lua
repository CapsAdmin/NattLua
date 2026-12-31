--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
-- Enhanced repeat loop implementation using context management
local current_environment = require("nattlua.analyzer.base.current_environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local analyze_next_times = require("nattlua.analyzer.statements.while").AnalyzeNextTimes
local has_break = require("nattlua.analyzer.statements.while").HasBreak
local control_flow = require("nattlua.analyzer.control_flow")
local error_handling = require("nattlua.analyzer.base.error_handling")
local error_messages = require("nattlua.error_messages")
local scopes = require("nattlua.analyzer.base.scopes")
local True = require("nattlua.types.symbol").True
return {
	AnalyzeRepeat = function(self--[[#: Analyzer]], statement--[[#: Nodes["statement_repeat"] ]])
		-- the body is run at least once, and the until condition after it, which sees the locals of the body and only says
		-- whether it is run again
		local jump_count = #self.jumps
		local loop_scope = control_flow.PushLoopContext(self, statement, True())
		local max_iterations = 32
		local count = 0

		local returns = loop_scope:GetNearestFunctionScope():GetOutputSignature()
		local ended_by_return = false
		local ended_by_break = false

		-- Execute the repeat loop
		for i = 1, max_iterations do
			count = count + 1
			local return_count = #returns

			if i > 1 then scopes.StartNextPass(self, loop_scope) end

			-- Analyze the statements in the loop body
			control_flow.AnalyzeStatements(self, statement.statements)

			-- Use enhanced break checking
			local should_continue, break_reason = control_flow.ShouldContinueLoop(self, loop_scope)

			if not should_continue then
				if break_reason == "certain_break" then
					ended_by_break = true
					control_flow.ClearBreak(self)

					if current_environment.IsRuntime(self) and count == 1 then
						-- Warn about potentially useless loop
						analyzer_state.PushCurrentExpression(self, statement.expression)
						error_handling.ConstantIfExpressionWarning(self, error_messages.useless_repeat_loop())
						analyzer_state.PopCurrentExpression(self)
					end

					break
				elseif break_reason == "uncertain_break" then
					-- Mark uncertainty for widening in subsequent code
					ended_by_break = true
					control_flow.SetBreakUncertain(self)
					control_flow.ClearBreak(self)

					analyze_next_times(self, statement, loop_scope)

					if current_environment.IsRuntime(self) then
						analyzer_state.PushCurrentExpression(self, statement.expression)
						error_handling.ConstantIfExpressionWarning(self)
						analyzer_state.PopCurrentExpression(self)
					end

					break
				elseif break_reason == "certain_return" then
					ended_by_return = true

					if current_environment.IsRuntime(self) and count == 1 then
						analyzer_state.PushCurrentExpression(self, statement.expression)
						error_handling.ConstantIfExpressionWarning(self, error_messages.useless_repeat_loop())
						analyzer_state.PopCurrentExpression(self)
					end

					break
				end
			end

			-- a continue goes to the condition, which is not in the part of the body that was run without it
			loop_scope.pass = loop_scope.pass + 1
			-- Re-analyze the condition after each iteration
			local new_condition = self:AnalyzeConditionalExpression(statement.expression)

			-- If condition is certainly true, we can exit
			if new_condition:IsCertainlyTrue() then break end

			-- If condition is certainly false, continue the loop
			if new_condition:IsCertainlyFalse() then
				-- the loop can only end by a return that is not certain, going around again would just
				-- do that again
				if #returns > return_count then
					ended_by_return = true

					break
				end

				if i == max_iterations then
					if current_environment.IsRuntime(self) then
						error_handling.Warning(self, error_messages.too_many_iterations())
					end

					-- what the loop does after the iterations it was followed for is what it does any number of times,
					-- its condition can still end it
					if not loop_scope.AnyNumberOfTimes then analyze_next_times(self, statement, loop_scope) end
				end
			-- Continue to next iteration
			else
				-- Uncertain condition - we need to be conservative and exit
				-- Mark uncertainty for subsequent analysis
				control_flow.SetBreakUncertain(self)

				analyze_next_times(self, statement, loop_scope)

				break
			end
		end

		-- Ensure we analyze the until condition one final time for type tracking
		local refined = self.narrowing:BeginExpression(self, statement.expression)
		analyzer_state.PushCurrentExpression(self, statement.expression)
		local final_condition = self:AnalyzeConditionalExpression(statement.expression)
		analyzer_state.PopCurrentExpression(self)

		-- Handle runtime warnings for condition analysis
		-- the condition is always true or false when it is for every time the repeat is analyzed, like each time
		-- around a loop it is in
		if current_environment.IsRuntime(self) and not ended_by_return then
			analyzer_state.PushCurrentExpression(self, statement.expression)

			-- a loop that is left with a break, until false, says that it is
			if final_condition:IsCertainlyFalse() and not ended_by_break then
				error_handling.ConstantIfExpressionWarning(self, error_messages.loop_always_false(), statement)
			elseif final_condition:IsCertainlyTrue() and count <= 1 then
				error_handling.ConstantIfExpressionWarning(self, error_messages.loop_always_true(), statement)
			else
				error_handling.ConstantIfExpressionWarning(self, nil, statement)
			end

			analyzer_state.PopCurrentExpression(self)
		end

		-- Clean up the loop context
		control_flow.PopLoopContext(self)

		-- a loop that is left when its condition is true, and it is always false, and is not left with a break
		-- never ends, so what is after it is not run
		if not ended_by_break and final_condition:IsCertainlyFalse() then control_flow.EndFlow(self) end


		-- the loop is left when its condition is true, when there is no break in it and no goto out of it
		if
			refined and
			not has_break(statement.statements) and
			not control_flow.IsLeftByGoto(self, jump_count)
		then
			self.narrowing:ApplyCondition(self, refined, true, "after")
		end
	end,
}
