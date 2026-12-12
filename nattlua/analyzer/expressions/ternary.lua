--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
local ipairs = _G.ipairs
local Union = require("nattlua.types.union").Union

local function AnalyzeTernary(self--[[#: Analyzer]], node--[[#: Node]])
	local refined = self.refinement_shadow:BeginExpression(self, node.condition)
	local condition = self:AnalyzeExpression(node.condition)

	if condition:IsCertainlyTrue() then return self:AnalyzeExpression(node.then_expr) end

	if condition:IsCertainlyFalse() then return self:AnalyzeExpression(node.else_expr) end

	-- each side is run where the condition is what it is for it
	local branches = {}

	for i, expression in ipairs({node.then_expr, node.else_expr}) do
		self:PushConditionalScope(node, condition:IsTruthy(), condition:IsFalsy())
		if refined then self.refinement_shadow:ApplyExpression(self, refined, i == 1) end
		branches[i] = self:AnalyzeExpression(expression)

		self:PopConditionalScope()
	end

	return Union(branches):Simplify()
end

return {
	AnalyzeTernary = AnalyzeTernary,
}
