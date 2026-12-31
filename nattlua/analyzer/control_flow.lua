--[[#local type { Analyzer, ConstantWarning, ExpectedDiagnostic, Jump, JumpRegion } = import("~/nattlua/analyzer/meta.lua")]]

--[[#local type { TFunction } = import("~/nattlua/types/kinds.lua")]]

--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]

--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]

--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]

--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]

local assert = _G.assert
local ipairs = ipairs
local table_remove = _G.table.remove
local table_insert = _G.table.insert
local next = _G.next
local pairs = _G.pairs
local table_sort = _G.table.sort
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local error_handling = require("nattlua.analyzer.base.error_handling")
local scopes = require("nattlua.analyzer.base.scopes")
local call_stack = require("nattlua.analyzer.call_stack")
local Any = require("nattlua.types.any").Any
local Nil = require("nattlua.types.symbol").Nil
local True = require("nattlua.types.symbol").True
local Tuple = require("nattlua.types.tuple").Tuple
local Union = require("nattlua.types.union").Union
local math_huge = math.huge
local error_messages = require("nattlua.error_messages")
local shared = require("nattlua.types.shared")
local debug_getinfo = _G.debug.getinfo
-- this turns out to be really hard so I'm trying 
-- naive approaches while writing tests
local lua_functions = require("nattlua.analyzer.base.lua_functions")
local node_results = require("nattlua.analyzer.base.node_results")
local mutator_helpers = require("nattlua.analyzer.mutator_helpers")
local control_flow = {}

