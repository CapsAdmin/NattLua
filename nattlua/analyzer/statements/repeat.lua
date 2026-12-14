--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
-- Enhanced repeat loop implementation using context management
local AnalyzeStatements = require("nattlua.analyzer.control_flow").AnalyzeStatements
local ClearBreak = require("nattlua.analyzer.control_flow").ClearBreak
local EndFlow = require("nattlua.analyzer.control_flow").EndFlow
local PopLoopContext = require("nattlua.analyzer.control_flow").PopLoopContext
local PushBreakUncertainty = require("nattlua.analyzer.control_flow").PushBreakUncertainty
local PushLoopContext = require("nattlua.analyzer.control_flow").PushLoopContext
local ShouldContinueLoop = require("nattlua.analyzer.control_flow").ShouldContinueLoop
local ConstantIfExpressionWarning = require("nattlua.analyzer.base.error_handling").ConstantIfExpressionWarning
local Error = require("nattlua.analyzer.base.error_handling").Error
local error_messages = require("nattlua.error_messages")
local True = require("nattlua.types.symbol").True
local analyze_next_times = require("nattlua.analyzer.statements.while").AnalyzeNextTimes
local has_break = require("nattlua.analyzer.statements.while").HasBreak
return {
	AnalyzeRepeat = function(self--[[#: Analyzer]], statement--[[#: Nodes["statement_repeat"] ]])
		-- the body is run at least once, and the until condition after it, which sees the locals of the body and only says
		-- whether it is run again
		local loop_scope = PushLoopContext(self, statement, True())
		local max_iterations = self.max_loop_iterations or 32
		local count = 0

		local returns = loop_scope:GetNearestFunctionScope().returns
		local ended_by_return = false
		local ended_by_break = false

		-- Execute the repeat loop
		for i = 1, max_iterations do
			count = count + 1
			local return_count = #returns

			-- Analyze the statements in the loop body
			AnalyzeStatements(self, statement.statements)

			-- Handle continue statements
			if self._continue_ then self._continue_ = nil end

			-- Use enhanced break checking
			local should_continue, break_reason = ShouldContinueLoop(self, loop_scope)

			if not should_continue then
				if break_reason == "certain_break" then
					ended_by_break = true
					ClearBreak(self)

					if self:IsRuntime() and count == 1 then
						-- Warn about potentially useless loop
						self:PushCurrentExpression(statement.expression)
						ConstantIfExpressionWarning(self, error_messages.useless_repeat_loop())
						self:PopCurrentExpression()
					end

					break
				elseif break_reason == "uncertain_break" then
					-- Mark uncertainty for widening in subsequent code
					ended_by_break = true
					PushBreakUncertainty(self, loop_scope, true)
					ClearBreak(self)

					if count == 1 and not loop_scope.AnyNumberOfTimes then
					analyze_next_times(self, statement, loop_scope)
				end

					if self:IsRuntime() then
						self:PushCurrentExpression(statement.expression)
						ConstantIfExpressionWarning(self, "uncertain break in repeat loop")
						self:PopCurrentExpression()
					end

					break
				elseif break_reason == "certain_return" then
					if self:IsRuntime() and count == 1 then
						self:PushCurrentExpression(statement.expression)
						ConstantIfExpressionWarning(self, error_messages.useless_repeat_loop())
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
					Error(self, error_messages.too_many_iterations())
				end
			-- Continue to next iteration
			else
				-- Uncertain condition - we need to be conservative and exit
				-- Mark uncertainty for subsequent analysis
				PushBreakUncertainty(self, loop_scope, true)

				if count == 1 and not loop_scope.AnyNumberOfTimes then
					analyze_next_times(self, statement, loop_scope)
				end

				break
			end
		end

		-- Ensure we analyze the until condition one final time for type tracking
		local refined = self.narrowing:BeginExpression(self, statement.expression)
		self:PushCurrentExpression(statement.expression)
		local final_condition = self:AnalyzeConditionalExpression(statement.expression)
		self:PopCurrentExpression()

		-- Handle runtime warnings for condition analysis
		if self:IsRuntime() and not ended_by_return then
			if final_condition:IsCertainlyFalse() then
				self:PushCurrentExpression(statement.expression)
				ConstantIfExpressionWarning(self, error_messages.loop_always_false())
				self:PopCurrentExpression()
			elseif final_condition:IsCertainlyTrue() and count <= 1 then
				self:PushCurrentExpression(statement.expression)
				ConstantIfExpressionWarning(self, error_messages.loop_always_true())
				self:PopCurrentExpression()
			end
		end

		-- Clean up the loop context
		PopLoopContext(self, loop_scope)

		-- a loop that is left when its condition is true, and it is always false, and is not left with a break
		-- never ends, so what is after it is not run
		if not ended_by_break and final_condition:IsCertainlyFalse() then EndFlow(self) end


		-- the loop is left when its condition is true, when there is no break in it
		if refined and not has_break(statement.statements) then
			self.narrowing:ApplyCondition(self, refined, "after repeat", true, true)
		end
	end,
}
