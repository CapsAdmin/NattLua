--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TNumber } = import("~/nattlua/types/kinds.lua")]]
local ipairs = ipairs
local math = math
local assert = assert
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local BinaryCustom = require("nattlua.analyzer.operators.binary").BinaryCustom
local control_flow = require("nattlua.analyzer.control_flow")
local error_handling = require("nattlua.analyzer.base.error_handling")
local variables = require("nattlua.analyzer.base.variables")
local scopes = require("nattlua.analyzer.base.scopes")
local True = require("nattlua.types.symbol").True
local Number = require("nattlua.types.number").Number
local LNumber = require("nattlua.types.number").LNumber
local False = require("nattlua.types.symbol").False
local Union = require("nattlua.types.union").Union
local LNumberRange = require("nattlua.types.range").LNumberRange
local MAX = require("nattlua.types.number").MAX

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
	local obj = error_handling.GetFirstValue(self, self:AnalyzeExpression(expression))

	if is_number(obj) then return obj end

	analyzer_state.PushCurrentExpression(self, expression)
	error_handling.Error(self, "'for' " .. what .. " must be a number, got " .. tostring(obj))
	analyzer_state.PopCurrentExpression(self)
end

-- the numbers a literal value can be from the smallest to the largest, nothing for what is not literal (a range is not)
local function get_numbers(obj--[[#: TypeObject]])--[[#: List<|number|> | nil]]
	local numbers = {}--[[# as List<|number|>]]

	for _, v in ipairs(obj.Type == "union" and obj:GetData() or {obj}) do
		local data = v.Type == "number" and v:GetData()

		if not data then return nil end

		table.insert(numbers, data)
	end

	table.sort(numbers)
	return numbers
end

-- the table that the value is the length of
local function get_length_source(obj--[[#: TypeObject]])--[[#: TypeObject | nil]]
	if obj.Type == "number" or obj.Type == "range" then
		return obj.LengthSourceTable
	end

	return nil
end

return {
	AnalyzeNumericFor = function(self--[[#: Analyzer]], statement--[[#: Nodes["statement_numeric_for"] ]])
		-- a loop that has a value that is not a number goes on as if the value was a number that is not known,
		-- or as if there was no step, as that can't be counted with
		local init = analyze_number(self, assert(statement.expressions[1]), "initial value") or Number()
		local max = analyze_number(self, assert(statement.expressions[2]), "limit") or Number()
		local identifier = assert(statement.identifiers[1])
		local step = statement.expressions[3] and
			analyze_number(self, statement.expressions[3], "step")

		local inits = get_numbers(init)
		local limits = get_numbers(max)
		local steps = step and get_numbers(step) or not step and {1} or nil
		local smallest_step = steps and steps[1]
		local literal_step = steps and steps[#steps]

		-- which way it goes is not known
		if smallest_step and literal_step and smallest_step < 0 and literal_step >= 0 then literal_step = nil end

		local down = literal_step ~= nil and literal_step < 0
		-- the start and the limit that are the furthest apart
		local literal_init = inits and inits[down and #inits or 1]
		local literal_max = limits and limits[down and 1 or #limits]
		local init_length_source = get_length_source(init)
		local max_length_source = get_length_source(max)
		local condition = Union()

		if literal_init and literal_max then
			condition:AddType(error_handling.Assert(self, BinaryCustom(self, statement, init, max, down and ">=" or "<=")))
		else
			condition:AddType(True())
			condition:AddType(False())
		end

		control_flow.PutAsideOuterBreak(self)
		local loop_scope = control_flow.PushConditionalScope(self, statement, condition:IsTruthy(), condition:IsFalsy())
		loop_scope:SetLoopScope(true)

		if
			literal_init and
			literal_max and
			literal_step and
			literal_max < 1000 and
			#assert(inits) == 1 and
			#assert(steps) == 1
		then
			control_flow.PushBreakUncertainty(self, loop_scope, false)
			-- the limits it might end at, the nearest last. One it does not get to at all is what the condition is for
			local ends = {}--[[# as List<|number|>]]

			for _, limit in ipairs(assert(limits)) do
				if down and limit <= literal_init then
					table.insert(ends, limit)
				elseif not down and limit >= literal_init then
					table.insert(ends, 1, limit)
				end
			end

			local pushed = 0

			for i = literal_init, literal_max, literal_step do
				local brk = false
				local nearest = ends[#ends]

				-- it might have ended before this time, and then it did for the times after it too
				while nearest and (down and i < nearest or not down and i > nearest) do
					table.remove(ends)
					nearest = ends[#ends]
					control_flow.PushConditionalScope(self, statement, true, true)
					pushed = pushed + 1
				end

				-- Use context-based uncertainty checking
				local is_uncertain = control_flow.IsInBreakUncertainty(self, loop_scope) or
					analyzer_state.IsInUncertainLoop(self, loop_scope) or
					control_flow.DidUncertainBreakAround(self, loop_scope)

				if is_uncertain then
					analyzer_state.PushUncertainLoop(self, loop_scope)
					-- Use enhanced widening with context awareness
					i = control_flow.WidenForUncertainty(self, LNumber(i), loop_scope)--[[# as TNumber]]
					brk = true
				else
					i = LNumber(i)
				end

				-- Carry LengthSourceTable from the init expression to the loop variable
				-- so that bounded table access (e.g. t[i] where i comes from #t) can skip nil
				if init_length_source then
					i = i:Copy()
					i.LengthSourceTable = init_length_source
				end

				scopes.StartNextPass(self, loop_scope)

				if pushed > 0 then scopes.StartNextPass(self, scopes.GetScope(self)) end

				local upvalue = variables.CreateLocalValue(
					self,
					identifier.value:GetValueString(),
					i,
					nil,
					identifier
				)
				upvalue:SetFromForLoop(true)
				control_flow.AnalyzeStatements(self, statement.statements)

				if self._continue_ then self._continue_ = nil end

				-- Use enhanced break checking
				local certain_break, uncertain_break = control_flow.DidBreakForLoop(self, loop_scope)

				if certain_break then
					brk = true
					control_flow.ClearBreak(self)
				elseif uncertain_break then
					control_flow.SetBreakUncertain(self)
					control_flow.ClearBreak(self)
					brk = false
				end

				if is_uncertain then analyzer_state.PopUncertainLoop(self) end

				if brk then break end
			end

			for _ = 1, pushed do
				control_flow.PopConditionalScope(self)
			end

			control_flow.PopBreakUncertainty(self)
		else
			-- Non-literal case with enhanced uncertainty
			if literal_init then
				-- when the end is not known the variable is anything from where it starts
				if literal_max or max:IsNumeric() or max.Type == "any" then
					-- the loop variable is between the start and the limit, whichever way the step goes
					local limit = literal_max

					if not limit and max.Type == "range" then
						limit = down and max:GetMin() or max:GetMax()
					end

					if not limit then limit = down and -math.huge or math.huge end

					-- a step that is not huge never reaches inf, adding it stops changing the number before that
					if literal_step and math.abs(literal_step) <= 2 ^ 53 then
						limit = math.max(-MAX, math.min(MAX, limit))
					end

					if not literal_step and not literal_max and max.Type ~= "range" then
						init = LNumberRange(-math.huge, math.huge)
					else
						init = LNumberRange(math.min(limit, literal_init), math.max(limit, literal_init))
					end
				else
					init = LNumber(literal_init)
				end

				-- Carry the LengthSourceTable tag from max to the range
				if init.Type == "range" and max_length_source then
					init.LengthSourceTable = max_length_source
				end

				if init.Type == "number" then
					init = init:Copy()
					init:SetDontWiden(true)
				end
			elseif init_length_source and literal_max and literal_step and literal_step < 0 then
				-- for i = #t, 1, -1 is an index of the table as it starts where the table ends
				init = LNumberRange(
					math.min(literal_max, MAX),
					math.max(literal_max, init.Type == "range" and init:GetMax() or MAX)
				)
				init.LengthSourceTable = init_length_source
			else

				if max.Type == "any" then
					init = control_flow.WidenForUncertainty(self, init, loop_scope)
				end
			end

			-- what the loop counts with is not a counter in it, see Union:Widen
			if init.Type == "union" then
				local members = Union()

				for _, obj in ipairs(init:GetData()) do
					if obj.Type == "number" then
						obj = obj:Copy()
						obj:SetDontWiden(true)
					end

					members:AddType(obj)
				end

				init = members
			end

			loop_scope.AnyNumberOfTimes = true
			analyzer_state.PushUncertainLoop(self, loop_scope)
			control_flow.PushBreakUncertainty(self, loop_scope, true)
			variables.CreateLocalValue(self, identifier.value:GetValueString(), init, nil, identifier)
			control_flow.AnalyzeStatements(self, statement.statements)

			if self._continue_ then self._continue_ = nil end

			-- the first time was analyzed with what the variables are before the loop, the next times start with
			-- what it wrote, like a counter that is not 0 anymore. A break that is certain ends it the first time
			local certain_break = control_flow.DidBreakForLoop(self, loop_scope)

			if not certain_break and not scopes.GetScope(self):DidCertainReturn() then
				control_flow.ClearBreak(self)
				scopes.StartNextPass(self, loop_scope)
				variables.CreateLocalValue(self, identifier.value:GetValueString(), init, nil, identifier)
				control_flow.AnalyzeStatements(self, statement.statements)

				if self._continue_ then self._continue_ = nil end
			end

			control_flow.PopBreakUncertainty(self)
			analyzer_state.PopUncertainLoop(self)
		end

		control_flow.PopConditionalScope(self)
		control_flow.RestoreOuterBreak(self)
	end,
}
