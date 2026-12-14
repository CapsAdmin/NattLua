-- The class of the analyzer is created here, and its methods are added by analyzer.lua and the files it
-- requires. The files that analyze one kind of statement or expression import the type of it from
-- here, importing analyzer.lua from them would be a cycle.
local class = require("nattlua.other.class")
local META = class.CreateTemplate("analyzer")
--[[#type META.@Name = "Analyzer"]]
--[[#-- what the analyzer keeps are mostly the objects it analyzes, which there are many kinds of
type META.@SelfArgument = {
	config = any,
	compiler = any,
	processing_deferred_calls = boolean,
	SuppressDiagnostics = boolean,
	expect_diagnostic = any,
	diagnostics = {
		[1 .. inf] = {
			node = any,
			start = number,
			stop = number,
			msg = string,
			severity = "warning" | "error",
			traceback = string,
		},
	},
	diagnostics_map = any,
	_continue_ = false | nil | {loop_scope = any},
	upvalue_position = number,
	scope_stack = List<|any|>,
	recursively_called = Map<|any, any|>,
	deferred_calls = false | List<|any|>,
	function_scope = any,
	self_arg_stack = any,
	scope = any,
	left_assigned = any,
	enable_random_functions = any,
	vars_table = any,
	type_table = any,
	super_hack = any,
	stem_types = any,
	TealCompat = any,
	type_to_node = Map<|any, any|>,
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
-- how deep calls can go before the analysis of one is cut off
	META.max_callstack = 100

function META.New(config--[[#: {[string] = any} | nil]])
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
			SuppressDiagnostics = false,
			expect_diagnostic = false,
			diagnostics_map = false,
			_continue_ = false,
			deferred_calls = false,
			function_scope = false,
			self_arg_stack = false,
			scope = false,
			left_assigned = false,
			enable_random_functions = false,
			vars_table = false,
			type_table = false,
			super_hack = false,
			stem_types = false,
			TealCompat = false,
			type_to_node = {},
			analyzed_root_statements = {},
			loaded_modules = {},
			loading_modules = {},
			required_by_path = {},
			parsed_paths = {},
			check_count = 0,
			last_checkpoint_count = 0,
			last_checkpoint_time = false,
			call_stack_map = {},
			recursively_called = {},
			scope_stack = {},
			upvalue_position = 0,
			default_environment = {runtime = Table(), typesystem = Table()},
			diagnostics = {},
			constant_expression_warnings = {},
			constant_expression_warnings_ordered = {},
			LEFT_SIDE_OR = false,
			context_values = {},
			context_ref = {},
			statement_count = 0,
			analyzed_statements = config.count_statements and {} or false,
			type_report = config.type_report and type_report.New() or false,
			narrowing = narrowing.New(
				(
						config.compare_refinements or
						os.getenv("NATTLUA_COMPARE_REFINEMENTS")
					) and
					true or
					false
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
