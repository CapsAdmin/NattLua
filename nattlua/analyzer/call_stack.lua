--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

--[[#local type { TFunction, TTuple } = import("~/nattlua/types/kinds.lua")]]

--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]

--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

local ipairs = ipairs
local current_environment = require("nattlua.analyzer.base.current_environment")
local error_handling = require("nattlua.analyzer.base.error_handling")
local scopes = require("nattlua.analyzer.base.scopes")
local Any = require("nattlua.types.any").Any
local Tuple = require("nattlua.types.tuple").Tuple
local shared = require("nattlua.types.shared")
local math_huge = math.huge
local math_max = math.max
local error_messages = require("nattlua.error_messages")
local debug_getinfo = _G.debug.getinfo
local table_insert = _G.table.insert
local table_remove = _G.table.remove
local call_stack = {}

do
	function call_stack.GetCallStack(self--[[#: Analyzer]])
		return self.call_stack
	end

	function call_stack.GetCallFrame(self--[[#: Analyzer]], level--[[#: number | nil]])
		return self.call_stack[#self.call_stack - (level or 1) + 1]
	end

	-- copies of a function (like the ones made when a table is passed to an any call) are the same function
	local function get_function_key(obj--[[#: TypeObject]])
		return (
				obj
			--[[# as TFunction]]).GetFunctionBodyNode and
			(
				obj
			--[[# as TFunction]]):GetFunctionBodyNode() or
			obj
	end

	-- whether the body of the function is being analyzed, by a call that is on the stack. The frame that a call of a union
	-- has for the function is there before it is called
	function call_stack.IsBeingCalled(self--[[#: Analyzer]], obj--[[#: TypeObject]])--[[#: boolean]]
		local function_key = get_function_key(obj)

		for _, frame in ipairs(call_stack.GetCallStack(self)) do
			if not frame.of_union_call and get_function_key(frame.obj) == function_key then
				return true
			end
		end

		return false
	end

	-- a call that gives a function nothing more precise than a call of it that is being analyzed was given finds out
	-- nothing that one does not, like a recursion whose arguments stay the same or only get wider from one call to the
	-- next. Unrolling it ends only at the recursion limit
	local function no_more_precise(obj--[[#: TFunction]], input--[[#: TTuple]], frame_input--[[#: TTuple]])--[[#: boolean]]
		local data = input:GetData()
		local frame_data = frame_input:GetData()
		local node = obj:GetFunctionBodyNode()
		local offset = node and node.self_call and 1 or 0
		-- the body sees what a parameter is declared as whatever it is given, unless it is a ref. An analyzer function sees
		-- what it is given, and the type arguments of a generic function are found in that
		local declared = node and
			obj:IsExplicitInputSignature() and
			not obj:GetAnalyzerFunction() and
			not node.identifiers_typesystem

		for i = 1, math_max(#data, #frame_data) do
			if not declared or obj:IsInputModifier(i - offset, "ref") then
				local arg, frame_arg = data[i], frame_data[i]

				if
					not arg or
					not frame_arg or
					not shared.IsSubsetOfWithoutReason(frame_arg, arg)
				then
					return false
				end
			end
		end

		return true
	end

	function call_stack.PushCallFrame(
		self--[[#: Analyzer]],
		obj--[[#: TFunction]],
		call_node--[[#: Node | nil]],
		not_recursive_call--[[#: boolean | nil]],
		input--[[#: TTuple | nil]]
	)
		local function_key = get_function_key(obj)

		if self.recursively_called[function_key] then
			return self.recursively_called[function_key]
		end

		local current_unrolls = 0--[[# as number]]
		local same_func_count = 0--[[# as number]]
		local repeats_frame = false

		if call_node then
			for _, frame in ipairs(call_stack.GetCallStack(self)) do
				if frame.call_node == call_node then current_unrolls = current_unrolls + 1 end

				if get_function_key(frame.obj) == function_key then
					same_func_count = same_func_count + 1

					if input and frame.input and not repeats_frame then
						repeats_frame = no_more_precise(obj, input, frame.input)
					end
				end
			end
		end

		if
			current_environment.IsRuntime(self) and
			call_node and
			not not_recursive_call
		then
			if repeats_frame then
				-- what it returns is what the call that is being analyzed finds, which is not known yet
				if not obj:IsExplicitOutputSignature() then
					return Tuple():AddRemainder(Tuple({Any()}):SetRepeat(math_huge))
				end

				local node = obj:GetFunctionBodyNode()

				-- what a generic or an analyzer function returns depends on the call
				if
					node and
					not node.identifiers_typesystem and
					not obj:GetAnalyzerFunction()
				then
					return obj:GetOutputSignature():CopyForReturn()
				end
			end

			-- if the callnode is the same, or the same function appears too many times,
			-- we're doing some infinite recursion 
			if
				current_unrolls > self.max_recursion_unrolls or
				same_func_count > self.max_recursion_unrolls
			then
				error_handling.Warning(self, error_messages.recursion_limit_reached())

				if obj:IsExplicitOutputSignature() then
					-- so if we have explicit return types, just return those
					self.recursively_called[function_key] = obj:GetOutputSignature():CopyForReturn()
					return self.recursively_called[function_key]
				end

				self.recursively_called[function_key] = Tuple():AddRemainder(Tuple({Any()}):SetRepeat(math_huge))
				return self.recursively_called[function_key]
			end
		end

		if #call_stack.GetCallStack(self) > self.max_callstack then
			local len = 501

			while debug_getinfo(len--[[# as 0 .. max]], "l") do
				len = len + 1
			end

			error_handling.Error(
				self,
				error_messages.analyzer_callstack_too_deep(#call_stack.GetCallStack(self), len)
			)
			return Tuple():AddRemainder(Tuple({Any()}):SetRepeat(math.huge))
		end

		local val = {
			obj = obj,
			call_node = call_node,
			scope = scopes.GetScope(self),
			input = input,
			of_union_call = false--[[# as boolean]],
		}

		if call_node then self.call_stack_map[call_node] = val end

		table_insert(self.call_stack, val)
	end

	function call_stack.PopCallFrame(self--[[#: Analyzer]])
		local val = assert(table_remove(self.call_stack))

		if val.call_node then self.call_stack_map[val.call_node] = nil end
	end
end

return call_stack
