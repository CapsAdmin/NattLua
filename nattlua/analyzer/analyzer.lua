--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
local AnalyzeStatements = require("nattlua.analyzer.control_flow").AnalyzeStatements
local Break = require("nattlua.analyzer.control_flow").Break
local Continue = require("nattlua.analyzer.control_flow").Continue
local Return = require("nattlua.analyzer.control_flow").Return
local Assert = require("nattlua.analyzer.base.error_handling").Assert
local AssertWithNode = require("nattlua.analyzer.base.error_handling").AssertWithNode
local Error = require("nattlua.analyzer.base.error_handling").Error
local FatalError = require("nattlua.analyzer.base.error_handling").FatalError
local GetDiagnostics = require("nattlua.analyzer.base.error_handling").GetDiagnostics
local Warning = require("nattlua.analyzer.base.error_handling").Warning
local CreateAndPushScope = require("nattlua.analyzer.base.scopes").CreateAndPushScope
local CreateLocalValue = require("nattlua.analyzer.base.variables").CreateLocalValue
local GetScope = require("nattlua.analyzer.base.scopes").GetScope
local PopScope = require("nattlua.analyzer.base.scopes").PopScope
local SetLocalOrGlobalValue = require("nattlua.analyzer.base.variables").SetLocalOrGlobalValue
local class = require("nattlua.other.class")
local tostring = tostring
local error = error
local setmetatable = setmetatable
local ipairs = ipairs
require("nattlua.types.types").Initialize()
local META = require("nattlua.analyzer.meta")
do
	local scopes = require("nattlua.analyzer.base.scopes")
	META.CreateAndPushFunctionScope = scopes.CreateAndPushFunctionScope
	META.CreateAndPushModuleScope = scopes.CreateAndPushModuleScope
	META.GetScope = scopes.GetScope
end
do
	local variables = require("nattlua.analyzer.base.variables")
	META.FindLocalUpvalue = variables.FindLocalUpvalue
	META.GetLocalOrGlobalValue = variables.GetLocalOrGlobalValue
	META.SetLocalOrGlobalValue = variables.SetLocalOrGlobalValue
end
do
	local environment = require("nattlua.analyzer.base.environment")
	META.GetDefaultEnvironment = environment.GetDefaultEnvironment
	META.GetGlobalEnvironment = environment.GetGlobalEnvironment
	META.GetGlobalEnvironmentOverride = environment.GetGlobalEnvironmentOverride
	META.PopGlobalEnvironment = environment.PopGlobalEnvironment
	META.PushGlobalEnvironment = environment.PushGlobalEnvironment
	META.SetDefaultEnvironment = environment.SetDefaultEnvironment
	META.SetEnvironmentOverride = environment.SetEnvironmentOverride
end
do
	local error_handling = require("nattlua.analyzer.base.error_handling")
	META.Assert = error_handling.Assert
	META.AssertFallback = error_handling.AssertFallback
	META.AssertFatal = error_handling.AssertFatal
	META.Error = error_handling.Error
	META.ErrorIfFalse = error_handling.ErrorIfFalse
	META.FatalError = error_handling.FatalError
	META.GetDiagnostics = error_handling.GetDiagnostics
	META.GetFirstValue = error_handling.GetFirstValue
	META.PopProtectedCall = error_handling.PopProtectedCall
	META.PushProtectedCall = error_handling.PushProtectedCall
	META.ReportUnusedUpvalues = error_handling.ReportUnusedUpvalues
	META.Warning = error_handling.Warning
end
do
	local call_stack = require("nattlua.analyzer.call_stack")
	META.GetCallStack = call_stack.GetCallStack
end
do
	local control_flow = require("nattlua.analyzer.control_flow")
	META.AssertError = control_flow.AssertError
	META.IsDefinetlyReachable = control_flow.IsDefinetlyReachable
	META.IsInBreakUncertainty = control_flow.IsInBreakUncertainty
	META.NarrowByAssertion = control_flow.NarrowByAssertion
	META.Print = control_flow.Print
	META.ThrowError = control_flow.ThrowError
	META.ThrowSilentError = control_flow.ThrowSilentError
