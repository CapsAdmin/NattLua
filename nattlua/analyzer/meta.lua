--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
-- The class of the analyzer is created here, and its methods are added by analyzer.lua and the files it
-- requires. The files that analyze one kind of statement or expression import the type of it from
-- here, importing analyzer.lua from them would be a cycle.
local class = require("nattlua.other.class")
local META = class.CreateTemplate("analyzer")
--[[#type META.@Name = "Analyzer"]]
--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]
--[[#local type { Analyzer, Narrowing, Compiler, TypeReport } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type { Node, RootNode } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]
--[[#local type { Code } = import("~/nattlua/code.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TTable, TFunction, TTuple, TSymbol } = import("~/nattlua/types/kinds.lua")]]

--[[#local type { Found, OutsideAssigned } = import("~/nattlua/analyzer/outside_assignments.lua")]]
--[[#local type { TDeferred } = import("~/nattlua/types/deferred.lua")]]
--[[#local type { Redefined } = import("~/nattlua/analyzer/redefinition.lua")]]
--[[#local type AnalyzerConfig = import("~/nattlua/analyzer/config.nlua")]]
--[[#local type Diagnostic = {
	node = Node | nil,
	start = number,
	stop = number,
	msg = string,
	severity = string,
	traceback = string,
	code = Code | nil,
	level = number | nil,
	-- it was thrown in a call that catches it, like pcall
	protected_call = boolean | nil,
}]]
-- a condition that is always true or false, key is what the warning is for
--[[#local type ConstantWarning = {msg = Reason | string | nil, node = Node, key = Node | Token}]]
-- attest.expect_diagnostic, the statement it is for is the one after the one it is in
--[[#local type ExpectedDiagnostic = {
	msg = string,
	severity = "warning" | "error",
	by = Node,
	after = false | Node,
	statement = nil | false | Node,
	-- the condition in the statement that is reported at the end
	condition = nil | ConstantWarning,
}]]
-- statements of a list, by their index, that gotos in them can jump over to the label after the last one
-- the indices of statements that gotos are around. They jump over them to the label that comes after the last one, or
-- back to the one that label is the index of, which makes a loop of them
--[[#local type JumpRegion = {first = number, last = number, gotos = Map<|Node, true|>, label = false | number}]]
--[[#local type Jump = {
	from = LexicalScope,
	to = LexicalScope,
	mark = false | "broke_out_of" | "jumped_out_of",
}]]
-- a node that is analyzed as one type has it, and one that is analyzed as several has a list of them
--[[#local type AssociatedType = TypeObject | TUpvalue]]
--[[#local type CallFrame = {
	obj = TFunction,
	call_node = nil | Node,
	scope = LexicalScope,
	input = TTuple | nil,
	-- pushed by the call of a union for one of its functions, which is not called yet
	of_union_call = boolean,
}]]
--[[#local type BreakState = {
	loop_scope = LexicalScope,
	is_certain = boolean,
	is_uncertain = boolean,
}]]
--[[#local type CurrentTypeKind = "function" | "table" | "tuple" | "union"]]
-- reads and writes the variables of a scope by their name, see lua_functions.GetScopeHelper
--[[#local type ScopeHelper = {
	analyzer = Analyzer,
	scope = LexicalScope,
	env = "runtime" | "typesystem",
}]]
--[[#type META.@SelfArgument = {
	config = AnalyzerConfig,
	-- false until a compiler analyzes something with it
	compiler = false | Compiler,
	-- false before the first scope is pushed, GetScope is only called after that
	scope = false | LexicalScope,
	scope_stack = List<|false | LexicalScope|>,
	upvalue_position = number,
	-- the scope that the running type function is called from
	function_scope = false | LexicalScope,
	default_environment = {runtime = TTable, typesystem = TTable},
	-- runtime or typesystem, the last one is what is analyzed, see current_environment.lua
	environment_stack = List<|"runtime" | "typesystem"|>,
	processing_deferred_calls = boolean,
	-- the type functions being called, see find_type_function_call in operators/call.lua
	type_function_calls = List<|{func = TFunction, input = TTuple, result = false | TDeferred}|>,
	deferred_calls = false | List<|TFunction|>,
	-- what other functions assign to a local, by the node that declares it, and what each function assigns to that is
	-- outside of it, see outside_assignments.lua
	outside_assignments = Found,
	-- the variables that were made of those nodes
	outside_assigned_upvalues = List<|OutsideAssigned|>,
	-- the functions that are analyzed without being called (AnalyzeUnreachableCode), the last is the one that is
	uncalled_functions = List<|Node|>,
	-- the functions that were, whose bodies are known when a function that is analyzed after them calls them
	analyzed_uncalled = Map<|TypeObject, true|>,
	analyzed_root_statements = Map<|Node, TypeObject|>,
	-- the scopes of the files that were analyzed, by their roots
	module_scopes = Map<|Node, LexicalScope|>,
	-- when it is to be let go of, the scopes of the calls and what was written to, which can be of what another analyzer
	-- made, see redefinition.Release
	left_behind = false | {calls = List<|LexicalScope|>, written = Map<|TTable | TUpvalue, true|>},
	-- what the file that is analyzed was before, when it is analyzed again for what others made with it (see redefinition.lua)
	redefined = false | Redefined,
	-- how many times functions were called in this analysis, as a function can be one that was made in another
	call_counts = Map<|TypeObject, number|>,
	-- what functions that take references were called with the first time, like a file that gives a class its methods
	reference_inputs = Map<|TypeObject, TTuple|>,
	loaded_modules = Map<|string, TypeObject|>,
	loading_modules = Map<|string, TypeObject|>,
	required_by_path = Map<|string, TypeObject|>,
	parsed_paths = Map<|string, boolean|>,
	parsed_files = Map<|string, RootNode|>,
	diagnostics = List<|Diagnostic|>,
	diagnostics_map = false | Map<|string, true|>,
	-- the diagnostics that were made, by the identity of what their message is made of (see ReportDiagnostic)
	diagnostic_identities = Map<|string, true|>,
	SuppressDiagnostics = boolean,
	expect_diagnostic = false | List<|ExpectedDiagnostic|>,
	-- the function bodies an error was reported in, as the errors after the first in one are mostly caused by it
	functions_with_error = Map<|Node, true|>,
	suppressed_error_count = number,
	constant_expression_warnings = Map<|Node | Token, false | ConstantWarning|>,
	constant_expression_warnings_ordered = List<|ConstantWarning|>,
	call_stack = List<|CallFrame|>,
	call_stack_map = Map<|Node, CallFrame|>,
	-- the loops that are being analyzed, false for one that runs a known number of times
	uncertain_loops = List<|false | LexicalScope|>,
	break_states = List<|BreakState|>,
	-- the breaks of the outer loops that a loop being analyzed put aside
	outer_break_states = List<|List<|BreakState|>|>,
	break_uncertainties = List<|{loop_scope = LexicalScope, is_uncertain = boolean}|>,
	current_statements = List<|Node|>,
	-- false for a call that has no node
	current_expressions = List<|false | Node|>,
	-- the functions, tables, tuples and unions that are being made, the last one is the innermost
	current_types = {[CurrentTypeKind] = List<|false | TypeObject|>},
	global_environments = {runtime = List<|TTable|>, typesystem = List<|TTable|>},
	-- the nodes the global environments were pushed for, which setfenv can override
	global_environment_nodes = List<|Node|>,
	-- the global environments setfenv gave a function
	environment_overrides = Map<|Node, {runtime = nil | TTable, typesystem = nil | TTable}|>,
	-- what was found out about the nodes and tokens that were analyzed (see node_results.lua)
	node_types = Map<|Node | Token, AssociatedType | List<|AssociatedType|>|>,
	-- the types of a long list of these by their key, which a short list is searched for instead
	node_type_sets = Map<|List<|AssociatedType|>, Map<|string | number | TypeObject | TUpvalue | {Type = "true" | "false" | "nil"} | {}, true|>|>,
	node_scopes = Map<|Node, LexicalScope|>,
	statement_scopes = Map<|Node, List<|LexicalScope|>|>,
	unreachable_statements = Map<|Node, boolean|>,
	nil_access_allowed_depth = number,
	protected_call_depth = number,
	type_protected_call_depth = number,
	-- what a function that calls itself gives, by what it is told apart by
	recursively_called = Map<|TypeObject | Node, TTuple|>,
	self_arg_stack = false | List<|TypeObject|>,
	left_assigned = false | TypeObject,
	-- how many tables were being made when left_assigned was set, the one after them is what it refers to
	left_assigned_depth = number,
	-- whether what is analyzed is in a union that left_assigned is, and what the name is then until it is assigned
	left_assigned_union = boolean,
	left_assigned_reference = false | TDeferred,
	LEFT_SIDE_OR = false | TypeObject,
	-- by a list of statements, the ones in it that a goto can jump over or back to the start of, false when there are none
	jump_regions = Map<|List<|Node|>, false | List<|JumpRegion|>|>,
	-- the ones that are being analyzed, the innermost last
	open_regions = List<|{
		region = JumpRegion,
		scope = LexicalScope,
		-- the variables that are assigned in one that is a loop, and what they were at the gotos that went back up
		assigned = List<|TUpvalue|>,
		jump_values = Map<|TUpvalue, TypeObject|>,
	}|>,
	-- the breaks, continues and gotos that were reached, with the scope that they leave
	jumps = List<|Jump|>,
	check_count = number,
	start_time = false | number,
	last_checkpoint_count = number,
	last_checkpoint_time = false | number,
	timeout = false | Map<|Node, number|>,
	statement_count = number,
	-- by a type, a variable or the key of a global, see MapGlobalToNode
	type_to_node = Map<|TypeObject | TUpvalue | {name = string}, Node | Token|>,
	-- the text of the strings that were analyzed as code (ffi.cdef, load), which the language server highlights
	embedded_code = Map<|string, "c" | "lua"|>,
	scope_helpers = Map<|LexicalScope, {typesystem = ScopeHelper, runtime = ScopeHelper}|>,
	out_of_memory = false | string,
	-- the statements that were analyzed, when the config asks for them (count_statements)
	analyzed_statements = false | Map<|Node, true|>,
	-- the casts and the expressions that are any, when the config asks for them
	type_report = false | TypeReport,
	-- works out the refinements of conditions and applies them
	narrowing = Narrowing,
	-- see AnalyzerConfig.print_runtime, which attest.print_runtime<|true|> turns on for the rest of the analysis
	print_runtime = boolean,
	enable_random_functions = boolean,
	-- the names that were not found where one was read of what stem_type gives, until they are given a type
	stem_types = false | Map<|string, TSymbol|>,
}]]
--[[#type Analyzer = META.@SelfArgument]]
--[[#type META.Analyzer = Analyzer]]
--[[#type META.@SelfArgument.OnDiagnostic = false | function=(META.Analyzer, Code | nil, string, "warning" | "error" | "fatal", number, number, Node | nil, number | nil)>()]]
--[[#type META.ScopeHelper = ScopeHelper]]
--[[#type META.CurrentTypeKind = CurrentTypeKind]]
--[[#type META.ExpectedDiagnostic = ExpectedDiagnostic]]
--[[#type META.ConstantWarning = ConstantWarning]]
--[[#type META.JumpRegion = JumpRegion]]
--[[#type META.Jump = Jump]]
-- how deep calls can go before the analysis of one is cut off
	META.max_callstack = 100
-- how many times the same function, or call, can be in the calls before it is cut off
META.max_recursion_unrolls = 25

function META.New(config--[[#: AnalyzerConfig | nil]])
	config = config or {}
	-- meta.lua is required by modules that the types require, so these can not be required at the top
	local Table = require("nattlua.types.table").Table
	local narrowing = require("nattlua.analyzer.narrowing")
	local type_report = require("nattlua.analyzer.type_report")

	if config.should_crawl_untyped_functions == nil then
		config.should_crawl_untyped_functions = true
	end

	return META.NewObject(
		{
			config = config,
			compiler = false,
			processing_deferred_calls = false,
			type_function_calls = {},
			SuppressDiagnostics = false,
			expect_diagnostic = false,
			diagnostics_map = false,
			diagnostic_identities = {},
			OnDiagnostic = false,
			start_time = false,
			timeout = false,
			jump_regions = {},
			open_regions = {},
			jumps = {},
			deferred_calls = false,
			outside_assignments = {locals = {}, functions = {}},
			outside_assigned_upvalues = {},
			function_scope = false,
			self_arg_stack = false,
			scope = false,
			left_assigned = false,
			left_assigned_depth = 0,
			left_assigned_union = false,
			left_assigned_reference = false,
			enable_random_functions = false,
			stem_types = false,
			type_to_node = {},
			embedded_code = {},
			scope_helpers = {},
			out_of_memory = false,
			analyzed_uncalled = {},
			analyzed_root_statements = {},
			module_scopes = {},
			left_behind = false,
			redefined = false,
			call_counts = {},
			reference_inputs = {},
			loaded_modules = {},
			loading_modules = {},
			required_by_path = {},
			parsed_paths = {},
			parsed_files = {},
			check_count = 0,
			last_checkpoint_count = 0,
			last_checkpoint_time = false,
			call_stack = {},
			call_stack_map = {},
			uncertain_loops = {},
			break_states = {},
			outer_break_states = {},
			break_uncertainties = {},
			current_statements = {},
			current_expressions = {},
			current_types = {["function"] = {}, table = {}, tuple = {}, union = {}},
			global_environments = {runtime = {}, typesystem = {}},
			global_environment_nodes = {},
			environment_overrides = {},
			node_types = {},
			node_type_sets = {},
			node_scopes = {},
			statement_scopes = {},
			unreachable_statements = {},
			nil_access_allowed_depth = 0,
			protected_call_depth = 0,
			type_protected_call_depth = 0,
			recursively_called = {},
			scope_stack = {},
			environment_stack = {},
			upvalue_position = 0,
			default_environment = {runtime = Table(), typesystem = Table()},
			diagnostics = {},
			constant_expression_warnings = {},
			constant_expression_warnings_ordered = {},
			LEFT_SIDE_OR = false,
			statement_count = 0,
			analyzed_statements = config.count_statements and {} or false,
			type_report = config.type_report and type_report.New() or false,
			narrowing = narrowing.New(),
			print_runtime = config.print_runtime or false,
			functions_with_error = {},
			suppressed_error_count = 0,
			uncalled_functions = {},
		},
		true
	)
end

return META
