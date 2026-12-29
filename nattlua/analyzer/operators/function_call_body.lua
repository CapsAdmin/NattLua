--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
--[[#local type { TTable, TUnion, TFunction } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TTuple } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { Node, LuaFunctionNode } = import("~/nattlua/parser/node.lua")]]
local ipairs = ipairs
local table = _G.table
local type_values = require("nattlua.analyzer.type_values")
local node_results = require("nattlua.analyzer.base.node_results")
local analysis = require("nattlua.analyzer.base.analysis")
local current_environment = require("nattlua.analyzer.base.current_environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local control_flow = require("nattlua.analyzer.control_flow")
local call_stack = require("nattlua.analyzer.call_stack")
local error_handling = require("nattlua.analyzer.base.error_handling")
local scopes = require("nattlua.analyzer.base.scopes")
local variables = require("nattlua.analyzer.base.variables")
local environment = require("nattlua.analyzer.base.environment")
local mutator_helpers = require("nattlua.analyzer.mutator_helpers")
local error_messages = require("nattlua.error_messages")
local tablex = require("nattlua.other.tablex")
local Tuple = require("nattlua.types.tuple").Tuple
local Table = require("nattlua.types.table").Table
local Union = require("nattlua.types.union").Union
local Nil = require("nattlua.types.symbol").Nil
local Any = require("nattlua.types.any").Any
local Function = require("nattlua.types.function").Function
local shared = require("nattlua.types.shared")

-- a method sees the table it is called on as its contract says while it runs, and what it writes is
-- written to that table
local function push_receiver_contract(self--[[#: Analyzer]], arg--[[#: TTable]], contract--[[#: TypeObject]])
	local env = scopes.GetScope(self):GetNearestFunctionScope()
	arg:PushContract(contract)
	table.insert(env.receivers, {tbl = arg, snapshot = arg.mutator:Snapshot()})
	arg.mutator:Clear()
end

local function pop_receiver_contracts(self--[[#: Analyzer]])
	local env = scopes.GetScope(self):GetNearestFunctionScope()

	if not env.receivers[1] then return end

	-- the last one that was given is the first to be given back, as the same table can be given more than once
	for i = #env.receivers, 1, -1 do
		local receiver = assert(env.receivers[i])
		local arg = receiver.tbl--[[# as TTable]]
		local contract = assert(arg:GetContract())
		arg:PopContract()

		if arg.mutator:HasWrites() then
			local written = arg.mutator:GetWrittenKeys()
			arg.mutator:Restore(receiver.snapshot)

			-- what the method wrote is only known as its contract says
			for _, key in ipairs(written) do
				local declared = contract:Get(key)
				mutator_helpers.MutateTable(self, arg, key, declared and type_values.NewValueOfType(self, declared) or Any())
			end
		else
			-- the method only looked at it
			arg.mutator:Restore(receiver.snapshot)
		end
	end

	tablex.clear(env.receivers)
end

-- what a function sees of a table argument: the contract, and it is the table that was given. A union of
-- tables is a view of each of them, which what the function checks of it tells apart
local function new_view(self--[[#: Analyzer]], arg--[[#: TTable]], contract--[[#: TypeObject]])--[[#: TypeObject]]
	if contract.Type == "union" then
		local union = Union()
		local members = contract:GetData()

		for i, member in ipairs(members) do
			if member.Type ~= "table" then
				union:AddType(member)
			else
				-- one that is in another one, like {} in {[any] = any} | {}, is that other one
				local included = false

				for j, other in ipairs(members) do
					if
						j ~= i and
						other.Type == "table" and
						shared.IsSubsetOfWithoutReason(member, other) and
						not (j > i and shared.IsSubsetOfWithoutReason(other, member))
					then
						included = true

						break
					end
				end

				if not included then union:AddType(new_view(self, arg, member)) end
			end
		end

		return union
	end

	local view = contract.Type == "table" and contract:NewInstance() or Table()
	view:SetContract(contract)
	-- the argument of a function that is not called is the type, what the body sees of it is a value
	view:SetAnalyzerEnvironment(current_environment.GetCurrentAnalyzerEnvironment(self))
	view.ViewOf = arg

	if contract.Type == "table" then arg:AddGivenAs(contract) end

	return view
end

local function can_wrap_table_argument(contract--[[#: TypeObject]])
	if contract.Type == "table" then return true end

	if contract.Type ~= "union" then return false end

	for _, obj in ipairs(contract:GetData()) do
		if obj.Type ~= "table" and (obj.Type ~= "symbol" or not obj:IsNil()) then
			return false
		end
	end

	return true
end

local function get_argument_value(self--[[#: Analyzer]], arg--[[#: TypeObject | false]], contract--[[#: TypeObject]])
	if
		arg and
		arg.Type == "table" and
		can_wrap_table_argument(contract) and
		not arg:GetMetaTable()
		and
		not (arg--[[# as TTable]]):GetTypeOverride()
		and
		not (arg--[[# as TTable]]):GetName()
		and
		not (arg--[[# as TTable]]):IsUnique()
	then
		return new_view(self, arg--[[# as TTable]], contract)
	end

	-- a contract is never an empty tuple
	local first = assert(contract:GetFirstValue())

	-- a value of the type, which does not copy all of what it is made of (the kinds of types are made of each
	-- other, a copy of a class type is a copy of all of them)
	if
		first.Type == "union" and
		first:HasClassType() or
		current_environment.IsRuntime(self) and
		(
			first.Type == "table" or
			first.Type == "union" and
			first:HasType("table")
		)
	then
		local val = type_values.NewValueOfType(self, first)

		if val.Type == "table" then val:SetContract(contract) end

		return val
	end

	local val = first:Copy(nil, true)

	if val.Type == "table" then val:SetContract(contract) end

	return val
end

local function shrink_union_to_function_signature(obj--[[#: TUnion]])
	local arg = Tuple()
	local ret = Tuple()

	for _, func in ipairs(obj:GetData()) do
		if func.Type ~= "function" then return false end

		arg:Merge(func:GetInputSignature())
		ret:Merge(func:GetOutputSignature())
	end

	return Function(arg, ret)
end

local function check_argument_against_contract(self--[[#: Analyzer]], arg--[[#: TypeObject | false]], contract--[[#: TypeObject]], i--[[#: number]])
	-- f(1, ...) passes whatever ... holds, the value of this parameter is the first of those
	if arg and arg.Type == "tuple" and contract.Type ~= "tuple" then
		arg = (arg--[[# as TTuple]]):GetWithNumber(1)
	end

	if not arg then
		if contract:CanBeNil() then return true end

		return false,
		error_messages.argument(i, error_messages.subset("*missing argument #" .. i .. "* ", contract))
	end

	local ok, reason

	if arg.Type == "table" and contract.Type == "table" then
		ok, reason = (arg--[[# as TTable]]):FollowsContract(contract--[[# as TTable]])
	elseif arg.Type == "function" and contract.Type == "function" then
		ok, reason = (arg--[[# as TFunction]]):IsCallbackSubsetOf(contract)
	else
		ok, reason = shared.IsSubsetOf(arg, contract)
	end

	if not ok then return false, error_messages.argument(i, reason) end

	return true
end

-- the body of a function has the globals of where it was made, both of them, as a global the runtime does not have
-- is looked up in the typesystem
local function push_function_environments(self--[[#: Analyzer]], obj--[[#: TFunction]], function_node--[[#: Node]])
	local runtime = obj:GetRuntimeEnvironment() or environment.GetDefaultEnvironment(self, "runtime")
	local typesystem = obj:GetTypesystemEnvironment() or environment.GetDefaultEnvironment(self, "typesystem")
	environment.PushGlobalEnvironment(self, function_node, runtime, "runtime")
	environment.PushGlobalEnvironment(self, function_node, typesystem, "typesystem")
end

local function pop_function_environments(self--[[#: Analyzer]])
	environment.PopGlobalEnvironment(self, "typesystem")
	environment.PopGlobalEnvironment(self, "runtime")
end

-- a function that is called has a body and what it takes and gives, the ones that don't are
-- function signatures that are not called
local function input_signature_of(obj--[[#: TypeObject]])--[[#: TTuple]]
	return (obj--[[# as TFunction]]):GetInputSignature()
end

local function output_signature_of(obj--[[#: TypeObject]])--[[#: TTuple]]
	return (obj--[[# as TFunction]]):GetOutputSignature()
end

-- a function that was analyzed before is not analyzed again for every call, but what it is given is still
-- checked against what it takes
local function check_input(self--[[#: Analyzer]], obj--[[#: TypeObject]], input--[[#: TTuple]])
	local input_signature = input_signature_of(obj)

	for i = 1, input_signature:GetSafeLength(input) do
		local contract = input_signature:GetWithNumber(i)--[[# as TypeObject]]

		if contract.Type == "union" then
			local shrunk = shrink_union_to_function_signature(contract)

			if shrunk then contract = shrunk end
		end

		local arg = input:GetWithNumber(i)
		local ok, reason = check_argument_against_contract(self, arg, contract, i)

		if not ok then
			error_handling.Error(self, reason, error_handling.GetArgumentNode(self, i))
		elseif arg and arg.Type == "table" then
			arg:AddGivenAs(contract)
		end
	end
end

-- what a function that says what it returns gives, a table of the type it says is checked when it is written to
-- like the value of a local that is declared with a type
local function values_of_return_type(obj--[[#: TFunction]], output_signature--[[#: TTuple]])--[[#: TTuple]]
	if not obj:IsExplicitOutputSignature() then return output_signature:CopyForReturn() end

	-- a declared table is a new value of it and not a copy of all the tables it refers to
	local map = {}

	for _, declared in ipairs(output_signature:GetData()) do
		-- a type that is declared before what it is, like TypeObject, is the tables it is
		if declared.Type == "deferred" and declared:IsResolved() then declared = declared:Unwrap() end

		if declared.Type == "table" then
			map[declared] = declared:NewInstance()
		elseif declared.Type == "union" then
			for _, member in ipairs(declared:GetResolvedData()) do
				if member.Type == "table" then map[member] = member:NewInstance() end
			end
		end
	end

	local values = output_signature:CopyForReturn(map)

	for i, v in ipairs(values:GetData()) do
		local declared = output_signature:GetData()[i]

		if v.Type == "table" and declared and declared.Type == "table" and not v:GetContract() then
			v:SetContract(declared)
		end
	end

	return values
end

-- the type arguments of a call to a generic function that are not given, foo(1) for function foo<|T|>(x: T), are what the
-- arguments are where the parameter types have them
local infer_type_arguments

do
	local Boolean = require("nattlua.types.union").Boolean
	--[[#local type Inference = {placeholders = Map<|TypeObject, string|>, found = Map<|string, TypeObject|>, visited = Map<|TypeObject, Map<|TypeObject, true|>|>}]]
	local match

	local function bind(state--[[#: Inference]], name--[[#: string]], arg--[[#: TypeObject]])
		-- the first argument that says what it is is what it is, any says nothing
		if arg.Type == "any" or state.found[name] then return end

		if arg.Type == "table" then arg = arg:GetContract() or arg end

		state.found[name] = arg
	end

	local function contains_placeholder(state--[[#: Inference]], obj--[[#: TypeObject]])--[[#: boolean]]
		if state.placeholders[obj] then return true end

		if obj.Type == "union" then
			for _, member in ipairs(obj:GetData()) do
				if state.placeholders[member] then return true end
			end
		end

		return false
	end

	local function members_of(obj--[[#: TypeObject]])--[[#: List<|TypeObject|>]]
		if obj.Type == "union" then return obj:GetResolvedData() end

		return {obj}
	end

	local function match_union(state--[[#: Inference]], sig--[[#: TUnion]], arg--[[#: TypeObject]])
		local placeholders = {}
		local others = {}

		for _, member in ipairs(sig:GetResolvedData()) do
			if state.placeholders[member] then
				table.insert(placeholders, member)
			else
				table.insert(others, member)
			end
		end

		-- T | nil given number | nil is number: what the other members do not cover is the placeholder
		local rest = {}

		for _, a in ipairs(members_of(arg)) do
			local covered = false

			for _, other in ipairs(others) do
				if a.Type == other.Type and (a.Type == "table" or a.Type == "function" or a.Type == "tuple") then
					match(state, other, a)
				end

				if shared.IsSubsetOfWithoutReason(a, other) then
					covered = true

					break
				end
			end

			if not covered then table.insert(rest, a) end
		end

		if placeholders[1] and rest[1] then
			local val = rest[2] and Union(rest) or rest[1]

			for _, placeholder in ipairs(placeholders) do
				bind(state, assert(state.placeholders[placeholder]), val)
			end
		end
	end

	local function match_table(state--[[#: Inference]], sig--[[#: TTable]], arg--[[#: TTable]])
		local contract = arg:GetContract()

		if contract and contract.Type == "table" then arg = contract end

		for _, keyval in ipairs(sig:GetData()) do
			if keyval.key:IsLiteral() and not contains_placeholder(state, keyval.key) then
				local val = arg:Get(keyval.key)

				if val then match(state, keyval.val, val) end
			else
				-- {[K] = V} given {[string] = number} is K = string and V = number, a literal key is its type
				local keys = {}
				local vals = {}
				local all = contains_placeholder(state, keyval.key)

				for _, akv in ipairs(arg:GetData()) do
					if all or shared.IsSubsetOfWithoutReason(akv.key, keyval.key) then
						table.insert(keys, akv.key)
						table.insert(vals, akv.val)
					end
				end

				if keys[1] then
					match(state, keyval.key, keys[2] and Union(keys) or keys[1])
					match(state, keyval.val, vals[2] and Union(vals) or assert(vals[1]))
				end
			end
		end
	end

	local function match_tuple(state--[[#: Inference]], sig--[[#: TTuple]], arg--[[#: TTuple]])
		for i = 1, math.max(#sig:GetData(), #arg:GetData()) do
			local s = sig:GetWithNumber(i)
			local a = arg:GetWithNumber(i)

			if s and a then match(state, s, a) end
		end
	end

	function match(state--[[#: Inference]], sig--[[#: TypeObject]], arg--[[#: TypeObject]])
		if sig.Type == "deferred" then sig = sig:Unwrap() end

		if arg.Type == "deferred" then arg = arg:Unwrap() end

		local name = state.placeholders[sig]

		if name then
			bind(state, name, arg)
			return
		end

		local seen = state.visited[sig]

		if seen and seen[arg] then return end

		seen = seen or {}
		seen[arg] = true
		state.visited[sig] = seen

		if sig.Type == "union" then
			match_union(state, sig--[[# as TUnion]], arg)
		elseif sig.Type == "table" and arg.Type == "table" then
			match_table(state, sig--[[# as TTable]], arg--[[# as TTable]])
		elseif sig.Type == "tuple" and arg.Type == "tuple" then
			match_tuple(state, sig--[[# as TTuple]], arg--[[# as TTuple]])
		elseif sig.Type == "tuple" then
			match(state, sig:GetWithNumber(1) or Nil(), arg)
		elseif arg.Type == "tuple" then
			match(state, sig, arg:GetWithNumber(1) or Nil())
		elseif sig.Type == "function" and arg.Type == "function" then
			-- the parameters of a function that were not typed say nothing
			if not arg:IsArgumentsInferred() then
				match_tuple(state, sig:GetInputSignature(), arg:GetInputSignature())
			end

			match_tuple(state, sig:GetOutputSignature(), arg:GetOutputSignature())
		end
	end

	local function widen(obj--[[#: TypeObject]])--[[#: TypeObject]]
		if obj.Type == "union" then
			local out = Union()

			for _, member in ipairs(obj:GetData()) do
				out:AddType(widen(member))
			end

			return out
		end

		if obj.Type == "symbol" and obj:IsBoolean() then return Boolean() end

		return obj:Widen()
	end

	function infer_type_arguments(
		self--[[#: Analyzer]],
		function_node--[[#: LuaFunctionNode]],
		input--[[#: TTuple]]
	)--[[#: Map<|string, TypeObject|>]]
		local state = {placeholders = {}, found = {}, visited = {}}

		for _, identifier in ipairs(assert(function_node.identifiers_typesystem)) do
			local name = assert(identifier.value):GetValueString()
			local placeholder = Table()
			state.placeholders[placeholder] = name
			variables.CreateLocalValue(self, name, placeholder)
		end

		-- what the parameter types say of the placeholders is not said to the user
		local suppress = self.SuppressDiagnostics
		self.SuppressDiagnostics = true
		local offset = function_node.self_call and 1 or 0

		for i, identifier in ipairs(function_node.identifiers) do
			if identifier.type_expression then
				local sig = error_handling.GetFirstValue(self, self:AnalyzeExpression(identifier.type_expression)) or Nil()

				if assert(identifier.value).sub_type == "..." then
					for j = i + offset, #input:GetData() do
						match(state, sig, input:GetWithNumber(j) or Nil())
					end
				else
					local arg = input:GetWithNumber(i + offset)

					if arg then match(state, sig, arg) end
				end
			end
		end

		self.SuppressDiagnostics = suppress

		for _, identifier in ipairs(assert(function_node.identifiers_typesystem)) do
			local name = assert(identifier.value):GetValueString()
			local found = state.found[name]

			if found and not identifier:HasModifier("ref") then
				state.found[name] = widen(found)
			end
		end

		return state.found
	end
end

-- the type arguments of a call to a generic function: what the call gives, foo<|number|>(x), or else what the arguments say,
-- or else what the type parameter is declared as. A type parameter declared as T: Shape is checked to be a Shape, and
-- Shape is what is returned for it as the constraint, unless it is T: ref Shape
local function resolve_type_arguments(
	self--[[#: Analyzer]],
	function_node--[[#: LuaFunctionNode]],
	input--[[#: TTuple]],
	explicit--[[#: List<|TypeObject|>]]
)--[[#: List<|TypeObject|>, Map<|string, TypeObject|>]]
	local inferred = infer_type_arguments(self, function_node, input)
	local out = {}--[[# as List<|TypeObject|>]]
	local constraints = {}--[[# as Map<|string, TypeObject|>]]

	for i, identifier in ipairs(assert(function_node.identifiers_typesystem)) do
		local name = assert(identifier.value):GetValueString()
		local given = explicit[i]
		local T

		if given then
			T = given
		else
			T = inferred[name] or self:AnalyzeExpression(identifier)
		end

		if identifier.type_expression then
			local constraint = self:AnalyzeExpression(identifier.type_expression)

			if given or inferred[name] then
				local ok, reason = shared.IsSubsetOf(T, constraint)

				if not ok then error_handling.Error(self, reason) end
			end

			if not identifier:HasModifier("ref") then
				constraints[name] = constraint
			end
		end

		out[i] = T
	end

	return out, constraints
end

-- the frame of this call is the last one, the function is called in itself when an earlier frame is of it too
local function is_called_in_itself(self--[[#: Analyzer]], function_node--[[#: Node]])--[[#: boolean]]
	local stack = call_stack.GetCallStack(self)

	for i = #stack - 1, 1, -1 do
		local obj = assert(stack[i]).obj

		if obj.Type == "function" and obj:GetFunctionBodyNode() == function_node then return true end
	end

	return false
end

local function call_body(self--[[#: Analyzer]], obj--[[#: TFunction]], input--[[#: TTuple]])--[[#: (TTuple, nil) | (false, Reason)]]
	-- an analyzer function has no body to analyze, it is called as what it is compiled to
	local function_node = assert(obj:GetFunctionBodyNode())--[[# as LuaFunctionNode]]
	local is_generic_function = function_node.identifiers_typesystem
	local is_type_function = function_node.Type == "statement_local_type_function" or
		function_node.Type == "statement_type_function" or
		function_node.Type == "expression_type_function"
	-- analyze the input signature to resolve generics and other types
	local input_signature = input_signature_of(obj)
	local input_signature_length = input_signature:GetSafeLength(input)
	local signature_override = {}
	-- what the caller gave, the arguments are replaced by what the function sees of them below
	local given = tablex.copy(input:GetData())
	-- what the type parameters of a generic function are for this call, see resolve_type_arguments
	local type_arguments = false--[[# as false | List<|TypeObject|>]]
	-- foo<|U|>(x) says what U is where it is called, not in the function
	local explicit_type_arguments = {}--[[# as List<|TypeObject|>]]
	-- a parameter x: T of T: Shape is a Shape in the body, like x: Shape, while T is what it is given
	local constraints = {}--[[# as Map<|string, TypeObject|>]]
	local body_contracts = {}--[[# as Map<|number, TypeObject|>]]
	-- what a parameter x: T is to the return type, a T, as the body sees it as what T is declared as
	local parameter_types = {}--[[# as Map<|TypeObject, TypeObject|>]]
	-- what each parameter is declared as in the body, which what is assigned to it there is checked against
	local declared_contracts = {}--[[# as Map<|number, TypeObject|>]]

	if is_generic_function then
		local frame = call_stack.GetCallFrame(self)
		local call_expression = frame and frame.call_node
		local expressions = call_expression and
			call_expression.Type == "expression_postfix_call" and
			call_expression.expressions_typesystem

		if expressions then
			current_environment.PushAnalyzerEnvironment(self, "typesystem")

			for i, expression in ipairs(expressions) do
				explicit_type_arguments[i] = error_handling.GetFirstValue(self, self:AnalyzeExpression(expression)) or Nil()
			end

			current_environment.PopAnalyzerEnvironment(self)
		end
	end

	-- before we call the function we have to compute the new input signature
	if obj:IsExplicitInputSignature() then
		scopes.CreateAndPushFunctionScope(self, obj)
		push_function_environments(self, obj, function_node)
		current_environment.PushAnalyzerEnvironment(self, "typesystem")

		if is_type_function or is_generic_function then
			if is_generic_function then
				-- if this is a generics we create upvalues based on the generic arguments
				-- and the generic input signature, ie:
				-- foo<|1, 2|>(...)
				-- function foo<|TA, TB|>(a: TA, b: TB) end
				-- or
				-- local TA = 1
				-- local TB = 2
				-- (a: TA, b: TB)
				-- this makes the input signature become (a: 1, b: 2) when TA and TB evaluated later on
				type_arguments, constraints = resolve_type_arguments(self, function_node, input, explicit_type_arguments)

				for i, identifier in ipairs(function_node.identifiers_typesystem) do
					variables.CreateLocalValue(self, identifier.value:GetValueString(), assert(type_arguments[i]))
				end
			else
				-- without generics we just check the input against the input signature
				local new_tup, errors = input:SubsetWithoutExpansionOrFallbackWithTuple(input_signature_of(obj))

				for i, v in ipairs(errors) do
					local reason, a, b, i = table.unpack(v)
					error_handling.Error(self, error_messages.argument(i, error_messages.because(error_messages.subset(a, b), reason)), error_handling.GetArgumentNode(self, i))
				end

				input = new_tup
			end
		end

		if function_node.identifiers[1] then
			-- analyze the type expressions
			-- function foo(a: >>number<<, b: >>string<<)
			-- against the input
			-- foo(1, "hello")
			for i = 1, input_signature_length do
				local identifier
				local type_expression
				local identifier_index = 1

				if i == 1 and function_node.self_call then
					identifier = "self"
					type_expression = function_node
					identifier_index = 0
				else
					identifier_index = i - (function_node.self_call and 1 or 0)
					local node = function_node.identifiers[identifier_index]

					if not node then
						identifier_index = #function_node.identifiers
						node = assert(function_node.identifiers[identifier_index])
					end

					identifier = assert(node.value):GetValueString()
					type_expression = node.type_expression
				end

				local arg = input:GetWithNumber(i)
				local contract = input_signature:GetWithoutExpansion(i)--[[# as TypeObject]]

				if not arg then
					-- if the argument is missing we expand input with nil
					arg = Nil()
					input:Set(i, arg)
				elseif
					contract and
					obj:IsInputModifier(identifier_index, "ref") and
					(
						contract.Type ~= "function" or
						arg.Type ~= "function" or
						(arg--[[# as TFunction]]):IsArgumentsInferred()
					)
				then
					-- this is for ref arguments or untyped functions
					variables.CreateLocalValue(self, identifier, arg)

					if arg.Type == "any" and arg.Type ~= contract.Type then arg = contract end

					local ok, err = check_argument_against_contract(self, arg, contract, i)

					if not ok then error_handling.Error(self, error_messages.argument(i, err)) end

					signature_override[i] = arg
				elseif type_expression then
					local val

					if function_node.self_call and i == 1 then
						local err
						val, err = input_signature:GetWithNumber(i)

						if not val then
							val = Any()
							error_handling.Error(self, error_messages.argument(i, err))
						end
					else
						variables.CreateLocalValue(self, identifier, Any())
						val = self:AnalyzeExpression(type_expression)

						if type_expression.Type == "expression_value" then
							body_contracts[i] = constraints[type_expression.value:GetValueString()]
						end
					end

					variables.CreateLocalValue(self, identifier, val)
					signature_override[i] = val
				end

				-- coerce untyped functions to contract callbacks, a parameter without a type has no contract for them
				if
					arg and
					arg.Type == "function" and
					not obj:IsInputUntyped(identifier_index)
				then
					local func = arg

					if
						signature_override[i] and
						signature_override[i].Type == "union" and
						not obj:IsInputModifier(identifier_index, "ref")
					then
						local merged = shrink_union_to_function_signature(signature_override[i])

						if merged then
							(func--[[# as TFunction]]):SetInferredInputSignature(merged:GetInputSignature())
							;(func--[[# as TFunction]]):SetOutputSignature(merged:GetOutputSignature())
							;(func--[[# as TFunction]]):SetExplicitInputSignature(true)
							;(func--[[# as TFunction]]):SetExplicitOutputSignature(true)
							;(func--[[# as TFunction]]):SetCalled(false)
						end
					else
						if not (func--[[# as TFunction]]):IsExplicitInputSignature() then
							local contract = signature_override[i] or input_signature_of(obj):GetWithNumber(i)--[[# as TypeObject]]

							if contract then
								if contract.Type == "union" then
									local tup = Tuple()

									for _, func in ipairs(contract:GetData()) do
										if func.Type == "function" then tup:Merge(func:GetInputSignature()) end
									end

									;(func--[[# as TFunction]]):SetInferredInputSignature(tup)
								elseif contract.Type == "function" then
									local len = input_signature_of(func):GetTupleLength()
									local contract_input = input_signature_of(contract)
									local new = contract_input:Copy(nil, true)
									local err

									if not contract_input:IsInfinite() then
										new, err = new:Slice(1, len)
									end

									if not new then
										error_handling.Error(self, err)
									else
										(func--[[# as TFunction]]):SetInferredInputSignature(new) -- force copy tables so we don't mutate the contract
									end
								end

								;(func--[[# as TFunction]]):SetCalled(false)
							end
						end

						if not (func--[[# as TFunction]]):IsExplicitOutputSignature() then
							local contract = signature_override[i] or output_signature_of(obj):GetWithNumber(i)--[[# as TypeObject]]

							if contract then
								if contract.Type == "union" then
									local tup = Tuple()

									for _, func in ipairs(contract:GetData()) do
										if func.Type == "function" then tup:Merge(func:GetOutputSignature()) end
									end

									;(func--[[# as TFunction]]):SetOutputSignature(tup)
								elseif contract.Type == "function" then
									(func--[[# as TFunction]]):SetOutputSignature(contract:GetOutputSignature())
									;(func--[[# as TFunction]]).OutputModifiers = contract.OutputModifiers
								end

								;(func--[[# as TFunction]]):SetExplicitOutputSignature(true)
								;(func--[[# as TFunction]]):SetCalled(false)
							end
						end
					end
				end
			end
		end

		current_environment.PopAnalyzerEnvironment(self)
		pop_function_environments(self)
		scopes.PopScope(self)

		-- finally check the input against the generated signature
		for i = 1, input_signature_length do
			local arg, contract
			local identifier_index = 1

			if function_node.self_call and i == 1 then
				identifier_index = 0
			else
				identifier_index = i - (function_node.self_call and 1 or 0)

				if not function_node.identifiers[identifier_index] then
					identifier_index = #function_node.identifiers
				end
			end

			if current_environment.IsTypesystem(self) then
				arg = input:GetWithoutExpansion(i)
				contract = (signature_override[i] or input_signature:GetWithoutExpansion(i))--[[# as TypeObject]]
			else
				arg = input:GetWithNumber(i)
				contract = (signature_override[i] or input_signature:GetWithNumber(i))--[[# as TypeObject]]
			end

			if contract.Type == "union" then
				local shrunk = shrink_union_to_function_signature(contract)

				if shrunk then contract = shrunk end
			end

			local ok, reason = check_argument_against_contract(self, arg, contract, i)

			if not ok then error_handling.Error(self, reason, error_handling.GetArgumentNode(self, i)) end

			local bound = contract
			contract = body_contracts[i] or contract

			-- a ref parameter is what it is given
			if not obj:IsInputModifier(identifier_index, "ref") then
				declared_contracts[i] = contract
			end

			if current_environment.IsTypesystem(self) then
				if is_generic_function then
					--[[
						local function test<|T: any|>(val: T): T
							return val
						end

						test<|number|>(1)
					]]
					-- if it's a ref argument we pass the incoming value
					input:Set(i, get_argument_value(self, arg, contract))
				end
			elseif
				arg and
				i == 1 and
				function_node.self_call and
				contract.Type == "table" and
				arg ~= contract and
				(
					arg.Type == "union" or
					-- a method that is not called is given a copy of its self type, which is all that is known of it
					arg.Type == "table" and
					(
						arg:GetUpvalue() or
						not arg:IsClassType() or
						not shared.Equal(arg, contract)
					)
				)
				and
				not obj:IsInputModifier(identifier_index, "ref")
			then
				-- the body is analyzed once for every call, so it does not see more of the receiver than what self is declared as
				if arg.Type == "table" then
					push_receiver_contract(self, arg--[[# as TTable]], contract)
				else
					for _, member in ipairs((arg--[[# as TUnion]]):GetResolvedData()) do
						if member.Type == "table" and member ~= contract then
							push_receiver_contract(self, member--[[# as TTable]], contract)
						end
					end
				end
			elseif
				arg and
				arg.Type == "table" and
				contract.Type == "table" and
				arg:GetUpvalue() and
				not obj:IsInputModifier(identifier_index, "ref")
			then
				input:Set(i, new_view(self, arg--[[# as TTable]], contract))
			elseif not obj:IsInputModifier(identifier_index, "ref") then
				local doit = true

				if contract.Type == "union" then
					local t = contract:GetType("table")

					if t and t.potential_self then doit = false end
				end

				if doit and not (i == 1 and function_node.self_call) then
					-- if it's not a ref argument we pass the incoming value
					-- skip self parameter to avoid replacing the actual receiver with the contract type
					input:Set(i, get_argument_value(self, arg, contract))
				elseif
					i == 1 and
					function_node.self_call and
					arg == contract and
					(
						arg.Type == "table" or
						arg.Type == "union"
					)
				then
					-- a method that is analyzed with its self type, and not a table of it, would write to the type. A self
					-- type that is one of several tables is a value of one of them
					input:Set(i, type_values.NewValueOfType(self, arg))
				end
			else
				-- the missing arguments were added
				local argument = arg--[[# as TypeObject]]

				if argument.Type == "any" and argument.Type ~= contract.Type then
					input:Set(i, get_argument_value(self, argument, contract))
				elseif
					argument == contract and
					(
						argument.Type == "table" and
						argument:IsClassType() or
						argument.Type == "union" and
						argument:HasClassType()
					)
				then
					-- a function that is analyzed with the type of a parameter that takes what it is given as it is would write
					-- to the class type
					input:Set(i, type_values.NewValueOfType(self, argument))
				end
			end

			if body_contracts[i] then
				local seen = input:GetWithNumber(i)

				if seen then parameter_types[seen] = bound end
			end
		end
	end

	-- crawl the function with the new arguments
	-- return_result is either a union of tuples or a single tuple
	local scope = scopes.CreateAndPushFunctionScope(self, obj)
	-- a function with a declared signature is analyzed once for all of its calls, unless it takes something by ref
	scope.AnalyzedPerCall = not obj:IsExplicitInputSignature() or
		obj:HasReferenceTypes()
	node_results.SetScope(self, function_node, scope)
	obj.scope = scope
	push_function_environments(self, obj, function_node)
	local output_signature

	do -- create upvalues for the function's generics if any, arguments and output
		if
			function_node.Type == "statement_function" or
			function_node.Type == "statement_analyzer_function" or
			function_node.Type == "statement_type_function"
		then
			if function_node.self_call then
				local arg = input:GetWithNumber(1) or Nil()
				variables.CreateLocalValue(self, "self", arg)

				-- if the meta table has @SelfArgument, also create a typesystem self
				-- so that --[[#type]] blocks see the contract type instead of the concrete value
				if not is_type_function and (arg.Type == "table" or arg.Type == "union") then
					local self_arg_contract

					if arg.Type == "table" then
						self_arg_contract = arg:GetSelfArgument()
						local meta = arg:GetMetaTable()

						if not self_arg_contract and meta and meta.Type == "table" then
							self_arg_contract = meta:GetSelfArgument()
						end
					elseif obj:IsTypedSelf() then
						-- a method called once for a union of the objects of its class, the self it declares is the class
						self_arg_contract = input_signature_of(obj):GetWithNumber(1)
					end

					if self_arg_contract then
						current_environment.PushAnalyzerEnvironment(self, "typesystem")
						variables.CreateLocalValue(self, "self", self_arg_contract)
						current_environment.PopAnalyzerEnvironment(self)
					end
				end
			end
		end

		-- setup runtime generics type arguments if any
		if is_generic_function then
			-- if this is a generics we setup the generic upvalues for the signature
			-- local function foo<|TA, TB|>(a: TA, b: TB) end
			-- foo<|A, B|>(...)
			-- create upvalues like TA = A, TB = B so that we can use them in the function arguments and body
			current_environment.PushAnalyzerEnvironment(self, "typesystem")
			type_arguments = type_arguments or resolve_type_arguments(self, function_node, input, explicit_type_arguments)

			for i, identifier in ipairs(function_node.identifiers_typesystem) do
				variables.CreateLocalValue(self, identifier.value:GetValueString(), assert(type_arguments[i]))
			end

			current_environment.PopAnalyzerEnvironment(self)
		end

		-- then setup the runtime arguments
		for i, identifier in ipairs(function_node.identifiers) do
			local argi = function_node.self_call and (i + 1) or i
			-- the parameters of a function with a body are names
			local name = assert(identifier.value)

			if name.sub_type == "..." then
				local val, err = input:Slice(argi)

				if not val then return val, err end

				variables.CreateLocalValue(self, name:GetValueString(), val)
			else
				local val

				if current_environment.IsTypesystem(self) then
					-- pure typesystem function, generics are not used here
					-- function foo<|T|> end
					val = input:GetWithoutExpansion(argi) or Nil()
				else
					val = input:GetWithNumber(argi) or Nil()
				end

				-- this will error down the line if something is wrong with the input signature
				local upvalue = variables.CreateLocalValue(self, name:GetValueString(), val)
				upvalue:SetParameterNode(identifier)

				if identifier.type_expression then
					upvalue:SetDeclaredContract(val.Type == "table" and val:GetContract() or declared_contracts[argi] or false)
				end
			end
		end

		-- if we have an explicit output type we must also set this up for this call
		-- note that this is done after generics and other types are setup, so that we can access then
		-- from the output type
		-- ie function foo<|T|>(): T end
		if function_node.return_types then
			current_environment.PushAnalyzerEnvironment(self, "typesystem")
			output_signature = Tuple(analysis.AnalyzeExpressions(self, function_node.return_types))
			current_environment.PopAnalyzerEnvironment(self)
		end
	end

	-- a generic function that calls itself returns what it says it returns for the type arguments of the call, as a
	-- function with a declared signature does, instead of analyzing its body again for each of them
	if
		is_generic_function and
		output_signature and
		function_node.environment == "runtime" and
		obj:IsExplicitOutputSignature() and
		is_called_in_itself(self, function_node)
	then
		pop_function_environments(self)
		scopes.PopScope(self)
		self.narrowing:RemovePersistentNarrowing(scope)
		pop_receiver_contracts(self)
		return values_of_return_type(obj, output_signature)
	end

	-- the body of a generic function, function<|T|>(x: T), is code like that of any other function
	local body_environment = function_node.environment == "runtime" and "runtime" or "typesystem"

	if is_type_function then current_environment.PushAnalyzerEnvironment(self, body_environment) end

	local returns = control_flow.AnalyzeStatementsAndCollectOutputSignatures(self, function_node)

	if is_type_function then current_environment.PopAnalyzerEnvironment(self) end

	pop_function_environments(self)
	scopes.PopScope(self)
	self.narrowing:RemovePersistentNarrowing(scope)

	pop_receiver_contracts(self)

	-- typing the parameters is where typing code starts, so a parameter that is still ref any is warned about,
	-- unless it is _, which is not used
	if
		self.config.warn_untyped_arguments ~= false and
		not obj:IsArgumentsInferred() and
		function_node.identifiers
	then
		for i, node in ipairs(function_node.identifiers) do
			if obj:IsInputUntyped(i) and assert(node.value):GetValueString() ~= "_" then
				error_handling.Warning(self, error_messages.untyped_argument(), 2, node)
			end
		end
	end

	do -- this is for the emitter
		if function_node.identifiers then
			for i, node in ipairs(function_node.identifiers) do
				-- an untyped parameter is what the call gave it
				local val = obj:IsInputUntyped(i) and
					input:GetWithNumber(function_node.self_call and i + 1 or i) or
					input_signature_of(obj):GetWithNumber(i)

				if val then node_results.AssociateType(self, node, val) end
			end
		end

		node_results.AssociateType(self, function_node, obj)
	end

	local output--[[#: TTuple]]

	do
		local union = {}--[[# as List<|TypeObject|>]]

		for i, ret in ipairs(returns) do
			if #ret.types == 1 then
				union[i] = ret.types[1]
			elseif #ret.types == 0 then
				union[i] = Nil()
			else
				union[i] = Tuple(ret.types)
			end
		end

		-- the output is a tuple whatever the returns are
		local first = union[1]--[[# as TypeObject]]

		if #union == 1 then
			if first.Type == "tuple" then
				output = first--[[# as TTuple]]
			elseif first.Type == "union" then
				local simplified = (first--[[# as TUnion]]):Simplify()

				if simplified.Type == "tuple" then
					output = simplified--[[# as TTuple]]
				else
					output = Tuple({simplified})
				end
			else
				output = Tuple({first})
			end
		else
			local simplified = Union(union):Simplify()

			if simplified.Type == "tuple" then
				output = simplified--[[# as TTuple]]
			else
				output = Tuple({simplified})
			end
		end
	end

	if not obj:IsExplicitOutputSignature() then
		-- if there is no return type 
		if function_node.environment == "runtime" then
			local copy = nil--[[# as TTuple | nil]]

			for i, v in ipairs(output:GetData()) do
				if v.Type == "table" and not v:GetContract() then
					local output_copy = copy or output:Copy()
					copy = output_copy
					local tbl = Table()

					for _, kv in ipairs(v:GetData()) do
						tbl:Set(kv.key, mutator_helpers.GetMutatedTableValue(self, v, kv.key))
					end

					-- objects returned by a constructor must keep their methods
					tbl:SetMetaTable(v:GetMetaTable())
					-- and a cdata is still one
					tbl:SetTypeOverride(v:GetTypeOverride())
					tbl:SetNullPointer(v:GetNullPointer())
					output_copy:Set(i, tbl)
				end
			end

			;output_signature_of(obj):Merge(copy or output)
		end

		return output
	end

	output_signature = output_signature or output_signature_of(obj)

	-- a generic function with no body, function<|T|>(x: T): T end, is the type of a function: it returns what it says
	if is_generic_function and not function_node.statements[1] then returns = {} end

	-- check against the function's return type
	for _, ret in ipairs(returns) do
		-- what is returned and what it is checked against are tuples, or unions of them, which is told by their Type
		local types = ret.types--[[# as List<|TypeObject|>]]

		if next(parameter_types) and obj:IsExplicitOutputSignature() then
			types = {}--[[# as List<|TypeObject|>]]

			for i, v in ipairs(ret.types) do
				types[i] = parameter_types[v] or v
			end
		end

		local output = (
				#types == 0 and
				Tuple({Nil()}) or
				Tuple(types)
			)
		local whole_signature = output_signature--[[# as TTuple]]
		local output_signature = whole_signature--[[# as TTuple | TUnion]]
		-- a return statement, or the function when it ends without one
		local return_node = ret.node

		if current_environment.IsTypesystem(self) then
			-- in the typesystem we must not unpack tuples when checking
			local expected = whole_signature

			-- several values are the ones of what is in the parentheses of (number, string), one can be all of it
			if types[2] and expected.Type == "tuple" then
				local only = not expected.Data[1] and expected.Remainder or
					not expected.Data[2] and
					not expected.Remainder and
					expected.Data[1]

				if only and only.Type == "tuple" and not only.Repeat then expected = only end
			end

			local new_tup, err = output:SubsetWithoutExpansionOrFallbackWithTuple(expected)

			if err then
				for i, v in ipairs(err) do
					local reason, a, b, i = table.unpack(v)
					error_handling.Error(self, error_messages.return_(i, error_messages.because(error_messages.subset(a, b), reason)))
				end
			end

			output = new_tup
		end

		if
			whole_signature:HasOneValue() and
			(whole_signature:GetWithNumber(1)--[[# as TypeObject]]).Type == "union" and
			(whole_signature:GetWithNumber(1)--[[# as TUnion]]):HasType("tuple")
		then
			output_signature = whole_signature:GetWithNumber(1)--[[# as TUnion]]
		end

		if output.Type == "tuple" and output:HasOneValue() then
			local first_val = output:GetWithNumber(1)

			if first_val then
				if first_val.Type == "union" and first_val:HasType("tuple") then
					output = first_val
				elseif first_val.Type == "tuple" then
					output = first_val
				end
			end
		end

		if output.Type ~= "union" then
			if output_signature.Type == "union" then
				local errors = {}
				local check = false

				for _, contract in ipairs(output_signature:GetData()) do
					-- a union of a value and tuples (true | (nil, string)) has the value as one of its types, which is a tuple of one value
					if contract.Type ~= "tuple" then contract = Tuple({contract}) end

					local ok, reason = (output--[[# as TTuple]]):IsSubsetOfTuple(contract)

					if ok then
						-- something is ok then just break out of this work item and continue
						check = false

						break
					else
						check = true

						if reason then
							-- why it does not fit the tuple that its first value fits is what explains it best
							local first_value = (output--[[# as TTuple]]):GetWithNumber(1)
							local first_contract = contract:GetWithNumber(1)

							if
								first_value and
								first_contract and
								shared.IsSubsetOf(first_value, first_contract)
							then
								table.insert(errors, 1, reason)
							else
								table.insert(errors, reason)
							end
						end
					end
				end

				if check then
					-- the values do not fit any of the tuples, it is reported where they are returned
					analyzer_state.PushCurrentStatement(self, return_node)
					analyzer_state.PushCurrentExpression(
						self,
						return_node.Type == "statement_return" and
							return_node.expressions[1] or
							return_node
					)
					local reason = errors[1]
					local msg = error_messages.subset(output, output_signature)
					error_handling.Error(self, reason and error_messages.because(msg, reason) or msg)
					analyzer_state.PopCurrentExpression(self)
					analyzer_state.PopCurrentStatement(self)
				end
			else
				local check = true

				if output.Type == "tuple" and output:HasOneValue() then
					local val = error_handling.GetFirstValue(self, output) or Nil()

					if val.Type == "union" and val:GetCardinality() == 0 then
						check = false
					end
				end

				if check then
					local err = (output--[[# as TTuple]]):IsNotSubsetOfTuple(output_signature--[[# as TTuple]])

					if err then
						for i, v in ipairs(err) do
							local reason, a, b, i = v[1], v[2], v[3], v[4]
							analyzer_state.PushCurrentStatement(self, return_node)
							-- the value that does not fit is the one to point at, and the last one if the values come from a call,
							-- a function that ends without returning has nothing to point at but what it should return
							local values = function_node.return_types

							if return_node.Type == "statement_return" then
								values = return_node.expressions
							end

							local at = values and (values[i] or values[#values]) or nil
							analyzer_state.PushCurrentExpression(self, at)
							error_handling.Error(self, error_messages.return_(i, error_messages.because(error_messages.subset(a, b), reason)))
							analyzer_state.PopCurrentExpression(self)
							analyzer_state.PopCurrentStatement(self)
						end
					end
				end
			end
		end
	end

	if function_node.environment == "typesystem" then return output end

	local contract = values_of_return_type(obj, output_signature)

	-- if a return type is marked with ref, it will pass the ref value back to the caller
	-- a bit like generics
	for i, v in ipairs(output_signature:GetData()) do
		if obj:IsOutputModifier(i, "ref") then
			contract:Set(i, (output--[[# as TTuple]]):GetWithNumber(i) or Nil())
		end
	end

	return contract
end

return {
	Call = call_body,
	CheckInput = check_input,
	ValuesOfReturnType = values_of_return_type,
}