end
require("nattlua.analyzer.base.base_analyzer")(META)
do
	local mutator_helpers = require("nattlua.analyzer.mutator_helpers")
	META.GetArrayLengthFromTable = mutator_helpers.GetArrayLengthFromTable
	META.GetMutatedTableValue = mutator_helpers.GetMutatedTableValue
	META.GetMutatedUpvalue = mutator_helpers.GetMutatedUpvalue
	META.MutateTable = mutator_helpers.MutateTable
end
require("nattlua.analyzer.operators.index").Index(META)
require("nattlua.analyzer.operators.newindex").NewIndex(META)
require("nattlua.analyzer.operators.call").Call(META)

do
	local Union = require("nattlua.types.union").Union
	local Tuple = require("nattlua.types.tuple").Tuple
	local Nil = require("nattlua.types.symbol").Nil
	local shared = require("nattlua.types.shared")

	-- local ok, err = f() return ok, err returns what f returned, (T, nil) | (false, Reason), and not each of them
	-- as they can be alone, which would be (false, nil) too. What is read is a copy, the source is on the value
	-- the variable was declared with, which it still is when it was not narrowed or changed
	local function tuple_source(val--[[#: TypeObject]])
		local upvalue = val.Type == "union" and val:GetUpvalue()

		if not upvalue then return false end

		local declared = upvalue:GetValue()

		if declared.Type ~= "union" or not shared.Equal(declared, val) then return false end

		return declared:GetTupleSourceUnion()
	end

	local function rejoin_tuple_siblings(types--[[#: List<|TypeObject|>]])--[[#: List<|TypeObject|>]]
		local first = types[1]

		if not types[2] or not first then return types end

		local source = tuple_source(first)

		if not source or source.index ~= 1 then return types end

		for i = 2, #types do
			local sibling = tuple_source(types[i])

			if not sibling or sibling.union ~= source.union or sibling.index ~= i then return types end
		end

		local joined = Union()

		for _, tup in ipairs(source.union:GetData()) do
			if tup.Type ~= "tuple" then return types end

			local values = {}

			for i = 1, #types do
				values[i] = tup:GetWithNumber(i) or Nil()
			end

			joined:AddType(Tuple(values))
		end

		return {joined}
	end

	-- goto continue with ::continue:: as the last statement of a loop it is in is a continue, of that loop or out of
	-- the loops in it, the code after it in the loop it is in runs when it is not taken either way
	local function jumps_to_end_of_loop(node--[[#: Nodes["statement_goto"] ]])--[[#: boolean]]
		local name = node.tokens["identifier"]:GetValueString()
		local current = node

		while current.parent do
			local parent = current.parent

			if
				parent.Type == "statement_numeric_for" or
				parent.Type == "statement_generic_for" or
				parent.Type == "statement_while" or
				parent.Type == "statement_repeat"
			then
				local last = parent.statements[#parent.statements]

				if
					last and
					last.Type == "statement_goto_label" and
					last.tokens["identifier"]:GetValueString() == name
				then
					return true
				end
			end

			if parent.Type:find("function", nil, true) then return false end

			current = parent
		end

		return false
	end

	local AnalyzeDestructureAssignment = require("nattlua.analyzer.statements.destructure_assignment").AnalyzeDestructureAssignment
	local AnalyzeIf = require("nattlua.analyzer.statements.if").AnalyzeIf
	local AnalyzeGenericFor = require("nattlua.analyzer.statements.generic_for").AnalyzeGenericFor
	local AnalyzeNumericFor = require("nattlua.analyzer.statements.numeric_for").AnalyzeNumericFor
	local AnalyzeWhile = require("nattlua.analyzer.statements.while").AnalyzeWhile
	local AnalyzeRepeat = require("nattlua.analyzer.statements.repeat").AnalyzeRepeat
	local AnalyzeAssignment = require("nattlua.analyzer.statements.assignment").AnalyzeAssignment
	local ConstString = require("nattlua.types.string").ConstString
	local AnalyzeFunction = require("nattlua.analyzer.expressions.function").AnalyzeFunction
	local error_messages = require("nattlua.error_messages")

	function META:AnalyzeStatement(node--[[#: Node]])--[[#: nil]]
		self.statement_count = self.statement_count + 1

		if self.analyzed_statements then self.analyzed_statements[node] = true end

		self:CheckTimeout()
		self:PushCurrentStatement(node)
		self:PushAnalyzerEnvironment(node.environment or "runtime")

		if node.Type == "statement_assignment" or node.Type == "statement_local_assignment" then
			AnalyzeAssignment(self, node)
		elseif node.Type == "statement_if" then
			AnalyzeIf(self, node)
		elseif node.Type == "statement_while" then
			AnalyzeWhile(self, node)
		elseif node.Type == "statement_do" then
			CreateAndPushScope(self):SetStatement(node)
			AnalyzeStatements(self, node.statements)
			PopScope(self)
		elseif node.Type == "statement_repeat" then
			AnalyzeRepeat(self, node)
		elseif node.Type == "statement_return" then
			Return(self, node, rejoin_tuple_siblings(self:AnalyzeExpressions(node.expressions)))
		elseif node.Type == "statement_break" then
			Break(self)
		elseif node.Type == "statement_call_expression" then
			self:AnalyzeExpression(node.value)
		elseif node.Type == "statement_continue" then
			Continue(self)
		elseif node.Type == "statement_goto" then
			if jumps_to_end_of_loop(node) then Continue(self) end
		elseif
			node.Type == "statement_destructure_assignment" or
			node.Type == "statement_local_destructure_assignment"
		then
			AnalyzeDestructureAssignment(self, node)
		elseif
			node.Type == "statement_local_function" or
			node.Type == "statement_local_analyzer_function" or
			node.Type == "statement_local_type_function"
		then
			self:PushAnalyzerEnvironment(node.Type == "statement_local_function" and "runtime" or "typesystem")
			local val = AnalyzeFunction(self, node)
			local ident_token = node.tokens["identifier"]
			local upvalue = CreateLocalValue(self, ident_token:GetValueString(), val, false, ident_token)
			self:MapTypeToNode(val, ident_token)
			self:MapTypeToNode(upvalue, ident_token)
			self:PopAnalyzerEnvironment()
		elseif
			node.Type == "statement_function" or
			node.Type == "statement_analyzer_function" or
			node.Type == "statement_type_function"
		then
			local key_node = node.expression
			self:PushAnalyzerEnvironment(node.Type == "statement_function" and "runtime" or "typesystem")

			if key_node.Type == "expression_binary_operator" then
				local obj = self:AnalyzeExpression(key_node.left)
				local key = self:AnalyzeExpression(key_node.right)
				local val = AnalyzeFunction(self, node)
				self:NewIndexOperator(obj, key, val)
				self:MapTypeToNode(val, key_node.right)
			else
				local key = ConstString(key_node.value:GetValueString())
				local val = AnalyzeFunction(self, node)
				SetLocalOrGlobalValue(self, key, val, nil, key_node)
				self:MapTypeToNode(val, key_node)
			end

			self:PopAnalyzerEnvironment()
		elseif node.Type == "statement_generic_for" then
			AnalyzeGenericFor(self, node)
		elseif node.Type == "statement_numeric_for" then
			AnalyzeNumericFor(self, node)
		elseif node.Type == "statement_analyzer_debug_code" then
			self:CallLuaTypeFunction(node.compiled_function, GetScope(self), {})
		elseif
			node.Type ~= "statement_end_of_file" and
			node.Type ~= "statement_semicolon" and
			node.Type ~= "statement_shebang" and
			node.Type ~= "statement_goto_label" and
			node.Type ~= "statement_parser_debug_code" and
			node.Type ~= "statement_goto" and
			node.Type ~= "statement_error"
		then
			FatalError(self, "unhandled statement: " .. tostring(node))
		end

		node.scope = GetScope(self)
		self:PopAnalyzerEnvironment()
		self:PopCurrentStatement()
	end
end

do
	local BinaryCustom = require("nattlua.analyzer.operators.binary").BinaryCustom
	local Binary = require("nattlua.analyzer.operators.binary").Binary
	local AnalyzePostfixCall = require("nattlua.analyzer.expressions.postfix_call").AnalyzePostfixCall
	local AnalyzeFunction = require("nattlua.analyzer.expressions.function").AnalyzeFunction
	local AnalyzeTable = require("nattlua.analyzer.expressions.table").AnalyzeTable
	local AnalyzeAtomicValue = require("nattlua.analyzer.expressions.atomic_value").AnalyzeAtomicValue
	local LookupValue = require("nattlua.analyzer.expressions.atomic_value").LookupValue
	local AnalyzeLSX = require("nattlua.analyzer.expressions.lsx").AnalyzeLSX
	local type_report = require("nattlua.analyzer.type_report")
	local AnalyzeTernary = require("nattlua.analyzer.expressions.ternary").AnalyzeTernary
	local Union = require("nattlua.types.union").Union
	local Tuple = require("nattlua.types.tuple").Tuple
	local VarArg = require("nattlua.types.tuple").VarArg
	local Prefix = require("nattlua.analyzer.operators.prefix").Prefix
	local Node = require("nattlua.parser.node")
	local Any = require("nattlua.types.any").Any
	local error_messages = require("nattlua.error_messages")

	function META:AnalyzeRuntimeExpression(node--[[#: Node]])--[[#: (TypeObject, nil) | (nil, Reason)]]
		if node.Type == "expression_value" then
			return AnalyzeAtomicValue(self, node)
		elseif node.Type == "expression_binary_operator" then
			return AssertWithNode(self, node, Binary(self, node))
		elseif node.Type == "expression_prefix_operator" then
			return Assert(self, Prefix(self, node))
		elseif node.Type == "expression_postfix_call" then
			return AnalyzePostfixCall(self, node)
		elseif node.Type == "expression_postfix_expression_index" then
			return Assert(self, 
				self:IndexOperator(
					self:AnalyzeExpression(node.left),
					self:AnalyzeExpression(node.expression)
				)
			)
		elseif node.Type == "expression_table" or node.Type == "expression_type_table" then
			return AnalyzeTable(self, node)
		elseif
			node.Type == "expression_function" or
			node.Type == "expression_short_function" or
			node.Type == "expression_analyzer_function" or
			node.Type == "expression_type_function" or
			node.Type == "expression_function_signature"
		then
			return AnalyzeFunction(self, node)
		elseif node.Type == "expression_vararg" then
			if node.value then return VarArg(self:AnalyzeExpression(node.value)) end

			return LookupValue(self, node.tokens["..."])
		elseif node.Type == "expression_postfix_operator" then
			if node.value.sub_type == "++" then
				local r = self:AnalyzeExpression(node.left)
				return BinaryCustom(self, setmetatable({value = {value = "+"}}, Node), r, r, "+")
			end
		elseif node.Type == "expression_empty_union" then
			return Union()
		elseif node.Type == "expression_ternary" then
			return Assert(self, AnalyzeTernary(self, node))
		elseif node.Type == "expression_tuple" then
			local tup = Tuple():SetUnpackable(true)
			self:PushCurrentTypeTuple(tup)
			tup:SetTable(self:AnalyzeExpressions(node.expressions))
			self:PopCurrentTypeTuple()
			return tup
		elseif node.Type == "expression_lsx" then
			return AnalyzeLSX(self, node)
		elseif node.Type == "expression_error" then
			-- do nothing with error nodes, they are just placeholders for the parser to be able to continue
			return Any()
		end

		FatalError(self, "unhandled expression " .. node.Type)
	end

	function META:AnalyzeTypeExpression(node--[[#: Node]], parent_obj--[[#: TypeObject]], new_table--[[#: boolean]])--[[#: TypeObject]]
		self:PushAnalyzerEnvironment("typesystem")
		local obj = self:AnalyzeExpression(node)
		self:PopAnalyzerEnvironment()

		if obj.Type == "table" then
			local first = parent_obj.Type == "tuple" and parent_obj:HasOneValue() and parent_obj:GetData()[1] or parent_obj

			if first.Type == "table" then
				-- {} as T is a new table of the type, nothing else has it
				if new_table then
					first:SetContract(obj)
					return parent_obj
				end

				-- a table that is there already keeps its own type, what is cast is a new value of the type
				return obj:NewInstance()
			end

			-- self in a table constructor is that table, not a type
			if obj == self:GetCurrentTypeTable() then return obj end
		end

		-- what is not a table becomes a value of the type
		if self:IsRuntime() then return self:NewValueOfType(obj) end

		return obj
	end

	-- a value of a type, and not the type itself, which what is written to the value would change
	-- what is read of a field declared as a type is a value of it: a type that is declared before what it is (local type
	-- T = deferred) is what it is, and a class type is a value of the class, not the type others are of too
	function META:ValueOfDeclaredType(val--[[#: TypeObject]])--[[#: TypeObject]]
		local from_deferred = false

		if val.Type == "deferred" then
			if not val:IsResolved() then return val end

			val = val:Unwrap()
			from_deferred = true
		end

		if val.Type == "table" then return val:IsClassType() and val:NewInstance() or val end

		if val.Type ~= "union" then return val end

		local members = val:GetResolvedData()
		local has_class = false

		for _, member in ipairs(members) do
			if member.Type == "table" and member:IsClassType() then
				has_class = true

				break
			end
		end

		if not has_class then return from_deferred and val:Copy() or val end

		local union = Union()

		for _, member in ipairs(members) do
			union:AddType(member.Type == "table" and member:IsClassType() and member:NewInstance() or member)
		end

		return union
	end

	function META:NewValueOfType(obj--[[#: TypeObject]])--[[#: TypeObject]]
		if obj.Type == "deferred" and obj:IsResolved() then obj = obj:Unwrap() end

		if obj.Type == "table" then return obj:NewInstance() end

		if obj.Type == "union" then
			local members = obj:GetResolvedData()
			local has_table = false

			for _, member in ipairs(members) do
				if member.Type == "table" then
					has_table = true

					break
				end
			end

			if has_table then
				local union = Union()

				for _, member in ipairs(members) do
					union:AddType(member.Type == "table" and member:NewInstance() or member)
				end

				return union
			end
		end

		return obj
	end

	-- what could not be analyzed is reported here and is any after it
	function META:AnalyzeExpression(node--[[#: Node]])--[[#: TypeObject]]
		if node.Type == "statement_error" or node.Type == "expression_error" then
			return Any()
		end

		self:PushCurrentExpression(node)
		local obj, err = self:AnalyzeRuntimeExpression(node)

		if not obj then
			Error(self, err)
			obj = Any()
		end

		self:PopCurrentExpression()
		local before = obj

		if node.type_expression then
			self:PushCurrentExpression(node.type_expression)
			local old = obj--[[# as TypeObject]]
			obj = self:AnalyzeTypeExpression(
				node.type_expression,
				obj,
				node.Type == "expression_table" or node.Type == "expression_type_table"
			)

			local input = obj.Type == "function" and obj:GetInputSignature()
			local output = obj.Type == "function" and obj:GetOutputSignature()

			if old.Type == "function" and input and output then
				old:SetInputSignature(input:Copy())
				old:SetOutputSignature(output:Copy())
				old:SetArgumentsInferred(true)
			end

			self:PopCurrentExpression()
		end

		node:AssociateType(obj)
		node.scope = GetScope(self)

		if self.type_report and self:IsRuntime() then type_report.Record(self, node, before, obj) end

		-- what a comparison in the condition of an if is compared with, for its refinements (see narrowing.lua)
		local values = self.narrowing.values

		if values[node] ~= nil then values[node] = obj end

		return obj
	end

	-- the values printed with where in the code they are printed from, for print<|x|> and attest.print(x)
	function META:PrintValues(values--[[#: List<|TypeObject|>]])--[[#: nil]]
		local str = {}

		for i, v in ipairs(values) do
			str[i] = tostring(v)
		end

		local line = table.concat(str, "\t") .. "\n"
		local info = self:GetCallInfo(1)

		if info then
			local name = info.source

			if name:sub(1, 1) == "@" then name = name:sub(2) end

			line = string.format("%s:%d:%d: %s", name, info.line, info.col, line)
		end

		io.write(require("nattlua.cli.colors").green(line))
	end

	function META:TestFunctionAssertDiagnosticCount(count--[[#: number | nil]])--[[#: nil]]
		count = count or 0
		self:AnalyzeUnreachableCode()

		if #GetDiagnostics(self) ~= count then
			error("expected no diagnostics reported", 2)
		end
	end

	function META:AnalyzeConditionalExpression(exp--[[#: Node]])--[[#: TypeObject]]
		self:PushCurrentExpression(exp)
		local obj = self:AnalyzeExpression(exp)
		self:PopCurrentExpression()
		return obj
	end

	local default_max_iterations = 200000
	local default_max_time_seconds = 20
	local checkpoint_iterations = 1024
	local checkpoint_seconds = 0.01

	local function sort(a, b)
		return a.count > b.count
	end

	local os_clock = os.clock

	function META:CheckTimeout()
		local start_prof = os_clock()

		if not self.start_time then
			self.start_time = start_prof
			self.last_checkpoint_time = start_prof
		end

		-- how much work is too much depends on what is analyzed, the whole project is a lot more
		-- than a file
		local max_iterations = self.config.max_iterations or default_max_iterations
		local max_time_seconds = self.config.max_time_seconds or default_max_time_seconds
		self.check_count = (self.check_count or 0) + 1
		local count = self.check_count
		local elapsed = start_prof - self.start_time
		local callback = (self.config and self.config.check_timeout)--[[# as function=(any, number, number)>(nil) | nil]]

		if
			callback and
			(
				count - (
					self.last_checkpoint_count or
					0
				) >= checkpoint_iterations or
				start_prof - (
					self.last_checkpoint_time or
					start_prof
				) >= checkpoint_seconds
			)
		then
			self.last_checkpoint_count = count
			self.last_checkpoint_time = start_prof
			callback(self, count, elapsed)
		end

		if count < max_iterations and elapsed < max_time_seconds then return end

		self.timeout = self.timeout or {}
		local node = self:GetCurrentStatement()

		if not node then return end

		self.timeout[node] = (self.timeout[node] or 0) + 1

		if count < max_iterations and elapsed < max_time_seconds then return end

		local top = {}

		for node, count in pairs(self.timeout) do
			if count > 5 then table.insert(top, {node = node, count = count}) end
		end

		table.sort(top, sort)

		for i, info in ipairs(top) do
			if i > 10 then break end

			Warning(self, error_messages.analyzer_timeout(info.count, info.node))
			io.write(tostring(info.node), " was crawled ", info.count, " times\n")
		end

		FatalError(self, 
			"too many iterations (" .. count .. ") or timeout (" .. elapsed .. "s > " .. max_time_seconds .. "s), stopping execution"
		)
	end
end

function META:MapTypeToNode(typ, node--[[#: Node]])
	if not typ or not node then return end

	self.type_to_node[typ] = node

	if node.AssociateType then node:AssociateType(typ) end
end

function META:GetTypeToNodeMap()
	return self.type_to_node
end

function META:__tostring()
	return ("analyzer[%p][%s]"):format(self, self.config.file_path or self.config.file_name)
end

function META.New(config--[[#: {[string] = any} | nil]])
	config = config or {}

	if config.should_crawl_untyped_functions == nil then
		config.should_crawl_untyped_functions = true
	end

	return META.NewObject(
		{
			config = config,
			compiler = false,
			processing_deferred_calls = false,
			SuppressDiagnostics = false,
			expect_diagnostic = false,
			diagnostics_map = false,
			type_checked = false,
			max_iterations = false,
			break_out_scope = false,
			_continue_ = false,
			inverted_index_tracking = false,
			deferred_calls = false,
			function_scope = false,
			call_stack = false,
			self_arg_stack = false,
			tracked_objects_done = false,
			tracked_objects = false,
			scope = false,
			current_statement = false,
			left_assigned = false,
			current_expression = false,
			lua_error_thrown = false,
			max_loop_iterations = false,
			enable_random_functions = false,
			yielded_results = false,
			vars_table = false,
			type_table = false,
			analyzer = false,
			super_hack = false,
			stem_types = false,
			TealCompat = false,
			lua_assert_error_thrown = false,
			type_to_node = {},
			track_stash = {},
			analyzed_root_statements = {},
			loaded_modules = {},
			loading_modules = {},
			required_by_path = {},
			parsed_paths = {},
			check_count = 0,
			last_checkpoint_count = 0,
			last_checkpoint_time = false,
			call_stack_map = {},
			LEFT_SIDE_OR = false,
			context_values = {},
			context_ref = {},
			ReferenceTypes = {},
			statement_count = 0,
			analyzed_statements = config.count_statements and {} or false,
			type_report = config.type_report and require("nattlua.analyzer.type_report").New() or false,
			narrowing = require("nattlua.analyzer.narrowing").New(
				(config.compare_refinements or os.getenv("NATTLUA_COMPARE_REFINEMENTS")) and true or false
			),
			apply_refinements = config.apply_refinements ~= false and os.getenv("NATTLUA_REFINEMENTS") ~= "0",
			print_runtime = config.print_runtime or false,
			functions_with_error = {},
			suppressed_error_count = 0,
			uncalled_functions = {},
		},
		true
	)
end

return META
