--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
-- Enhanced repeat loop implementation using context management
local error_messages = require("nattlua.error_messages")
local True = require("nattlua.types.symbol").True
local analyze_next_times = require("nattlua.analyzer.statements.while").AnalyzeNextTimes
local has_break = require("nattlua.analyzer.statements.while").HasBreak
return {
	AnalyzeRepeat = function(self--[[#: Analyzer]], statement--[[#: Nodes["statement_repeat"] ]])
		-- the body is run at least once, and the until condition after it, which sees the locals of the body and only says
		-- whether it is run again
		local loop_scope = self:PushLoopContext(statement, True())
		local max_iterations = self.max_loop_iterations or 32
		local count = 0

		local returns = loop_scope:GetNearestFunctionScope().returns
		local ended_by_return = false
		local ended_by_break = false

		-- Execute the repeat loop
		for i = 1, max_iterations do
			count = count + 1
			local return_count = #returns

			-- Reset constraint store to prevent narrowing from compounding across iterations
			self.constraint_store:ResetForLoopIteration()

			-- Analyze the statements in the loop body
			self:AnalyzeStatements(statement.statements)

			-- Handle continue statements
			if self._continue_ then self._continue_ = nil end

			-- Use enhanced break checking
			local should_continue, break_reason = self:ShouldContinueLoop(loop_scope)

			if not should_continue then
				if break_reason == "certain_break" then
					ended_by_break = true
					self:ClearBreak()

					if self:IsRuntime() and count == 1 then
						-- Warn about potentially useless loop
						self:PushCurrentExpression(statement.expression)
						self:ConstantIfExpressionWarning(error_messages.useless_repeat_loop())
						self:PopCurrentExpression()
					end

					break
				elseif break_reason == "uncertain_break" then
					-- Mark uncertainty for widening in subsequent code
					ended_by_break = true
					self:PushBreakUncertainty(loop_scope, true)
					self:ClearBreak()

					if count == 1 and not loop_scope.AnyNumberOfTimes then
					analyze_next_times(self, statement, loop_scope)
				end

					if self:IsRuntime() then
						self:PushCurrentExpression(statement.expression)
						self:ConstantIfExpressionWarning("uncertain break in repeat loop")
						self:PopCurrentExpression()
					end

					break
				elseif break_reason == "certain_return" then
					if self:IsRuntime() and count == 1 then
						self:PushCurrentExpression(statement.expression)
						self:ConstantIfExpressionWarning(error_messages.useless_repeat_loop())
						self:PopCurrentExpression()
					end

					break
				end
			end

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

				-- Check for infinite loop
				if i == max_iterations and self:IsRuntime() then
					self:Error(error_messages.too_many_iterations())
				end
			-- Continue to next iteration
			else
				-- Uncertain condition - we need to be conservative and exit
				-- Mark uncertainty for subsequent analysis
				self:PushBreakUncertainty(loop_scope, true)

				if count == 1 and not loop_scope.AnyNumberOfTimes then
					analyze_next_times(self, statement, loop_scope)
				end

				break
			end
		end

		-- Ensure we analyze the until condition one final time for type tracking
		local refined = self.refinement_shadow:BeginExpression(self, statement.expression)
		self:PushCurrentExpression(statement.expression)
		local final_condition = self:AnalyzeConditionalExpression(statement.expression)
		self:PopCurrentExpression()

		-- Handle runtime warnings for condition analysis
		if self:IsRuntime() and not ended_by_return then
			if final_condition:IsCertainlyFalse() then
				self:PushCurrentExpression(statement.expression)
				self:ConstantIfExpressionWarning(error_messages.loop_always_false())
				self:PopCurrentExpression()
			elseif final_condition:IsCertainlyTrue() and count <= 1 then
				self:PushCurrentExpression(statement.expression)
				self:ConstantIfExpressionWarning(error_messages.loop_always_true())
				self:PopCurrentExpression()
			end
		end

		-- Clean up the loop context
		self:PopLoopContext(loop_scope)

		-- a loop that is left when its condition is true, and it is always false, and is not left with a break
		-- never ends, so what is after it is not run
		if not ended_by_break and final_condition:IsCertainlyFalse() then self:EndFlow() end

		self.narrowing_store:ClearTracked()

		-- the loop is left when its condition is true, when there is no break in it
		if refined and not has_break(statement.statements) then
			self.refinement_shadow:ApplyCondition(self, refined, "after repeat", true, true)
		end
	end,
}
