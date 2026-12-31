--[[# --ANALYZE
local type { Token } = import("~/nattlua/lexer/token.lua")]]

--[[#local type { Code } = import("~/nattlua/code.lua")]]

--[[#local type NodeType = "expression" | "statement"]]
--[[#local type TealType = deferred]]
--[[#local type TealTypeArg = {name = string, constraint = TealType | nil}]]
--[[#local type TealArgument = {name = string | nil, type = TealType, optional = boolean, vararg = boolean}]]
--[[#local type TealNominalType = {
	kind = "nominal",
	names = List<|string|>,
	args = List<|TealType|> | nil,
	token = Token | nil,
}]]
--[[#local type TealFunctionType = {
	kind = "function",
	-- the function type of no signature, which is any function
	any = boolean | nil,
	typeargs = List<|TealTypeArg|> | nil,
	arguments = List<|TealArgument|>,
	returns = List<|TealType|>,
	returns_vararg = boolean | nil,
}]]
--[[#type TealType = TealNominalType | TealFunctionType | {kind = "array", element = TealType} | {
	kind = "map",
	key = TealType,
	value = TealType,
} | {kind = "tuple" | "union" | "type_list", types = List<|TealType|>} | {
	kind = "vararg" | "optional" | "nilable",
	type = TealType,
} | {kind = "nil" | "table"}]]
--[[#local type TealTypeNode = deferred]]
--[[#local type TealExpressionNode = deferred]]
--[[#local type TealMacroexpNode = deferred]]
--[[#local type TealFunctionNode = deferred]]
--[[#local type TealRecordField = {
	name = string,
	type = TealExpressionNode,
	metamethod = boolean,
	macroexp = TealMacroexpNode | nil,
}]]
-- what a name in a block of Teal is: a declaration in a frame, or a type argument or a module that is required
-- (local x = require("a.b")), which are done when they are declared
--[[#local type TealFrame = deferred]]
--[[#local type TealDeclEntry = {
	path = string,
	decl = TealTypeNode,
	done = boolean,
	frame = TealFrame,
	hoist = boolean | nil,
}]]
--[[#local type TealEntry = TealDeclEntry | {path = string, module = string | nil, done = true, decl = nil | false}]]
--[[#type TealFrame = {
	names = Map<|string, TealEntry|>,
	macros = Map<|string, TealMacroexpNode|>,
	hoists = List<|TealDeclEntry|>,
	path = string | nil,
	used = Map<|string, true|> | nil,
	-- local Errors = type_errors.Errors, the names of what a name is a value of
	value_paths = Map<|string, List<|string|>|> | nil,
}]]
local assert = _G.assert
local ipairs = _G.ipairs
local pairs = _G.pairs
local type = _G.type
local setmetatable = _G.setmetatable
local table = _G.table
local formating = require("nattlua.other.formating")
local class = require("nattlua.other.class")
local loadstring = require("nattlua.other.loadstring")
local META = class.CreateTemplate("node")
--[[#type META.@Name = "Node"]]
-- a node is one of the kinds of nodes, the fields of which are in all_nodes below
--[[#local type { Node } = import("~/nattlua/analyzer/forward.lua")]]
-- what the methods read of a node. What else a node has is told by its kind, see KindsOf
--[[#type META.@SelfArgument = {
	@Name = "Node",
	readonly Type = string,
	environment = "typesystem" | "runtime",
	parent = false | self,
	code_start = number,
	code_stop = number,
	-- which tokens there are is told by the kind
	tokens = any,
	modifiers = false | nil | List<|List<|Token|>|>,
	statements = nil | List<|Node|> | List<|List<|Node|>|>,
	value = nil | false | Token | Node,
}]]
--[[#type META.@MetaTable = META]]
-- what tells a token from a node
META.is_token = false
-- kinds that a field of another kind is, which are known when all of them are (see below Nodes)
--[[#local type ValueNode = deferred]]
--[[#local type BinaryOperatorNode = deferred]]
--[[#local type TableSpreadNode = deferred]]
--[[#local type CallNode = deferred]]
--[[#local type TableKeyValueNode = deferred]]
--[[#local type TableEntryNode = deferred]]
--[[#local type RootNode = deferred]]
-- the nodes of C declarations, see nattlua/definitions/lua/ffi/parser.lua
--[[#local type CDeclaration = deferred]]
--[[#local type CInitDeclarator = deferred]]
--[[#local type CDeclarator = deferred]]
--[[#local type CSpecifier = deferred]]
--[[#local type CEnumField = deferred]]
--[[#local type CExpression = deferred]]
-- the emitter can't be imported as a type, as it is made of nodes
--[[#local type NodeEmitter = {
	EmitExpression = function=(self, Node)>(nil),
	EmitStatement = function=(self, Node)>(nil),
	Concat = function=(self)>(string),
}]]
-- the fields of each kind of node besides the ones every node has (see BaseNode), with what they are when a node is made
local all_nodes = {
	["sub_statement_table_expression_value"] = {
		-- {a: number} has none
		value_expression = false--[[# as false | Node]],
		type_expression = false--[[# as false | Node]],
		key_expression = false--[[# as Node]],
	},
	["sub_statement_table_index_value"] = {
		value_expression = false--[[# as false | Node]],
		spread = false--[[# as false | TableSpreadNode]],
		key = false--[[# as number]],
	},
	["sub_statement_table_key_value"] = {
		-- {a: number} has none
		value_expression = false--[[# as false | Node]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_function"] = {
		return_types = false--[[# as false | List<|Node|>]],
		statements = false--[[# as List<|Node|>]],
		identifiers = false--[[# as List<|ValueNode|>]],
		self_call = false--[[# as boolean]],
		identifiers_typesystem = false--[[# as false | List<|ValueNode|>]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_short_function"] = {
		return_types = false--[[# as false | List<|Node|>]],
		statements = false--[[# as List<|Node|>]],
		identifiers = false--[[# as List<|ValueNode|>]],
		identifiers_typesystem = false--[[# as false | List<|ValueNode|>]],
		parameters = false--[[# as List<|ValueNode|>]],
		expression = false--[[# as false | Node]],
		self_call = false--[[# as boolean]],
		body_type = false--[[# as "block" | "expression"]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_analyzer_function"] = {
		return_types = false--[[# as false | List<|Node|>]],
		statements = false--[[# as List<|Node|>]],
		identifiers = false--[[# as List<|Node|>]],
		identifiers_typesystem = false--[[# as false | List<|ValueNode|>]],
		self_call = false--[[# as boolean]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_type_function"] = {
		statements = false--[[# as List<|Node|>]],
		identifiers = false--[[# as List<|ValueNode|>]],
		identifiers_typesystem = false--[[# as false | List<|ValueNode|>]],
		self_call = false--[[# as boolean]],
		return_types = false--[[# as false | List<|Node|>]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_function_signature"] = {
		return_types = false--[[# as List<|Node|>]],
		identifiers = false--[[# as List<|Node|>]],
		identifiers_typesystem = false--[[# as false | List<|ValueNode|>]],
		self_call = false--[[# as boolean]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_attribute_expression"] = {
		attribute_tokens = false--[[# as List<|Token|>]],
		attribute_values = false--[[# as {aligned = nil | true | CExpression, packed = nil | true, vector_size = nil | CExpression, mode = nil | string}]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_tuple"] = {
		expressions = false--[[# as List<|Node|>]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_vararg"] = {
		value = false--[[# as false | Node]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_empty_union"] = {
		type_expression = false--[[# as false | Node]],
	},
	["expression_error"] = {},
	["expression_type_table"] = {
		children = false--[[# as List<|TableEntryNode|>]],
		spread = false--[[# as boolean]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_prefix_operator"] = {
		value = false--[[# as Token]],
		right = false--[[# as Node]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_table"] = {
		children = false--[[# as List<|TableEntryNode|>]],
		spread = false--[[# as boolean]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_postfix_expression_index"] = {
		left = false--[[# as Node]],
		expression = false--[[# as Node]],
		is_left_assignment = false--[[# as boolean]],
		safe_navigation = false--[[# as boolean]],
		value = false--[[# as false | Token]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_postfix_call"] = {
		-- what is imported, or the import of it when that is not parsed yet, as it imports itself
		RootStatement = false--[[# as false | RootNode | CallNode]],
		key = false--[[# as false | string]],
		cache_imports_like_require = false--[[# as boolean]],
		import_expression = false--[[# as boolean]],
		type_call = false--[[# as boolean]],
		data = false--[[# as false | string]],
		expressions_typesystem = false--[[# as false | List<|Node|>]],
		require_expression = false--[[# as boolean]],
		left = false--[[# as Node]],
		expressions = false--[[# as List<|Node|>]],
		path = false--[[# as false | string]],
		safe_navigation = false--[[# as boolean]],
		value = false--[[# as false | Token]],
		type_expression = false--[[# as false | Node]],
	},
	-- the most common node: keep it at 16 fields with those every node has, so its hash part is 16 slots and not 32. The
	-- rare attribute, teal_optional and force_upvalue are left out and added by the parser when present
	["expression_value"] = {
		modifiers = false--[[# as false | nil | List<|List<|Token|>|>]],
		standalone_letter = false--[[# as boolean | Node]],
		is_identifier = false--[[# as boolean]],
		type_expression = false--[[# as false | Node]],
		value = false--[[# as Token]],
		self_call = false--[[# as boolean]],
		is_left_assignment = false--[[# as boolean]],
	},
	["expression_union"] = {
		fields = false--[[# as false | List<|CDeclaration|>]],
		attributes = false--[[# as List<|CSpecifier|>]],
		postfix_attributes = false--[[# as false | List<|CSpecifier|>]],
		pack = false--[[# as false | number]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_binary_operator"] = {
		is_left_assignment = false--[[# as boolean]],
		value = false--[[# as Token]],
		left = false--[[# as Node]],
		right = false--[[# as Node]],
		safe_navigation = false--[[# as boolean]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_ternary"] = {
		condition = false--[[# as Node]],
		then_expr = false--[[# as Node]],
		else_expr = false--[[# as Node]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_dollar_sign"] = {
		type_expression = false--[[# as false | Node]],
	},
	["expression_lsx"] = {
		children = false--[[# as List<|Node|>]],
		tag = false--[[# as Node]],
		props = false--[[# as List<|TableSpreadNode | TableKeyValueNode|>]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_postfix_operator"] = {
		left = false--[[# as Node]],
		value = false--[[# as Token]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_table_spread"] = {
		expression = false--[[# as Node]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_enum_field"] = {
		expression = false--[[# as false | CExpression]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_enum"] = {
		fields = false--[[# as false | List<|CEnumField|>]],
		attributes = false--[[# as List<|CSpecifier|>]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_struct"] = {
		fields = false--[[# as false | List<|CDeclaration|>]],
		attributes = false--[[# as List<|CSpecifier|>]],
		postfix_attributes = false--[[# as false | List<|CSpecifier|>]],
		pack = false--[[# as false | number]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_declaration"] = {
		specifiers = false--[[# as List<|CSpecifier|>]],
		declarators = false--[[# as List<|CInitDeclarator|>]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_init_declarator"] = {
		declarator = false--[[# as false | CDeclarator]],
		attributes = false--[[# as List<|CSpecifier|>]],
		bitfield_expression = false--[[# as false | CExpression]],
		default_expression = false--[[# as false | CExpression]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_pointer"] = {
		attributes = false--[[# as List<|CSpecifier|>]],
		declarator = false--[[# as false | CDeclarator]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_group"] = {
		attributes = false--[[# as List<|CSpecifier|>]],
		declarator = false--[[# as false | CDeclarator]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_identifier"] = {
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_array"] = {
		declarator = false--[[# as false | CDeclarator]],
		expression = false--[[# as false | CExpression]],
		attributes = false--[[# as List<|CSpecifier|>]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_function"] = {
		declarator = false--[[# as false | CDeclarator]],
		attributes = false--[[# as List<|CSpecifier|>]],
		parameters = false--[[# as List<|CDeclaration|>]],
		body = false--[[# as false | List<|Token|>]],
		type_expression = false--[[# as false | Node]],
	},
	["statement_c_directive"] = {
		directive = false--[[# as List<|Token|>]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_reference"] = {
		declarator = false--[[# as false | CDeclarator]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_value"] = {
		strings = false--[[# as false | List<|Token|>]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_prefix"] = {
		right = false--[[# as CExpression]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_binary"] = {
		left = false--[[# as CExpression]],
		right = false--[[# as CExpression]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_ternary"] = {
		condition = false--[[# as CExpression]],
		then_expr = false--[[# as CExpression]],
		else_expr = false--[[# as CExpression]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_cast"] = {
		type_name = false--[[# as CDeclaration]],
		expression = false--[[# as CExpression]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_paren"] = {
		expression = false--[[# as CExpression]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_sizeof"] = {
		type_name = false--[[# as false | CDeclaration]],
		expression = false--[[# as false | CExpression]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_member"] = {
		left = false--[[# as CExpression]],
		type_expression = false--[[# as false | Node]],
	},
	["expression_c_index"] = {
		left = false--[[# as CExpression]],
		expression = false--[[# as CExpression]],
		type_expression = false--[[# as false | Node]],
	},
	["statement_expression"] = {
		value = false--[[# as Node]],
	},
	["statement_call_expression"] = {
		value = false--[[# as Node]],
	},
	["statement_generic_for"] = {
		statements = false--[[# as List<|Node|>]],
		expressions = false--[[# as List<|Node|>]],
		identifiers = false--[[# as List<|ValueNode|>]],
	},
	["statement_numeric_for"] = {
		statements = false--[[# as List<|Node|>]],
		expressions = false--[[# as List<|Node|>]],
		identifiers = false--[[# as List<|ValueNode|>]],
	},
	["statement_assignment"] = {
		left = false--[[# as List<|Node|>]],
		right = false--[[# as false | List<|Node|>]],
		is_compound_assignment = false--[[# as boolean]],
	},
	["statement_local_assignment"] = {
		left = false--[[# as List<|ValueNode|>]],
		right = false--[[# as false | List<|Node|>]],
	},
	["statement_local_destructure_assignment"] = {
		default = false--[[# as false | ValueNode]],
		default_comma = false--[[# as false | Token]],
		left = false--[[# as List<|ValueNode|>]],
		right = false--[[# as Node]],
	},
	["statement_if"] = {
		statements = false--[[# as List<|List<|Node|>|>]],
		expressions = false--[[# as List<|Node|>]],
	},
	["statement_break"] = {},
	["statement_continue"] = {},
	["statement_do"] = {
		statements = false--[[# as List<|Node|>]],
	},
	-- Teal syntax, until nattlua/parser/teal_translate.lua makes NattLua of it
	["expression_teal_type"] = {
		teal = false--[[# as TealType]],
	},
	["expression_teal_is"] = {
		left = false--[[# as Node]],
		right = false--[[# as TealExpressionNode]],
	},
	["statement_teal_type"] = {
		scope = false--[[# as "local" | "global" | "field"]],
		kind = false--[[# as "record" | "interface" | "enum" | "alias" | "require" | "declaration"]],
		name = false--[[# as string]],
		typeargs = false--[[# as false | List<|TealTypeArg|>]],
		-- what an alias is, or what require gives
		type = false--[[# as false | TealExpressionNode]],
		expression = false--[[# as false | Node]],
		values = {}--[[# as List<|Token|>]],
		-- the fields and nested declarations of a record, in order
		items = {}--[[# as List<|TealRecordField | TealTypeNode|>]],
		interfaces = {}--[[# as List<|TealType|>]],
		-- the methods of the record that are functions after it: function R:m()
		folded = {}--[[# as List<|{name = string, node = TealFunctionNode, is_method = boolean}|>]],
		entry = false--[[# as false | TealDeclEntry]],
		array = false--[[# as false | TealType]],
		where = false--[[# as false | Node]],
	},
	["statement_teal_macroexp"] = {
		name = false--[[# as string]],
		identifiers = false--[[# as List<|ValueNode|>]],
		identifiers_typesystem = false--[[# as false | List<|ValueNode|>]],
		return_types = false--[[# as false | List<|Node|>]],
		expression = false--[[# as Node]],
	},
	["statement_teal_global"] = {
		left = false--[[# as List<|ValueNode|>]],
		right = false--[[# as false | List<|Node|>]],
	},
	["statement_shebang"] = {},
	["statement_repeat"] = {
		statements = false--[[# as List<|Node|>]],
		expression = false--[[# as Node]],
	},
	["statement_return"] = {
		expressions = false--[[# as List<|Node|>]],
	},
	["statement_goto_label"] = {},
	["statement_while"] = {
		statements = false--[[# as List<|Node|>]],
		expression = false--[[# as Node]],
	},
	["statement_goto"] = {},
	["statement_destructure_assignment"] = {
		default = false--[[# as false | ValueNode]],
		left = false--[[# as List<|ValueNode|>]],
		right = false--[[# as Node]],
		default_comma = false--[[# as false | Token]],
	},
	["statement_semicolon"] = {
		-- the one that is emitted after it, which the emitter sets
		next_statement = false--[[# as false | Node]],
	},
	["statement_analyzer_debug_code"] = {
		lua_code = false--[[# as ValueNode]],
	},
	["statement_parser_debug_code"] = {
		lua_code = false--[[# as ValueNode]],
	},
	["statement_end_of_file"] = {},
	["statement_error"] = {},
	["statement_root"] = {
		imports = false--[[# as false | List<|CallNode|>]],
		data_import = false--[[# as boolean]],
		statements = false--[[# as List<|Node|>]],
		imported = false--[[# as false | Map<|string, RootNode | CallNode | false|>]],
	},
	["statement_local_analyzer_function"] = {
		return_types = false--[[# as false | List<|Node|>]],
		statements = false--[[# as List<|Node|>]],
		identifiers_typesystem = false--[[# as false | List<|ValueNode|>]],
		identifiers = false--[[# as List<|Node|>]],
		self_call = false--[[# as boolean]],
	},
	["statement_local_function"] = {
		return_types = false--[[# as false | List<|Node|>]],
		statements = false--[[# as List<|Node|>]],
		identifiers = false--[[# as List<|ValueNode|>]],
		identifiers_typesystem = false--[[# as false | List<|ValueNode|>]],
		self_call = false--[[# as boolean]],
	},
	["statement_function"] = {
		return_types = false--[[# as false | List<|Node|>]],
		self_call = false--[[# as boolean]],
		statements = false--[[# as List<|Node|>]],
		expression = false--[[# as ValueNode | BinaryOperatorNode]],
		identifiers = false--[[# as List<|ValueNode|>]],
		identifiers_typesystem = false--[[# as false | List<|ValueNode|>]],
	},
	["statement_local_type_function"] = {
		return_types = false--[[# as false | List<|Node|>]],
		identifiers_typesystem = false--[[# as false | List<|ValueNode|>]],
		statements = false--[[# as List<|Node|>]],
		identifiers = false--[[# as List<|ValueNode|>]],
		self_call = false--[[# as boolean]],
	},
	["statement_analyzer_function"] = {
		return_types = false--[[# as false | List<|Node|>]],
		self_call = false--[[# as boolean]],
		statements = false--[[# as List<|Node|>]],
		expression = false--[[# as ValueNode | BinaryOperatorNode]],
		identifiers = false--[[# as List<|Node|>]],
		identifiers_typesystem = false--[[# as false | List<|ValueNode|>]],
	},
	["statement_type_function"] = {
		self_call = false--[[# as boolean]],
		statements = false--[[# as List<|Node|>]],
		expression = false--[[# as ValueNode | BinaryOperatorNode]],
		identifiers = false--[[# as List<|ValueNode|>]],
		identifiers_typesystem = false--[[# as false | List<|ValueNode|>]],
		return_types = false--[[# as false | List<|Node|>]],
	},
}
-- the tokens of each kind of node, made when the parser sets the first one. Most nodes have none, which share
-- empty_tokens
local all_tokens = {
	["sub_statement_table_expression_value"] = {
		["]"] = false--[[# as Token]],
		["="] = false--[[# as false | Token]],
		[":"] = false--[[# as false | Token]],
		["["] = false--[[# as Token]],
	},
	["sub_statement_table_index_value"] = {},
	["sub_statement_table_key_value"] = {
		["readonly"] = false--[[# as false | Token]],
		["{"] = false--[[# as false | Token]],
		["}"] = false--[[# as false | Token]],
		[":"] = false--[[# as false | Token]],
		["="] = false--[[# as false | Token]],
		["identifier"] = false--[[# as Token]],
	},
	["expression_function"] = {
		["arguments_typesystem)"] = false--[[# as false | Token]],
		["arguments_typesystem("] = false--[[# as false | Token]],
		["function"] = false--[[# as Token]],
		["end"] = false--[[# as Token]],
		["arguments)"] = false--[[# as Token]],
		["return:"] = false--[[# as false | Token]],
		["arguments("] = false--[[# as Token]],
	},
	["expression_short_function"] = {
		["||"] = false--[[# as false | Token]],
		["->"] = false--[[# as Token]],
		["|"] = false--[[# as false | Token]],
		["do"] = false--[[# as false | Token]],
		["end"] = false--[[# as false | Token]],
	},
	["expression_analyzer_function"] = {
		["arguments_typesystem)"] = false--[[# as false | Token]],
		["arguments_typesystem("] = false--[[# as false | Token]],
		["analyzer"] = false--[[# as Token]],
		["function"] = false--[[# as Token]],
		["arguments)"] = false--[[# as Token]],
		["return:"] = false--[[# as false | Token]],
		["arguments("] = false--[[# as Token]],
		["end"] = false--[[# as Token]],
	},
	["expression_type_function"] = {
		["!"] = false--[[# as false | Token]],
		["arguments_typesystem)"] = false--[[# as false | Token]],
		["arguments_typesystem("] = false--[[# as false | Token]],
		["return:"] = false--[[# as false | Token]],
		["function"] = false--[[# as Token]],
		["arguments)"] = false--[[# as Token]],
		["end"] = false--[[# as Token]],
		["arguments("] = false--[[# as Token]],
	},
	["expression_function_signature"] = {
		["<"] = false--[[# as false | Token]],
		["="] = false--[[# as Token]],
		["arguments("] = false--[[# as Token]],
		["arguments)"] = false--[[# as Token]],
		[">"] = false--[[# as Token]],
		["return)"] = false--[[# as Token]],
		["function"] = false--[[# as Token]],
		[":"] = false--[[# as false | Token]],
		["return("] = false--[[# as Token]],
	},
	["expression_attribute_expression"] = {
		["__attribute__"] = false--[[# as Token]],
	},
	["expression_tuple"] = {
		[")"] = false--[[# as Token]],
		["("] = false--[[# as Token]],
	},
	["expression_vararg"] = {
		["..."] = false--[[# as Token]],
		[":"] = false--[[# as false | Token]],
	},
	["expression_empty_union"] = {
		["|"] = false--[[# as Token]],
	},
	["expression_error"] = {},
	["expression_type_table"] = {
		["}"] = false--[[# as Token]],
		["separators"] = false--[[# as List<|Token|>]],
		["{"] = false--[[# as Token]],
	},
	["expression_prefix_operator"] = {
		[1] = false--[[# as Token]],
	},
	["expression_table"] = {
		["}"] = false--[[# as Token]],
		["separators"] = false--[[# as List<|Token|>]],
		["{"] = false--[[# as Token]],
	},
	["expression_postfix_expression_index"] = {
		["]"] = false--[[# as Token]],
		["["] = false--[[# as Token]],
	},
	["expression_postfix_call"] = {
		["call)"] = false--[[# as false | Token]],
		["call_typesystem("] = false--[[# as false | Token]],
		["call_typesystem)"] = false--[[# as false | Token]],
		["call("] = false--[[# as false | Token]],
	},
	["expression_value"] = {
		[">"] = false--[[# as false | Token]],
		["<"] = false--[[# as false | Token]],
		[":"] = false--[[# as false | Token]],
	},
	["expression_union"] = {
		["{"] = false--[[# as false | Token]],
		["}"] = false--[[# as false | Token]],
		["union"] = false--[[# as Token]],
		["identifier"] = false--[[# as false | Token]],
	},
	["expression_binary_operator"] = {
		-- the < of 0<..1 and 0..<1
		["<.."] = false--[[# as false | Token]],
		["..<"] = false--[[# as false | Token]],
	},
	["expression_ternary"] = {
		["?"] = false--[[# as Token]],
		[":"] = false--[[# as Token]],
	},
	["expression_dollar_sign"] = {
		["$"] = false--[[# as Token]],
	},
	["expression_lsx"] = {
		[">"] = false--[[# as Token]],
		["<"] = false--[[# as Token]],
		["/"] = false--[[# as false | Token]],
		["<2"] = false--[[# as false | Token]],
		["type2"] = false--[[# as false | Token]],
		[">2"] = false--[[# as false | Token]],
	},
	["expression_postfix_operator"] = {},
	["expression_table_spread"] = {
		["}"] = false--[[# as false | Token]],
		["{"] = false--[[# as false | Token]],
		["..."] = false--[[# as Token]],
	},
	["expression_enum_field"] = {
		[","] = false--[[# as false | Token]],
		["="] = false--[[# as false | Token]],
		["identifier"] = false--[[# as Token]],
	},
	["expression_enum"] = {
		["enum"] = false--[[# as Token]],
		["{"] = false--[[# as false | Token]],
		["}"] = false--[[# as false | Token]],
		["identifier"] = false--[[# as false | Token]],
	},
	["expression_struct"] = {
		["struct"] = false--[[# as Token]],
		["{"] = false--[[# as false | Token]],
		["}"] = false--[[# as false | Token]],
		["identifier"] = false--[[# as false | Token]],
	},
	["expression_c_declaration"] = {
		[","] = false--[[# as false | Token]],
		[";"] = false--[[# as false | Token]],
		["..."] = false--[[# as false | Token]],
	},
	["expression_c_init_declarator"] = {
		[","] = false--[[# as false | Token]],
		[":"] = false--[[# as false | Token]],
		["="] = false--[[# as false | Token]],
	},
	["expression_c_pointer"] = {
		["*"] = false--[[# as Token]],
	},
	["expression_c_group"] = {
		["("] = false--[[# as Token]],
		[")"] = false--[[# as Token]],
	},
	["expression_c_identifier"] = {
		["identifier"] = false--[[# as Token]],
	},
	["expression_c_array"] = {
		["["] = false--[[# as Token]],
		["]"] = false--[[# as Token]],
	},
	["expression_c_function"] = {
		["("] = false--[[# as Token]],
		[")"] = false--[[# as Token]],
	},
	["statement_c_directive"] = {
		["#"] = false--[[# as Token]],
	},
	["expression_c_reference"] = {
		["&"] = false--[[# as Token]],
	},
	["expression_c_value"] = {
		["value"] = false--[[# as false | Token]],
	},
	["expression_c_prefix"] = {
		["operator"] = false--[[# as Token]],
	},
	["expression_c_binary"] = {
		["operator"] = false--[[# as Token]],
	},
	["expression_c_ternary"] = {
		["?"] = false--[[# as Token]],
		[":"] = false--[[# as Token]],
	},
	["expression_c_cast"] = {
		["("] = false--[[# as Token]],
		[")"] = false--[[# as Token]],
	},
	["expression_c_paren"] = {
		["("] = false--[[# as Token]],
		[")"] = false--[[# as Token]],
	},
	["expression_c_sizeof"] = {
		["sizeof"] = false--[[# as Token]],
		["("] = false--[[# as false | Token]],
		[")"] = false--[[# as false | Token]],
	},
	["expression_c_member"] = {
		["operator"] = false--[[# as Token]],
		["identifier"] = false--[[# as Token]],
	},
	["expression_c_index"] = {
		["["] = false--[[# as Token]],
		["]"] = false--[[# as Token]],
	},
	["statement_expression"] = {},
	["statement_call_expression"] = {
		["call)"] = false--[[# as false | Token]],
		["call_typesystem("] = false--[[# as false | Token]],
		["call_typesystem)"] = false--[[# as false | Token]],
		["call("] = false--[[# as false | Token]],
	},
	["statement_generic_for"] = {
		["for"] = false--[[# as Token]],
		["end"] = false--[[# as Token]],
		["in"] = false--[[# as Token]],
		["do"] = false--[[# as Token]],
	},
	["statement_numeric_for"] = {
		["for"] = false--[[# as Token]],
		["="] = false--[[# as Token]],
		["end"] = false--[[# as Token]],
		["do"] = false--[[# as Token]],
	},
	["statement_assignment"] = {
		["type"] = false--[[# as false | Token]],
		["="] = false--[[# as false | Token]],
	},
	["statement_local_assignment"] = {
		["="] = false--[[# as false | Token]],
		["type"] = false--[[# as false | Token]],
		["local"] = false--[[# as false | Token]],
		["const"] = false--[[# as false | Token]],
	},
	["statement_local_destructure_assignment"] = {
		["type"] = false--[[# as false | Token]],
		["{"] = false--[[# as Token]],
		["}"] = false--[[# as Token]],
		["="] = false--[[# as Token]],
		["local"] = false--[[# as Token]],
	},
	["statement_if"] = {
		["then"] = false--[[# as List<|Token|>]],
		["if/else/elseif"] = false--[[# as List<|Token|>]],
		["end"] = false--[[# as Token]],
	},
	["statement_break"] = {
		["break"] = false--[[# as Token]],
	},
	["statement_continue"] = {
		["continue"] = false--[[# as Token]],
	},
	["statement_do"] = {
		["end"] = false--[[# as Token]],
		["do"] = false--[[# as Token]],
	},
	["expression_teal_type"] = {},
	["expression_teal_is"] = {
		["is"] = false--[[# as Token]],
	},
	["statement_teal_type"] = {},
	["statement_teal_macroexp"] = {
		["macroexp"] = false--[[# as Token]],
	},
	["statement_teal_global"] = {},
	["statement_shebang"] = {
		["shebang"] = false--[[# as Token]],
	},
	["statement_repeat"] = {
		["until"] = false--[[# as Token]],
		["repeat"] = false--[[# as Token]],
	},
	["statement_return"] = {
		["return"] = false--[[# as Token]],
	},
	["statement_goto_label"] = {
		["::"] = false--[[# as Token]],
		["identifier"] = false--[[# as Token]],
	},
	["statement_while"] = {
		["while"] = false--[[# as Token]],
		["do"] = false--[[# as Token]],
		["end"] = false--[[# as Token]],
	},
	["statement_goto"] = {
		["goto"] = false--[[# as Token]],
		["identifier"] = false--[[# as Token]],
	},
	["statement_destructure_assignment"] = {
		["}"] = false--[[# as Token]],
		["{"] = false--[[# as Token]],
		["="] = false--[[# as Token]],
	},
	["statement_semicolon"] = {
		[";"] = false--[[# as Token]],
	},
	["statement_analyzer_debug_code"] = {},
	["statement_parser_debug_code"] = {},
	["statement_end_of_file"] = {
		["end_of_file"] = false--[[# as Token]],
	},
	["statement_error"] = {},
	["statement_root"] = {
		["shebang"] = false--[[# as false | Token]],
		["eof"] = false--[[# as false | Token]],
	},
	["statement_local_analyzer_function"] = {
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
	},
	["statement_local_function"] = {
		["const"] = false--[[# as false | Token]],
		["arguments_typesystem)"] = false--[[# as false | Token]],
		["arguments_typesystem("] = false--[[# as false | Token]],
		["arguments)"] = false--[[# as Token]],
		["function"] = false--[[# as Token]],
		["arguments("] = false--[[# as Token]],
		["local"] = false--[[# as false | Token]],
		["return:"] = false--[[# as false | Token]],
		["identifier"] = false--[[# as Token]],
		["end"] = false--[[# as Token]],
	},
	["statement_function"] = {
		["!"] = false--[[# as false | Token]],
		["arguments_typesystem)"] = false--[[# as false | Token]],
		["arguments_typesystem("] = false--[[# as false | Token]],
		["function"] = false--[[# as Token]],
		["end"] = false--[[# as Token]],
		["arguments)"] = false--[[# as Token]],
		["return:"] = false--[[# as false | Token]],
		["arguments("] = false--[[# as Token]],
	},
	["statement_local_type_function"] = {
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
	},
	["statement_analyzer_function"] = {
		["arguments_typesystem)"] = false--[[# as false | Token]],
		["arguments_typesystem("] = false--[[# as false | Token]],
		["^"] = false--[[# as false | Token]],
		["analyzer"] = false--[[# as Token]],
		["function"] = false--[[# as Token]],
		["arguments)"] = false--[[# as Token]],
		["return:"] = false--[[# as false | Token]],
		["arguments("] = false--[[# as Token]],
		["end"] = false--[[# as Token]],
	},
	["statement_type_function"] = {
		["!"] = false--[[# as false | Token]],
		["return:"] = false--[[# as false | Token]],
		["arguments)"] = false--[[# as Token]],
		["function"] = false--[[# as Token]],
		["arguments_typesystem("] = false--[[# as false | Token]],
		["arguments_typesystem)"] = false--[[# as false | Token]],
		["end"] = false--[[# as Token]],
		["arguments("] = false--[[# as Token]],
	},
}
--[[#type NodeKind = keysof<|all_nodes|>]]
-- the fields every kind of node has
--[[#local type BaseNode = {
	environment = "typesystem" | "runtime",
	parent = false | Node,
	code_start = number,
	code_stop = number,
}]]
-- the fields that the parser can put on a node of any kind when they are written, where the kind has none
--[[#local type BaseOptional = {
	-- the name of an argument in a signature and what it is written with, like ref, on its type
	identifier = nil | Token,
	modifiers = false | nil | List<|List<|Token|>|>,
	-- x as T
	type_expression = false | nil | Node,
}]]
-- the same for the nodes of one kind
--[[#local type KindOptional = {
	["expression_value"] = {
		attribute = nil | Token,
		teal_optional = nil | boolean,
		force_upvalue = nil | boolean,
	},
}]]
-- the tokens that the parser can put on a node of any kind, which few have, so they are not in all_tokens
--[[#local type BaseTokens = {
	["^"] = nil | Token,
	-- after it in a list
	[","] = nil | Token,
	-- before the type of an argument in a signature
	[":"] = nil | Token,
	-- x as T
	["as"] = nil | Token,
	-- around an expression in lsx
	["lsx{"] = nil | Token,
	["lsx}"] = nil | Token,
	-- the parentheses around it, the innermost first
	["wrap("] = nil | List<|Token|>,
	["wrap)"] = nil | List<|Token|>,
}]]
-- a kind of node is its fields with the ones every node has, its tokens and its kind as its Type.
-- This is what the analyzer knows of a node once it is parsed, a field that the parser sets after it is made is typed
-- by what it is set to
--[[#analyzer function KindsOf(nodes: Table, tokens: Table, base: Table, base_optional: Table, kind_optional: Table, base_tokens: Table, meta: Table): Table
	local out = types.Table()
	local scope = scopes.GetScope(analyzer)

	-- what is written in a table is in the history of writes of it, which a read sees over what is set on it, so the kind
	-- is a new table of what was written. A field that is not typed yet is what it was before nodes had kinds
	local function flatten(tbl)
		local flat = types.Table()

		for _, field in ipairs(tbl:GetData()) do
			local val = tbl:GetMutatedValue(field.key, scope) or field.val

			if val.Type == "symbol" and val:GetData() == false then
				val = types.Any()
			elseif val.Type == "table" and not val:GetMetaTable() then
				-- {} as T is a table that is empty now, the field is a T
				val = val:GetContract() or flatten(val)
			end

			flat:Set(field.key, val)
		end

		return flat
	end

	local function add_missing(tbl, fields)
		for _, field in ipairs(fields:GetData()) do
			if not tbl:Get(field.key) then tbl:Set(field.key, field.val) end
		end
	end

	for _, keyval in ipairs(nodes:GetData()) do
		local made = flatten(keyval.val)
		local kind_tokens = flatten(error_handling.Assert(analyzer, tokens:Get(keyval.key)))

		add_missing(kind_tokens, base_tokens)
		add_missing(made, base_optional)
		local optional = kind_optional:Get(keyval.key)

		if optional then add_missing(made, optional) end

		made:Set(types.LString("tokens"), kind_tokens)

		for _, base_keyval in ipairs(base:GetData()) do
			made:Set(base_keyval.key, base_keyval.val)
		end

		made:Set(types.LString("Type"), keyval.key)
		made:SetMetaTable(meta)
		-- a kind is a class, so a copy of what refers to it is not a copy of all of the kinds
		made:SetSelfArgument(made)
		out:Set(keyval.key, made)
	end

	return out
end]]
--[[#type Nodes = KindsOf<|all_nodes, all_tokens, BaseNode, BaseOptional, KindOptional, BaseTokens, META|>]]
--[[#type Node = Nodes[NodeKind] ]]
--[[#type ValueNode = Nodes["expression_value"] ]]
--[[#type BinaryOperatorNode = Nodes["expression_binary_operator"] ]]
--[[#type TableSpreadNode = Nodes["expression_table_spread"] ]]
--[[#type CallNode = Nodes["expression_postfix_call"] ]]
--[[#type TableKeyValueNode = Nodes["sub_statement_table_key_value"] ]]
--[[#type TableEntryNode = TableKeyValueNode | Nodes["sub_statement_table_expression_value"] | Nodes["sub_statement_table_index_value"] ]]
-- the functions that are written as function(x) ... end
--[[#type BlockFunctionNode = Nodes["expression_function"] | Nodes["expression_analyzer_function"] | Nodes["expression_type_function"] | Nodes["statement_local_function"] | Nodes["statement_local_analyzer_function"] | Nodes["statement_local_type_function"] | Nodes["statement_function"] | Nodes["statement_analyzer_function"] | Nodes["statement_type_function"] ]]
-- the kinds of nodes that make a function with a body
--[[#type FunctionNode = BlockFunctionNode | Nodes["expression_short_function"] ]]
-- the ones whose parameters are names. Those of an analyzer function are types, which can have a name
--[[#type LuaFunctionNode = Nodes["expression_function"] | Nodes["expression_short_function"] | Nodes["expression_type_function"] | Nodes["statement_local_function"] | Nodes["statement_local_type_function"] | Nodes["statement_function"] | Nodes["statement_type_function"] ]]
--[[#analyzer function KindsWithPrefix(nodes: Table, prefix: string)
	local out = types.Union()

	for _, keyval in ipairs(nodes:GetData()) do
		if keyval.key:GetData():sub(1, #prefix:GetData()) == prefix:GetData() then out:AddType(keyval.val) end
	end

	return out
end]]
--[[#type ExpressionNode = KindsWithPrefix<|Nodes, "expression_"|>]]
--[[#type RootNode = Nodes["statement_root"] ]]
--[[#type CDeclaration = Nodes["expression_c_declaration"] ]]
--[[#type CInitDeclarator = Nodes["expression_c_init_declarator"] ]]
--[[#type CRecord = Nodes["expression_struct"] | Nodes["expression_union"] ]]
--[[#type CEnum = Nodes["expression_enum"] ]]
--[[#type CEnumField = Nodes["expression_enum_field"] ]]
--[[#type CAttribute = Nodes["expression_attribute_expression"] ]]
-- a word, or what is more than one. Attributes and qualifiers are written where the specifiers are too
--[[#type CSpecifier = Token | CAttribute | CRecord | CEnum | Nodes["expression_dollar_sign"] ]]
--[[#type CDeclarator = Nodes["expression_c_identifier"] | Nodes["expression_dollar_sign"] | Nodes["expression_c_reference"] | Nodes["expression_c_pointer"] | Nodes["expression_c_group"] | Nodes["expression_c_array"] | Nodes["expression_c_function"] ]]
--[[#type CExpression = Nodes["expression_c_value"] | Nodes["expression_dollar_sign"] | Nodes["expression_c_prefix"] | Nodes["expression_c_binary"] | Nodes["expression_c_ternary"] | Nodes["expression_c_cast"] | Nodes["expression_c_paren"] | Nodes["expression_c_sizeof"] | Nodes["expression_c_member"] | Nodes["expression_c_index"] ]]
--[[#type TealTypeNode = Nodes["statement_teal_type"] ]]
--[[#type TealExpressionNode = Nodes["expression_teal_type"] ]]
--[[#type TealMacroexpNode = Nodes["statement_teal_macroexp"] ]]
--[[#type TealFunctionNode = Nodes["statement_function"] ]]
--[[#type ExpressionKind = NodeKind]]
--[[#type StatementKind = NodeKind]]
--[[#type expression = Map<|string, Node|>]]
--[[#type statement = Map<|string, Node|>]]

-- the tokens of a node that has none yet, which is most of them. They are shared, so the tokens of a node are only
-- read and written with GetToken and SetToken
local empty_tokens = {}
local new_node = {}--[[# as Map<|string, function=()>(AnyTable)|>]]
local new_tokens = {}--[[# as Map<|string, function=()>(AnyTable)|>]]

do
	-- a function that makes a table of the fields. They are written as a literal in the code of it, as that is faster
	-- than to copy them and has room for all of them from the start
	local function constructor(fields--[[#: AnyTable]], base--[[#: List<|string|>]])
		local code = {}

		for _, key in ipairs(base) do
			table.insert(code, ("[%q] = false"):format(key))
		end

		for key, val in pairs(fields) do
			table.insert(code, ("[%q] = %s"):format(key, type(val) == "table" and "{}" or "false"))
		end

		table.sort(code)
		return assert(loadstring("return {" .. table.concat(code, ", ") .. "}"))
	end

	for kind, fields in pairs(all_nodes) do
		new_node[kind] = constructor(fields, {"Type", "environment", "code_start", "code_stop", "parent", "tokens"})
		new_tokens[kind] = constructor(all_tokens[kind], {})
	end
end

-- self is a ref for the tokens to be the ones of the kind that it is called on, and says only what is read, as every
-- kind of a Node is checked against it
function META.GetToken(self--[[#: ref {tokens = any}]], key--[[#: ref string | number]])
	return self.tokens[key]
end

function META:SetToken(key--[[#: string | number]], token--[[#: Token | List<|Token|> | false | nil]])
	local tokens = self.tokens

	if tokens == empty_tokens then
		tokens = assert(new_tokens[self.Type])()
		self.tokens = tokens
	end

	-- which keys a kind has is in its type, and this is any kind
	(tokens--[[# as Map<|string | number, Token | List<|Token|> | false | nil|>]])[key] = token
end

-- whether it is written with a modifier: ref x or x <const>
function META:HasModifier(name--[[#: string]])--[[#: boolean]]
	if self.modifiers then
		for _, tokens in ipairs(self.modifiers) do
			-- ref or < ref >
			if assert(tokens[2] or tokens[1]):GetValueString() == name then return true end
		end
	end

	return false
end

do
	-- whether a node is an expression or a statement is told by its kind, and the name of the kind says which
	local expression_kinds = {}

	for kind in pairs(all_nodes) do
		if kind:sub(1, #"expression_") == "expression_" then expression_kinds[kind] = true end
	end

	function META:IsExpression()--[[#: self is ExpressionNode]]
		return expression_kinds[self.Type] == true
	end

	function META:IsStatement()--[[#: boolean]]
		return expression_kinds[self.Type] ~= true
	end
end

function META.GetKinds()--[[#: List<|NodeKind|>]]
	local kinds = {}--[[# as List<|NodeKind|>]]

	for kind in pairs(all_nodes) do
		kinds[#kinds + 1] = kind--[[# as NodeKind]]
	end

	table.sort(kinds)
	return kinds
end

function META.New(
	kind--[[#: ref NodeKind]],
	environment--[[#: "typesystem" | "runtime"]],
	code_start--[[#: number]],
	code_stop--[[#: number]],
	parent--[[#: false | Node]]
)--[[#: Nodes[kind] ]]
	local constructor = new_node[kind]

	if not constructor then error(kind .. " is not a valid node", 2) end

	local init = constructor()
	init.Type = kind
	init.tokens = empty_tokens
	init.environment = environment
	init.code_start = code_start
	init.code_stop = code_stop
	init.parent = parent
	-- the fields of a kind are typed as what the parser sets them to
	return META.NewObject(init)--[[# as Nodes[kind] ]]
end

do
	-- the code that a node was parsed from is not on the node, so a tree is plain data. It is kept for the root of
	-- the tree, and for a node of other code that is put in a tree (the code that is parsed to translate teal)
	local codes = setmetatable({}--[[# as Map<|META.@SelfArgument, Code|>]], {__mode = "k"})

	function META:SetCode(code--[[#: Code]])
		codes[self] = code
	end

	function META:GetCode()--[[#: Code]]
		local node = self

		while node do
			local code = codes[node]

			if code then return code end

			node = node.parent
		end

		error("node has no code: " .. self.Type, 2)
	end

	-- the code of the node itself when it is the root of the code, nil when it has the code of its parent
	function META:GetOwnCode()--[[#: Code | nil]]
		return codes[self]
	end
end

function META:__tostring()--[[#: string]]
	local str = "[" .. self.Type
	-- a token or a node, which not every kind of expression has
	local value = self.value

	if self:IsStatement() then
		local name = self:GetCode():GetName()

		if name:sub(-4) == ".lua" or name:sub(-5) == ".nlua" then
			local data = self:GetCode():SubPosToLineChar(self:GetStartStop())
			local name = name

			if name:sub(1, 1) == "@" then name = name:sub(2) end

			str = str .. " @ " .. name .. ":" .. data.line_start
		end
	elseif self:IsExpression() then
		if self.Type ~= "expression_postfix_call" and value then
			if value.is_token then
				str = str .. " - " .. formating.QuoteToken(value:GetValueString())
			else
				str = str .. " - " .. tostring(value)
			end
		end
	end

	return str .. "]"
end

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
		local imports = _G.IMPORTS--[[# as nil | Map<|string, function=()>(any)|>]]

		if imports then
			emitter = assert(imports["nattlua.emitter.emitter"])()
		else
			--[[#£ parser.dont_hoist_next_import = true]]

			emitter = require("nattlua.emitter.emitter"--[[# as string]])
		end
	end

	local em = (emitter.New--[[# as function=(any)>(NodeEmitter)]])(config)

	if self:IsExpression() then
		em:EmitExpression(self)
	elseif self:IsStatement() then
		em:EmitStatement(self)
	end

	return em:Concat()
end

function META:GetSourcePath()--[[#: string]]
	local path = self:GetCode():GetName()

	if path:sub(1, 1) == "@" then path = path:sub(2) end

	return path
end

function META:GetStartStop()--[[#: number, number]]
	return self.code_start, self.code_stop
end

function META.GetStatement(self--[[#: Node]])--[[#: Node]]
	if self:IsStatement() then return self end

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

	if parent and parent:IsExpression() then return parent:GetRootExpression() end

	return self
end

function META:GetLength()--[[#: number]]
	local start, stop = self:GetStartStop()
	return stop - start
end

-- the file that an import or a require is of, false when it was not followed or could not be parsed
function META.GetImportedRoot(self--[[#: CallNode]])--[[#: RootNode | false]]
	local root = self.RootStatement

	-- a file that is imported while it is parsed, by what it imports, is known by the import that parses it
	if root and root.Type == "expression_postfix_call" then root = root.RootStatement end

	if not root then return false end

	assert(root.Type == "statement_root", "the import is not parsed")
	return root
end

function META:GetNodes()--[[#: List<|Node|>]]
	local statements = self.statements

	if self.Type == "statement_if" then
		local flat--[[#: List<|Node|>]] = {}

		for _, statements in ipairs(assert(statements)--[[# as List<|List<|Node|>|>]]) do
			for _, v in ipairs(statements) do
				table.insert(flat, v)
			end
		end

		return flat
	end

	-- only the ones of an if are a list for each of its blocks
	return (statements or {})--[[# as List<|Node|>]]
end

-- self is said to be any node, it is not analyzed as the kind it is called on, which may not have the field
function META.HasNodes(self--[[#: META.@SelfArgument]])--[[#: boolean]]
	return self.statements ~= nil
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
			find_by_type(child, what, out)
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
--[[#type META.FunctionNode = FunctionNode]]
--[[#type META.LuaFunctionNode = LuaFunctionNode]]
--[[#type META.BlockFunctionNode = BlockFunctionNode]]
--[[#type META.ExpressionNode = ExpressionNode]]
--[[#type META.RootNode = RootNode]]
--[[#type META.CallNode = CallNode]]
--[[#type META.CDeclaration = CDeclaration]]
--[[#type META.CInitDeclarator = CInitDeclarator]]
--[[#type META.CRecord = CRecord]]
--[[#type META.CEnum = CEnum]]
--[[#type META.CEnumField = CEnumField]]
--[[#type META.CAttribute = CAttribute]]
--[[#type META.CSpecifier = CSpecifier]]
--[[#type META.CDeclarator = CDeclarator]]
--[[#type META.CExpression = CExpression]]
--[[#type META.TableEntryNode = TableEntryNode]]
--[[#type META.TealType = TealType]]
--[[#type META.TealFunctionType = TealFunctionType]]
--[[#type META.TealNominalType = TealNominalType]]
--[[#type META.TealRecordField = TealRecordField]]
--[[#type META.TealTypeArg = TealTypeArg]]
--[[#type META.TealDeclEntry = TealDeclEntry]]
--[[#type META.TealEntry = TealEntry]]
--[[#type META.TealFrame = TealFrame]]
--[[#type META.expression = Map<|string, Node|>]]
--[[#type META.statement = Map<|string, Node|>]]
return META
