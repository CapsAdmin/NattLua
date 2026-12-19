--[[# --ANALYZE
local type { Token } = import("~/nattlua/lexer/token.lua")]]

--[[#local type { Code } = import("~/nattlua/code.lua")]]

--[[#local type NodeType = "expression" | "statement"]]
--[[#local type TealType = deferred]]
--[[#local type TealTypeArg = {name = string, constraint = TealType | nil}]]
--[[#local type TealArgument = {name = string | nil, type = TealType, optional = boolean, vararg = boolean}]]
--[[#type TealType = {
	kind = "nominal" | "array" | "map" | "tuple" | "function" | "union" | "nil" | "table" | "type_list" | "vararg" | "optional" | "nilable",
	names = List<|string|> | nil,
	token = Token | nil,
	args = List<|TealType|> | nil,
	element = TealType | nil,
	key = TealType | nil,
	value = TealType | nil,
	types = List<|TealType|> | nil,
	typeargs = List<|TealTypeArg|> | nil,
	arguments = List<|TealArgument|> | nil,
	returns = List<|TealType|> | nil,
	returns_vararg = boolean | nil,
	any = boolean | nil,
	type = TealType | nil,
}]]
--[[#local type TealRecordField = {name = string, type = any, metamethod = boolean, macroexp = any}]]
local ipairs = _G.ipairs
local setmetatable = _G.setmetatable
local type = _G.type
local table = _G.table
local formating = require("nattlua.other.formating")
local class = require("nattlua.other.class")
local META = class.CreateTemplate("node")
--[[#type META.@Name = "Node"]]
--[[#type META.@SelfArgument = {
	@Name = "Node",
	readonly Type = string,
	Code = Code,
	-- the type the node was analyzed as, or a list of them when there are more (see AssociateType)
	inferred_types = any,
	environment = "typesystem" | "runtime",
	parent = false | self,
	code_start = number,
	code_stop = number,
	first_node = nil | false | self,
	lua_code = any,
	--
	scope = any,
	scopes = any,
	type_expression = any,
	identifier = any,
	environments = any,
	identifiers_typesystem = any,
	is_identifier = nil | boolean,
	is_left_assignment = nil | boolean,
	is_expression = nil | boolean,
	is_statement = nil | boolean,
	-- which of these a node has is told by its Type, the tokens and children are whatever the kind
	-- of node has, a function has statements and a value does not
	tokens = any,
	statements = any,
	value = any,
	left = any,
	right = any,
	expressions = any,
	expression = any,
	identifiers = any,
	value_expression = any,
	return_types = any,
	code = any,
	parser = any,
	body_type = any,
	safe_navigation = any,
	type_call = any,
	spread = any,
	key = any,
	children = any,
	RootStatement = any,
	parameters = any,
	data = any,
	path = any,
	import_expression = any,
	require_expression = any,
	self_call = any,
	default = any,
	default_comma = any,
	key_expression = any,
	then_expr = any,
	else_expr = any,
	condition = any,
	tag = any,
	props = any,
	lua = any,
	attribute = any,
	is_compound_assignment = any,
	expressions_typesystem = any,
	on_pop = nil | function=(self)>(nil),
	imported = any,
	data_import = any,
	compiled_function = any,
	cache_imports_like_require = any,
	imports = any,
	-- set by the parser when the node needs it
	standalone_letter = self | boolean | nil,
	force_upvalue = boolean | nil,
	teal_optional = boolean | nil,
	parser_call = boolean | nil,
	is_array = boolean | nil,
	is_dictionary = boolean | nil,
	modifiers = any,
	environments_override = any,
	-- the c declarations of the ffi definitions
	decls = any,
	fields = any,
	pointers = any,
	strings = any,
	arguments = any,
	array_expression = any,
	default_expression = any,
	bitfield_expression = any,
	multi_values = any,
}]]
--[[#type META.@MetaTable = META]]
-- a node is one of the kinds of nodes, which are made from the constructors in all_nodes below
--[[#local type Node = deferred]]
-- kinds that a field of another kind is, which are known when all of them are (see below Nodes)
--[[#local type ValueNode = deferred]]
--[[#local type BinaryOperatorNode = deferred]]
-- the emitter can't be imported as a type, as it is made of nodes
--[[#local type NodeEmitter = {
	EmitExpression = function=(any, Node)>(nil),
	EmitStatement = function=(any, Node)>(nil),
	Concat = function=(any)>(string),
}]]
local all_nodes = {
	["sub_statement_table_expression_value"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			value_expression = false--[[# as Node]],
			type_expression = false--[[# as false | Node]],
			key_expression = false--[[# as Node]],
			spread = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["sub_statement_table_index_value"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			value_expression = false--[[# as false | Node]],
			spread = false--[[# as false | Node]],
			key = false--[[# as number]],
			tokens = false--[[# as any]],
		}
	end,
	["sub_statement_table_key_value"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			value_expression = false--[[# as Node]],
			type_expression = false--[[# as false | Node]],
			spread = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_function"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			return_types = false--[[# as false | List<|Node|>]],
			statements = false--[[# as List<|Node|>]],
			identifiers = false--[[# as List<|ValueNode|>]],
			environments_override = false,
			self_call = false--[[# as boolean]],
			identifiers_typesystem = false--[[# as false | List<|Node|>]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_short_function"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			return_types = false--[[# as false | List<|Node|>]],
			statements = false--[[# as List<|Node|>]],
			identifiers = false--[[# as List<|ValueNode|>]],
			parameters = false--[[# as List<|ValueNode|>]],
			expression = false--[[# as false | Node]],
			environments_override = false,
			self_call = false--[[# as boolean]],
			body_type = false--[[# as "block" | "expression"]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_analyzer_function"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			return_types = false--[[# as false | List<|Node|>]],
			statements = false--[[# as List<|Node|>]],
			compiled_function = false--[[# as any]],
			identifiers = false--[[# as List<|Node|>]],
			identifiers_typesystem = false--[[# as false | List<|Node|>]],
			self_call = false--[[# as boolean]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_type_function"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			statements = false--[[# as List<|Node|>]],
			identifiers = false--[[# as List<|ValueNode|>]],
			identifiers_typesystem = false--[[# as false | List<|Node|>]],
			self_call = false--[[# as boolean]],
			return_types = false--[[# as false | List<|Node|>]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_function_signature"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			return_types = false--[[# as List<|Node|>]],
			identifiers = false--[[# as List<|Node|>]],
			identifiers_typesystem = false--[[# as false | List<|Node|>]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_attribute_expression"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			expression = false--[[# as Node]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_tuple"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			expressions = false--[[# as List<|Node|>]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_vararg"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			value = false--[[# as false | Node | Token]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_empty_union"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_error"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			tokens = false--[[# as any]],
		}
	end,
	["expression_type_table"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			children = false--[[# as List<|Node|>]],
			spread = false--[[# as boolean]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_prefix_operator"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			value = false--[[# as Token]],
			right = false--[[# as Node]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_table"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			is_array = false--[[# as boolean]],
			children = false--[[# as List<|Node|>]],
			spread = false--[[# as boolean]],
			is_dictionary = false--[[# as boolean]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_postfix_expression_index"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			left = false--[[# as Node]],
			expression = false--[[# as Node]],
			is_left_assignment = false--[[# as boolean]],
			safe_navigation = false--[[# as boolean]],
			value = false--[[# as false | Token]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_postfix_call"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			RootStatement = false--[[# as false | Node]],
			key = false--[[# as false | string]],
			cache_imports_like_require = false--[[# as boolean]],
			import_expression = false--[[# as boolean]],
			type_call = false--[[# as boolean]],
			data = false,
			right = false,
			first_node = false--[[# as false | Node]],
			expressions_typesystem = false--[[# as false | List<|Node|>]],
			require_expression = false--[[# as boolean]],
			left = false--[[# as Node]],
			expressions = false--[[# as List<|Node|>]],
			path = false--[[# as false | string]],
			parser_call = false--[[# as boolean]],
			safe_navigation = false--[[# as boolean]],
			value = false--[[# as false | Token]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_value"] = function()
		-- the most common node: keep it at 16 fields so its hash part is 16 slots and not 32. The rare
		-- attribute, teal_optional and force_upvalue are left out and added by the parser when present
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			modifiers = false--[[# as false | nil | {[number | string] = Token}]],
			standalone_letter = false--[[# as boolean | Node]],
			first_node = false--[[# as false | Node]],
			is_identifier = false--[[# as boolean]],
			type_expression = false--[[# as false | Node]],
			value = false--[[# as Token]],
			self_call = false--[[# as boolean]],
			is_left_assignment = false--[[# as boolean]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_union"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			fields = false--[[# as false | List<|Node|>]],
			decls = false--[[# as false | List<|Node|>]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_typedef"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			decls = false--[[# as List<|Node|>]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_binary_operator"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			is_left_assignment = false--[[# as boolean]],
			value = false--[[# as Token]],
			left = false--[[# as Node]],
			right = false--[[# as Node]],
			safe_navigation = false--[[# as boolean]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_ternary"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			condition = false--[[# as Node]],
			then_expr = false--[[# as Node]],
			else_expr = false--[[# as Node]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_dollar_sign"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_lsx"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			children = false--[[# as List<|Node|>]],
			tag = false--[[# as Node]],
			props = false--[[# as List<|Nodes["expression_table_spread"] | Nodes["sub_statement_table_key_value"]|>]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_postfix_operator"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			left = false--[[# as Node]],
			value = false--[[# as Token]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_table_spread"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			expression = false--[[# as Node]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_enum_field"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			expression = false--[[# as false | Node]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_enum"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			fields = false--[[# as false | List<|Node|>]],
			decls = false--[[# as false | List<|Node|>]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_struct"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			fields = false--[[# as false | List<|Node|>]],
			decls = false--[[# as false | List<|Node|>]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_c_declaration"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			pointers = false--[[# as false | List<|any|>]],
			arguments = false--[[# as false | List<|Node|>]],
			strings = false--[[# as false | List<|Token|>]],
			expression = false--[[# as false | Node]],
			array_expression = false--[[# as false | List<|Node|>]],
			modifiers = false,
			decls = false--[[# as false | List<|Node|>]],
			default_expression = false--[[# as false | Node]],
			multi_values = false--[[# as false | List<|Node|>]],
			bitfield_expression = false--[[# as false | Node]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_array"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			expression = false--[[# as false | Node]],
			type_expression = false--[[# as false | Node]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_expression"] = function()
		return {
			tokens = false--[[# as any]],
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			value = false--[[# as Node]],
		}
	end,
	["statement_call_expression"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			value = false--[[# as Node]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_generic_for"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			statements = false--[[# as List<|Node|>]],
			expressions = false--[[# as List<|Node|>]],
			identifiers = false--[[# as List<|ValueNode|>]],
			on_pop = false,
			tokens = false--[[# as any]],
		}
	end,
	["statement_numeric_for"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			statements = false--[[# as List<|Node|>]],
			expressions = false--[[# as List<|Node|>]],
			identifiers = false--[[# as List<|ValueNode|>]],
			on_pop = false,
			tokens = false--[[# as any]],
		}
	end,
	["statement_assignment"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			left = false--[[# as List<|Node|>]],
			right = false--[[# as false | List<|Node|>]],
			is_compound_assignment = false--[[# as boolean]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_local_assignment"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			left = false--[[# as List<|ValueNode|>]],
			right = false--[[# as false | List<|Node|>]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_local_destructure_assignment"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			default = false--[[# as false | ValueNode]],
			default_comma = false--[[# as false | Token]],
			left = false--[[# as List<|ValueNode|>]],
			right = false--[[# as Node]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_if"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			statements = false--[[# as List<|List<|Node|>|>]],
			expressions = false--[[# as List<|Node|>]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_break"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			tokens = false--[[# as any]],
		}
	end,
	["statement_continue"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			tokens = false--[[# as any]],
		}
	end,
	["statement_do"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			statements = false--[[# as List<|Node|>]],
			tokens = false--[[# as any]],
		}
	end,
	-- Teal syntax, until nattlua/parser/teal_translate.lua makes NattLua of it
	["expression_teal_type"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			teal = false--[[# as TealType]],
			tokens = false--[[# as any]],
		}
	end,
	["expression_teal_is"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_expression = true,
			left = false--[[# as Node]],
			right = false--[[# as Node]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_teal_type"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			scope = false--[[# as "local" | "global" | "field"]],
			kind = false--[[# as "record" | "interface" | "enum" | "alias" | "require" | "declaration"]],
			name = false--[[# as string]],
			typeargs = false--[[# as false | List<|TealTypeArg|>]],
			-- what an alias is, or what require gives
			type = false--[[# as false | Node]],
			expression = false--[[# as false | Node]],
			values = false--[[# as false | List<|Token|>]],
			-- the fields and nested declarations of a record, in order
			items = false--[[# as false | List<|TealRecordField | Node|>]],
			interfaces = false--[[# as false | List<|TealType|>]],
			array = false--[[# as false | TealType]],
			where = false--[[# as false | Node]],
			userdata = false--[[# as boolean]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_teal_macroexp"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			name = false--[[# as false | string]],
			identifiers = false--[[# as List<|Node|>]],
			identifiers_typesystem = false--[[# as false | List<|Node|>]],
			return_types = false--[[# as false | List<|Node|>]],
			expression = false--[[# as Node]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_teal_global"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			left = false--[[# as List<|Node|>]],
			right = false--[[# as false | List<|Node|>]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_shebang"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			tokens = false--[[# as any]],
		}
	end,
	["statement_repeat"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			statements = false--[[# as List<|Node|>]],
			expression = false--[[# as Node]],
			on_pop = false,
			tokens = false--[[# as any]],
		}
	end,
	["statement_return"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			expressions = false--[[# as List<|Node|>]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_goto_label"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			tokens = false--[[# as any]],
		}
	end,
	["statement_while"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			statements = false--[[# as List<|Node|>]],
			expression = false--[[# as Node]],
			on_pop = false,
			tokens = false--[[# as any]],
		}
	end,
	["statement_goto"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			tokens = false--[[# as any]],
		}
	end,
	["statement_destructure_assignment"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			default = false--[[# as false | ValueNode]],
			left = false--[[# as List<|ValueNode|>]],
			right = false--[[# as Node]],
			default_comma = false--[[# as false | Token]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_semicolon"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			tokens = false--[[# as any]],
		}
	end,
	["statement_analyzer_debug_code"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			lua_code = false--[[# as Node]],
			compiled_function = false,
			tokens = false--[[# as any]],
		}
	end,
	["statement_parser_debug_code"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			lua_code = false--[[# as Node]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_end_of_file"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			tokens = false--[[# as any]],
		}
	end,
	["statement_error"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			tokens = false--[[# as any]],
		}
	end,
	["statement_root"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			parser = false,
			code = false--[[# as false | Code]],
			imports = false--[[# as false | List<|Node|>]],
			data_import = false,
			environments = false,
			statements = false--[[# as List<|Node|>]],
			imported = false--[[# as false | Map<|string, Node | false|>]],
			lexer_tokens = false--[[# as false | List<|Token|>]],
			environments_override = false,
			tokens = false--[[# as any]],
		}
	end,
	["statement_local_analyzer_function"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			return_types = false--[[# as false | List<|Node|>]],
			statements = false--[[# as List<|Node|>]],
			compiled_function = false--[[# as any]],
			identifiers_typesystem = false--[[# as false | List<|Node|>]],
			identifiers = false--[[# as List<|Node|>]],
			self_call = false--[[# as boolean]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_local_function"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			return_types = false--[[# as false | List<|Node|>]],
			statements = false--[[# as List<|Node|>]],
			identifiers = false--[[# as List<|ValueNode|>]],
			environments_override = false,
			identifiers_typesystem = false--[[# as false | List<|Node|>]],
			self_call = false--[[# as boolean]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_function"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			return_types = false--[[# as false | List<|Node|>]],
			self_call = false--[[# as boolean]],
			statements = false--[[# as List<|Node|>]],
			expression = false--[[# as ValueNode | BinaryOperatorNode]],
			identifiers = false--[[# as List<|ValueNode|>]],
			environments_override = false,
			identifiers_typesystem = false--[[# as false | List<|Node|>]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_local_type_function"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			return_types = false--[[# as false | List<|Node|>]],
			identifiers_typesystem = false--[[# as false | List<|Node|>]],
			statements = false--[[# as List<|Node|>]],
			identifiers = false--[[# as List<|ValueNode|>]],
			self_call = false--[[# as boolean]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_analyzer_function"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			return_types = false--[[# as false | List<|Node|>]],
			self_call = false--[[# as boolean]],
			statements = false--[[# as List<|Node|>]],
			compiled_function = false--[[# as any]],
			expression = false--[[# as ValueNode | BinaryOperatorNode]],
			identifiers = false--[[# as List<|Node|>]],
			identifiers_typesystem = false--[[# as false | List<|Node|>]],
			tokens = false--[[# as any]],
		}
	end,
	["statement_type_function"] = function()
		return {
			Type = false--[[# as NodeKind]],
			environment = false--[[# as "typesystem" | "runtime"]],
			code_start = false--[[# as number]],
			code_stop = false--[[# as number]],
			parent = false--[[# as false | Node]],
			Code = false--[[# as Code]],
			is_statement = true,
			self_call = false--[[# as boolean]],
			statements = false--[[# as List<|Node|>]],
			expression = false--[[# as ValueNode | BinaryOperatorNode]],
			identifiers = false--[[# as List<|ValueNode|>]],
			identifiers_typesystem = false--[[# as false | List<|Node|>]],
			return_types = false--[[# as false | List<|Node|>]],
			tokens = false--[[# as any]],
		}
	end,
}
-- the tokens of each kind of node, made when the parser sets the first one. Most nodes have none, which share
-- empty_tokens
local all_tokens = {
	["sub_statement_table_expression_value"] = function()
		return {
			["]"] = false--[[# as Token]],
			["="] = false--[[# as Token]],
			[":"] = false--[[# as false | Token]],
			["["] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["sub_statement_table_index_value"] = function()
		return {
			["table"] = false,
		}
	end,
	["sub_statement_table_key_value"] = function()
		return {
			["readonly"] = false--[[# as false | Token]],
			["{"] = false--[[# as false | Token]],
			["}"] = false--[[# as false | Token]],
			[":"] = false--[[# as false | Token]],
			["="] = false--[[# as false | Token]],
			["identifier"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["expression_function"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["arguments_typesystem)"] = false--[[# as false | Token]],
			["arguments_typesystem("] = false--[[# as false | Token]],
			["function"] = false--[[# as Token]],
			["end"] = false--[[# as Token]],
			["arguments)"] = false--[[# as Token]],
			["return:"] = false--[[# as false | Token]],
			["arguments("] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["expression_short_function"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["||"] = false--[[# as false | Token]],
			["->"] = false--[[# as Token]],
			["|"] = false--[[# as false | Token]],
			["do"] = false--[[# as false | Token]],
			["end"] = false--[[# as false | Token]],
		}
	end,
	["expression_analyzer_function"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["arguments_typesystem)"] = false--[[# as false | Token]],
			["arguments_typesystem("] = false--[[# as false | Token]],
			["analyzer"] = false--[[# as Token]],
			["function"] = false--[[# as Token]],
			["arguments)"] = false--[[# as Token]],
			["table"] = false,
			["return:"] = false--[[# as false | Token]],
			["arguments("] = false--[[# as Token]],
			["end"] = false--[[# as Token]],
		}
	end,
	["expression_type_function"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["!"] = false--[[# as false | Token]],
			["arguments_typesystem)"] = false--[[# as false | Token]],
			["arguments_typesystem("] = false--[[# as false | Token]],
			["return:"] = false--[[# as false | Token]],
			["function"] = false--[[# as Token]],
			["arguments)"] = false--[[# as Token]],
			["end"] = false--[[# as Token]],
			["arguments("] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["expression_function_signature"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["<"] = false--[[# as false | Token]],
			["="] = false--[[# as Token]],
			["arguments("] = false--[[# as Token]],
			["arguments)"] = false--[[# as Token]],
			[">"] = false--[[# as Token]],
			["return)"] = false--[[# as false | Token]],
			["function"] = false--[[# as Token]],
			[":"] = false--[[# as false | Token]],
			["table"] = false,
			["return("] = false--[[# as Token]],
		}
	end,
	["expression_attribute_expression"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			[")"] = false--[[# as Token]],
			["__attribute__"] = false--[[# as Token]],
			["("] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["expression_tuple"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			[")"] = false--[[# as Token]],
			["("] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["expression_vararg"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["..."] = false--[[# as Token]],
			[":"] = false--[[# as false | Token]],
			["table"] = false,
		}
	end,
	["expression_empty_union"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["|"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["expression_error"] = function()
		return {}
	end,
	["expression_type_table"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["}"] = false--[[# as Token]],
			["separators"] = false--[[# as List<|Token|>]],
			["{"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["expression_prefix_operator"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			[1] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["expression_table"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["}"] = false--[[# as Token]],
			["separators"] = false--[[# as List<|Token|>]],
			["{"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["expression_postfix_expression_index"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["]"] = false--[[# as Token]],
			["["] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["expression_postfix_call"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["call)"] = false--[[# as false | Token]],
			["call_typesystem("] = false--[[# as false | Token]],
			["call_typesystem)"] = false--[[# as false | Token]],
			["table"] = false,
			["call("] = false--[[# as false | Token]],
		}
	end,
	["expression_value"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			[">"] = false--[[# as false | Token]],
			["<"] = false--[[# as false | Token]],
			[":"] = false--[[# as false | Token]],
			["table"] = false,
		}
	end,
	["expression_union"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			[","] = false--[[# as false | Token]],
			[";"] = false--[[# as false | Token]],
			["{"] = false--[[# as false | Token]],
			["}"] = false--[[# as false | Token]],
			["union"] = false--[[# as Token]],
			["identifier"] = false--[[# as false | Token]],
			["table"] = false,
		}
	end,
	["expression_typedef"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			[","] = false--[[# as false | Token]],
			[";"] = false--[[# as false | Token]],
			["potential_identifier"] = false--[[# as false | Token]],
			["typedef"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["expression_binary_operator"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["table"] = false,
		}
	end,
	["expression_ternary"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["?"] = false--[[# as Token]],
			[":"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["expression_dollar_sign"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["$"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["expression_lsx"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			[">"] = false--[[# as Token]],
			["<"] = false--[[# as Token]],
			["/"] = false--[[# as false | Token]],
			["<2"] = false--[[# as false | Token]],
			["type2"] = false--[[# as false | Token]],
			[">2"] = false--[[# as false | Token]],
			["table"] = false,
		}
	end,
	["expression_postfix_operator"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["table"] = false,
		}
	end,
	["expression_table_spread"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["}"] = false--[[# as false | Token]],
			["{"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["..."] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["expression_enum_field"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			[","] = false--[[# as false | Token]],
			["="] = false--[[# as false | Token]],
			["identifier"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["expression_enum"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			[","] = false--[[# as false | Token]],
			[";"] = false--[[# as false | Token]],
			["enum"] = false--[[# as Token]],
			["{"] = false--[[# as false | Token]],
			["}"] = false--[[# as false | Token]],
			["identifier"] = false--[[# as false | Token]],
			["table"] = false,
		}
	end,
	["expression_struct"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			[","] = false--[[# as false | Token]],
			[";"] = false--[[# as false | Token]],
			["struct"] = false--[[# as Token]],
			["{"] = false--[[# as false | Token]],
			["}"] = false--[[# as false | Token]],
			["identifier"] = false--[[# as false | Token]],
			["table"] = false,
		}
	end,
	["expression_c_declaration"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			[","] = false--[[# as false | Token]],
			[";"] = false--[[# as false | Token]],
			["first_comma"] = false--[[# as false | Token]],
			[":"] = false--[[# as false | Token]],
			["="] = false--[[# as false | Token]],
			["identifier_("] = false--[[# as false | Token]],
			["identifier_)"] = false--[[# as false | Token]],
			["arguments_("] = false--[[# as false | Token]],
			["arguments_)"] = false--[[# as false | Token]],
			["..."] = false--[[# as false | Token]],
			["asm"] = false--[[# as false | Token]],
			["table"] = false,
			["asm_)"] = false--[[# as false | Token]],
			["asm_string"] = false--[[# as false | Token]],
			["asm_("] = false--[[# as false | Token]],
			[")"] = false--[[# as false | Token]],
			["potential_identifier"] = false--[[# as false | Token]],
			["identifier"] = false--[[# as false | Token]],
			["("] = false--[[# as false | Token]],
		}
	end,
	["expression_array"] = function()
		return {
			["lsx{"] = false--[[# as false | Token]],
			["lsx}"] = false--[[# as false | Token]],
			["as"] = false--[[# as false | Token]],
			["]"] = false--[[# as Token]],
			["["] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_expression"] = function()
		return {}
	end,
	["statement_call_expression"] = function()
		return {
			["call)"] = false--[[# as false | Token]],
			["call_typesystem("] = false--[[# as false | Token]],
			["call_typesystem)"] = false--[[# as false | Token]],
			["table"] = false,
			["call("] = false--[[# as false | Token]],
		}
	end,
	["statement_generic_for"] = function()
		return {
			["for"] = false--[[# as Token]],
			["end"] = false--[[# as Token]],
			["in"] = false--[[# as Token]],
			["do"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_numeric_for"] = function()
		return {
			["for"] = false--[[# as Token]],
			["="] = false--[[# as Token]],
			["end"] = false--[[# as Token]],
			["do"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_assignment"] = function()
		return {
			["type"] = false--[[# as false | Token]],
			["table"] = false,
			["="] = false--[[# as false | Token]],
		}
	end,
	["statement_local_assignment"] = function()
		return {
			["="] = false--[[# as false | Token]],
			["type"] = false--[[# as false | Token]],
			["local"] = false--[[# as false | Token]],
			["const"] = false--[[# as false | Token]],
			["table"] = false,
		}
	end,
	["statement_local_destructure_assignment"] = function()
		return {
			["type"] = false--[[# as false | Token]],
			["{"] = false--[[# as Token]],
			["}"] = false--[[# as Token]],
			["="] = false--[[# as Token]],
			["local"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_if"] = function()
		return {
			["then"] = false--[[# as List<|Token|>]],
			["if/else/elseif"] = false--[[# as List<|Token|>]],
			["end"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_break"] = function()
		return {
			["break"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_continue"] = function()
		return {
			["continue"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_do"] = function()
		return {
			["end"] = false--[[# as Token]],
			["do"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["expression_teal_type"] = function()
		return {
			["table"] = false,
		}
	end,
	["expression_teal_is"] = function()
		return {
			["is"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_teal_type"] = function()
		return {
			["table"] = false,
		}
	end,
	["statement_teal_macroexp"] = function()
		return {
			["macroexp"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_teal_global"] = function()
		return {
			["table"] = false,
		}
	end,
	["statement_shebang"] = function()
		return {
			["shebang"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_repeat"] = function()
		return {
			["until"] = false--[[# as Token]],
			["repeat"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_return"] = function()
		return {
			["return"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_goto_label"] = function()
		return {
			["::"] = false--[[# as Token]],
			["identifier"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_while"] = function()
		return {
			["while"] = false--[[# as Token]],
			["table"] = false,
			["do"] = false--[[# as Token]],
			["end"] = false--[[# as Token]],
		}
	end,
	["statement_goto"] = function()
		return {
			["goto"] = false--[[# as Token]],
			["identifier"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_destructure_assignment"] = function()
		return {
			["}"] = false--[[# as Token]],
			["table"] = false,
			["{"] = false--[[# as Token]],
			["="] = false--[[# as Token]],
		}
	end,
	["statement_semicolon"] = function()
		return {
			[";"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_analyzer_debug_code"] = function()
		return {
			["table"] = false,
		}
	end,
	["statement_parser_debug_code"] = function()
		return {
			["table"] = false,
		}
	end,
	["statement_end_of_file"] = function()
		return {
			["end_of_file"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_error"] = function()
		return {}
	end,
	["statement_root"] = function()
		return {
			["shebang"] = false--[[# as false | Token]],
			["eof"] = false--[[# as false | Token]],
			["table"] = false,
		}
	end,
	["statement_local_analyzer_function"] = function()
		return {
			["arguments_typesystem)"] = false--[[# as false | Token]],
			["arguments_typesystem("] = false--[[# as false | Token]],
			["return:"] = false--[[# as false | Token]],
			["arguments("] = false--[[# as Token]],
			["arguments)"] = false--[[# as Token]],
			["analyzer"] = false--[[# as Token]],
			["function"] = false--[[# as Token]],
			["end"] = false--[[# as Token]],
			["local"] = false--[[# as Token]],
			["identifier"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_local_function"] = function()
		return {
			["const"] = false--[[# as false | Token]],
			["arguments_typesystem)"] = false--[[# as false | Token]],
			["arguments_typesystem("] = false--[[# as false | Token]],
			["table"] = false,
			["arguments)"] = false--[[# as Token]],
			["function"] = false--[[# as Token]],
			["arguments("] = false--[[# as Token]],
			["local"] = false--[[# as false | Token]],
			["return:"] = false--[[# as false | Token]],
			["identifier"] = false--[[# as Token]],
			["end"] = false--[[# as Token]],
		}
	end,
	["statement_function"] = function()
		return {
			["!"] = false--[[# as false | Token]],
			["arguments_typesystem)"] = false--[[# as false | Token]],
			["arguments_typesystem("] = false--[[# as false | Token]],
			["function"] = false--[[# as Token]],
			["end"] = false--[[# as Token]],
			["arguments)"] = false--[[# as Token]],
			["return:"] = false--[[# as false | Token]],
			["arguments("] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_local_type_function"] = function()
		return {
			["!"] = false--[[# as false | Token]],
			["arguments_typesystem("] = false--[[# as false | Token]],
			["arguments_typesystem)"] = false--[[# as false | Token]],
			["return:"] = false--[[# as false | Token]],
			["arguments("] = false--[[# as Token]],
			["arguments)"] = false--[[# as Token]],
			["function"] = false--[[# as Token]],
			["end"] = false--[[# as Token]],
			["identifier"] = false--[[# as Token]],
			["local"] = false--[[# as Token]],
			["table"] = false,
		}
	end,
	["statement_analyzer_function"] = function()
		return {
			["arguments_typesystem)"] = false--[[# as false | Token]],
			["arguments_typesystem("] = false--[[# as false | Token]],
			["^"] = false--[[# as false | Token]],
			["analyzer"] = false--[[# as Token]],
			["function"] = false--[[# as Token]],
			["table"] = false,
			["arguments)"] = false--[[# as Token]],
			["return:"] = false--[[# as false | Token]],
			["arguments("] = false--[[# as Token]],
			["end"] = false--[[# as Token]],
		}
	end,
	["statement_type_function"] = function()
		return {
			["!"] = false--[[# as false | Token]],
			["return:"] = false--[[# as false | Token]],
			["arguments)"] = false--[[# as Token]],
			["function"] = false--[[# as Token]],
			["arguments_typesystem("] = false--[[# as false | Token]],
			["arguments_typesystem)"] = false--[[# as false | Token]],
			["end"] = false--[[# as Token]],
			["arguments("] = false--[[# as Token]],
			["table"] = false,
		}
	end,
}
--[[#type NodeKind = keysof<|all_nodes|>]]
-- the fields every kind of node has, which the constructors of the kinds have without their types
--[[#local type BaseNode = {
	Code = Code,
	environment = "typesystem" | "runtime",
	parent = false | Node,
	code_start = number,
	code_stop = number,
	inferred_types = any,
	scope = any,
}]]
-- a kind of node is what its constructor makes with the fields every node has, its tokens and its kind as its Type.
-- This is what the analyzer knows of a node once it is parsed, a field that the parser sets after it is made is typed
-- by what it is set to
--[[#analyzer function KindsOf(constructors: Table, token_constructors: Table, base: Table, meta: Table): Table
	local out = types.Table()
	local scope = scopes.GetScope(analyzer)

	-- what the constructor wrote is in the history of writes of its table, which a read sees over what is set on it, so
	-- the kind is a new table of what was written. A field that is not typed yet is what it was before nodes had kinds
	local function flatten(tbl)
		local flat = types.Table()

		for _, field in ipairs(tbl:GetData()) do
			local val = tbl:GetMutatedValue(field.key, scope) or field.val

			if val.Type == "symbol" and val:GetData() == false then
				val = types.Any()
			elseif val.Type == "table" and not val:GetMetaTable() and not val:GetContract() then
				val = flatten(val)
			end

			flat:Set(field.key, val)
		end

		return flat
	end

	local function make(constructor)
		return flatten(error_handling.GetFirstValue(analyzer, error_handling.Assert(analyzer, call_operator.Call(analyzer, constructor, types.Tuple()))))
	end

	for _, keyval in ipairs(constructors:GetData()) do
		local made = make(keyval.val)
		made:Set(types.LString("tokens"), make(error_handling.Assert(analyzer, token_constructors:Get(keyval.key))))

		for _, base_keyval in ipairs(base:GetData()) do
			made:Set(base_keyval.key, base_keyval.val)
		end

		made:Set(types.LString("Type"), keyval.key)
		made:SetMetaTable(meta)
		out:Set(keyval.key, made)
	end

	return out
end]]
--[[#type Nodes = KindsOf<|all_nodes, all_tokens, BaseNode, META|>]]
--[[#type Node = Nodes[NodeKind] ]]
--[[#type ValueNode = Nodes["expression_value"] ]]
--[[#type BinaryOperatorNode = Nodes["expression_binary_operator"] ]]
--[[#type ExpressionKind = NodeKind]]
--[[#type StatementKind = NodeKind]]
--[[#type expression = Map<|string, Node|>]]
--[[#type statement = Map<|string, Node|>]]

-- the tokens of a node that has none yet, which is most of them. They are shared, so the tokens of a node are only
-- read and written with GetToken and SetToken
local empty_tokens = {}

function META:GetToken(key--[[#: ref string | number]])
	return self.tokens[key]
end

function META:SetToken(key--[[#: string | number]], token--[[#: Token | List<|Token|> | false | nil]])
	local tokens = self.tokens

	if tokens == empty_tokens then
		tokens = all_tokens[self.Type--[[# as NodeKind]]]()
		self.tokens = tokens
	end

	-- which keys a kind has is in its type, and this is any kind
	(tokens--[[# as Map<|string, any|>]])[key] = token
end

function META.New(
	type--[[#: ref NodeKind]],
	environment--[[#: "typesystem" | "runtime"]],
	code--[[#: Code]],
	code_start--[[#: number]],
	code_stop--[[#: number]],
	parent--[[#: any]]
)--[[#: Nodes[type] ]]
	if not all_nodes[type] then error(type .. " is not a valid node", 2) end

	-- the fields every node has are in the literal of its kind too, so they are set in a table that has room for them
	local init = all_nodes[type]()
	init.Type = type
	init.tokens = empty_tokens
	init.environment = environment
	init.code_start = code_start
	init.code_stop = code_stop
	init.parent = parent
	init.Code = code
	-- what the constructor of the kind made, the fields of which are typed as what the parser sets them to
	return META.NewObject(init)--[[# as Nodes[type] ]]
end

function META:__tostring()
	local str = "[" .. self.Type

	if self.is_statement then
		local name = self.Code:GetName()

		if name:sub(-4) == ".lua" or name:sub(-5) == ".nlua" then
			local data = self.Code:SubPosToLineChar(self:GetStartStop())
			local name = name

			if name:sub(1, 1) == "@" then name = name:sub(2) end

			str = str .. " @ " .. name .. ":" .. data.line_start
		end
	elseif self.is_expression then
		if self.Type == "expression_postfix_call" then
			local name = self.Code:GetName()

			if name and self.lua_code and (name:sub(-4) == ".lua" or name:sub(-5) == ".nlua") then
				local data = self.Code:SubPosToLineChar(self:GetStartStop())
				local name = name

				if name:sub(1, 1) == "@" then name = name:sub(2) end

				str = str .. " @ " .. name .. ":" .. data.line_start
			end
		else
			if self.value then
				if self.value.is_token then
					str = str .. " - " .. formating.QuoteToken(self.value:GetValueString())
				else
					str = str .. " - " .. tostring(self.value)
				end
			end
		end
	end

	return str .. "]"
end

META:IsSet("Unreachable", nil--[[# as boolean | nil]])

function META:Render(config--[[#: Partial<|import("~/nattlua/emitter/config.nlua")|> | nil]])--[[#: string]]
	-- the defaults are filled in on a copy, the config can be the one of the emitter that renders an imported file
	local given = config
	config = {}

	if given then
		for k, v in pairs(given) do
			config[k] = v
		end
	end

	if config.pretty_print == nil then config.pretty_print = true end

	if config.no_newlines == nil then config.no_newlines = true end

	if config.comment_type_annotations == nil then
		config.comment_type_annotations = false
	end

	if config.type_annotations == nil then config.type_annotations = true end

	local emitter

	do
		-- we have to do this because nattlua.emitter is not yet typed
		-- so if it's hoisted the self/node.lua will fail
		if _G.IMPORTS--[[# as false]] then
			emitter = _G.IMPORTS["nattlua.emitter.emitter"]()
		else
			--[[#£ parser.dont_hoist_next_import = true]]

			emitter = require("nattlua.emitter.emitter"--[[# as string]])
		end
	end

	local em = (emitter.New--[[# as function=(any)>(NodeEmitter)]])(config)

	if self.is_expression then
		em:EmitExpression(self)
	elseif self.is_statement then
		em:EmitStatement(self)
	end

	return em:Concat()
end

function META:GetSourcePath()--[[#: string]]
	local path = self.Code:GetName()

	if path:sub(1, 1) == "@" then path = path:sub(2) end

	return path
end

function META:GetStartStop()--[[#: number, number]]
	return self.code_start, self.code_stop
end

function META.GetStatement(self--[[#: Node]])--[[#: Node]]
	if self.is_statement then return self end

	local parent = self.parent

	if parent then return parent:GetStatement() end

	return self
end

function META.GetRoot(self--[[#: Node]])--[[#: Node]]
	local parent = self.parent

	if parent then return parent:GetRoot() end

	return self
end

function META.GetRootExpression(self--[[#: Node]])--[[#: Node]]
	local parent = self.parent

	if parent and parent.is_expression then return parent:GetRootExpression() end

	return self
end

function META:GetLength()--[[#: number]]
	local start, stop = self:GetStartStop()
	local first_node = self.first_node

	if first_node then
		local start2, stop2 = first_node:GetStartStop()

		if start2 < start then start = start2 end

		if stop2 > stop then stop = stop2 end
	end

	return stop - start
end

function META:GetNodes()--[[#: List<|any|>]]
	local statements = self.statements

	if self.Type == "statement_if" then
		local flat--[[#: List<|any|>]] = {}

		for _, statements in ipairs(assert(statements)) do
			for _, v in ipairs(statements) do
				table.insert(flat, v)
			end
		end

		return flat
	end

	return statements or {}
end

function META:HasNodes()
	return self.statements ~= nil
end

-- the types a node was analyzed as: one type, which most have, or a list of them
do
	local STRING_TYPE = {}
	local NUMBER_TYPE = {}
	local NAN_TYPE = {}
	local ANY_TYPE = {}
	local SETS_FROM = 8
	-- the types of a long list by their key, which a short list is searched for instead
	local sets = setmetatable({}, {__mode = "k"})
	local no_types = {}

	-- a type is associated once: literals by their value, others by themselves
	local function type_key(obj)
		local obj_type = obj.Type

		if obj_type == "symbol" then
			return obj.Data
		elseif obj_type == "string" then
			return obj.Data or STRING_TYPE
		elseif obj_type == "number" then
			local data = obj.Data

			if data == nil then return NUMBER_TYPE end

			if data ~= data then return NAN_TYPE end

			return data
		elseif obj_type == "any" then
			return ANY_TYPE
		end

		return obj
	end

	function META:AssociateType(obj)
		local types = self.inferred_types

		if not types then
			self.inferred_types = obj
			return
		end

		local key = type_key(obj)

		-- a type object has a Type, a list of them has not
		if types.Type then
			if type_key(types) == key then return end

			self.inferred_types = {types, obj}
			return
		end

		local len = #types

		if len < SETS_FROM then
			for i = 1, len do
				if type_key(types[i]) == key then return end
			end

			types[len + 1] = obj

			if len + 1 == SETS_FROM then
				local set = {}

				for i = 1, SETS_FROM do
					set[type_key(types[i])] = true
				end

				sets[types] = set
			end

			return
		end

		local set = sets[types]

		if set[key] then return end

		set[key] = true
		types[len + 1] = obj
	end

	function META:GetAssociatedTypes()--[[#: List<|any|>]]
		local types = self.inferred_types

		if not types then return no_types end

		if types.Type then return {types} end

		return types
	end

	function META:GetLastAssociatedType()--[[#: any]]
		local types = self.inferred_types

		if not types or types.Type then return types or nil end

		return types[#types]
	end
end

local function find_by_type(
	node--[[#: META.@SelfArgument]],
	what--[[#: NodeKind]],
	out--[[#: ref List<|Node|>]]
)--[[#: List<|Node|>]]
	out = out or {}

	for _, child in ipairs(node:GetNodes()) do
		if child.Type == what then
			table.insert(out--[[# as List<|Node|>]], child)
		elseif child:GetNodes() then
			(find_by_type--[[# as any]])(child, what, out--[[# as any]])
		end
	end

	return out
end

function META:FindNodesByType(what--[[#: NodeKind]])
	return find_by_type(self, what, {})
end

--[[#type META.NodeKind = NodeKind]]
--[[#type META.ExpressionKind = ExpressionKind]]
--[[#type META.StatementKind = StatementKind]]
--[[#type META.Node = Node]]
--[[#type META.Nodes = Nodes]]
--[[#type META.TealType = TealType]]
--[[#type META.TealTypeArg = TealTypeArg]]
--[[#type META.expression = Map<|string, Node|>]]
--[[#type META.statement = Map<|string, Node|>]]
return META
