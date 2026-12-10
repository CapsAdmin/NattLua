--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TNumber } = import("~/nattlua/types/kinds.lua")]]
local ipairs = ipairs
local math = math
local assert = assert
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
	local obj = self:GetFirstValue(self:AnalyzeExpression(expression))

	if is_number(obj) then return obj end

	self:PushCurrentExpression(expression)
	self:Error("'for' " .. what .. " must be a number, got " .. tostring(obj))
	self:PopCurrentExpression()
end

local function get_largest_number(obj--[[#: TypeObject]])
	if not obj:IsLiteral() then return end

	if obj.Type == "union" then
		local max = -math.huge

		for _, v in ipairs(obj:GetData()) do
			if v:IsNumeric() then
				if v.Type == "range" then
					max = math.max(max, v:GetMax())
				else
					max = math.max(max, v:GetData())
				end
			end
		end

		return max
	elseif obj.Type == "range" then
		return obj:GetMax()
	end

	-- a string or a symbol has data too, but it is not something to count to
	if not obj:IsNumeric() then return end

	return obj:GetData()
end

return {
	AnalyzeNumericFor = function(self--[[#: Analyzer]], statement--[[#: Node]])
		-- a loop that has a value that is not a number goes on as if the value was a number that is not known,
		-- or as if there was no step, as that can't be counted with
		-- the casts are there as the union of what is given and the number is not treated as the types of the
		-- analyzer by the calls on it further down
		local init = (analyze_number(self, statement.expressions[1], "initial value") or Number())--[[# as TypeObject]]
		local max = (analyze_number(self, statement.expressions[2], "limit") or Number())--[[# as TypeObject]]
		local step = statement.expressions[3] and
			analyze_number(self, statement.expressions[3], "step")

		local literal_init = get_largest_number(init)
		local literal_max = get_largest_number(max)
		local literal_step = not step and 1 or get_largest_number(step)
		local condition = Union()

		if literal_init and literal_max then
			-- also check step
			condition:AddType(BinaryCustom(self, statement, init, max, "<="))
		else
			condition:AddType(True())
			condition:AddType(False())
		end

		local loop_scope = self:PushConditionalScope(statement, condition:IsTruthy(), condition:IsFalsy())
		loop_scope:SetLoopScope(true)

		if literal_init and literal_max and literal_step and literal_max < 1000 then
			for i = literal_init, literal_max, literal_step--[[# as number]] do
				local brk = false
				-- Use context-based uncertainty checking
				local is_uncertain = self:IsInBreakUncertainty(loop_scope) or
					self:IsInUncertainLoop(loop_scope) or
					self:DidUncertainBreak()

				if is_uncertain then
					self:PushUncertainLoop(loop_scope)
					-- Use enhanced widening with context awareness
					i = self:WidenForUncertainty(LNumber(i), loop_scope)
					brk = true
				else
					i = LNumber(i)
				end

				-- Carry LengthSourceTable from the init expression to the loop variable
				-- so that bounded table access (e.g. t[i] where i comes from #t) can skip nil
				if init.LengthSourceTable then
					i.LengthSourceTable = init.LengthSourceTable
				end

				local upvalue = self:CreateLocalValue(statement.identifiers[1].value:GetValueString(), i)
				upvalue:SetFromForLoop(true)
				self:AnalyzeStatements(statement.statements)

				if self._continue_ then self._continue_ = nil end

				-- Use enhanced break checking
				local certain_break, uncertain_break = self:DidBreakForLoop(loop_scope)

				if certain_break then
					brk = true
					self:ClearBreak()
				elseif uncertain_break then
					self:PushBreakUncertainty(loop_scope, true)
					self:ClearBreak()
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
					if max.Type == "any" or not max:IsLiteral() then
						init = LNumberRange(literal_init, math.huge)
					elseif literal_max then
						init = LNumberRange(literal_init, literal_max)
					else
						init = LNumberRange(literal_init, max)
					end
				else
					init = LNumber(literal_init)
				end

				-- Carry the LengthSourceTable tag from max to the range
				if init.Type == "range" and max.LengthSourceTable then
					init.LengthSourceTable = max.LengthSourceTable
				end

				if init.Type == "number" then (init--[[# as TNumber]]):SetDontWiden(true) end
			else
				if init:IsNumeric() and max:IsNumeric() then
					if init:IsLiteral() and max:IsLiteral() then
						init = LNumberRange((init--[[# as TNumber]]):GetData(), (max--[[# as TNumber]]):GetData())
					end
				end

				if max.Type == "any" then
					init = self:WidenForUncertainty(init, loop_scope)
				end
			end

			loop_scope.AnyNumberOfTimes = true
			self:PushUncertainLoop(loop_scope)
			self:PushBreakUncertainty(loop_scope, true)
			self:CreateLocalValue(statement.identifiers[1].value:GetValueString(), init)
			self:AnalyzeStatements(statement.statements)
			self:PopBreakUncertainty()
			self:PopUncertainLoop()
		end

		self:PopConditionalScope()
	end,
}