-- attest.expect_diagnostic says that the statement after it reports the diagnostic. It is the one that comes after
-- it in the same list of statements, the ones in a function that it calls are not it. One that is the last one
-- of a block is checked when everything is analyzed (test/environment.lua)
local function arm_expected_diagnostics(list--[[#: List<|ExpectedDiagnostic|>]], previous--[[#: false | Node]], statement--[[#: Node]])
	for _, expected in ipairs(list) do
		if expected.after and expected.after == previous and not expected.statement then
			expected.statement = statement
		end
	end
end

local function_statements = {
	statement_local_function = true,
	statement_function = true,
	statement_local_analyzer_function = true,
	statement_analyzer_function = true,
	statement_local_type_function = true,
	statement_type_function = true,
}

-- a function that is not called is analyzed at the end, what is reported in it (like its arguments) is then
local function defines_function(statement--[[#: Node]])
	if function_statements[statement.Type] then return true end

	if
		(
			statement.Type == "statement_assignment" or
			statement.Type == "statement_local_assignment"
		)
		and
		statement.right
	then
		for _, exp in ipairs(statement.right) do
			if exp.Type == "expression_function" then return true end
		end
	end

	return false
end

-- a statement in the one that is checked is checked before it, and can have expected the condition
local function is_expected_condition(list--[[#: List<|ExpectedDiagnostic|>]], warning--[[#: ConstantWarning]])--[[#: boolean]]
	for _, expected in ipairs(list) do
		if expected.condition == warning then return true end
	end

	return false
end

local function check_expected_diagnostics(self--[[#: Analyzer]], statement--[[#: Node]])
	local list = assert(self.expect_diagnostic)

	-- the statement was another attest.expect_diagnostic, they are all for the statement after them
	for _, expected in ipairs(list) do
		if expected.after == statement and not expected.statement then
			for _, expected in ipairs(list) do
				if expected.statement == statement then
					expected.statement = false
					expected.after = statement
				end
			end

			return
		end
	end

	for _, expected in ipairs(list) do
		if expected.statement == statement then
			if defines_function(statement) then
				expected.statement = false
				expected.after = false
			end

			-- a condition that is always true or false is reported at the end, when it is known that it is
			-- for all of the times it was analyzed. It is checked then (test/environment.lua)
			if expected.statement == statement and expected.severity == "warning" then
				local start, stop = statement:GetStartStop()

				for _, warning in ipairs(self.constant_expression_warnings_ordered) do
					local warning_start, warning_stop = warning.node:GetStartStop()

					if
						warning.msg and
						warning.node:GetCode() == statement:GetCode() and
						warning_start >= start and
						warning_stop <= stop and
						not is_expected_condition(list, warning) and
						error_messages.ErrorMessageToString(warning.msg):find(expected.msg)
					then
						expected.statement = false
						expected.after = false
						expected.condition = warning

						break
					end
				end
			end
		end

		if expected.statement == statement then
			local msg = "expected to find diagnostic: " .. expected.msg .. " (" .. expected.severity .. "), the statement after attest.expect_diagnostic did not report it"

			local start, stop = statement:GetStartStop()
			msg = statement:GetCode():BuildSourceCodePointMessage(msg, start, stop, 1)

			error(msg)
		end
	end
end

-- goto continue with ::continue:: as the last statement of the loop it is in is a continue
local function is_continue(node--[[#: Nodes["statement_goto"] ]])--[[#: boolean]]
	local current = node.parent

	while current do
		if
			current.Type == "statement_numeric_for" or
			current.Type == "statement_generic_for" or
			current.Type == "statement_while" or
			current.Type == "statement_repeat"
		then
			local last = current.statements[#current.statements]
			return last ~= nil and
				last.Type == "statement_goto_label" and
				last:GetToken("identifier"):GetValueString() == node:GetToken("identifier"):GetValueString()
		end

		if current.Type:find("function", nil, true) then return false end

		current = current.parent
	end

	return false
end

local find_jump_regions

do
	-- the gotos in the statement to the label, that are not in a function in it
	local function find_gotos(statement--[[#: Node]], name--[[#: string]], out--[[#: ref Map<|Node, true|>]])
		if statement.Type == "statement_goto" then
			if statement:GetToken("identifier"):GetValueString() == name and not is_continue(statement) then
				out[statement] = true
			end
		elseif not function_statements[statement.Type] then
			for _, child in ipairs(statement:GetNodes()) do
				find_gotos(child, name, out)
			end
		end
	end

	local function is_inside(a--[[#: JumpRegion]], b--[[#: JumpRegion]])--[[#: boolean]]
		if a.last ~= b.last then return a.last < b.last end

		return a.label ~= false and b.label == false
	end

	-- the regions are in each other and do not cross, the ones around come after the ones in them
	function find_jump_regions(statements--[[#: List<|Node|>]])--[[#: false | List<|JumpRegion|>]]
		local regions = {}--[[# as List<|JumpRegion|>]]

		for i, label in ipairs(statements) do
			if label.Type == "statement_goto_label" then
				local name = label:GetToken("identifier"):GetValueString()
				local gotos = {}--[[# as Map<|Node, true|>]]
				local first = nil--[[# as nil | number]]

				for j = 1, i - 1 do
					find_gotos(assert(statements[j]), name, gotos)

					if not first and next(gotos) then first = j end
				end

				if first then
					table_insert(regions, {first = first, last = i - 1, gotos = gotos, label = false})
				end

				local back_gotos = {}--[[# as Map<|Node, true|>]]
				local last = nil--[[# as nil | number]]

				for j = i + 1, #statements do
					local found = {}--[[# as Map<|Node, true|>]]
					find_gotos(assert(statements[j]), name, found)

					for node in pairs(found) do
						back_gotos[node] = true
						last = j
					end
				end

				if last then
					table_insert(regions, {first = i, last = last, gotos = back_gotos, label = i})
				end
			end
		end

		table_sort(regions, is_inside)

		if not regions[1] then return false end

		-- one that starts in the middle of another and ends after it is made to be around it
		for i, region in ipairs(regions) do
			local changed = true

			while changed do
				changed = false

				for j = 1, i - 1 do
					local inner = assert(regions[j])

					if inner.last >= region.first and inner.first < region.first then
						region.first = inner.first
						changed = true
					end
				end
			end
		end

		return regions
	end
end

-- the scope is left for what comes after the scope it goes to, as are the ones around it that always run it. The mark is
-- the field that says so to what reads the variables after that, a continue has none
local function leave(
	self--[[#: Analyzer]],
	scope--[[#: LexicalScope]],
	to--[[#: LexicalScope]],
	mark--[[#: false | "broke_out_of" | "jumped_out_of"]]
)
	scope:End(to)
	table_insert(self.jumps, {from = scope, to = to, mark = mark})

	if mark == "broke_out_of" then
		-- Use context system to track break states
		-- the break can be in a do in the branch
		local is_certain = scope:IsCertain() and scope:IsCertainFromScope(to)
		table_insert(
			self.break_states,
			{
				loop_scope = to,
				is_certain = is_certain,
				is_uncertain = not is_certain,
			}
		)
	end

	for _, left in ipairs(scope.ParentList) do
		if left == to then break end

		if not mark then
			left.goes_around = to
		elseif mark == "jumped_out_of" then
			left.jumped_out_of = to
		else
			-- each time around a generic for is a scope of its own in the one of the loop, and a break leaves all of the loop
			left.broke_out_of = to.loop_iteration and to:GetParent() or to
		end

		if left:IsUncertain() then break end
	end
end

local function add_value(values--[[#: Map<|TUpvalue, TypeObject|>]], upvalue--[[#: TUpvalue]], value--[[#: TypeObject]])
	local current = values[upvalue]
	values[upvalue] = current and current ~= value and Union({current, value}):Simplify() or value
end

local function add_current_values(
	values--[[#: Map<|TUpvalue, TypeObject|>]],
	upvalues--[[#: List<|TUpvalue|>]],
	scope--[[#: LexicalScope]]
)
	for _, upvalue in ipairs(upvalues) do
		add_value(values, upvalue, upvalue:GetMutatedValue(scope) or upvalue:GetValue())
	end
end

function control_flow.Goto(self--[[#: Analyzer]], node--[[#: Nodes["statement_goto"] ]])
	if is_continue(node) then
		control_flow.Continue(self)
		return
	end

	for i = #self.open_regions, 1, -1 do
		local open = assert(self.open_regions[i])

		if open.region.gotos[node] then
			add_current_values(open.jump_values, open.assigned, scopes.GetScope(self))
			leave(self, scopes.GetScope(self), open.scope, not open.region.label and "jumped_out_of")
			return
		end
	end
end

-- the jumps that were made since there were count of them, a goto leaves the loops that it is out of too.
-- Gives whether the code after the statement they are in is not run, and the one that is why it might not be
local function leave_by_jumps(self--[[#: Analyzer]], count--[[#: number]])--[[#: (boolean, false | Jump)]]
	local scope = scopes.GetScope(self)
	local loop_scope = scope:GetNearestBreakScope()
	local certain = false
	local uncertain = false--[[# as false | Jump]]
	local out_of_loop = false
	-- a continue in one branch and a goto out of the loop in the other end this time around it, but maybe not the loop
	local certain_out_of_loop = false

	for i = count + 1, #self.jumps do
		local jump = assert(self.jumps[i])

		if jump.to:Contains(scope) then
			local is_certain = jump.from:IsCertainFromScope(scope)

			if is_certain then certain = true else uncertain = jump end

			if loop_scope:IsLoopScope() then
				if loop_scope ~= jump.to and jump.to:Contains(loop_scope) then
					out_of_loop = true
					certain_out_of_loop = certain_out_of_loop or is_certain
				elseif jump.mark == "broke_out_of" then
					certain_out_of_loop = certain_out_of_loop or is_certain
				end
			end
		end
	end

	if out_of_loop then
		table_insert(
			self.break_states,
			{
				loop_scope = loop_scope,
				is_certain = certain_out_of_loop and scope:IsCertain(),
				is_uncertain = not certain_out_of_loop or scope:IsUncertain(),
			}
		)
	end

	return certain, uncertain
end

-- whether one of the jumps that were made since there were count of them goes out of the scope
function control_flow.IsLeftByGoto(self--[[#: Analyzer]], count--[[#: number]])--[[#: boolean]]
	local scope = scopes.GetScope(self)

	for i = count + 1, #self.jumps do
		if assert(self.jumps[i]).to:Contains(scope) then return true end
	end

	return false
end

-- Every way out of the scope is a jump that was made since there were count of them, or leaves the function. What is
-- run after it is what comes after the innermost scope that they go to
function control_flow.LeaveByAnyJump(self--[[#: Analyzer]], count--[[#: number]])
	local scope = scopes.GetScope(self)
	local nearest = false--[[# as false | Jump]]

	for i = count + 1, #self.jumps do
		local jump = assert(self.jumps[i])

		if
			jump.to:Contains(scope) and
			(
				not nearest or
				jump.to.depth > nearest.to.depth or
				(
					jump.to == nearest.to and
					not jump.mark
				)
			)
		then
			nearest = jump
		end
	end

	if nearest then leave(self, scope, nearest.to, nearest.mark) end

	return nearest
end

-- the statements are about to be analyzed once more, what is reached then is reached
function control_flow.ClearUnreachable(self--[[#: Analyzer]], statements--[[#: List<|Node|>]])
	for _, stmt in ipairs(statements) do
		node_results.SetUnreachable(self, stmt, false)

		if stmt:HasNodes() then control_flow.ClearUnreachable(self, stmt:GetNodes()) end
	end
end

local function clear_region(self--[[#: Analyzer]], statements--[[#: List<|Node|>]], region--[[#: JumpRegion]])
	for i = region.first, region.last do
		local statement = assert(statements[i])
		node_results.SetUnreachable(self, statement, false)

		if statement:HasNodes() then
			control_flow.ClearUnreachable(self, statement:GetNodes())
		end
	end
end

local analyze_goto_loop

-- from and to are the indices of the statements to analyze when it is not all of them, inside is the region they are in
function control_flow.AnalyzeStatements(
	self--[[#: Analyzer]],
	statements--[[#: List<|Node|>]],
	from--[[#: nil | number]],
	to--[[#: nil | number]],
	inside--[[#: nil | JumpRegion]]
)
	local regions = self.jump_regions[statements]

	if regions == nil then
		regions = find_jump_regions(statements)
		self.jump_regions[statements] = regions
	end

	local previous = from and statements[from - 1] or false
	local i = from or 1
	local last = to or #statements

	while i <= last do
		local statement = assert(statements[i])
		local region = nil--[[# as nil | JumpRegion]]

		-- the outermost one that starts here and is not the one that is analyzed
		if regions then
			for _, candidate in ipairs(regions) do
				if candidate == inside then break end

				if
					candidate.last <= last and
					(
						candidate.first == i or
						-- a goto went back to a label in the middle of it
						(
							i == from and
							candidate.first < i and
							candidate.last >= i
						)
					)
				then
					region = candidate
				end
			end
		end

		local expecting = self.expect_diagnostic and self.expect_diagnostic[1]

		if expecting and statement.Type ~= "statement_end_of_file" then
			arm_expected_diagnostics(assert(self.expect_diagnostic), previous, statement)
		end

		local jump_count = #self.jumps

		if region then
			if region.label then
				analyze_goto_loop(self, statements, region, i)
			else
				local scope = scopes.CreateAndPushScope(self)
				table_insert(self.open_regions, {region = region, scope = scope, assigned = {}, jump_values = {}})
				control_flow.AnalyzeStatements(self, statements, i, region.last, region)
				table_remove(self.open_regions)
				scopes.PopScope(self)
				scopes.GetScope(self):AdoptUpvalues(scope)
			end

			i = region.last
			statement = assert(statements[i])
		else
			self:AnalyzeStatement(statement)
		end

		if
			not region and
			(
				expecting or
				(
					self.expect_diagnostic and
					self.expect_diagnostic[1]
				)
			)
		then
			check_expected_diagnostics(self, statement)
		end

		previous = statement
		i = i + 1

		if #self.jumps > jump_count then
			local certain, uncertain = leave_by_jumps(self, jump_count)

			if certain then return end

			-- the rest is what runs when the jump was not made
			if uncertain and i <= last and not control_flow.DidCertainBreak(self) then
				local rest = control_flow.PushConditionalScope(self, statement, true, true)
				control_flow.AnalyzeStatements(self, statements, i, last, inside)
				control_flow.PopConditionalScope(self)
				i = last + 1

				-- both ways leave this scope
				if rest.ended then control_flow.LeaveByAnyJump(self, jump_count) end

				-- the condition of a repeat sees the locals of its body, and what comes after a region the ones in it
				if
					inside or
					(
						statement.parent and
						statement.parent.Type == "statement_repeat"
					)
				then
					scopes.GetScope(self):AdoptUpvalues(rest)
				end
			end
		end

		if control_flow.DidCertainBreak(self) then break end

		if scopes.GetScope(self):DidCertainReturn() then
			scopes.GetScope(self):ClearCertainReturn()
			return
		end
	end

	if statements[1] then
		scopes.GetScope(self).missing_return = assert(statements[#statements]).Type ~= "statement_return"
	else
		scopes.GetScope(self).missing_return = true
	end
end

-- The statements from a label to the last goto that goes back up to it are run once, and again from the label each time
-- one is taken. They are followed for as long as it is certain that it is, and are then analyzed as a loop that is run
-- any number of times, until going back up does not give the variables other values
function analyze_goto_loop(
	self--[[#: Analyzer]],
	statements--[[#: List<|Node|>]],
	region--[[#: JumpRegion]],
	from--[[#: number]]
)
	local label = assert(region.label)
	local statement = assert(statements[label])
	local outer_scope = scopes.GetScope(self)
	local jump_count = #self.jumps
	local scope = control_flow.EnterLoop(self, statement, True())
	scope.GotoLoop = true
	local inside = {}--[[# as List<|Node|>]]

	for i = region.first, region.last do
		table_insert(inside, assert(statements[i]))
	end

	local assigned = self.narrowing:GetAssignedVariables(self, inside, outer_scope)
	local open = {
		region = region,
		scope = scope,
		assigned = assigned,
		jump_values = {}--[[# as Map<|TUpvalue, TypeObject|>]],
	}
	table_insert(self.open_regions, open)
	local returns = scope:GetNearestFunctionScope():GetOutputSignature()
	-- what the variables are where the end of the statements is reached
	local end_values = {}--[[# as Map<|TUpvalue, TypeObject|>]]
	local reached_end = false
	local max_iterations = 32
	local again = false

	for i = 1, max_iterations do
		local count, return_count = #self.jumps, #returns

		if i > 1 then
			scopes.StartNextPass(self, scope)
			clear_region(self, statements, region)

			for _, upvalue in ipairs(assigned) do
				local value = open.jump_values[upvalue]

				if value then
					mutator_helpers.MutateUpvalue(self, upvalue, value, nil, true)
				end
			end

			open.jump_values = {}
		end

		control_flow.AnalyzeStatements(self, statements, i == 1 and from or label, region.last, region)
		local certain, left = false, false
		again = false

		for j = count + 1, #self.jumps do
			local jump = assert(self.jumps[j])

			if jump.to == scope then
				again = true
				certain = certain or jump.from:IsCertainFromScope(scope)
			elseif jump.to:Contains(scope) then
				left = true
			end
		end

		if not certain and not scope.ended then
			reached_end = true
			add_current_values(end_values, assigned, scope)
		end

		-- going around again would only do a return or a jump out of it that is not certain again
		if not certain or left or #returns > return_count then break end
	end

	-- a value that is assigned is widened in these, so it does not take many
	local start_values = {}--[[# as Map<|TUpvalue, TypeObject|>]]

	for _ = 1, 4 do
		if not again then break end

		again = false

		for upvalue, value in pairs(open.jump_values) do
			local start = start_values[upvalue]

			if not start or not shared.IsSubsetOfWithoutReason(value, start) then
				add_value(start_values, upvalue, value)
				again = true
			end
		end

		if not again and next(start_values) then break end

		again = next(start_values) ~= nil
		open.jump_values = {}
		scopes.StartNextPass(self, scope)
		clear_region(self, statements, region)
		local rest = control_flow.PushConditionalScope(self, statement, true, true)
		rest:SetLoopScope(true)
		rest.GotoLoop = true
		rest.AnyNumberOfTimes = true
		analyzer_state.PushUncertainLoop(self, rest)

		for upvalue, value in pairs(start_values) do
			mutator_helpers.MutateUpvalue(self, upvalue, value, nil, true)
		end

		control_flow.AnalyzeStatements(self, statements, label, region.last, region)

		if not rest.ended then
			add_current_values(end_values, assigned, rest)

			-- what comes after sees the locals of whichever time was the last
			for name, upvalue in pairs(rest.upvalues.runtime.map) do
				local first = reached_end and scope.upvalues.runtime.map[name]

				if first then
					mutator_helpers.MutateUpvalue(self, first, upvalue:GetMutatedValue(rest) or upvalue:GetValue(), nil, true)
				else
					scope.upvalues.runtime.map[name] = upvalue
				end
			end

			reached_end = true
		end

		analyzer_state.PopUncertainLoop(self)
		control_flow.PopConditionalScope(self)
	end

	table_remove(self.open_regions)
	control_flow.ExitLoop(self)
	-- When the end of the statements is the only way out, what the variables are there is what they are after it. What was
	-- assigned before going back up is not
	if not control_flow.IsLeftByGoto(self, jump_count) then
		for upvalue, value in pairs(end_values) do
			mutator_helpers.MutateUpvalue(self, upvalue, value)
		end
	end

	outer_scope:AdoptUpvalues(scope)

	-- it is only left by the jumps out of it, or it never ends
	if not reached_end and not control_flow.LeaveByAnyJump(self, jump_count) then
		control_flow.EndFlow(self)
	end
end

-- Enhanced Break function using context management
function control_flow.Break(self--[[#: Analyzer]])
	local scope = scopes.GetScope(self)
	leave(self, scope, scope:GetNearestBreakScope(), "broke_out_of")
end

-- the code after a continue in a branch, or a goto to the end of the loop it is in, runs when the branch was not taken
function control_flow.Continue(self--[[#: Analyzer]])
	local scope = scopes.GetScope(self)
	leave(self, scope, scope:GetNearestBreakScope(), false)
end

function control_flow.DidCertainBreak(self--[[#: Analyzer]])
	local break_state = self.break_states[#self.break_states]
	return break_state and break_state.is_certain or false
end

function control_flow.DidUncertainBreak(self--[[#: Analyzer]])
	local break_state = self.break_states[#self.break_states]
	return break_state and break_state.is_uncertain or false
end

-- a loop in a loop that may have broken out is analyzed as if it runs any number of times, but not a loop of a
-- function that is called there, the break is of the loop of the caller
function control_flow.DidUncertainBreakAround(self--[[#: Analyzer]], loop_scope--[[#: LexicalScope]])--[[#: boolean]]
	local outer = self.outer_break_states[#self.outer_break_states]
	local break_state = self.break_states[#self.break_states] or outer and outer[#outer]

	if not break_state or not break_state.is_uncertain then return false end

	local broken = break_state.loop_scope
	return broken == loop_scope or broken and broken:Contains(loop_scope) or false
end

-- all of the breaks are of the loop that is analyzed, those of an outer loop are put aside
function control_flow.ClearBreak(self--[[#: Analyzer]])
	self.break_states = {}
end

-- Enhanced uncertainty management using context system
function control_flow.PushBreakUncertainty(
	self--[[#: Analyzer]],
	loop_scope--[[#: LexicalScope]],
	is_uncertain--[[#: boolean]]
)
	table_insert(self.break_uncertainties, {loop_scope = loop_scope, is_uncertain = is_uncertain})
end

-- the loop that was last entered might have been left by a break
function control_flow.SetBreakUncertain(self--[[#: Analyzer]])
	assert(self.break_uncertainties[#self.break_uncertainties]).is_uncertain = true
end

function control_flow.PopBreakUncertainty(self--[[#: Analyzer]])
	table_remove(self.break_uncertainties)
end

function control_flow.IsInBreakUncertainty(self--[[#: Analyzer]], target_scope--[[#: LexicalScope | nil]])--[[#: boolean]]
	local uncertainty_state = self.break_uncertainties[#self.break_uncertainties]

	if not uncertainty_state then return false end

	if target_scope then
		return uncertainty_state.loop_scope == target_scope and uncertainty_state.is_uncertain
	end

	return uncertainty_state.is_uncertain
end

-- Enhanced loop entry using existing patterns
function control_flow.EnterLoop(
	self--[[#: Analyzer]],
	statement--[[#: Node]],
	condition_obj--[[#: TypeObject | nil]]
)
	local loop_scope = control_flow.PushConditionalScope(
		self,
		statement,
		condition_obj and condition_obj:IsTruthy() or nil,
		condition_obj and condition_obj:IsFalsy() or nil
	)
	loop_scope:SetLoopScope(true)
	-- Use existing uncertain loop context management but enhance it
	local has_uncertain_condition = condition_obj and condition_obj:IsTruthy() and condition_obj:IsFalsy()
	local has_uncertain_break = control_flow.DidUncertainBreakAround(self, loop_scope)

	if has_uncertain_condition or has_uncertain_break then
		loop_scope.AnyNumberOfTimes = true
		analyzer_state.PushUncertainLoop(self, loop_scope)
		control_flow.PushBreakUncertainty(self, loop_scope, true)
	else
		analyzer_state.PushUncertainLoop(self, false)
		control_flow.PushBreakUncertainty(self, loop_scope, false)
	end

	return loop_scope
end

-- Enhanced loop exit using existing patterns
function control_flow.ExitLoop(self--[[#: Analyzer]])
	control_flow.PopBreakUncertainty(self)
	analyzer_state.PopUncertainLoop(self)
	control_flow.PopConditionalScope(self)
end

-- Enhanced widening that works with context system
function control_flow.WidenForUncertainty(self--[[#: Analyzer]], obj--[[#: TypeObject]], loop_scope--[[#: LexicalScope]])
	if
		control_flow.IsInBreakUncertainty(self, loop_scope) or
		analyzer_state.IsInUncertainLoop(self, loop_scope) or
		control_flow.DidUncertainBreakAround(self, loop_scope)
	then
		return obj:Widen()
	end

	return obj
end

-- Enhanced break checking that respects loop boundaries
function control_flow.DidBreakForLoop(self--[[#: Analyzer]], loop_scope--[[#: LexicalScope]])--[[#: boolean, boolean]]
	local break_state = self.break_states[#self.break_states]

	if not break_state then return false, false end

	-- Check if the break applies to this specific loop
	local applies_to_loop = break_state.loop_scope == loop_scope or
		loop_scope:Contains(break_state.loop_scope)

	if not applies_to_loop then return false, false end

	return break_state.is_certain, break_state.is_uncertain
end

-- Helper to check if we should continue loop iteration
function control_flow.ShouldContinueLoop(self--[[#: Analyzer]], loop_scope--[[#: LexicalScope]])--[[#: boolean, "certain_break" | "uncertain_break" | "certain_return" | "uncertain_return" | nil]]
	local certain_break, uncertain_break = control_flow.DidBreakForLoop(self, loop_scope)

	if certain_break then return false, "certain_break" end

	if uncertain_break then return false, "uncertain_break" end

	if loop_scope.left_function then return false, "certain_return" end

	if scopes.GetScope(self):DidUncertainReturn() then
		return false, "uncertain_return"
	end

	return true, nil
end

-- the breaks of an outer loop are not of the loop that is entered, they are put aside until the loop is left. What is
-- after the loop is not left by the breaks of it, and the outer loop is still left by its own
function control_flow.PutAsideOuterBreak(self--[[#: Analyzer]])
	table_insert(self.outer_break_states, self.break_states)
	self.break_states = {}
end

function control_flow.RestoreOuterBreak(self--[[#: Analyzer]])
	self.break_states = assert(table_remove(self.outer_break_states))
end

-- Context-aware break state management for nested loops
function control_flow.PushLoopContext(
	self--[[#: Analyzer]],
	statement--[[#: Node]],
	condition_obj--[[#: TypeObject | nil]]
)
	control_flow.PutAsideOuterBreak(self)
	return control_flow.EnterLoop(self, statement, condition_obj)
end

function control_flow.PopLoopContext(self--[[#: Analyzer]])
	control_flow.ExitLoop(self)
	control_flow.RestoreOuterBreak(self)
end

function control_flow.AnalyzeStatementsAndCollectOutputSignatures(self--[[#: Analyzer]], statement--[[#: Node]])
	local scope = scopes.GetScope(self)
	scope:MakeFunctionScope(statement, self)
	control_flow.AnalyzeStatements(self, statement:GetNodes())

	if scope.missing_return and control_flow.IsMaybeReachable(self) then
		control_flow.Return(self, statement, {Nil()})
	end

	local out = {}

	for i, ret in ipairs(scope:GetOutputSignature()) do
		out[i] = ret
	end

	scope:ClearCertainOutputSignatures()
	return out
end

-- What an assertion says is true for the rest of the scope it is in, the code after it only runs when
-- it did not fail. However uncertain it is that the scope is run at all, like when it is called from a
-- condition. It is not when the assertion is only run if the left side of an or is not true.
function control_flow.NarrowByAssertion(self--[[#: Analyzer]])
	if self.LEFT_SIDE_OR and self.LEFT_SIDE_OR:IsUncertain() then return end

	-- a call the analyzer makes has no node of what it is given, and one of a metamethod has the operator
	local call_node = assert(call_stack.GetCallFrame(self, 1)).call_node

	if
		call_node and
		call_node.Type == "expression_postfix_call" and
		call_node.expressions[1]
	then
		self.narrowing:ApplyAssertion(self, call_node.expressions[1])
	end
end

-- what comes after this in the function is not run from here: a return, an error that is always thrown or a loop that
-- never ends. The scopes that always run it, up to the branch that does, are left for the rest of the function
local function leave_function(scope--[[#: LexicalScope]])
	local function_scope = scope:GetNearestFunctionScope()
	scope:End(function_scope)

	for _, left in ipairs(scope.ParentList) do
		if left == function_scope then break end

		left.left_function = true

		if left:IsUncertain() then break end
	end
end

function control_flow.ThrowSilentError(self--[[#: Analyzer]], assert_expression--[[#: TypeObject | nil]])
	if assert_expression and assert_expression:IsCertainlyTrue() then return end

	-- an error that is thrown whenever this is run, not one of an assertion that can be true or of the left side of
	-- an or
	local certain = (
			not assert_expression or
			assert_expression:IsCertainlyFalse()
		) and
		(
			not self.LEFT_SIDE_OR or
			self.LEFT_SIDE_OR:IsCertainlyTrue()
		)

	if certain then
		leave_function(scopes.GetScope(self))
	end

	local frames = call_stack.GetCallStack(self)
	-- the function that is called throws to the one that calls it if it throws whichever way it is
	-- run, which it does not if it can return before this
	local throws_from = #frames

	while
		throws_from > 1 and
		not assert(frames[throws_from]).scope:GetNearestFunctionScope().uncertain_function_return
	do
		throws_from = throws_from - 1
	end

	for i, frame in ipairs(frames) do
		local function_scope = frame.scope:GetNearestFunctionScope()

		if not assert_expression or assert_expression:IsCertainlyTrue() then
			if not self.LEFT_SIDE_OR or self.LEFT_SIDE_OR:IsCertainlyTrue() then
				if i >= throws_from then
					function_scope.lua_silent_error = function_scope.lua_silent_error or {}
					-- it is thrown in the function if the call is run, whatever is run in what it calls
					table_insert(
						function_scope.lua_silent_error,
						frame.scope:IsUncertain() and frame.scope or scopes.GetScope(self)
					)

					-- the call always throws, what comes after it where it is called is not run
					if certain and scopes.GetScope(self):IsCertainFromScope(frame.scope) then
						frame.scope:End(function_scope)
					end
				end

				frame.scope:UncertainReturn()
			end
		end

		-- an assertion that can be true is what the code after it can be run with, see NarrowByAssertion
		if assert_expression and assert_expression:IsTruthy() then
			return
		end
	end
end

-- what is run after this in the scope is not run, like after a return, if this is run. In a branch that
-- might not be run it only makes the function maybe end here. It is what a call to a function that always
-- throws does, and a loop that never ends
function control_flow.EndFlow(self--[[#: Analyzer]])
	local scope = scopes.GetScope(self)
	leave_function(scope)

	-- the root scope of a function is certain, as it is for a return
	if scope ~= scope:GetNearestFunctionScope() and scope:IsUncertain() then
		scope:UncertainReturn()
	else
		scope:CertainReturn()
	end
end

function control_flow.AssertError(
	self--[[#: Analyzer]],
	obj--[[#: TypeObject]],
	msg--[[#: Reason | string]],
	level--[[#: number | nil]],
	no_report--[[#: boolean | nil]]
)
	if obj:IsTruthy() then
		scopes.GetScope(self):UncertainReturn()
	else
		scopes.GetScope(self):CertainReturn()
	end

	if not no_report then
		analyzer_state.PushCurrentExpression(self, assert(call_stack.GetCallFrame(self, level)).call_node)
		error_handling.ThrownError(self, msg)
		analyzer_state.PopCurrentExpression(self)
	end
end

function control_flow.ThrowError(self--[[#: Analyzer]], msg--[[#: string]], level--[[#: number | nil]])--[[#: nil]]
	analyzer_state.PushCurrentExpression(
		self,
		assert(call_stack.GetCallFrame(self, level) or call_stack.GetCallFrame(self, 1)).call_node
	)
	error_handling.ThrownError(self, error_messages.plain_error(msg))
	analyzer_state.PopCurrentExpression(self)
end

-- like ThrowError, for what is wrong with the types and not thrown when the program is run
function control_flow.TypeError(self--[[#: Analyzer]], msg--[[#: string]], level--[[#: number | nil]])--[[#: nil]]
	analyzer_state.PushCurrentExpression(
		self,
		assert(call_stack.GetCallFrame(self, level) or call_stack.GetCallFrame(self, 1)).call_node
	)
	error_handling.Error(self, error_messages.plain_error(msg))
	analyzer_state.PopCurrentExpression(self)
end

local function every_branch_before_left(scope--[[#: LexicalScope]])--[[#: boolean]]
	local sibling = scope:GetPreviousConditionalSibling()

	while sibling do
		if not sibling.left_function then return false end

		sibling = sibling:GetPreviousConditionalSibling()
	end

	return true
end

function control_flow.Return(self--[[#: Analyzer]], node--[[#: Node]], types--[[#: List<|TypeObject|>]])
	local scope = scopes.GetScope(self)
	local function_scope = scope:GetNearestFunctionScope()
	leave_function(scope)

	if scope == function_scope then
		-- the root scope of the function when being called is definetly certain
			function_scope.uncertain_function_return = false
	elseif scope:IsUncertain() then
		function_scope.uncertain_function_return = true

		-- one of the branches is always run, so when the else and every branch before it leave the function, nothing
		-- after the if is run, up to the branch the if is in, which might not be run
		local branch = scope

		while branch:IsElseConditionalScope() and every_branch_before_left(branch) do
			local outer = assert(branch:GetParent())
			outer:CertainReturn()

			while outer ~= function_scope do
				outer.left_function = true

				if outer:IsUncertain() then break end

				outer = assert(outer:GetParent())
			end

			if outer == function_scope then
				function_scope.uncertain_function_return = false

				break
			end

			branch = outer
		end
	elseif function_scope.uncertain_function_return then
		function_scope.uncertain_function_return = false
	end

	local thrown = false

	if function_scope.lua_silent_error then
		local errored_scope = function_scope.lua_silent_error[1]

		if
			errored_scope and
			scopes.GetScope(self):IsCertainFromScope(errored_scope) and
			errored_scope:IsCertain()
		then
			thrown = true
		end
	end

	if not thrown then
		scope:CollectOutputSignatures(node, types)
	elseif not function_scope:GetOutputSignature()[1] then
		-- it always throws, a function that returns in some other way does not
			scope.throws = true
	end

	if scope:IsUncertain() then
		function_scope:UncertainReturn()
		scope:UncertainReturn()
	else
		-- this is certain for the scopes that always run it
		scope:CertainReturn()
	end
end

function control_flow.IsDefinetlyReachable(self--[[#: Analyzer]])
	do
		local obj = self.LEFT_SIDE_OR

		if obj then
			if obj:IsUncertain() then return false, "left side or is uncertain" end
		end
	end

	local scope = scopes.GetScope(self)
	local function_scope = scope:GetNearestFunctionScope()

	if not scope:IsCertain() then return false, "scope is uncertain" end

	if function_scope.uncertain_function_return == true then
		return false, "uncertain function return"
	end

	if function_scope.lua_silent_error then
		for _, scope in ipairs(function_scope.lua_silent_error) do
			if not scope:IsCertain() then
				return false, "parent function scope can throw an error"
			end
		end
	end

	for _, frame in ipairs(call_stack.GetCallStack(self)) do
		local scope = frame.scope

		if not scope:IsCertain() then return false, "call stack scope is uncertain" end

		if scope.uncertain_function_return == true then
			return false, "call stack scope has uncertain function return"
		end
	end

	return true
end

function control_flow.IsMaybeReachable(self--[[#: Analyzer]])
	local scope = scopes.GetScope(self)
	local function_scope = scope:GetNearestFunctionScope()

	if function_scope.lua_silent_error then
		for _, scope in ipairs(function_scope.lua_silent_error) do
			if not scope:IsCertain() then return false end
		end
	end

	return true
end

function control_flow.Print(self--[[#: Analyzer]], ...--[[#: ...TypeObject]])
	local node = analyzer_state.GetCurrentExpression(self)--[[# as Node]]
	local start, stop = node:GetStartStop()

	do
		local node = analyzer_state.GetCurrentStatement(self)--[[# as Node]]
		local start2, stop2 = node:GetStartStop()

		if start2 > start then
			start = start2
			stop = stop2
		end
	end

	local str = {}

	for i = 1, select("#", ...) do
		str[i] = tostring(select(i, ...))
	end

	print(node:GetCode():BuildSourceCodePointMessage(table.concat(str, ", "), start, stop, 1))
end

function control_flow.PushConditionalScope(
	self--[[#: Analyzer]],
	statement--[[#: Node]],
	truthy--[[#: boolean | nil]],
	falsy--[[#: boolean | nil]]
)
	local scope = scopes.CreateAndPushScope(self)
	scope:SetConditionalScope(true)
	scope:SetStatement(statement)
	scope:SetTruthy(truthy--[[# as boolean]])
	scope:SetFalsy(falsy--[[# as boolean]])
	return scope
end

function control_flow.PopConditionalScope(self--[[#: Analyzer]])
	scopes.PopScope(self)
end

-- the values printed with where in the code they are printed from, for print<|x|> and attest.print(x)
function control_flow.PrintValues(self--[[#: Analyzer]], values--[[#: List<|TypeObject|>]])--[[#: nil]]
	local str = {}

	for i, v in ipairs(values) do
		str[i] = tostring(v)
	end

	local line = table.concat(str, "\t") .. "\n"
	local info = lua_functions.GetCallInfo(self, 1)

	if info then
		local name = info.source

		if name:sub(1, 1) == "@" then name = name:sub(2) end

		line = string.format("%s:%d:%d: %s", name, info.line, info.col, line)
	end

	io.write(require("nattlua.cli.colors").green(line))
end

return control_flow
