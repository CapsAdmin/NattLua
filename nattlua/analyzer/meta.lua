-- The class of the analyzer is created here, and its methods are added by analyzer.lua and the files it
-- requires. The files that analyze one kind of statement or expression import the type of it from
-- here, importing analyzer.lua from them would be a cycle.
local class = require("nattlua.other.class")
local META = class.CreateTemplate("analyzer")
--[[#type META.@Name = "Analyzer"]]
-- what the analyzer keeps are mostly the objects it analyzes, which there are many kinds of
--[[#type META.@SelfArgument = {
	config = any,
	compiler = any,
	processing_deferred_calls = boolean,
	SuppressDiagnostics = boolean,
	expect_diagnostic = any,
	diagnostics = List<|any|>,
	diagnostics_map = any,
	type_checked = any,
	max_iterations = any,
	break_out_scope = any,
	_continue_ = false | nil | {loop_scope = any},
	upvalue_position = number,
	inverted_index_tracking = any,
	deferred_calls = false | List<|any|>,
	function_scope = any,
	call_stack = any,
	self_arg_stack = any,
	tracked_objects_done = any,
	tracked_objects = any,
	scope = any,
	current_statement = any,
	left_assigned = any,
	current_expression = any,
	lua_error_thrown = any,
	max_loop_iterations = any,
	enable_random_functions = any,
	yielded_results = any,
	vars_table = any,
	type_table = any,
	analyzer = any,
	super_hack = any,
	stem_types = any,
	TealCompat = any,
	lua_assert_error_thrown = any,
	type_to_node = Map<|any, any|>,
	track_stash = List<|any|>,
	analyzed_root_statements = Map<|any, any|>,
	loaded_modules = Map<|any, any|>,
	loading_modules = Map<|any, any|>,
	required_by_path = Map<|any, any|>,
	parsed_paths = Map<|any, any|>,
	check_count = number,
	last_checkpoint_count = number,
	last_checkpoint_time = any,
	call_stack_map = Map<|any, any|>,
	LEFT_SIDE_OR = any,
	ReferenceTypes = Map<|any, any|>,
	statement_count = number,
	-- the statements that were analyzed, when the config asks for them (count_statements)
	analyzed_statements = false | Map<|any, true|>,
	-- the casts and the expressions that are any, when the config asks for them (type_report)
	type_report = any,
	-- works out the refinements of conditions and applies them, and compares them when the config asks (see narrowing.lua)
	narrowing = any,
	-- what the refinements say is applied, see AnalyzerConfig.apply_refinements
	apply_refinements = boolean,
	-- see AnalyzerConfig.print_runtime, which attest.print_runtime<|true|> turns on for the rest of the analysis
	print_runtime = boolean,
	-- the function bodies an error was reported in, as the errors after the first in one are mostly caused by it
	functions_with_error = Map<|any, true|>,
	suppressed_error_count = number,
	-- the functions that are analyzed without being called (AnalyzeUnreachableCode), the last is the one that is
	uncalled_functions = List<|any|>,
	timeout = any,
	start_time = any,
	default_environment = any,
	constant_expression_warnings = any,
	constant_expression_warnings_ordered = any,
	OnDiagnostic = any,
}]]
--[[#type META.Analyzer = META.@SelfArgument]]
require("nattlua.other.context_mixin")(META)
return META
