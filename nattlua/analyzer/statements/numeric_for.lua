--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TNumber } = import("~/nattlua/types/kinds.lua")]]
local ipairs = ipairs
local math = math
local assert = assert
local AnalyzeStatements = require("nattlua.analyzer.control_flow").AnalyzeStatements
local ClearBreak = require("nattlua.analyzer.control_flow").ClearBreak
local DidBreakForLoop = require("nattlua.analyzer.control_flow").DidBreakForLoop
local DidUncertainBreakAround = require("nattlua.analyzer.control_flow").DidUncertainBreakAround
local IsInBreakUncertainty = require("nattlua.analyzer.control_flow").IsInBreakUncertainty
local PopBreakUncertainty = require("nattlua.analyzer.control_flow").PopBreakUncertainty
local PopConditionalScope = require("nattlua.analyzer.control_flow").PopConditionalScope
local PushBreakUncertainty = require("nattlua.analyzer.control_flow").PushBreakUncertainty
local PushConditionalScope = require("nattlua.analyzer.control_flow").PushConditionalScope
local WidenForUncertainty = require("nattlua.analyzer.control_flow").WidenForUncertainty
local Assert = require("nattlua.analyzer.base.error_handling").Assert
local Error = require("nattlua.analyzer.base.error_handling").Error
local GetFirstValue = require("nattlua.analyzer.base.error_handling").GetFirstValue
local CreateLocalValue = require("nattlua.analyzer.base.variables").CreateLocalValue
local True = require("nattlua.types.symbol").True
local Number = require("nattlua.types.number").Number
local LNumber = require("nattlua.types.number").LNumber
local False = require("nattlua.types.symbol").False
local Union = require("nattlua.types.union").Union
local BinaryCustom = require("nattlua.analyzer.operators.binary").BinaryCustom
local LNumberRange = require("nattlua.types.range").LNumberRange

-- what a for loop can count with, anything else is reported and not counted with
local function is_number(obj--[[#: TypeObject]])--[[#: boolean]]
	if obj.Type == "union" then
		-- every one of the values has to be one, a number or nil is not something to count with
		for _, v in ipairs(obj:GetData()) do
			if not is_number(v) then return false end
		end

		return true
	end

	return obj:IsNumeric() or obj.Type == "any"
end

local function analyze_number(self--[[#: Analyzer]], expression--[[#: Node]], what--[[#: string]])--[[#: TypeObject | nil]]
	local obj = GetFirstValue(self, self:AnalyzeExpression(expression))

	if is_number(obj) then return obj end

	self:PushCurrentExpression(expression)
	Error(self, "'for' " .. what .. " must be a number, got " .. tostring(obj))
	self:PopCurrentExpression()
end

-- the largest number a literal value can be, nothing for what is not literal (a range is not)
local function get_largest_number(obj--[[#: TypeObject]])--[[#: number | nil]]
	if obj.Type == "number" then return obj:GetData() or nil end

	if obj.Type ~= "union" or not obj:IsLiteral() then return nil end

	local max = -math.huge

	for _, v in ipairs(obj:GetData()) do
		if v.Type == "number" then
			local data = v:GetData()

			if data then max = math.max(max, data) end
		end
	end

	return max
end

return {
	AnalyzeNumericFor = function(self--[[#: Analyzer]], statement--[[#: Nodes["statement_numeric_for"] ]])
		-- a loop that has a value that is not a number goes on as if the value was a number that is not known,
		-- or as if there was no step, as that can't be counted with
		local init = analyze_number(self, statement.expressions[1], "initial value") or Number()
		local max = analyze_number(self, statement.expressions[2], "limit") or Number()
		local step = statement.expressions[3] and
			analyze_number(self, statement.expressions[3], "step")

		local literal_init = get_largest_number(init)
		local literal_max = get_largest_number(max)
		local literal_step = not step and 1 or get_largest_number(step)
		local condition = Union()

		if literal_init and literal_max then
			-- also check step
			condition:AddType(Assert(self, BinaryCustom(self, statement, init, max, "<=")))
		else
			condition:AddType(True())
			condition:AddType(False())
		end

		local loop_scope = PushConditionalScope(self, statement, condition:IsTruthy(), condition:IsFalsy())
		loop_scope:SetLoopScope(true)

		if literal_init and literal_max and literal_step and literal_max < 1000 then
			for i = literal_init, literal_max, literal_step do
				local brk = false
				-- Use context-based uncertainty checking
				local is_uncertain = IsInBreakUncertainty(self, loop_scope) or
					self:IsInUncertainLoop(loop_scope) or
					DidUncertainBreakAround(self, loop_scope)

				if is_uncertain then
					self:PushUncertainLoop(loop_scope)
					-- Use enhanced widening with context awareness
					i = WidenForUncertainty(self, LNumber(i), loop_scope)
					brk = true
				else
					i = LNumber(i)
				end

				-- Carry LengthSourceTable from the init expression to the loop variable
				-- so that bounded table access (e.g. t[i] where i comes from #t) can skip nil
				if init.LengthSourceTable then
					i.LengthSourceTable = init.LengthSourceTable
				end

				local upvalue = CreateLocalValue(self, statement.identifiers[1].value:GetValueString(), i)
				upvalue:SetFromForLoop(true)
				AnalyzeStatements(self, statement.statements)

				if self._continue_ then self._continue_ = nil end

				-- Use enhanced break checking
				local certain_break, uncertain_break = DidBreakForLoop(self, loop_scope)

				if certain_break then
					brk = true
					ClearBreak(self)
				elseif uncertain_break then
					PushBreakUncertainty(self, loop_scope, true)
					ClearBreak(self)
					brk = false
				end

				if is_uncertain then self:PopUncertainLoop() end

				if brk then break end
			end
		else
			-- Non-literal case with enhanced uncertainty
			if literal_init then
				-- when the end is not known the variable is anything from where it starts
				if max:IsNumeric() or max.Type == "any" then
					init = LNumberRange(literal_init, literal_max or math.huge)
				else
					init = LNumber(literal_init)
				end

				-- Carry the LengthSourceTable tag from max to the range
				if init.Type == "range" and max.LengthSourceTable then
					init.LengthSourceTable = max.LengthSourceTable
				end

				if init.Type == "number" then init:SetDontWiden(true) end
			else

				if max.Type == "any" then
					init = WidenForUncertainty(self, init, loop_scope)
				end
			end

			loop_scope.AnyNumberOfTimes = true
			self:PushUncertainLoop(loop_scope)
			PushBreakUncertainty(self, loop_scope, true)
			CreateLocalValue(self, statement.identifiers[1].value:GetValueString(), init)
			AnalyzeStatements(self, statement.statements)
			PopBreakUncertainty(self)
			self:PopUncertainLoop()
		end

		PopConditionalScope(self)
	end,
}
