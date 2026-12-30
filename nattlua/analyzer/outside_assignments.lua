--[[#local type { Node, Nodes, RootNode } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--[[#local type { TUnion } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

-- Which locals are assigned to in a function that is not the one they are declared in, found from the code alone. A
-- function that nothing calls can run at any time, so what such a variable was last given is not what it is there.
-- And what each function assigns to that is outside of it, for the ones that are given to a function that is not known to
-- call them or not.
local ipairs = _G.ipairs
local type = _G.type
local table_insert = _G.table.insert
local Any = require("nattlua.types.any").Any
local Boolean = require("nattlua.types.union").Boolean
local False = require("nattlua.types.symbol").False
local Nil = require("nattlua.types.symbol").Nil
local True = require("nattlua.types.symbol").True
local Number = require("nattlua.types.number").Number
local String = require("nattlua.types.string").String
local Union = require("nattlua.types.union").Union
local outside_assignments = {}
-- what the code says of a value that is assigned, a number that is computed is one only if it was one before
--[[#local type AssignedKind = "true" | "false" | "boolean" | "nil" | "number" | "string" | "computed" | "unknown"]]
--[[#type outside_assignments.AssignedKind = AssignedKind]]
--[[#local type Name = {
	declaration = Node | false,
	function_node = Node,
	-- what it is declared as
	value = Node | false,
}]]
-- a write to a variable, or to a field when it has a path or an entry
--[[#local type Target = {
	name = string,
	declaration = Node | false,
	declared_in = Node,
	path = List<|string|>,
	-- what is written to after the path when the key is not a name
	entry = false | "list" | "any",
	kind = AssignedKind,
}]]
--[[#type outside_assignments.Target = Target]]
--[[#local type FunctionInfo = {
	targets = List<|Target|>,
	-- the functions that are made in it and the local ones that it mentions, which it can call
	functions = List<|Node|>,
	all_targets = false | List<|Target|>,
}]]
--[[#local type Scope = {
	names = Map<|string, Name|>,
	parent = Scope | false,
	function_node = Node,
}]]
--[[#local type Found = {
	locals = Map<|Node, List<|AssignedKind|>|>,
	functions = Map<|Node, FunctionInfo|>,
}]]
--[[#type outside_assignments.Found = Found]]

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

			if token.sub_type == "true" then return "true" end

			if token.sub_type == "false" then return "false" end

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

	local function declare(
		scope--[[#: ref Scope]],
		name--[[#: string]],
		declaration--[[#: Node | false]],
		value--[[#: Node | false | nil]]
	)
		scope.names[name] = {
			declaration = declaration,
			function_node = scope.function_node,
			value = value or false,
		}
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

	local function get_info(found--[[#: ref Found]], function_node--[[#: Node]])--[[#: FunctionInfo]]
		local info = found.functions[function_node]

		if not info then
			info = {targets = {}, functions = {}, all_targets = false}
			found.functions[function_node] = info
		end

		return info
	end

	-- the kind of the value at i, the values that a call gives after its first one are not told by the code
	local function kind_at(right--[[#: List<|Node|>]], i--[[#: number]])--[[#: AssignedKind]]
		local value = right[i]
		local last = right[#right]

		if not value and last and last.Type ~= "expression_postfix_call" then
			return "nil"
		end

		return assigned_kind(value)
	end

	-- a write to what node is, a name or a field of one that is declared outside of the function
	local function add_target(
		node--[[#: Node]],
		entry--[[#: false | "list" | "any"]],
		kind--[[#: AssignedKind]],
		scope--[[#: ref Scope]],
		found--[[#: ref Found]]
	)
		local path = {}--[[# as List<|string|>]]
		local current = node

		while current.Type ~= "expression_value" do
			if current.Type == "expression_binary_operator" and current.value:GetValueString() == "." then
				local right = assert(current.right)

				if right.Type ~= "expression_value" then return end

				table_insert(path, 1, right.value:GetValueString())
				current = assert(current.left)
			elseif current.Type == "expression_postfix_expression_index" and current == node and not entry then
				local key = assigned_kind(current.expression)
				entry = (key == "number" or key == "computed") and "list" or "any"
				current = current.left
			else
				return
			end
		end

		local name = find(scope, current.value:GetValueString())

		if not name or name.function_node == scope.function_node then return end

		table_insert(
			get_info(found, scope.function_node).targets,
			{
				name = current.value:GetValueString(),
				declaration = name.declaration,
				declared_in = name.function_node,
				path = path,
				entry = entry,
				kind = kind,
			}
		)
	end

	-- table.insert, or a local that is it
	local function is_table_insert(node--[[#: Node]], scope--[[#: Scope]])--[[#: boolean]]
		if node.Type == "expression_value" then
			local name = find(scope, node.value:GetValueString())
			local value = name and name.value

			if not value then return false end

			node = value
		end

		if node.Type ~= "expression_binary_operator" then return false end

		local left, right = assert(node.left), assert(node.right)

		if left.Type == "expression_binary_operator" then left = assert(left.right) end

		return right.Type == "expression_value" and
			right.value:GetValueString() == "insert" and
			left.Type == "expression_value" and
			left.value:GetValueString() == "table"
	end

	local walk

	local function walk_list(list--[[#: List<|Node|>]], scope--[[#: ref Scope]], found--[[#: ref Found]])
		for _, node in ipairs(list) do
			walk(node, scope, found)
		end
	end

	walk = function(node--[[#: Node]], scope--[[#: ref Scope]], found--[[#: ref Found]])--[[#: nil]]
		local kind = node.Type

		if node.environment == "typesystem" or typesystem_functions[kind] then return end

		if kind == "statement_local_assignment" then
			if node.right then walk_list(node.right, scope, found) end

			for i, left in ipairs(node.left) do
				declare(scope, left.value:GetValueString(), left, node.right and node.right[i])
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
				local value_kind = node.is_compound_assignment and "computed" or kind_at(right, i)
				add_target(left, false, value_kind, scope, found)

				if left.Type == "expression_value" then
					local name = find(scope, left.value:GetValueString())

					if name and name.declaration and name.function_node ~= scope.function_node then
						local kinds = found.locals[name.declaration] or {}
						found.locals[name.declaration] = kinds
						table_insert(kinds, value_kind)
					end
				else
					walk(left, scope, found)
				end
			end
		elseif kind == "expression_value" then
			local name = find(scope, node.value:GetValueString())

			local value = name and name.value

			if
				value and
				(
					value.Type == "expression_function" or
					value.Type == "expression_short_function" or
					value.Type == "statement_local_function"
				)
			then
				table_insert(get_info(found, scope.function_node).functions, value)
			end
		elseif kind == "statement_if" then
			walk_list(node.expressions, scope, found)

			for _, block in ipairs(node.statements) do
				walk_list(block, new_scope(scope, scope.function_node), found)
			end
		elseif kind == "statement_generic_for" or kind == "statement_numeric_for" then
			walk_list(node.expressions, scope, found)
			local inner = new_scope(scope, scope.function_node)

			for _, identifier in ipairs(node.identifiers) do
				declare(inner, identifier.value:GetValueString(), false)
			end

			walk_list(node.statements, inner, found)
		elseif
			kind == "expression_function" or
			kind == "expression_short_function" or
			kind == "statement_function" or
			kind == "statement_local_function"
		then
			if kind == "statement_local_function" then
				declare(scope, node:GetToken("identifier"):GetValueString(), false, node)
			end

			table_insert(get_info(found, scope.function_node).functions, node)
			local inner = new_scope(scope, node)

			if node.self_call then declare(inner, "self", false) end

			for _, identifier in ipairs(node.identifiers) do
				declare(inner, identifier.value:GetValueString(), false)
			end

			walk_list(node.statements, inner, found)
		elseif
			kind == "statement_do" or
			kind == "statement_while" or
			kind == "statement_repeat" or
			kind == "statement_root"
		then
			local inner = new_scope(scope, scope.function_node)

			if kind == "statement_while" then walk(node.expression, scope, found) end

			walk_list(node.statements, inner, found)

			-- the condition of a repeat sees the locals of its body
			if kind == "statement_repeat" then walk(node.expression, inner, found) end
		else
			if kind == "expression_postfix_call" and node.expressions[1] and is_table_insert(node.left, scope) then
				add_target(node.expressions[1], "list", assigned_kind(node.expressions[#node.expressions]), scope, found)
			end

			for _, field in ipairs(expression_fields) do
				-- which kinds of nodes have it is not told apart
				local child = (node--[[# as any]])[field]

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

	-- adds what is assigned to the locals of the file to found, by the node that declares them, and what is assigned by
	-- each function
	function outside_assignments.Find(root--[[#: RootNode]], found--[[#: ref Found]])
		walk_list(root:GetNodes(), new_scope(false, root), found)
	end
end

do
	local function collect(
		found--[[#: Found]],
		function_node--[[#: Node]],
		out--[[#: ref List<|Target|>]],
		done--[[#: ref Map<|Node, true|>]]
	)
		if done[function_node] then return end

		done[function_node] = true
		local info = found.functions[function_node]

		if not info then return end

		for _, target in ipairs(info.targets) do
			table_insert(out, target)
		end

		for _, node in ipairs(info.functions) do
			collect(found, node, out, done)
		end
	end

	local empty = {}--[[# as List<|Target|>]]

	-- what can be written to outside of the function when it is called, by it or by the functions it can call
	function outside_assignments.GetTargets(found--[[#: Found]], function_node--[[#: Node]])--[[#: List<|Target|>]]
		local info = found.functions[function_node]

		if not info then return empty end

		if info.all_targets then return info.all_targets end

		local all = {}--[[# as List<|Target|>]]
		local done = {}--[[# as Map<|Node, true|>]]
		collect(found, function_node, all, done)
		local out = {}--[[# as List<|Target|>]]

		for _, target in ipairs(all) do
			-- a variable of one of the functions is made when it is called
			if not done[target.declared_in] then table_insert(out, target) end
		end

		info.all_targets = out
		return out
	end
end

-- adds what an assigned value is to what is known of the variable, false when it could be anything
function outside_assignments.AddKind(union--[[#: ref TUnion]], kind--[[#: AssignedKind]])--[[#: boolean]]
	if kind == "boolean" then
		union:AddType(Boolean())
	elseif kind == "true" then
		union:AddType(True())
	elseif kind == "false" then
		union:AddType(False())
	elseif kind == "nil" then
		union:AddType(Nil())
	elseif kind == "number" then
		union:AddType(Number())
	elseif kind == "string" then
		union:AddType(String())
	elseif kind == "unknown" or not union:HasType("number") then
		return false
	end

	return true
end

-- a value that is more than nil or a boolean is taken to say what the others are
function outside_assignments.SaysMore(union--[[#: TUnion]])--[[#: boolean]]
	for _, member in ipairs(union:GetData()) do
		if member.Type ~= "symbol" then return true end
	end

	return false
end

-- a variable that other functions assign to
--[[#local type OutsideAssigned = {
	upvalue = TUpvalue,
	kinds = List<|AssignedKind|>,
	-- all that it was given so far, wide
	known = TUnion,
	-- the write_count of the variable when it was last widened
	write_count = number,
}]]
--[[#type outside_assignments.OutsideAssigned = OutsideAssigned]]
function outside_assignments.New(upvalue--[[#: TUpvalue]], kinds--[[#: List<|AssignedKind|>]])--[[#: OutsideAssigned]]
	return {
		upvalue = upvalue,
		kinds = kinds,
		known = Union(),
		write_count = 0,
	}
end

-- what the variable can be when any of the functions that assign to it can have run
function outside_assignments.GetType(info--[[#: ref OutsideAssigned]])--[[#: TypeObject]]
	local union = info.known

	for _, mutation in ipairs(assert(info.upvalue.mutator:Get())) do
		if not mutation.from_tracking and not info.upvalue:IsPlaceholder(mutation.value) then
			union:AddType(mutation.value:Widen())
		end
	end

	local unknown = false

	for _, kind in ipairs(info.kinds) do
		if not outside_assignments.AddKind(union, kind) then unknown = true end
	end

	if unknown and not outside_assignments.SaysMore(union) then return Any() end

	return union:Copy():Simplify()
end

function outside_assignments.Widen(info--[[#: ref OutsideAssigned]], val--[[#: TypeObject]])
	local upvalue = info.upvalue
	upvalue:Mutate(val, upvalue:GetScope())
	upvalue:InvalidateKeyUsers(val, upvalue:GetScope())
	info.write_count = upvalue.write_count
	upvalue:SetLastAsPlaceholder()
end

return outside_assignments
