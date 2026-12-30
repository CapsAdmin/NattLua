--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]
-- what is known of a branch of an if, the conditions are analyzed before any of the branches
--[[#local type Block = {
	statements = List<|Node|>,
	obj = TypeObject,
	is_else = boolean | nil,
	scope = LexicalScope | nil,
}]]
local ipairs = _G.ipairs
local current_environment = require("nattlua.analyzer.base.current_environment")
local node_results = require("nattlua.analyzer.base.node_results")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local control_flow = require("nattlua.analyzer.control_flow")
local error_handling = require("nattlua.analyzer.base.error_handling")
local scopes = require("nattlua.analyzer.base.scopes")
local Union = require("nattlua.types.union").Union
local error_messages = require("nattlua.error_messages")
local table_insert = _G.table.insert
return {
	AnalyzeIf = function(self--[[#: Analyzer]], statement--[[#: Nodes["statement_if"] ]])
		local prev_obj = nil--[[# as TypeObject | nil]]
		local blocks = {}--[[# as List<|Block|>]]
		-- the scopes of this time the if is run, see LexicalScope:IsSameIfExecution
		local execution = {else_variables = false, else_fields = false}
		local narrowing = (self.apply_refinements or self.narrowing.compare) and self.narrowing

		if narrowing then narrowing:BeginIf(self, statement) end
		local og_statement = statement

		for i, statements in ipairs(statement.statements) do
			if statement.expressions[i] then
				local exp = statement.expressions[i]
				analyzer_state.PushCurrentExpression(self, exp)
				-- the condition of an elseif is only looked at when the conditions before it were not true
				local else_scope

				if blocks[1] then
					else_scope = control_flow.PushConditionalScope(self, statement, true, true)
					else_scope:SetConditionScope(true)
					else_scope.IfExecution = execution

					if narrowing and self.apply_refinements then narrowing:ApplyElseCondition(self, statement, i) end
				end

				local obj = self:AnalyzeConditionalExpression(exp)

				if else_scope then control_flow.PopConditionalScope(self) end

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

				if current_environment.IsRuntime(self) then
					if obj:IsCertainlyFalse() then
						error_handling.ConstantIfExpressionWarning(self, error_messages.if_always_false())

						for _, statement in ipairs(statements) do
							if node_results.GetUnreachable(self, statement) == nil then
								node_results.SetUnreachable(self, statement, true)
							end
						end
					elseif obj:IsUncertain() then
						-- it is only constant if it is for everything it is analyzed with, like a function that
						-- is called with a value for one call and with any number for another
						error_handling.ConstantIfExpressionWarning(self)

						for _, statement in ipairs(statements) do
							if node_results.GetUnreachable(self, statement) == nil then
								node_results.SetUnreachable(self, statement, false)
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
							error_handling.ConstantIfExpressionWarning(self)
						else
							error_handling.ConstantIfExpressionWarning(self, error_messages.if_always_true())
						end

						for _, statement in ipairs(statements) do
							node_results.SetUnreachable(self, statement, false)
						end

						local ii = i

						for i, statements in ipairs(statement.statements) do
							if i ~= ii then
								local exp = statement.expressions[i]

								if exp then
									analyzer_state.PushCurrentExpression(self, exp)
									error_handling.ConstantIfExpressionWarning(self)
									analyzer_state.PopCurrentExpression(self)
								else
									local exp = statement.expressions[i - 1]
									analyzer_state.PushCurrentExpression(self, exp)

									if og_statement:GetToken("if/else/elseif") then
										error_handling.ConstantIfExpressionWarning(self, nil, og_statement:GetToken("if/else/elseif")[i])
									end

									analyzer_state.PopCurrentExpression(self)
								end

								for _, stmt in ipairs(statements) do
									if node_results.GetUnreachable(self, stmt) == nil then node_results.SetUnreachable(self, stmt, true) end
								end
							end
						end
					else
						error_handling.ConstantIfExpressionWarning(self)

						for _, statement in ipairs(statements) do
							node_results.SetUnreachable(self, statement, false)
						end
					end
				end

				analyzer_state.PopCurrentExpression(self)
				prev_obj = obj

				if obj:IsCertainlyTrue() then break end
			else
				analyzer_state.PushCurrentExpression(self, statement.expressions[i - 1])

				-- an else comes after a condition
				local prev_obj = prev_obj--[[# as TypeObject]]

				if current_environment.IsRuntime(self) then
					if prev_obj:IsUncertain() then
						error_handling.ConstantIfExpressionWarning(self, nil, og_statement:GetToken("if/else/elseif")[i])
					elseif prev_obj:IsCertainlyFalse() then
						error_handling.ConstantIfExpressionWarning(self, error_messages.if_else_always_true(), og_statement:GetToken("if/else/elseif")[i])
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

					-- it is reached, a time the if is analyzed with a condition that is true does not make it unreachable
					if current_environment.IsRuntime(self) then
						for _, statement in ipairs(statements) do
							node_results.SetUnreachable(self, statement, false)
						end
					end
				end

				analyzer_state.PopCurrentExpression(self)
			end
		end

		local last_scope

		for i, block in ipairs(blocks) do
			block.scope = scopes.GetScope(self)
			local scope = control_flow.PushConditionalScope(self, statement, block.obj:IsTruthy(), block.obj:IsFalsy())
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

			control_flow.AnalyzeStatements(self, block.statements)

			if narrowing then narrowing:EndBranch(statement, block, scope) end

			control_flow.PopConditionalScope(self)
		end


		if narrowing then
			if self.apply_refinements then narrowing:ApplyAfter(self, statement) end

			narrowing:AfterIf(self, statement)
		end
	end,
}
