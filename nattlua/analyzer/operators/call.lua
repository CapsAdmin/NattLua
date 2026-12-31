--[[#local type { TFunction, TUnion, TTable, TAny } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TTuple } = import("~/nattlua/types/kinds.lua")]]

--[[#local type { TDeferred } = import("~/nattlua/types/deferred.lua")]]

--[[#local type TypeFunctionCall = {func = TFunction, input = TTuple, result = false | TDeferred}]]
--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
--[[#local type { AssignedKind, Target } = import("~/nattlua/analyzer/outside_assignments.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
local outside_assignments = require("nattlua.analyzer.outside_assignments")
local type_values = require("nattlua.analyzer.type_values")
local current_environment = require("nattlua.analyzer.base.current_environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local control_flow = require("nattlua.analyzer.control_flow")
local call_stack = require("nattlua.analyzer.call_stack")
local error_handling = require("nattlua.analyzer.base.error_handling")
local scopes = require("nattlua.analyzer.base.scopes")
local mutator_helpers = require("nattlua.analyzer.mutator_helpers")
local Tuple = require("nattlua.types.tuple").Tuple
local LString = require("nattlua.types.string").LString
local Union = require("nattlua.types.union").Union
local Any = require("nattlua.types.any").Any
local Nil = require("nattlua.types.symbol").Nil
local Deferred = require("nattlua.types.deferred").Deferred
local error_messages = require("nattlua.error_messages")
local shared = require("nattlua.types.shared")
local ipairs = _G.ipairs
local table_insert = _G.table.insert
local table_remove = _G.table.remove
local math_huge = _G.math.huge
local Number = require("nattlua.types.number").Number
local LNumber = require("nattlua.types.number").LNumber

local call_operator = {}
local function needs_input_copy(obj--[[#: TypeObject]])--[[#: boolean]]
	if obj.Type == "any" then return true end

	if obj.Type == "function" then return obj:GetFunctionBodyNode() ~= nil end

	if obj.Type == "tuple" then
		local first = obj:GetFirstValue()
		return first and needs_input_copy(first) or false
	end

	if obj.Type == "union" then
		for _, val in ipairs(obj:GetData()) do
			if needs_input_copy(val) then return true end
		end

		return false
	end

	return false
end

-- the first overload that takes the arguments is called. When none takes all of them, an argument that is a union
-- is each of its members, and each calls the overload that takes it
local function call_overloads(
	analyzer--[[#: Analyzer]],
	overloads--[[#: List<|TFunction|>]],
	input--[[#: TTuple]],
	call_node--[[#: Node | nil]]
)--[[#: (TTuple, nil) | (false, Reason)]]
	local errors = {}--[[# as Reason]]

	for _, obj in ipairs(overloads) do
		if input:GetElementCount() < obj:GetInputSignature():GetMinimumLength() then
			table_insert(
				errors,
				{
					"invalid amount of arguments: ",
					input,
					" ~= ",
					obj:GetInputSignature(),
				}
			)
		else
			local ok, reason = input:IsSubsetOfTuple(obj:GetInputSignature())

			if ok then
				local arguments = needs_input_copy(obj) and input:Copy() or input
				local res, reason = call_operator.Call(analyzer, obj, arguments, call_node, true)

				if res then return res end

				if reason then table_insert(errors, reason) end
			else
				table_insert(errors, {obj:GetInputSignature(), ": ", reason or error_messages.subset(input, obj:GetInputSignature())})
			end
		end
	end

	for i, arg in ipairs(input:GetData()) do
		if arg.Type == "union" and arg:GetCardinality() > 1 and arg:GetCardinality() <= 64 then
			local result = false--[[# as false | TTuple]]

			for _, member in ipairs(arg:GetData()) do
				local split = input:Copy()
				split:Set(i, member)
				local res, reason = call_overloads(analyzer, overloads, split, call_node)

				if not res then return false, reason end

				result = result and result:Copy():Merge(res) or res:Copy()
			end

			return assert(result)
		end
	end

	return false, error_messages.because({"no overload takes ", input}, errors)
end

local function union_call(self--[[#: TUnion]], analyzer--[[#: Analyzer]], input--[[#: TTuple]], call_node--[[#: Node | nil]])--[[#: (TTuple, nil) | (false, Reason)]]
	if self:IsEmpty() then
		return false, error_messages.operation("call", "union")
	end

	do
		-- make sure the union is callable, we pass the analyzer and 
		-- it will throw errors if the union contains something that is not callable
		-- however it will continue and just remove those values from the union
		local truthy_union = Union()

		for _, v in ipairs(self.Data) do
			if current_environment.IsRuntime(analyzer) then
				if v.Type == "tuple" then v = error_handling.GetFirstValue(analyzer, v) end
			end

			if v.Type ~= "function" and v.Type ~= "table" and v.Type ~= "any" then
				if not (v:IsNil() and shared.IsNilUnchecked()) then
					error_handling.Error(analyzer, error_messages.union_contains_non_callable(self, v))
				end
			else
				truthy_union:AddType(v)
			end
		end

		truthy_union:SetUpvalue(self:GetUpvalue())
		self = truthy_union
	end

	if self:IsOverloads() then
		return call_overloads(analyzer, self.Data--[[# as List<|TFunction|>]], input, call_node)
	end

	local new = Union()

	for _, obj in ipairs(self:GetData()) do
		if obj.Type == "function" then
			local recursively_called = call_stack.PushCallFrame(analyzer, obj, call_node, nil, input)

			if recursively_called then return recursively_called end

			assert(call_stack.GetCallFrame(analyzer)).of_union_call = true
		end

		local arguments = needs_input_copy(obj) and input:Copy() or input
		local val, err = call_operator.Call(analyzer, obj, arguments, call_node, true)

		if not val then
			error_handling.Error(analyzer, err)
		else
			local result = val--[[# as TypeObject | false | nil]]

			if val.Type == "tuple" and val:HasOneValue() then
				local only = val:GetData()[1]

				-- a function that gives one of several tuples, or that is declared to give several values, still does as one
				-- of the results
				if only and (only.Type == "union" or only.Type == "tuple") then
					result = only
				else
					result, err = (val--[[# as TTuple]]):GetFirstValue()
				end
			elseif val.Type == "union" and val:GetMinimumLength() == 1 then
				result, err = (val--[[# as TUnion]]):GetAtTupleIndex(1)
			end

			if result then new:AddType(result) else error_handling.Error(analyzer, assert(err)) end
		end

		if obj.Type == "function" then call_stack.PopCallFrame(analyzer) end
	end

	return Tuple({new})
end

local function tuple_call(self--[[#: TTuple]], analyzer--[[#: Analyzer]], input--[[#: TTuple]], call_node--[[#: Node | nil]])--[[#: (TTuple, nil) | (false, Reason)]]
	return call_operator.Call(analyzer, (error_handling.GetFirstValue(analyzer, self)), input, call_node, true)
end

local function table_call(self--[[#: TTable]], analyzer--[[#: Analyzer]], input--[[#: TTuple]], call_node--[[#: Node | nil]])--[[#: (TTuple, nil) | (false, Reason)]]
	if not self:GetMetaTable() then
		return false,
		error_messages.because(error_messages.table_index(self, "__call"), {"it has no metatable"})
	end

	local __call, reason = (self:GetMetaTable()--[[# as TTable]]):Get(LString("__call"))

	if __call then
		local new_input = {self}

		for _, v in ipairs(input:GetData()) do
			table_insert(new_input, v)
		end

		return call_operator.Call(analyzer, __call, Tuple(new_input), call_node, true)
	end

	return false,
	error_messages.because(error_messages.table_index(self, "__call"), reason)
end

-- A function that is given to a function that does not say when it calls it can have been called any number of times
-- after that, and before what is analyzed of it. What it assigns to is then what it was or what it is assigned.
local widen_given_functions
-- the same for one value, for the analyzer functions that do not know how many times they call it
local widen_given

do
	-- the variable that the function sees by the name
	local function find_upvalue(func--[[#: TFunction]], target--[[#: Target]])--[[#: TUpvalue | nil]]
		local scope = func:GetScope()
		local position = func:GetUpvaluePosition()
		local upvalue = scope and scope:FindUpvalue(target.name, "runtime")

		-- a local of the same name that is declared after the function
		while upvalue and position and upvalue:GetPosition() > position do
			upvalue = upvalue:GetShadow() or nil
		end

		if not upvalue or target.declaration and upvalue:GetIdentifier() ~= target.declaration then
			return nil
		end

		return upvalue
	end

	-- one value is an example of what it can be, but not false or nil, as what else it is is known from what is
	-- assigned. Several values are taken to be all of them when the assigned one is not known
	local function add_known(union--[[#: ref TUnion]], val--[[#: TypeObject]], kind--[[#: AssignedKind]])
		if val.Type ~= "union" then
			union:AddType(val.Type == "symbol" and val or val:Widen())
			return
		end

		for _, member in ipairs(val:GetData()) do
			union:AddType((member.Type == "symbol" or kind == "unknown") and member or member:Widen())
		end
	end

	local function widen_field(
		analyzer--[[#: Analyzer]],
		tbl--[[#: TTable]],
		key--[[#: TypeObject]],
		target--[[#: Target]]
	)
		local contract = tbl:GetContract()
		local current = tbl:GetMutatedValue(key, scopes.GetScope(analyzer)) or
			tbl:Get(key) or
			Nil()
		local val

		if contract then
			if contract.Type ~= "table" or contract:IsReadOnlyKey(key) then return end

			local declared = contract:Get(key)

			if not declared then return end

			val = type_values.NewValueOfType(analyzer, declared)
		else
			local union = Union()
			add_known(union, current, target.kind)
			val = (
					outside_assignments.AddKind(union, target.kind) or
					outside_assignments.SaysMore(union)
				)
				and
				union:Simplify() or
				Any()
		end

		if not shared.Equal(current, val) then
			mutator_helpers.MutateTable(analyzer, tbl, key, val)
		end
	end

	local function widen_entries(analyzer--[[#: Analyzer]], tbl--[[#: TTable]], target--[[#: Target]])
		local key = target.entry == "list" and Number() or Any()

		-- what it is declared as, or what the function was seen to put there, says more
		local contract = tbl:GetContract() or tbl
		local known = contract.Type == "table" and contract:FindKeyValWide(key)

		if known then
			local first = LNumber(1)
			local current = tbl:GetMutatedValue(first, scopes.GetScope(analyzer))

			if target.entry == "list" and current and not contract:IsReadOnlyKey(known.key) then
				local union = Union({current, type_values.NewValueOfType(analyzer, known.val), Nil()}):Simplify()

				if not shared.Equal(current, union) then
					mutator_helpers.MutateTable(analyzer, tbl, first, union)
				end
			end
		end

		if known or tbl:GetContract() then return end

		local union = Union()
		-- a key that is not known is not tracked as a mutation, see newindex_table
		tbl:Set(key, outside_assignments.AddKind(union, target.kind) and union:Simplify() or Any(), true)
	end

	local function widen_variable(analyzer--[[#: Analyzer]], upvalue--[[#: TUpvalue]], target--[[#: Target]])
		local current = upvalue:GetMutatedValue(scopes.GetScope(analyzer)) or upvalue:GetValue()
		local contract = upvalue:GetDeclaredContract()
		local val

		if contract then
			val = type_values.NewValueOfType(analyzer, contract)
		else
			local union = Union()
			add_known(union, current, target.kind)

			if not outside_assignments.AddKind(union, target.kind) and not outside_assignments.SaysMore(union) then
				-- what else it was given says what it can be
				for _, mutation in ipairs(assert(upvalue.mutator:Get())) do
					if not mutation.from_tracking and not upvalue:IsPlaceholder(mutation.value) then
						add_known(union, mutation.value, target.kind)
					end
				end

				val = outside_assignments.SaysMore(union) and union:Simplify() or Any()
			else
				val = union:Simplify()
			end
		end

		if shared.Equal(current, val) then return end

		mutator_helpers.MutateUpvalue(analyzer, upvalue, val)
		upvalue:SetLastAsPlaceholder()
	end

	local function widen_assigned_by(analyzer--[[#: Analyzer]], func--[[#: TFunction]])
		local node = func:GetFunctionBodyNode()

		if not node or func:GetAnalyzerFunction() then return end

		for _, target in ipairs(outside_assignments.GetTargets(analyzer.outside_assignments, node)) do
			local upvalue = find_upvalue(func, target)

			if upvalue then
				local path = target.path

				if not path[1] and not target.entry then
					widen_variable(analyzer, upvalue, target)
				else
					local obj = upvalue:GetMutatedValue(scopes.GetScope(analyzer))

					for i = 1, target.entry and #path or #path - 1 do
						if not obj or obj.Type ~= "table" then break end

						obj = obj:GetMutatedValue(LString(assert(path[i])), scopes.GetScope(analyzer))
					end

					if obj and obj.Type == "table" then
						if target.entry then
							widen_entries(analyzer, obj, target)
						else
							widen_field(analyzer, obj, LString(assert(path[#path])), target)
						end
					end
				end
			end
		end
	end

	function widen_given(analyzer--[[#: Analyzer]], arg--[[#: TypeObject]])
		if arg.Type == "function" then
			widen_assigned_by(analyzer, arg)
		elseif arg.Type == "union" then
			for _, member in ipairs(arg:GetData()) do
				if member.Type == "function" then widen_assigned_by(analyzer, member) end
			end
		end
	end

	function widen_given_functions(analyzer--[[#: Analyzer]], input--[[#: TTuple]], call_node--[[#: Node | nil]])
		if
			not current_environment.IsRuntime(analyzer) or
			not call_node or
			call_node.Type ~= "expression_postfix_call"
		then
			return
		end

		for _, arg in ipairs(input:GetData()) do
			if arg.Type == "table" then
				-- the functions of a class are not given by giving an instance of it
				if not arg:GetContract() and not arg:IsClassType() then
					for _, keyval in ipairs(arg:GetData()) do
						widen_given(analyzer, arg:GetMutatedValue(keyval.key, scopes.GetScope(analyzer)) or keyval.val)
					end
				end
			else
				widen_given(analyzer, arg)
			end
		end
	end
end

local function_call

do
	local call_analyzer = require("nattlua.analyzer.operators.function_call_analyzer")
	local call_body = require("nattlua.analyzer.operators.function_call_body")
	local call_function_signature = require("nattlua.analyzer.operators.function_call_function_signature")

	local function call_function_internal(self--[[#: Analyzer]], obj--[[#: TypeObject]], input--[[#: TTuple]])--[[#: (TTuple, nil) | (false, Reason)]]
		-- mark the object as called so the unreachable code step won't call it
		if not self.SuppressDiagnostics then
			;(obj--[[# as TFunction]]):SetCalledQuietly(false)
		elseif not (obj--[[# as TFunction]]):IsCalled() then
			;(obj--[[# as TFunction]]):SetCalledQuietly(true)
		end

		;(obj--[[# as TFunction]]):SetCalled(true)
		self.call_counts[obj] = (self.call_counts[obj] or 0) + 1

		if (obj--[[# as TFunction]]):HasReferenceTypes(true) and not self.reference_inputs[obj] then
			self.reference_inputs[obj] = input
		end

		-- infer any uncalled functions in the arguments to get their return type
		for i, b in ipairs(input:GetData()) do
			if b.Type == "function" and not b:IsCalled() and not b:IsExplicitOutputSignature() then
				local a = ((obj--[[# as TFunction]]):GetInputSignature()):GetWithNumber(i)

				if
					a and
					(
						(
							a.Type == "function" and
							not shared.IsSubsetOf(a:GetOutputSignature(), b:GetOutputSignature())
						)
						or
						not shared.IsSubsetOf(a, b)
					)
				then
					local func = a

					if func.Type == "union" then func = func:GetType("function") end

					if func then
						b:SetArgumentsInferred(true)

						-- TODO: callbacks with ref arguments should not be called
						-- mixed ref args make no sense, maybe ref should be a keyword for the function instead?
						if func.Type == "function" and not b:HasReferenceTypes(true) and func then
							local len = b:GetInputSignature():GetTupleLength()
							local new = func:GetInputSignature():Copy(nil, true)

							-- a function that takes any number of arguments has no length to cut the signature to
							if len ~= math.huge and not func:GetInputSignature():IsInfinite() then
								local val, err = new:Slice(1, len)

								if not val then
									error_handling.Error(self, err)
								else
									new = val
								end
							end

							error_handling.ErrorIfFalse(self, call_operator.Call(self, b, new))
						end
					end
				end
			end
		end

		if (obj--[[# as TFunction]]):GetAnalyzerFunction() then
			return call_analyzer(self, obj, input)
		elseif (obj--[[# as TFunction]]):GetFunctionBodyNode() then
			return call_body.Call(self, obj--[[# as TFunction]], input)
		end

		local ok, err = call_function_signature(self, obj, input)
		local after_call = (obj--[[# as TFunction]]):GetAfterCall()

		if ok and after_call then after_call(self, input) end

		return ok, err
	end

	-- the tables given to parameters with a table type that are not ref, the function can write to them
	local function collect_table_arguments(analyzer--[[#: Analyzer]], func--[[#: TFunction]], input--[[#: TTuple]], call_node--[[#: Node | nil]])--[[#: List<|TTable|> | nil]]
		-- an analyzer function does to its arguments what it says it does, and a call that is not written in
		-- the code (a metamethod) is not given the table, it belongs to it
		if
			not current_environment.IsRuntime(analyzer) or
			func:GetAnalyzerFunction() or
			not call_node or
			call_node.Type ~= "expression_postfix_call"
		then
			return nil
		end

		local signature = func:GetInputSignature()

		if not signature then return nil end

		local node = func:GetFunctionBodyNode()
		local self_call = node and node.self_call
		-- a method changes the table it is called on, a:b() or a function made with a:b
		local receiver = self_call or
			call_node.left.Type == "expression_binary_operator" and
			call_node.left.value.sub_type == ":"
		local out--[[#: nil | List<|TTable|>]]

		for i, arg in ipairs(input:GetData()) do
			-- a class type is not a value, what it is passed to can't change it
			if arg.Type == "table" and not arg:IsClassType() and not (receiver and i == 1) then
				local contract = signature:GetWithNumber(i)

				if
					contract and
					contract.Type == "table" and
					not func:IsInputModifier(self_call and i - 1 or i, "ref")
				then
					out = out or {}
					table_insert(out, arg)
					table_insert(out, contract)
				end
			end
		end

		return out
	end

	-- a function does not say that it leaves what it is given as it was, what the contract of the parameter
	-- allows it to write is what the table can be after the call
	local function widen_key(analyzer--[[#: Analyzer]], arg--[[#: TTable]], key--[[#: TypeObject]], val--[[#: TypeObject]])
		local current = arg:GetMutatedValue(key, scopes.GetScope(analyzer))

		-- it is already as wide as the function could have made it
		if current and shared.Equal(current, val) then return end

		-- what it is declared as is what it can be, and not the tables that are declared
		mutator_helpers.MutateTable(analyzer, arg, key, type_values.NewValueOfType(analyzer, val))
	end

	local function widen_table_arguments(analyzer--[[#: Analyzer]], args--[[#: List<|TTable|>]])
		for i = 1, #args, 2 do
			local arg, contract = assert(args[i]), assert(args[i + 1])
			local own = arg:GetContract()

			if own and own.Type ~= "table" then own = false end

			for _, keyval in ipairs(arg:GetData()) do
				local allowed = not contract:IsReadOnlyKey(keyval.key) and
					not (own and own:IsReadOnlyKey(keyval.key)) and
					contract:FindKeyValWide(keyval.key)

				if allowed then
					widen_key(analyzer, arg, keyval.key, own and own:Get(keyval.key) or allowed.val)
				end
			end

			for _, keyval in ipairs(contract:GetData()) do
				if not contract:IsReadOnlyKey(keyval.key) then
					if keyval.key:IsLiteral() then
						if not arg:FindKeyValExact(keyval.key) then
							widen_key(analyzer, arg, keyval.key, own and own:Get(keyval.key) or keyval.val)
						end
					elseif not own and not arg:HasKey(keyval.key) then
						-- a key that is not known is not tracked as a mutation, see newindex_table. A table with a contract
						-- of its own is read as what that says
						arg:Set(keyval.key, type_values.NewValueOfType(analyzer, keyval.val), true)
					end
				end
			end
		end
	end

	local function_call_inner

	-- a type function that is called with what it is being called with already, like
	-- function Tree<|T|> return {item = T, [number] = Tree<|T|>} end, is what that call returns
	local function find_type_function_call(analyzer--[[#: Analyzer]], func--[[#: TFunction]], input--[[#: TTuple]])--[[#: false | TypeFunctionCall]]
		local calls = analyzer.type_function_calls
		local args = input:GetData()

		for i = #calls, 1, -1 do
			local frame = calls[i]

			if frame.func == func then
				local frame_args = frame.input:GetData()

				if #frame_args == #args then
					local same = true

					for j = 1, #args do
						if not shared.Equal(frame_args[j], args[j]) then
							same = false

							break
						end
					end

					if same then return frame end
				end
			end
		end

		return false
	end

	function function_call(self--[[#: TFunction]], analyzer--[[#: Analyzer]], input--[[#: TTuple]], call_node--[[#: Node | nil]], not_recursive_call--[[#: boolean | nil]])--[[#: (TTuple, nil) | (false, Reason)]]
		local args = collect_table_arguments(analyzer, self, input, call_node)
		-- an analyzer function calls what it is given itself, and so does a body whose parameters are what they are given
		local is_opaque = not self:GetAnalyzerFunction() and
			(
				not self:GetFunctionBodyNode() or
				self:IsExplicitInputSignature()
			)

		if is_opaque then widen_given_functions(analyzer, input, call_node) end

		local res, err = function_call_inner(self, analyzer, input, call_node, not_recursive_call)

		-- the function is analyzed as if it was called once when the call says what its arguments are
		if is_opaque then widen_given_functions(analyzer, input, call_node) end

		if args then widen_table_arguments(analyzer, args) end

		if self.scope and self.scope.can_throw then
			scopes.GetScope(analyzer):GetNearestFunctionScope().can_throw = true
		end

		return res, err
	end

	function function_call_inner(self--[[#: TFunction]], analyzer--[[#: Analyzer]], input--[[#: TTuple]], call_node--[[#: Node | nil]], not_recursive_call--[[#: boolean | nil]])--[[#: (TTuple, nil) | (false, Reason)]]
		if
			current_environment.IsRuntime(analyzer) and
			(
				self:IsCalled() or
				analyzer.analyzed_uncalled[self]
			)
			and
			not self:HasReferenceTypes()
			and
			self:GetFunctionBodyNode() and
			(self:GetFunctionBodyNode()--[[# as Node]]).environment == "runtime" and
			not self:GetAnalyzerFunction()
			and
			self:IsExplicitInputSignature()
		then
			call_body.CheckInput(analyzer, self, input)

			if self.scope and self.scope.throws then control_flow.EndFlow(analyzer) end

			-- a function that calls itself while its body is analyzed the first time does not know yet what it
			-- returns when it is not declared, which is what is known when recursion is cut
			if not self:IsExplicitOutputSignature() and call_stack.IsBeingCalled(analyzer, self) then
				return Tuple():AddRemainder(Tuple({Any()}):SetRepeat(math_huge))
			end

			return call_body.ValuesOfReturnType(self, self:GetOutputSignature())
		end

		if
			current_environment.IsRuntime(analyzer) and
			self:IsCalled() and
			not self:HasReferenceTypes(true)
			and
			self:GetFunctionBodyNode() and
			(self:GetFunctionBodyNode()--[[# as Node]]).environment == "runtime" and
			not self:GetAnalyzerFunction()
			and
			(
				not self:IsExplicitInputSignature() and
				(
					not analyzer.config.should_crawl_untyped_functions or
					(analyzer.call_counts[self] or 0) >= 50
				)
				or
				false -- explicit input sig handled above
			)
		then
			if analyzer.config.should_crawl_untyped_functions and analyzer.call_counts[self] == 50 then
				error_handling.Warning(analyzer, error_messages.function_call_limit(self:GetFunctionBodyNode()))
			end

			if self.scope and self.scope.throws then control_flow.EndFlow(analyzer) end

			return call_body.ValuesOfReturnType(self, self:GetOutputSignature())
		end

		local function_node = self:GetFunctionBodyNode()
		local is_type_function = function_node and
			(
				function_node.Type == "statement_local_type_function" or
				function_node.Type == "statement_type_function" or
				function_node.Type == "expression_type_function"
			)
		-- a generic function, function<|T|>(x: T), is called in the runtime like any other
		local is_typesystem_call = is_type_function and function_node.environment ~= "runtime"
		local frame = false--[[# as false | TypeFunctionCall]]

		if is_typesystem_call then
			local pending = find_type_function_call(analyzer, self, input)

			if pending then
				pending.result = pending.result or Deferred()
				return Tuple({pending.result})
			end

			frame = {func = self, input = input, result = false}
			table_insert(analyzer.type_function_calls, frame)
		end

		local recursively_called = call_stack.PushCallFrame(analyzer, self, call_node, not_recursive_call, input)

		if recursively_called then
			if frame then table_remove(analyzer.type_function_calls) end

			-- the body is not analyzed for this call, what it is given is still checked
			if
				self:GetFunctionBodyNode() and
				self:IsExplicitInputSignature() and
				current_environment.IsRuntime(analyzer) and
				not self:GetAnalyzerFunction()
			then
				call_body.CheckInput(analyzer, self, input)
			end

			return recursively_called
		end

		if is_typesystem_call then current_environment.PushAnalyzerEnvironment(analyzer, "typesystem") end

		-- the right side of an or is where the call is, and not what is in the function that is called
		local left_side_or = analyzer.LEFT_SIDE_OR

		if not self:GetAnalyzerFunction() then analyzer.LEFT_SIDE_OR = false end

		local ok, err = call_function_internal(analyzer, self, input)
		analyzer.LEFT_SIDE_OR = left_side_or

		if is_typesystem_call then current_environment.PopAnalyzerEnvironment(analyzer) end

		call_stack.PopCallFrame(analyzer)

		if frame then
			table_remove(analyzer.type_function_calls)
			local result = frame.result

			if result and ok then result:SetReference(ok:GetWithNumber(1) or Nil()) end
		end

		return ok, err
	end
end

local function base_call(self--[[#: TypeObject]], analyzer--[[#: Analyzer]], input--[[#: TTuple]], call_node--[[#: Node | nil]])--[[#: (TTuple, nil) | (false, Reason)]]
	return false, error_messages.invalid_type_call(self)
end

local empty_list = {}

local function any_call(self--[[#: TypeObject]], analyzer--[[#: Analyzer]], input--[[#: TTuple]], call_node--[[#: Node | nil]])--[[#: (TTuple, nil) | (false, Reason)]]
	if not (self--[[# as TAny]]):IsFromError() then
		widen_given_functions(analyzer, input, call_node)
	end

	-- it's ok to call any types, it will just return any
	-- check arguments that can be mutated, unless the any is what is left of a reported error, like a method that
	-- does not exist, which is not a call that can do anything
	for _, arg in ipairs((self--[[# as TAny]]):IsFromError() and empty_list or input:GetData()) do
		-- a class type is what values of it are, which a call does not change
		if
			arg.Type == "table" and
			arg:GetAnalyzerEnvironment() == "runtime" and
			not arg:IsClassType()
		then
			local contract = arg:GetContract()

			if contract then
				-- error if we call any with tables that have contracts
				-- since anything might happen to them in an any call, unless the contract is any,
				-- as nothing can happen to that
				if contract.Type ~= "any" then
					error_handling.Warning(analyzer, error_messages.argument_contract_mutation(arg, contract))
				end
			else
				-- a table without a contract that is given to an any call may have anything after it: what
				-- it had may be any value, and any key may be in it
				local has_any_key = false

				for _, keyval in ipairs(arg:GetData()) do
					keyval.val = Union{Any(), keyval.val}

					if keyval.key.Type == "any" then has_any_key = true end
				end

				if not has_any_key then arg:AddKey(nil, Any(), Any()) end
			end
		end
	end

	return Tuple():AddRemainder(Tuple({Any()}):SetRepeat(math_huge))
end

local function call(self--[[#: Analyzer]], obj--[[#: TypeObject]], input--[[#: TTuple]], call_node--[[#: Node | nil]], not_recursive_call--[[#: boolean | nil]])--[[#: (TTuple, nil) | (false, Reason)]]
	if obj.Type == "any" then
		return any_call(obj, self, input, call_node)
	elseif obj.Type == "function" then
		return function_call(obj, self, input, call_node, not_recursive_call)
	elseif obj.Type == "tuple" then
		return tuple_call(obj, self, input, call_node)
	elseif obj.Type == "union" then
		return union_call(obj, self, input, call_node)
	elseif obj.Type == "table" then
		return table_call(obj, self, input, call_node)
	end

	return base_call(obj, self, input, call_node)
end

	function call_operator.Call(self--[[#: Analyzer]], obj--[[#: TypeObject]], input--[[#: TTuple]], call_node--[[#: Node | nil]], not_recursive_call--[[#: boolean | nil]])--[[#: (TTuple, nil) | (false, Reason)]]
		analyzer_state.PushCurrentExpression(self, call_node)
		-- self in the types of the function is not the table that the call is made in the constructor of. An analyzer
		-- function like CurrentType<|"table"|> is about where it is called
		local barrier = not (obj.Type == "function" and obj:GetAnalyzerFunction())

		if barrier then analyzer_state.PushCurrentType(self, "table", nil) end

		local ret, err = call(self, obj, input, call_node, not_recursive_call)

		if barrier then analyzer_state.PopCurrentType(self, "table") end
		analyzer_state.PopCurrentExpression(self)
		return ret, err
	end

call_operator.WidenGivenFunction = widen_given
return call_operator
