--[[#local type { LexicalScope } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
local current_environment = require("nattlua.analyzer.base.current_environment")
local node_results = require("nattlua.analyzer.base.node_results")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local control_flow = require("nattlua.analyzer.control_flow")
local error_handling = require("nattlua.analyzer.base.error_handling")
local error_messages = require("nattlua.error_messages")
local scopes = require("nattlua.analyzer.base.scopes")
local ipairs = _G.ipairs

local function clear_unreachable(self--[[#: Analyzer]], statements--[[#: List<|Node|>]])
	for _, stmt in ipairs(statements) do
		node_results.SetUnreachable(self, stmt, false)

		if stmt:HasNodes() then clear_unreachable(self, stmt:GetNodes()) end
	end
end

-- The loop can go around again (a break that might not happen, or a condition that might be true again), and only
-- the first time was analyzed. What the next times do is analyzed once more with what they write widened, like a
-- loop with a condition that is not known, so that a counter or a list that is added to is not what one time made it
local function analyze_next_times(self--[[#: Analyzer]], statement--[[#: Nodes["statement_while"] | Nodes["statement_repeat"] ]], loop_scope--[[#: LexicalScope]], condition--[[#: Node | nil]])
	local pass_position = loop_scope.pass_position
	scopes.StartNextPass(self, loop_scope)
	-- the next times might not happen
	local scope = control_flow.PushConditionalScope(self, statement, true, true)
	scope:SetLoopScope(true)
	scope.AnyNumberOfTimes = true
	analyzer_state.PushUncertainLoop(self, scope)
	local again = true

	-- what a while loop checks before each time is so in it, node in while node do node = node.parent end
	if condition then
		local refined = self.narrowing:BeginExpression(self, condition)
		again = not self:AnalyzeConditionalExpression(condition):IsCertainlyFalse()

		if again and refined then
			self.narrowing:ApplyCondition(self, refined, "while", true, false)
		end
	end

	if again then
		clear_unreachable(self, statement.statements)
		control_flow.AnalyzeStatements(self, statement.statements)
	end

	analyzer_state.PopUncertainLoop(self)
	control_flow.PopConditionalScope(self)
	-- the condition of a repeat loop, which is analyzed after this, has the locals of the body
	loop_scope.pass_position = pass_position
	control_flow.ClearBreak(self)

	if self._continue_ then self._continue_ = nil end
end

-- a break in the statements that leaves the loop they are in, and not one of a loop in them
local function has_break(statements--[[#: List<|Node|>]])--[[#: boolean]]
	for _, stmt in ipairs(statements) do
		if stmt.Type == "statement_break" then return true end

		if stmt.Type == "statement_if" then
			for _, block in ipairs(stmt.statements) do
				if has_break(block) then return true end
			end
		elseif stmt.Type == "statement_do" then
			if has_break(stmt.statements) then return true end
		end
	end

	return false
end

return {
	AnalyzeNextTimes = analyze_next_times,
	HasBreak = has_break,
	AnalyzeWhile = function(self--[[#: Analyzer]], statement--[[#: Nodes["statement_while"] ]])
		local refined = self.narrowing:BeginExpression(self, statement.expression)
		local obj = self:AnalyzeConditionalExpression(statement.expression)

		-- it is always false when it is for every time the while is analyzed, like each time around a loop it is in
		analyzer_state.PushCurrentExpression(self, statement.expression)

		if obj:IsCertainlyFalse() then
			error_handling.ConstantIfExpressionWarning(self, error_messages.loop_always_false(), statement)
			analyzer_state.PopCurrentExpression(self)

			for _, statement in ipairs(statement.statements) do
				if node_results.GetUnreachable(self, statement) == nil then node_results.SetUnreachable(self, statement, true) end
			end

			return
		end

		error_handling.ConstantIfExpressionWarning(self, nil, statement)
		analyzer_state.PopCurrentExpression(self)

		-- the condition is narrowed in the loop, while x do end reads x as true there and is still not run when x is false
		local always_entered = obj:IsCertainlyTrue()
		local max_iterations = 32
		local count = 0
		local loop_scope = control_flow.PushLoopContext(self, statement, obj)

		if refined then self.narrowing:ApplyCondition(self, refined, "while", true, false) end

		local returns = loop_scope:GetNearestFunctionScope():GetOutputSignature()
		local ended_by_break = false
		local gave_up = false

		for i = 1, max_iterations do
			count = count + 1
			local return_count = #returns

			clear_unreachable(self, statement.statements)
			control_flow.AnalyzeStatements(self, statement.statements)
			local should_continue, break_reason = control_flow.ShouldContinueLoop(self, loop_scope)

			if not should_continue then
				if break_reason == "certain_break" then
					ended_by_break = true
					control_flow.ClearBreak(self)

					if current_environment.IsRuntime(self) and count == 1 then
						analyzer_state.PushCurrentExpression(self, statement.expression)
						error_handling.ConstantIfExpressionWarning(self, error_messages.useless_while_loop())
						analyzer_state.PopCurrentExpression(self)
					end

					break
				elseif break_reason == "uncertain_break" then
					ended_by_break = true
					control_flow.ClearBreak(self)

					if current_environment.IsRuntime(self) then
						analyzer_state.PushCurrentExpression(self, statement.expression)
						error_handling.ConstantIfExpressionWarning(self)
						analyzer_state.PopCurrentExpression(self)
					end

					if count == 1 and not loop_scope.AnyNumberOfTimes then
					analyze_next_times(self, statement, loop_scope, statement.expression)
				end

					break
				elseif break_reason == "certain_return" then
					if current_environment.IsRuntime(self) and count == 1 then
						analyzer_state.PushCurrentExpression(self, statement.expression)
						error_handling.ConstantIfExpressionWarning(self, error_messages.useless_while_loop())
						analyzer_state.PopCurrentExpression(self)
					end

					break
				end
			end

			-- Re-analyze with same context as initial analysis
			scopes.StartNextPass(self, loop_scope)
			local next_refined = self.narrowing:BeginExpression(self, statement.expression)
			obj = self:AnalyzeConditionalExpression(statement.expression)

			if obj:IsCertainlyFalse() then
				if current_environment.IsRuntime(self) and count == 0 then
					analyzer_state.PushCurrentExpression(self, statement.expression)
					error_handling.ConstantIfExpressionWarning(self, error_messages.useless_while_loop())
					analyzer_state.PopCurrentExpression(self)
				end

				break
			end

			if obj:IsUncertain() then
				if count == 1 then
					if loop_scope.AnyNumberOfTimes then
						-- a loop that runs any number of times from the start was analyzed with what the variables are
						-- before it, the next times start with what it wrote, like a counter that is not 0 anymore
						if next_refined then
							self.narrowing:ApplyCondition(self, next_refined, "while", true, false)
						end

						clear_unreachable(self, statement.statements)
						control_flow.AnalyzeStatements(self, statement.statements)
						control_flow.ClearBreak(self)

						if self._continue_ then self._continue_ = nil end
					else
						analyze_next_times(self, statement, loop_scope, statement.expression)
					end
				end

				break
			end

			if obj:IsFalsy() then break end

			-- the loop can only end by a return that is not certain, going around again would just
			-- do that again, as it does for a break that is not certain
			if #returns > return_count then break end

			if i == max_iterations then
				if current_environment.IsRuntime(self) then
					error_handling.Warning(self, error_messages.too_many_iterations())
				end

				-- what the loop does after the iterations it was followed for is what it does any number of times, a
				-- break in it can still end it
				if not loop_scope.AnyNumberOfTimes then
					analyze_next_times(self, statement, loop_scope, statement.expression)
				end

				gave_up = true
			end

			count = count + 1
		end

		control_flow.PopLoopContext(self)

		-- a loop that is always true and is not left with a break never ends, so what is after it is not run
		if
			always_entered and
			not ended_by_break and
			not (gave_up and has_break(statement.statements)) and
			obj:IsCertainlyTrue()
		then
			control_flow.EndFlow(self)
		end

		-- the loop is left when its condition is false, when there is no break in it
		if refined and not has_break(statement.statements) then
			self.narrowing:ApplyCondition(self, refined, "after while", false, true)
		end
	end,
}
