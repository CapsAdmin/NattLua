--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]
-- what is known of a branch of an if, the conditions are analyzed before any of the branches
--[[#local type Block = {
	statements = any,
	tracked_objects = any,
	obj = TypeObject,
	negatable = boolean,
	is_else = boolean | nil,
	scope = LexicalScope | nil,
	-- the condition when it is x == y or x ~= y of two variables, see NarrowingStore:NoteComparison
	comparison = any,
}]]
local ipairs = _G.ipairs
local Union = require("nattlua.types.union").Union
local error_messages = require("nattlua.error_messages")
local table_insert = _G.table.insert
return {
	AnalyzeIf = function(self--[[#: Analyzer]], statement--[[#: Nodes["statement_if"] ]])
		local prev_obj = nil--[[# as TypeObject | nil]]
		local blocks = {}--[[# as List<|Block|>]]
		-- the scopes of this time the if is run, see LexicalScope:IsSameIfExecution
		local execution = {}
		local shadow = (self.apply_refinements or self.refinement_shadow.compare) and self.refinement_shadow

		if shadow then shadow:BeginIf(self, statement) end
		local og_statement = statement

		for i, statements in ipairs(statement.statements) do
			if statement.expressions[i] then
				local exp = statement.expressions[i]
				self:PushCurrentExpression(exp)
				-- the condition of an elseif is only looked at when the conditions before it were not true
				local else_scope

				if blocks[1] then
					else_scope = self:PushConditionalScope(statement, true, true)
					else_scope:SetConditionScope(true)
					else_scope.IfExecution = execution
					self.narrowing_store:ApplyMutationsInIfElse(blocks, self)

					if shadow and self.apply_refinements then shadow:ApplyElseCondition(self, statement, i) end
				end

				self.narrowing_store:TakeNotNegatable()
				self.narrowing_store:TakePartlyUnknown()
				local obj = self:AnalyzeConditionalExpression(exp)
				local negatable = not self.narrowing_store:TakeNotNegatable()
				local partly_unknown = self.narrowing_store:TakePartlyUnknown()
				local comparison = self.narrowing_store:TakeComparison(exp) or false

				if else_scope then
					self:PopConditionalScope()
					self.narrowing_store:RemoveNarrowingOfScope(blocks, else_scope)
				end

				if obj:IsTruthy() then
					table_insert(
						blocks,
						{
							statements = statements,
							tracked_objects = self.narrowing_store:GetTrackedObjects(nil, nil, self),
							obj = obj,
							negatable = negatable,
							partly_unknown = partly_unknown,
							comparison = comparison,
						}
					)
					self.narrowing_store:ClearTracked()
				elseif self.config.remove_unused and obj:IsFalsy() then
					table_insert(
						blocks,
						{
							statements = statements,
							tracked_objects = self.narrowing_store:GetTrackedObjects(nil, nil, self),
							obj = obj,
							negatable = negatable,
							partly_unknown = partly_unknown,
							comparison = comparison,
						}
					)
				end

				if self:IsRuntime() then
					if obj:IsCertainlyFalse() then
						self:ConstantIfExpressionWarning(error_messages.if_always_false())

						for _, statement in ipairs(statements) do
							if statement.Unreachable == nil then
								statement:SetUnreachable(true)
							end
						end
					elseif obj:IsUncertain() then
						-- it is only constant if it is for everything it is analyzed with, like a function that
						-- is called with a value for one call and with any number for another
						self:ConstantIfExpressionWarning()

						for _, statement in ipairs(statements) do
							if statement.Unreachable == nil then
								statement:SetUnreachable(false)
							end
						end
					elseif obj:IsCertainlyTrue() then
						-- the last elseif (with no else) that is what is left after the ones before it, like the last
						-- value of a union, says what it is for readability, it is not a mistake
						if
							i > 1 and
							i == #statement.expressions and
							#statement.statements == #statement.expressions
						then
							self:ConstantIfExpressionWarning()
						else
							self:ConstantIfExpressionWarning(error_messages.if_always_true())
						end

						for _, statement in ipairs(statements) do
							statement:SetUnreachable(false)
						end

						local ii = i

						for i, statements in ipairs(statement.statements) do
							if i ~= ii then
								local exp = statement.expressions[i]

								if exp then
									self:PushCurrentExpression(exp)
									self:ConstantIfExpressionWarning()
									self:PopCurrentExpression()
								else
									local exp = statement.expressions[i - 1]
									self:PushCurrentExpression(exp)

									if og_statement.tokens["if/else/elseif"] then
										self:ConstantIfExpressionWarning(nil, og_statement.tokens["if/else/elseif"][i])
									end

									self:PopCurrentExpression()
								end

								for _, stmt in ipairs(statements) do
									if stmt.Unreachable == nil then stmt:SetUnreachable(true) end
								end
							end
						end
					else
						self:ConstantIfExpressionWarning()

						for _, statement in ipairs(statements) do
							statement:SetUnreachable(false)
						end
					end
				end

				self:PopCurrentExpression()
				prev_obj = obj

				if obj:IsCertainlyTrue() then break end
			else
				self:PushCurrentExpression(statement.expressions[i - 1])

				-- an else comes after a condition
				local prev_obj = prev_obj--[[# as TypeObject]]

				if self:IsRuntime() then
					if prev_obj:IsUncertain() then
						self:ConstantIfExpressionWarning(nil, og_statement.tokens["if/else/elseif"][i])
					elseif prev_obj:IsCertainlyFalse() then
						self:ConstantIfExpressionWarning(error_messages.if_else_always_true(), og_statement.tokens["if/else/elseif"][i])
					end
				end

				if prev_obj:IsFalsy() then
					table_insert(
						blocks,
						{
							statements = statements,
							tracked_objects = blocks[#blocks] and blocks[#blocks].tracked_objects,
							obj = prev_obj,
							negatable = blocks[#blocks] and blocks[#blocks].negatable,
							partly_unknown = blocks[#blocks] and blocks[#blocks].partly_unknown,
							is_else = true,
						}
					)
				end

				self:PopCurrentExpression()
			end
		end

		local last_scope
		-- Save original upvalue values before any branch narrowing (for else complement & early return)
		local original_upvalue_values
		-- when a condition with "and" is false it is only known that one of its parts is
		local has_and_condition = false

		for _, exp in ipairs(statement.expressions) do
			if self.constraint_store:ContainsAndCondition(exp) then
				has_and_condition = true

				break
			end
		end

		original_upvalue_values = self.constraint_store:SnapshotOriginalValues()

		for i, block in ipairs(blocks) do
			block.scope = self:GetScope()
			local scope = self:PushConditionalScope(statement, block.obj:IsTruthy(), block.obj:IsFalsy())
			scope.IfExecution = execution

			if block.negatable == false then scope:SetNarrowingsNegatable(false) end

			-- x == y is so in its branch, and x ~= y in the branches after it and after the if when its branch returns
			if block.comparison then
				if block.comparison.op == "==" then
					self.narrowing_store:AddEquality(scope, block.comparison)
				else
					scope.equality_when_not_taken = block.comparison
				end
			end

			for j, before in ipairs(blocks) do
				if j >= i then break end

				if before.comparison and before.comparison.op ~= "==" then
					self.narrowing_store:AddEquality(scope, before.comparison)
				end
			end

			if block.partly_unknown then scope:SetNarrowingsPartlyUnknown(true) end

			-- Snapshot constraint store for this branch (isolation)
			self.constraint_store:PushScope()
			-- Apply narrowing for this branch
			-- Skip for or-conditions: the or handler manages fork/merge semantics
			-- via the constraint store, and applying narrowing here would
			-- incorrectly treat constraints from both branches as simultaneously true
			local cond = statement.expressions[i]
			local branchScope = self:GetScope()

			if block.is_else and not self.constraint_store:IsOrCondition(cond) then
				self.constraint_store:ApplyElseBranchNarrowing(branchScope, original_upvalue_values, has_and_condition)
			elseif block.obj:IsTruthy() and not self.constraint_store:IsOrCondition(cond) then
				self.constraint_store:ApplyBranchNarrowing(branchScope)
			end

			if last_scope then
				last_scope:SetNextConditionalSibling(scope)
				scope:SetPreviousConditionalSibling(last_scope)
			end

			last_scope = scope
			scope:SetTrackedNarrowings(block.tracked_objects or false)

			if block.is_else then scope:SetElseConditionalScope(true) end

			if not self.legacy_narrowing then
				-- the refinements are what the paths are in the branch, see ApplyBranch
			elseif block.is_else then
				self.narrowing_store:ApplyMutationsInIfElse(blocks, self)
			else
				if blocks[i - 1] then
					local prev = {}

					for j = 1, i do
						table_insert(prev, blocks[j])
					end

					self.narrowing_store:ApplyMutationsInIfElse(prev, self)
				end

				self.narrowing_store:ApplyMutationsInIf(block.tracked_objects, self)
			end

			-- Recompute arithmetic and table field narrowing after mutations are applied
			if block.obj:IsTruthy() then
				self.constraint_store:RecomputeAfterMutations(self:GetScope(), self)
			end

			if shadow then
				if self.apply_refinements then shadow:ApplyBranch(self, statement, block) end

				shadow:CompareBranch(self, statement, block)
			end

			self:AnalyzeStatements(block.statements)

			if shadow then shadow:EndBranch(statement, block, scope) end

			-- Restore constraint store to before this branch
			if self.constraint_store then self.constraint_store:PopScope() end

			self:PopConditionalScope()
		end

		self.narrowing_store:ClearTracked()

		-- Apply post-if narrowing (early return narrowing for code after the if)
		if self.legacy_narrowing then
			self.constraint_store:ApplyPostIfNarrowing(self:GetScope(), self, original_upvalue_values, has_and_condition)
		end

		-- Clear equality constraints to prevent leaking across ifs
		self.constraint_store:ClearEqualityConstraints()

		if shadow then
			if self.apply_refinements then shadow:ApplyAfter(self, statement) end

			shadow:AfterIf(self, statement)
		end
	end,
}
