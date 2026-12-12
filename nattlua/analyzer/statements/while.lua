--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
local error_messages = require("nattlua.error_messages")
local ipairs = _G.ipairs

local function clear_unreachable(statements--[[#: List<|Node|>]])
	for _, stmt in ipairs(statements) do
		stmt.Unreachable = false

		if stmt.statements then
			if stmt.Type == "statement_if" then
				for _, s in ipairs(stmt.statements) do
					clear_unreachable(s)
				end
			else
				clear_unreachable(stmt.statements)
			end
		end
	end
end

-- The loop can go around again (a break that might not happen, or a condition that might be true again), and only
-- the first time was analyzed. What the next times do is analyzed once more with what they write widened, like a
-- loop with a condition that is not known, so that a counter or a list that is added to is not what one time made it
local function analyze_next_times(self--[[#: Analyzer]], statement--[[#: Node]], loop_scope--[[#: any]])
	-- the next times might not happen
	local scope = self:PushConditionalScope(statement, true, true)
	scope:SetLoopScope(true)
	scope.AnyNumberOfTimes = true
	self:PushUncertainLoop(scope)
	self.constraint_store:ResetForLoopIteration()
	clear_unreachable(statement.statements)
	self:AnalyzeStatements(statement.statements)
	self:PopUncertainLoop()
	self:PopConditionalScope()
	self:ClearBreak()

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
		local refined = self.refinement_shadow:BeginExpression(self, statement.expression)
		local obj = self:AnalyzeConditionalExpression(statement.expression)

		if obj:IsCertainlyFalse() then
			for _, statement in ipairs(statement.statements) do
				statement:SetUnreachable(true)
			end

			self:PushCurrentExpression(statement.expression)
			self:ConstantIfExpressionWarning(error_messages.loop_always_false())
			self:PopCurrentExpression()
			return
		end

		local tracked_objects = self.narrowing_store:GetTrackedObjects(nil, nil, self)
		self.narrowing_store:ClearTracked()
		self.narrowing_store:ApplyMutationsInIf(tracked_objects, self)
		local max_iterations = self.max_loop_iterations or 32
		local count = 0
		local loop_scope = self:PushLoopContext(statement, obj)

		if refined then self.refinement_shadow:ApplyCondition(self, refined, "while", true, false) end

		local returns = loop_scope:GetNearestFunctionScope().returns
		local ended_by_break = false

		for i = 1, max_iterations do
			count = count + 1
			local return_count = #returns

			-- Reset constraint store to prevent narrowing from compounding across iterations
			self.constraint_store:ResetForLoopIteration()

			clear_unreachable(statement.statements)
			self:AnalyzeStatements(statement.statements)
			local should_continue, break_reason = self:ShouldContinueLoop(loop_scope)

			if not should_continue then
				if break_reason == "certain_break" then
					ended_by_break = true
					self:ClearBreak()

					if self:IsRuntime() and count == 1 then
						self:PushCurrentExpression(statement.expression)
						self:ConstantIfExpressionWarning(error_messages.useless_while_loop())
						self:PopCurrentExpression()
					end

					break
				elseif break_reason == "uncertain_break" then
					ended_by_break = true
					self:ClearBreak()

					if self:IsRuntime() then
						self:PushCurrentExpression(statement.expression)
						self:ConstantIfExpressionWarning()
						self:PopCurrentExpression()
					end

					if count == 1 and not loop_scope.AnyNumberOfTimes then
					analyze_next_times(self, statement, loop_scope)
				end

					break
				elseif break_reason == "certain_return" then
					if self:IsRuntime() and count == 1 then
						self:PushCurrentExpression(statement.expression)
						self:ConstantIfExpressionWarning(error_messages.useless_while_loop())
						self:PopCurrentExpression()
					end

					break
				end
			end

			-- Re-analyze with same context as initial analysis
			obj = self:AnalyzeConditionalExpression(statement.expression)

			if obj:IsCertainlyFalse() then
				if self:IsRuntime() and count == 0 then
					self:PushCurrentExpression(statement.expression)
					self:ConstantIfExpressionWarning(error_messages.useless_while_loop())
					self:PopCurrentExpression()
				end

				break
			end

			if obj:IsUncertain() then
				if count == 1 and not loop_scope.AnyNumberOfTimes then
					analyze_next_times(self, statement, loop_scope)
				end

				break
			end

			if obj:IsFalsy() then break end

			-- the loop can only end by a return that is not certain, going around again would just
			-- do that again, as it does for a break that is not certain
			if #returns > return_count then break end

			if i == max_iterations and self:IsRuntime() then
				self:Warning(error_messages.too_many_iterations())
			end

			count = count + 1
		end

		self:PopLoopContext(loop_scope)

		-- a loop that is always true and is not left with a break never ends, so what is after it is not run
		if not ended_by_break and obj:IsCertainlyTrue() then self:EndFlow() end

		-- the loop is left when its condition is false, when there is no break in it
		if refined and not has_break(statement.statements) then
			self.refinement_shadow:ApplyCondition(self, refined, "after while", false, true)
		end
	end,
}
