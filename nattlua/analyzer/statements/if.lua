--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]
-- what is known of a branch of an if, the conditions are analyzed before any of the branches
--[[#local type Block = {
	statements = any,
	obj = TypeObject,
	is_else = boolean | nil,
	scope = LexicalScope | nil,
}]]
local ipairs = _G.ipairs
local AnalyzeStatements = require("nattlua.analyzer.control_flow").AnalyzeStatements
local PopConditionalScope = require("nattlua.analyzer.control_flow").PopConditionalScope
local PushConditionalScope = require("nattlua.analyzer.control_flow").PushConditionalScope
local ConstantIfExpressionWarning = require("nattlua.analyzer.base.error_handling").ConstantIfExpressionWarning
local GetScope = require("nattlua.analyzer.base.scopes").GetScope
local Union = require("nattlua.types.union").Union
local error_messages = require("nattlua.error_messages")
local table_insert = _G.table.insert
return {
	AnalyzeIf = function(self--[[#: Analyzer]], statement--[[#: Nodes["statement_if"] ]])
		local prev_obj = nil--[[# as TypeObject | nil]]
		local blocks = {}--[[# as List<|Block|>]]
		-- the scopes of this time the if is run, see LexicalScope:IsSameIfExecution
		local execution = {}
		local narrowing = (self.apply_refinements or self.narrowing.compare) and self.narrowing

		if narrowing then narrowing:BeginIf(self, statement) end
		local og_statement = statement

		for i, statements in ipairs(statement.statements) do
			if statement.expressions[i] then
				local exp = statement.expressions[i]
				self:PushCurrentExpression(exp)
				-- the condition of an elseif is only looked at when the conditions before it were not true
				local else_scope

				if blocks[1] then
					else_scope = PushConditionalScope(self, statement, true, true)
					else_scope:SetConditionScope(true)
					else_scope.IfExecution = execution

					if narrowing and self.apply_refinements then narrowing:ApplyElseCondition(self, statement, i) end
				end

				local obj = self:AnalyzeConditionalExpression(exp)

				if else_scope then PopConditionalScope(self) end

				if obj:IsTruthy() then
					table_insert(
						blocks,
						{
							statements = statements,
							obj = obj,
						}
					)
				elseif self.config.remove_unused and obj:IsFalsy() then
					table_insert(
						blocks,
						{
							statements = statements,
							obj = obj,
						}
					)
				end

				if self:IsRuntime() then
					if obj:IsCertainlyFalse() then
						ConstantIfExpressionWarning(self, error_messages.if_always_false())

						for _, statement in ipairs(statements) do
							if statement.Unreachable == nil then
								statement:SetUnreachable(true)
							end
						end
					elseif obj:IsUncertain() then
						-- it is only constant if it is for everything it is analyzed with, like a function that
						-- is called with a value for one call and with any number for another
						ConstantIfExpressionWarning(self)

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
							ConstantIfExpressionWarning(self)
						else
							ConstantIfExpressionWarning(self, error_messages.if_always_true())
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
									ConstantIfExpressionWarning(self)
									self:PopCurrentExpression()
								else
									local exp = statement.expressions[i - 1]
									self:PushCurrentExpression(exp)

									if og_statement.tokens["if/else/elseif"] then
										ConstantIfExpressionWarning(self, nil, og_statement.tokens["if/else/elseif"][i])
									end

									self:PopCurrentExpression()
								end

								for _, stmt in ipairs(statements) do
									if stmt.Unreachable == nil then stmt:SetUnreachable(true) end
								end
							end
						end
					else
						ConstantIfExpressionWarning(self)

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
						ConstantIfExpressionWarning(self, nil, og_statement.tokens["if/else/elseif"][i])
					elseif prev_obj:IsCertainlyFalse() then
						ConstantIfExpressionWarning(self, error_messages.if_else_always_true(), og_statement.tokens["if/else/elseif"][i])
					end
				end

				if prev_obj:IsFalsy() then
					table_insert(
						blocks,
						{
							statements = statements,
							obj = prev_obj,
							is_else = true,
						}
					)
				end

				self:PopCurrentExpression()
			end
		end

		local last_scope

		for i, block in ipairs(blocks) do
			block.scope = GetScope(self)
			local scope = PushConditionalScope(self, statement, block.obj:IsTruthy(), block.obj:IsFalsy())
			scope.IfExecution = execution

			if last_scope then
				last_scope:SetNextConditionalSibling(scope)
				scope:SetPreviousConditionalSibling(last_scope)
			end

			last_scope = scope

			if block.is_else then scope:SetElseConditionalScope(true) end

			if narrowing then
				if self.apply_refinements then narrowing:ApplyBranch(self, statement, block) end

				narrowing:CompareBranch(self, statement, block)
			end

			AnalyzeStatements(self, block.statements)

			if narrowing then narrowing:EndBranch(statement, block, scope) end

			PopConditionalScope(self)
		end


		if narrowing then
			if self.apply_refinements then narrowing:ApplyAfter(self, statement) end

			narrowing:AfterIf(self, statement)
		end
	end,
}
