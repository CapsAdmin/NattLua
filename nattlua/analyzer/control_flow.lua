--[[#local type { TFunction } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
local ipairs = ipairs
local table_remove = _G.table.remove
local table_insert = _G.table.insert
local Any = require("nattlua.types.any").Any
local Nil = require("nattlua.types.symbol").Nil
local Tuple = require("nattlua.types.tuple").Tuple
local Union = require("nattlua.types.union").Union
local math_huge = math.huge
local error_messages = require("nattlua.error_messages")
local debug_getinfo = _G.debug.getinfo
-- this turns out to be really hard so I'm trying 
-- naive approaches while writing tests
return function(META--[[#: ref any]])
	META:AddInitializer(function(self)
		self.call_stack_map = {}
		self.recursively_called = {}
	end)

	-- attest.expect_diagnostic says that the statement after it reports the diagnostic. It is the one that comes after
	-- it in the same list of statements, the ones in a function that it calls are not it. One that is the last one
	-- of a block is checked when everything is analyzed (test/environment.lua)
	local function arm_expected_diagnostics(self--[[#: any]], previous--[[#: any]], statement--[[#: any]])
		for _, expected in ipairs(self.expect_diagnostic) do
			if expected.after == previous and not expected.statement then expected.statement = statement end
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
	local function defines_function(statement--[[#: any]])
		if function_statements[statement.Type] then return true end

		local right = statement.right

		if right then
			if right.Type then return right.Type == "expression_function" end

			for _, exp in ipairs(right) do
				if exp.Type == "expression_function" then return true end
			end
		end

		return false
	end

	local function check_expected_diagnostics(self--[[#: any]], statement--[[#: any]])
		local list = self.expect_diagnostic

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
					for _, warning in ipairs(self.constant_expression_warnings_ordered) do
						if
							warning and
							warning.msg and
							error_messages.ErrorMessageToString(warning.msg):find(expected.msg)
						then
							expected.statement = false
							expected.after = false

							break
						end
					end
				end
			end

			if expected.statement == statement then
				local msg = "expected to find diagnostic: " .. expected.msg .. " (" .. expected.severity .. "), the statement after attest.expect_diagnostic did not report it"

				if statement.Code then
					local start, stop = statement:GetStartStop()
					msg = statement.Code:BuildSourceCodePointMessage(msg, start, stop, 1)
				end

				error(msg)
			end
		end
	end

	function META:AnalyzeStatements(statements)
		local previous = false

		for _, statement in ipairs(statements) do
			local expecting = self.expect_diagnostic and self.expect_diagnostic[1]

			if expecting and statement.Type ~= "statement_end_of_file" then
				arm_expected_diagnostics(self, previous, statement)
			end

			self:AnalyzeStatement(statement)

			if expecting or (self.expect_diagnostic and self.expect_diagnostic[1]) then
				check_expected_diagnostics(self, statement)
			end

			previous = statement

			if self:DidCertainBreak() then break end

			if self._continue_ then
				local scope = self:GetScope()

				-- a branch that might not be taken goes on after it, the code after it is what runs when it is not
				if
					scope:IsConditionalScope() and
					not scope:IsCertainFromScope(self._continue_.loop_scope)
				then
					self._continue_ = false
				end

				return
			end

			if self:GetScope():DidCertainReturn() then
				self:GetScope():ClearCertainReturn()
				return
			end
		end

		if self:GetScope().uncertain_function_return == nil then
			self:GetScope().uncertain_function_return = false
		end

		if statements[1] then
			self:GetScope().missing_return = statements[#statements].Type ~= "statement_return"
		else
			self:GetScope().missing_return = true
		end
	end

	do
		local push_break_state, get_break_state, get_offset, pop_break_state = META:SetupContextValue("break_state")
		local push_break_uncertainty, get_break_uncertainty, get_break_uncertainty_offset, pop_break_uncertainty = META:SetupContextValue("break_uncertainty")

		-- Enhanced Break function using context management
		function META:Break()
			local scope = self:GetScope()
			local loop_scope = scope:GetNearestLoopScope()
			-- Use context system to track break states
			local break_state = {
				break_scope = scope,
				loop_scope = loop_scope,
				is_certain = scope:IsCertain(),
				is_uncertain = scope:IsUncertain(),
			}
			push_break_state(self, break_state)

			scope:End(loop_scope)

			-- the scopes that always break, up to the branch that does, are left for after the loop
			for _, left in ipairs(scope.ParentList) do
				if left == loop_scope then break end

				left.broke_out_of = loop_scope

				if left:IsUncertain() then break end
			end

			self:PushScope(loop_scope)
			self.narrowing_store:ApplyMutationsAfterStatement(scope, true, scope:GetTrackedNarrowings(), self)
			self:PopScope()
		end

		-- the code after a continue in a branch, or a goto to the end of the loop, runs when the branch was not taken
		function META:Continue()
			local scope = self:GetScope()
			local loop_scope = scope:GetNearestLoopScope()

			if not loop_scope then return end

			scope:End(loop_scope)

			if scope ~= loop_scope then
				self:PushScope(loop_scope)
				self.narrowing_store:ApplyMutationsAfterStatement(scope, true, scope:GetTrackedNarrowings(), self)
				self:PopScope()
			end

			self._continue_ = {loop_scope = loop_scope}
		end

		function META:DidCertainBreak()
			local break_state = get_break_state(self)
			return break_state and break_state.is_certain or false
		end

		function META:DidUncertainBreak()
			local break_state = get_break_state(self)
			return break_state and break_state.is_uncertain or false
		end

		-- a loop in a loop that may have broken out is analyzed as if it runs any number of times, but not a loop of a
		-- function that is called there, the break is of the loop of the caller
		function META:DidUncertainBreakAround(loop_scope--[[#: LexicalScope]])--[[#: boolean]]
			local break_state = get_break_state(self)

			if not break_state or not break_state.is_uncertain then return false end

			return break_state.loop_scope == loop_scope or break_state.loop_scope:Contains(loop_scope)
		end

		-- Get the current break scope (for debugging/inspection)
		function META:GetBreakScope()
			local break_state = get_break_state(self)
			return break_state and break_state.break_scope or nil
		end

		function META:ClearBreak()
			if get_break_state(self) then pop_break_state(self) end
		end

		-- Enhanced uncertainty management using context system
		function META:PushBreakUncertainty(loop_scope--[[#: LexicalScope]], is_uncertain--[[#: boolean]])
			local uncertainty_state = {
				loop_scope = loop_scope,
				is_uncertain = is_uncertain,
				previous_uncertain = self:IsInBreakUncertainty(),
			}
			push_break_uncertainty(self, uncertainty_state)
		end

		function META:PopBreakUncertainty()
			if get_break_uncertainty(self) then pop_break_uncertainty(self) end
		end

		function META:IsInBreakUncertainty(target_scope)
			local uncertainty_state = get_break_uncertainty(self)

			if not uncertainty_state then return false end

			if target_scope then
				return uncertainty_state.loop_scope == target_scope and uncertainty_state.is_uncertain
			end

			return uncertainty_state.is_uncertain
		end

		-- Enhanced loop entry using existing patterns
		function META:EnterLoop(statement--[[#: Node]], condition_obj--[[#: TypeObject | nil]])
			local loop_scope = self:PushConditionalScope(
				statement,
				condition_obj and condition_obj:IsTruthy() or nil,
				condition_obj and condition_obj:IsFalsy() or nil
			)
			loop_scope:SetLoopScope(true)
			-- Use existing uncertain loop context management but enhance it
			local has_uncertain_condition = condition_obj and condition_obj:IsTruthy() and condition_obj:IsFalsy()
			local has_uncertain_break = self:DidUncertainBreakAround(loop_scope)

			if has_uncertain_condition or has_uncertain_break then
				loop_scope.AnyNumberOfTimes = true
				self:PushUncertainLoop(loop_scope)
				self:PushBreakUncertainty(loop_scope, true)
			else
				self:PushUncertainLoop(false)
				self:PushBreakUncertainty(loop_scope, false)
			end

			return loop_scope
		end

		-- Enhanced loop exit using existing patterns
		function META:ExitLoop(loop_scope)
			self:PopBreakUncertainty()
			self:PopUncertainLoop()
			self:PopConditionalScope()
			-- Clear any breaks that were resolved by this loop level
			local break_state = get_break_state(self)

			if break_state and break_state.loop_scope == loop_scope then
				self:ClearBreak()
			end
		end

		-- Enhanced widening that works with context system
		function META:WidenForUncertainty(obj, loop_scope--[[#: LexicalScope]])
			if
				self:IsInBreakUncertainty(loop_scope) or
				self:IsInUncertainLoop(loop_scope) or
				self:DidUncertainBreakAround(loop_scope)
			then
				return obj:Widen()
			end

			return obj
		end

		-- Enhanced break checking that respects loop boundaries
		function META:DidBreakForLoop(loop_scope--[[#: LexicalScope]])--[[#: boolean, boolean]]
			local break_state = get_break_state(self)

			if not break_state then return false, false end

			-- Check if the break applies to this specific loop
			local applies_to_loop = break_state.loop_scope == loop_scope or
				loop_scope:Contains(break_state.loop_scope)

			if not applies_to_loop then return false, false end

			return break_state.is_certain, break_state.is_uncertain
		end

		-- Helper to check if we should continue loop iteration
		function META:ShouldContinueLoop(loop_scope)--[[#: boolean, "certain_break" | "uncertain_break" | "certain_return" | "uncertain_return" | nil]]
			local certain_break, uncertain_break = self:DidBreakForLoop(loop_scope)

			if certain_break then return false, "certain_break" end

			if uncertain_break then return false, "uncertain_break" end

			if self:GetScope():DidCertainReturn() then
				return false, "certain_return"
			end

			if self:GetScope():DidUncertainReturn() then
				return false, "uncertain_return"
			end

			return true, nil
		end

		-- Context-aware break state management for nested loops
		function META:PushLoopContext(statement--[[#: Node]], condition_obj--[[#: TypeObject | nil]])
			-- Save the current break state before entering nested context
			local current_break = get_break_state(self)

			--	self:PushContextRef("saved_break_state", current_break)
			-- Clear break state for the new loop level
			if current_break then pop_break_state(self) end

			return self:EnterLoop(statement, condition_obj)
		end

		function META:PopLoopContext(loop_scope)
			self:ExitLoop(loop_scope)

			do
				return
			end

			-- Restore any saved break state from outer loops
			local saved_break = self:GetContextValue("saved_break_state")

			if saved_break then
				self:PopContextValue("saved_break_state")

				if saved_break ~= nil then push_break_state(self, saved_break) end
			end
		end
	end

	function META:AnalyzeStatementsAndCollectOutputSignatures(statement)
		local scope = self:GetScope()
		scope:MakeFunctionScope(statement)
		self:AnalyzeStatements(statement.statements)

		if scope.missing_return and self:IsMaybeReachable() then
			self:Return(statement, {Nil()})
		end

		local out = {}

		for i, ret in ipairs(scope:GetOutputSignature()--[[# as List<|any|>]]) do
			out[i] = ret
		end

		scope:ClearCertainOutputSignatures()
		return out
	end

	-- What an assertion says is true for the rest of the scope it is in, the code after it only runs when
	-- it did not fail. However uncertain it is that the scope is run at all, like when it is called from a
	-- condition. It is not when the assertion is only run if the left side of an or is not true.
	function META:NarrowByAssertion()
		if self.LEFT_SIDE_OR and self.LEFT_SIDE_OR:IsUncertain() then return end

		-- a call the analyzer makes has no node of what it is given
		local call_node = self:GetCallFrame(1).call_node

		if call_node and call_node.expressions[1] then
			self.refinement_shadow:ApplyAssertion(self, call_node.expressions[1])
		end
	end

	function META:ThrowSilentError(assert_expression)
		if assert_expression and assert_expression:IsCertainlyTrue() then return end

		-- an error that is thrown whenever this is run, not one of an assertion that can be true or of the left side of
		-- an or
		local certain = (not assert_expression or assert_expression:IsCertainlyFalse()) and
			(
				not self.LEFT_SIDE_OR or
				self.LEFT_SIDE_OR:IsCertainlyTrue()
			)

		if certain then self:GetScope():End(self:GetScope():GetNearestFunctionScope()) end

		local frames = self:GetCallStack()
		-- the function that is called throws to the one that calls it if it throws whichever way it is
		-- run, which it does not if it can return before this
		local throws_from = #frames

		while
			throws_from > 1 and
			not frames[throws_from].scope:GetNearestFunctionScope().uncertain_function_return
		do
			throws_from = throws_from - 1
		end

		for i, frame in ipairs(frames) do
			local function_scope = frame.scope:GetNearestFunctionScope()

			if not assert_expression or assert_expression:IsCertainlyTrue() then
				if not self.LEFT_SIDE_OR or self.LEFT_SIDE_OR:IsCertainlyTrue() then
					if i >= throws_from then
						function_scope.lua_silent_error = function_scope.lua_silent_error or {}
						table_insert(function_scope.lua_silent_error, self:GetScope())

						-- the call always throws, what comes after it where it is called is not run
						if certain and self:GetScope():IsCertainFromScope(frame.scope) then
							frame.scope:End(function_scope)
						end
					end

					frame.scope:UncertainReturn()
				end
			end

			if assert_expression and assert_expression:IsTruthy() then
				-- track the assertion expression
				local tracked_objects
				local tracked_from_scope = self.narrowing_store:GetTrackedObjects(nil, frame.scope, self)

				if tracked_from_scope[1] then
					local current_tracked = self.narrowing_store:GetTrackedObjects(nil, nil, self)
					tracked_objects = {}

					for _, a in ipairs(tracked_from_scope) do
						for _, b in ipairs(current_tracked) do
							if
								(
									a.kind == "upvalue" and
									b.kind == "upvalue" and
									a.upvalue == b.upvalue
								)
								or
								(
									a.kind == "table" and
									b.kind == "table" and
									a.obj == b.obj
								)
							then
								table_insert(tracked_objects, a)
							end
						end
					end
				end

				self:PushScope(function_scope)
				self.narrowing_store:ApplyMutationsAfterStatement(frame.scope, false, tracked_objects, self)
				self:PopScope()
				return
			end

			-- the code after the call in that scope is only reached if the condition of it is not true, when the
			-- error is certain. If the error might not be thrown it tells nothing of the condition
			if self:GetScope():IsCertainFromScope(frame.scope) then
				-- it is known after the if that it is in, which is in the scope that the branch of it is in, and not in the whole function
				self:PushScope(frame.scope:GetParent() or function_scope)
				self.narrowing_store:ApplyMutationsAfterStatement(frame.scope, true, frame.scope:GetTrackedNarrowings(), self)
				self:PopScope()
			end
		end
	end

	-- what is run after this in the scope is not run, like after a return, if this is run. In a branch that
	-- might not be run it only makes the function maybe end here. It is what a call to a function that always
	-- throws does, and a loop that never ends
	function META:EndFlow()
		local scope = self:GetScope()
		scope:End(scope:GetNearestFunctionScope())

		-- the root scope of a function is certain, as it is for a return
		if scope ~= scope:GetNearestFunctionScope() and scope:IsUncertain() then
			scope:UncertainReturn()
		else
			scope:CertainReturn()
		end
	end

	function META:AssertError(obj, msg--[[#: Reason | string]], level--[[#: number]], no_report--[[#: boolean | nil]])
		-- track "if x then" which has no binary or prefix operators
		if obj.Type == "union" then
			self.narrowing_store:TrackUpvalueUnion(obj, obj:GetTruthy(), obj:GetFalsy(), nil, self)
		end

		self.lua_assert_error_thrown = {
			msg = msg,
			obj = obj,
		}

		if obj:IsTruthy() then
			self:GetScope():UncertainReturn()
		else
			self:GetScope():CertainReturn()
		end

		local old = {}

		for i, upvalue in ipairs(self:GetScope().upvalues.runtime.list) do
			old[i] = upvalue
		end

		local scope = self:GetScope()
		local tracked = self.narrowing_store:GetTrackedObjects(old, nil, self)
		self:PushScope(self:GetScope():GetNearestFunctionScope())
		self.narrowing_store:ApplyMutationsAfterStatement(scope, false, tracked, self)
		self:PopScope()

		if not no_report then
			self:PushCurrentExpression(self:GetCallFrame(level).call_node)
			self:Error(msg)
			self:PopCurrentExpression()
		end
	end

	function META:ThrowError(msg, level--[[#: number]])
		self.lua_error_thrown = msg
		self:PushCurrentExpression((self:GetCallFrame(level) or self:GetCallFrame(1)).call_node)
		self:Error(error_messages.plain_error(msg))
		self:PopCurrentExpression()
	end

	function META:Return(node--[[#: Node]], types--[[#: List<|TypeObject|>]])
		local scope = self:GetScope()
		local function_scope = scope:GetNearestFunctionScope()

		scope:End(function_scope)

		-- the scopes that always return, up to the branch that does, are left for the rest of the function
		for _, left in ipairs(scope.ParentList) do
			if left == function_scope then break end

			left.left_by_return = true

			if left:IsUncertain() then break end
		end

		if scope == function_scope then
			-- the root scope of the function when being called is definetly certain
			function_scope.uncertain_function_return = false
		elseif scope:IsUncertain() then
			function_scope.uncertain_function_return = true

			-- else always hits, so even if the else part is uncertain
			-- it does mean that this function at least returns something
			if scope:IsElseConditionalScope() then
				function_scope.uncertain_function_return = false
				function_scope:CertainReturn()
			end
		elseif function_scope.uncertain_function_return then
			function_scope.uncertain_function_return = false
		end

		local thrown = false

		if function_scope.lua_silent_error then
			local errored_scope = function_scope.lua_silent_error[1]

			if
				errored_scope and
				self:GetScope():IsCertainFromScope(errored_scope) and
				errored_scope:IsCertain()
			then
				thrown = true
			end
		end

		if not thrown then
			scope:CollectOutputSignatures(node, types)
		elseif not function_scope.returns[1] then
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

		-- what is known when the return is not run is known after the if that the return is in, where it
		-- is not known is the code after the scope that has that if
		local if_scope = scope:GetStatementType() == "statement_if" and scope:GetParent()

		-- the refinements say what is known after the if, see ApplyAfter
		if if_scope and not self.legacy_narrowing then return end

		if if_scope and if_scope ~= function_scope and function_scope:Contains(if_scope) then
			self:PushScope(if_scope)
			self.narrowing_store:ApplyMutationsAfterStatement(scope, true, scope:GetTrackedNarrowings(), self, true)
			self:PopScope()

			if scope.equality_when_not_taken then
				self.narrowing_store:AddEquality(if_scope, scope.equality_when_not_taken)
			end

			return
		end

		self:PushScope(function_scope)
		self.narrowing_store:ApplyMutationsAfterStatement(scope, true, scope:GetTrackedNarrowings(), self)
		self:PopScope()

		if if_scope and scope.equality_when_not_taken then
			self.narrowing_store:AddEquality(function_scope, scope.equality_when_not_taken)
		end
	end

	do
		local push, get, get_offset, pop, get_stack = META:SetupContextValue("call_stack")

		function META:GetCallStack()
			return get_stack(self) or {}
		end

		function META:GetCallFrame(level)
			return get_offset(self, level or 1)
		end

		META.max_callstack = 100
		META.max_recursion_unrolls = 25

		-- copies of a function (like the ones made when a table is passed to an any call) are the same function
		local function get_function_key(obj--[[#: TypeObject]])
			return (obj--[[# as TFunction]]).GetFunctionBodyNode and (obj--[[# as TFunction]]):GetFunctionBodyNode() or obj
		end

		function META:PushCallFrame(obj, call_node--[[#: Node | nil]], not_recursive_call--[[#: boolean | nil]])
			local function_key = get_function_key(obj)

			if (self.recursively_called--[[# as Map<|any, any|>]])[function_key] then
				return self.recursively_called[function_key]
			end

			local current_unrolls = 0--[[# as number]]
			local same_func_count = 0--[[# as number]]

			if call_node then
				for _, frame in ipairs(self:GetCallStack()) do
					if frame.call_node == call_node then current_unrolls = current_unrolls + 1 end

					if get_function_key(frame.obj) == function_key then
						same_func_count = same_func_count + 1
					end
				end
			end

			if
				self:IsRuntime() and
				call_node and
				not not_recursive_call and
				not obj:HasReferenceTypes()
			then
				-- if the callnode is the same, or the same function appears too many times,
				-- we're doing some infinite recursion 
				if
					current_unrolls > self.max_recursion_unrolls or
					same_func_count > self.max_recursion_unrolls
				then
					self:Warning(error_messages.recursion_limit_reached())

					if obj:IsExplicitOutputSignature() then
						-- so if we have explicit return types, just return those
						self.recursively_called[function_key] = obj:GetOutputSignature():CopyForReturn()
						return self.recursively_called[function_key]
					end

					self.recursively_called[function_key] = Tuple():AddRemainder(Tuple({Any()}):SetRepeat(math_huge))
					return self.recursively_called[function_key]
				end
			end

			if #self:GetCallStack() > self.max_callstack then
				local len = 501

				while debug_getinfo(len--[[# as 0 .. inf]], "l") do
					len = len + 1
				end

				self:Error(error_messages.analyzer_callstack_too_deep(#self:GetCallStack(), len))
				return Tuple():AddRemainder(Tuple({Any()}):SetRepeat(math.huge))
			end

			local val = {
				obj = obj,
				call_node = call_node,
				scope = self:GetScope(),
			}

			if call_node then self.call_stack_map[call_node] = val end

			push(self, val)
		end

		function META:PopCallFrame()
			local val = self:GetCallFrame()
			pop(self)

			if val.call_node then self.call_stack_map[val.call_node] = nil end
		end
	end

	function META:IsDefinetlyReachable()
		do
			local obj = self.LEFT_SIDE_OR

			if obj then
				if obj:IsUncertain() then return false, "left side or is uncertain" end
			end
		end

		local scope = self:GetScope()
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

		for _, frame in ipairs(self:GetCallStack()) do
			local scope = frame.scope

			if not scope:IsCertain() then
				return false, "call stack scope is uncertain"
			end

			if scope.uncertain_function_return == true then
				return false, "call stack scope has uncertain function return"
			end
		end

		return true
	end

	function META:IsMaybeReachable()
		local scope = self:GetScope()
		local function_scope = scope:GetNearestFunctionScope()

		if function_scope.lua_silent_error then
			for _, scope in ipairs(function_scope.lua_silent_error) do
				if not scope:IsCertain() then return false end
			end
		end

		for _, frame in ipairs(self:GetCallStack()) do
			local parent_scope = frame.scope

			if parent_scope.uncertain_function_return then return true end

			if not parent_scope:IsCertain() and parent_scope:IsCertainFromScope(scope) then
				return false
			end
		end

		return true
	end

	function META:Print(...)
		local node = self:GetCurrentExpression()--[[# as Node]]
		local start, stop = node:GetStartStop()

		do
			local node = self:GetCurrentStatement()--[[# as Node]]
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

		print(node.Code:BuildSourceCodePointMessage(table.concat(str, ", "), start, stop, 1))
	end

	function META:PushConditionalScope(statement--[[#: Node]], truthy--[[#: boolean | nil]], falsy--[[#: boolean | nil]])
		local scope = self:CreateAndPushScope()
		scope:SetConditionalScope(true)
		scope:SetStatement(statement)
		scope:SetTruthy(truthy--[[# as boolean]])
		scope:SetFalsy(falsy--[[# as boolean]])
		return scope
	end

	function META:PopConditionalScope()
		self:PopScope()
	end
end
