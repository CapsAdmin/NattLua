--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--[[#local type { TUnion } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

-- Which locals are assigned to in a function that is not the one they are declared in, found from the code alone. A
-- function that nothing calls can run at any time, so what such a variable was last given is not what it is there.
local ipairs = _G.ipairs
local type = _G.type
local table_insert = _G.table.insert
local Any = require("nattlua.types.any").Any
local Boolean = require("nattlua.types.union").Boolean
local Nil = require("nattlua.types.symbol").Nil
local Number = require("nattlua.types.number").Number
local String = require("nattlua.types.string").String
local Union = require("nattlua.types.union").Union
local outside_assignments = {}
-- what the code says of a value that is assigned, a number that is computed is one only if it was one before
--[[#local type AssignedKind = "boolean" | "nil" | "number" | "string" | "computed" | "unknown"]]
--[[#type outside_assignments.AssignedKind = AssignedKind]]
--[[#local type Name = {declaration = Node | false, function_node = Node}]]
--[[#local type Scope = {
	names = Map<|string, Name|>,
	parent = Scope | false,
	function_node = Node,
}]]
--[[#local type Found = Map<|Node, List<|AssignedKind|>|>]]

do
	-- the fields that have the expressions a node is made of, some of the others refer back to what it is in
	local expression_fields = {
		"left",
		"right",
		"expression",
		"expressions",
		"value",
		"children",
		"key_expression",
		"value_expression",
		"spread",
		"condition",
		"then_expr",
		"else_expr",
		"default_expression",
		"tag",
		"props",
	}
	-- what is in these is not a part of the program
	local typesystem_functions = {
		expression_analyzer_function = true,
		expression_type_function = true,
		statement_analyzer_function = true,
		statement_local_analyzer_function = true,
		statement_local_type_function = true,
		statement_type_function = true,
	}--[[# as Map<|string, true|>]]
	local boolean_operators = {
		["=="] = true,
		["~="] = true,
		["!="] = true,
		["<"] = true,
		[">"] = true,
		["<="] = true,
		[">="] = true,
	}--[[# as Map<|string, true|>]]
	local number_operators = {
		["+"] = true,
		["-"] = true,
		["*"] = true,
		["/"] = true,
		["%"] = true,
		["^"] = true,
		["//"] = true,
	}--[[# as Map<|string, true|>]]

	local function assigned_kind(node--[[#: Node | nil]])--[[#: AssignedKind]]
		if not node or node.type_expression then return "unknown" end

		if node.Type == "expression_value" then
			local token = node.value

			if token.type == "number" then return "number" end

			if token.type == "string" then return "string" end

			if token.sub_type == "true" or token.sub_type == "false" then
				return "boolean"
			end

			if token.sub_type == "nil" then return "nil" end
		elseif node.Type == "expression_binary_operator" then
			local op = node.value:GetValueString()

			if boolean_operators[op] then return "boolean" end

			if number_operators[op] then return "computed" end

			if op == ".." then return "string" end
		elseif node.Type == "expression_prefix_operator" then
			local op = node.value:GetValueString()

			if op == "not" or op == "!" then return "boolean" end

			if op == "#" then return "number" end

			if op == "-" then return "computed" end
		end

		return "unknown"
	end

	local function new_scope(parent--[[#: Scope | false]], function_node--[[#: Node]])--[[#: Scope]]
		return {names = {}, parent = parent, function_node = function_node}
	end

	local function declare(scope--[[#: ref Scope]], name--[[#: string]], declaration--[[#: Node | false]])
		scope.names[name] = {declaration = declaration, function_node = scope.function_node}
	end

	local function find(scope--[[#: Scope]], name--[[#: string]])--[[#: Name | nil]]
		local current = scope--[[# as Scope | false]]

		while current do
			local found = current.names[name]

			if found then return found end

			current = current.parent
		end

		return nil
	end

	local walk

	local function walk_list(list--[[#: List<|Node|>]], scope--[[#: ref Scope]], found--[[#: ref Found]])
		for _, node in ipairs(list) do
			walk(node, scope, found)
		end
	end

	-- node is any as the fields that are read depend on what kind it is
	walk = function(node--[[#: any]], scope--[[#: ref Scope]], found--[[#: ref Found]])--[[#: nil]]
		local kind = node.Type

		if node.environment == "typesystem" or typesystem_functions[kind] then return end

		if kind == "statement_local_assignment" then
			if node.right then walk_list(node.right, scope, found) end

			for _, left in ipairs(node.left) do
				declare(scope, left.value:GetValueString(), left)
			end
		elseif kind == "statement_local_destructure_assignment" then
			walk(node.right, scope, found)

			if node.default then declare(scope, node.default.value:GetValueString(), false) end

			for _, left in ipairs(node.left) do
				declare(scope, left.value:GetValueString(), false)
			end
		elseif kind == "statement_assignment" then
			local right = node.right or {}
			walk_list(right, scope, found)

			for i, left in ipairs(node.left) do
				if left.Type == "expression_value" then
					local name = find(scope, left.value:GetValueString())

					if name and name.declaration and name.function_node ~= scope.function_node then
						local kinds = found[name.declaration] or {}
						found[name.declaration] = kinds
						-- the values that a call gives after its first one are not told by the code
						local value = right[i]
						table_insert(
							kinds,
							node.is_compound_assignment and "computed" or
								not value and
								#right > 0 and
								right[#right].Type ~= "expression_postfix_call" and
								"nil" or
								assigned_kind(value)
						)
					end
				else
					walk(left, scope, found)
				end
			end
		elseif kind == "statement_if" then
			walk_list(node.expressions, scope, found)

			for _, block in ipairs(node.statements) do
				walk_list(block, new_scope(scope, scope.function_node), found)
			end
		elseif node.identifiers and node.statements then
			local is_loop = kind == "statement_generic_for" or kind == "statement_numeric_for"

			if is_loop then
				walk_list(node.expressions, scope, found)
			elseif kind == "statement_local_function" then
				declare(scope, node:GetToken("identifier"):GetValueString(), false)
			end

			local inner = new_scope(scope, is_loop and scope.function_node or node)

			if node.self_call then declare(inner, "self", false) end

			for _, identifier in ipairs(node.identifiers) do
				declare(inner, identifier.value:GetValueString(), false)
			end

			walk_list(node.statements, inner, found)
		elseif node.statements then
			-- the condition of a repeat sees the locals of its body
			local inner = new_scope(scope, scope.function_node)

			if node.expression and kind ~= "statement_repeat" then
				walk(node.expression, scope, found)
			end

			walk_list(node.statements, inner, found)

			if kind == "statement_repeat" then walk(node.expression, inner, found) end
		else
			for _, field in ipairs(expression_fields) do
				local child = node[field]

				if type(child) == "table" then
					if child.code_start then
						walk(child, scope, found)
					elseif type(child[1]) == "table" and child[1].code_start then
						walk_list(child, scope, found)
					end
				end
			end
		end
	end

	-- adds what is assigned to the locals of the file to found, by the node that declares them
	function outside_assignments.Find(root--[[#: Node]], found--[[#: ref Found]])
		walk_list(root:GetNodes(), new_scope(false, root), found)
	end
end

-- a variable that other functions assign to
--[[#local type OutsideAssigned = {
	upvalue = TUpvalue,
	kinds = List<|AssignedKind|>,
	-- all that it was given so far, wide
	known = TUnion,
	-- the any it was given when nothing was known of it
	placeholder = TypeObject | false,
	-- the write_count of the variable when it was last widened
	write_count = number,
}]]
--[[#type outside_assignments.OutsideAssigned = OutsideAssigned]]
function outside_assignments.New(upvalue--[[#: TUpvalue]], kinds--[[#: List<|AssignedKind|>]])--[[#: OutsideAssigned]]
	return {
		upvalue = upvalue,
		kinds = kinds,
		known = Union(),
		placeholder = false,
		write_count = 0,
	}
end

-- what the variable can be when any of the functions that assign to it can have run
function outside_assignments.GetType(info--[[#: ref OutsideAssigned]])--[[#: TypeObject]]
	local union = info.known

	for _, mutation in ipairs(assert(info.upvalue.mutator:Get())) do
		if not mutation.from_tracking and mutation.value ~= info.placeholder then
			union:AddType(mutation.value:Widen())
		end
	end

	local unknown = false

	for _, kind in ipairs(info.kinds) do
		if kind == "boolean" then
			union:AddType(Boolean())
		elseif kind == "nil" then
			union:AddType(Nil())
		elseif kind == "number" then
			union:AddType(Number())
		elseif kind == "string" then
			union:AddType(String())
		elseif kind == "unknown" or not union:HasType("number") then
			unknown = true
		end
	end

	if unknown then
		local says_more = false

		for _, member in ipairs(union:GetData()) do
			-- a value that is more than nil or a boolean is taken to say what the others are
			if member.Type ~= "symbol" then says_more = true end
		end

		if not says_more then
			return Any()
		end
	end

	return union:Copy():Simplify()
end

function outside_assignments.Widen(info--[[#: ref OutsideAssigned]], val--[[#: TypeObject]])
	local upvalue = info.upvalue
	upvalue:Mutate(val, upvalue:GetScope())
	upvalue:InvalidateKeyUsers(val, upvalue:GetScope())
	info.write_count = upvalue.write_count
	-- the variable is given a copy of an any
	local mutations = assert(upvalue.mutator:Get())
	local given = assert(mutations[#mutations]).value
	info.placeholder = given.Type == "any" and given
end

return outside_assignments
