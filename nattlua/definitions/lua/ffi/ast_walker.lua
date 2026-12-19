local ipairs = _G.ipairs
local table = _G.table
local assert = _G.assert
-- this sort of unpacks and normalizes the C declaration AST to make it easier to work with
local walk_cdecl
local map = {
	expression_struct = "struct",
	expression_union = "union",
	expression_enum = "enum",
	expression_dollar_sign = "dollar_sign",
	expression_c_declaration = "c_declaration",
	expression_typedef = "typedef",
}

local function handle_struct(state, node)
	local struct = {type = map[node.Type]}

	if node:GetToken("identifier") then
		struct.identifier = node:GetToken("identifier"):GetValueString()
	end

	local old = state.cdecl

	if node.fields then
		struct.fields = {}

		for _, field in ipairs(node.fields) do
			local _, t = walk_cdecl(state, field)
			t.of.identifier = field:GetToken("potential_identifier") and
				field:GetToken("potential_identifier"):GetValueString() or
				nil
			table.insert(struct.fields, t.of)

			-- `int a, b;` and `char *p, *q;`: the other declarators have the type of the first one
			if field.multi_values then
				local base = t.of

				while base.of do
					base = base.of
				end

				for _, other in ipairs(field.multi_values) do
					local _, o = walk_cdecl(state, other)
					-- a declarator like `*q` or `d[2]` has no type of its own, a plain `b` only a name
					local new_base = {type = "type", modifiers = base.modifiers}
					local parent, leaf = nil, o.of

					while leaf.of do
						parent, leaf = leaf, leaf.of
					end

					if leaf.type == "type" then
						if parent then parent.of = new_base else o.of = new_base end
					else
						leaf.of = new_base
					end

					o.of.identifier = other:GetToken("potential_identifier") and
						other:GetToken("potential_identifier"):GetValueString() or
						nil
					table.insert(struct.fields, o.of)
				end
			end
		end
	end

	state.cdecl = old
	return struct
end

local function handle_enum(state, node)
	local struct = {
		type = "enum",
		fields = {},
		identifier = node:GetToken("identifier") and node:GetToken("identifier"):GetValueString(),
	}

	if node.fields then
		for _, field in ipairs(node.fields) do
			table.insert(
				struct.fields,
				{
					type = "enum_field",
					identifier = field:GetToken("identifier"):GetValueString(),
					expression = field.expression,
				}
			)
		end
	end

	return struct
end

local function handle_modifiers(state, node)
	local modifiers = {}
	local dollar_sign

	for k, v in ipairs(node.modifiers) do
		if v.Type == "expression_struct" or v.Type == "expression_union" then
			table.insert(modifiers, handle_struct(state, v))
		elseif v.Type == "expression_enum" then
			table.insert(modifiers, handle_enum(state, v))
		elseif v.Type == "expression_dollar_sign" then
			table.insert(modifiers, "$")
			dollar_sign = v
		elseif v.is_token then
			table.insert(modifiers, v:GetValueString())
		else
			table.insert(modifiers, v.value)
		end
	end

	if modifiers[1] then
		state.cdecl.of = {
			type = "type",
			modifiers = modifiers,
			dollar_sign = dollar_sign,
		}
		state.cdecl = assert(state.cdecl.of)
	end
end

local function handle_array_expression(state, node)
	for k, v in ipairs(node.array_expression) do
		state.cdecl.of = {
			type = "array",
			size = v.expression:Render(),
			dollar_sign = v.expression.Type == "expression_dollar_sign" and v.expression or nil,
		}
		state.cdecl = state.cdecl.of
	end
end

local function handle_function(state, node)
	local args = {}
	local old = state.cdecl

	for i, v in ipairs(node.arguments) do
		local _, cdecl = walk_cdecl(state, v, nil)
		table.insert(args, cdecl.of)
	end

	state.cdecl = old
	state.cdecl.of = {
		type = "function",
		args = args,
		rets = {type = "root"},
	}
	state.cdecl = assert(state.cdecl.of.rets)
end

local function handle_pointers(state, node)
	for k, v in ipairs(node.pointers) do
		local modifiers = {}

		for i = #v, 1, -1 do
			local v = v[i]

			if v.is_token then
				if v.sub_type ~= "*" then table.insert(modifiers, v:GetValueString()) end
			else
				table.insert(modifiers, v.value)
			end
		end

		state.cdecl.of = {
			type = "pointer",
			modifiers = modifiers,
		}
		state.cdecl = assert(state.cdecl.of)
	end
end

function walk_cdecl(state, node)
	local real_node = node

	while node.expression do -- find the inner most expression
		node = node.expression
	end

	state.cdecl = {type = "root", of = nil}
	local cdecl = state.cdecl

	while true do
		if node.array_expression then handle_array_expression(state, node) end

		if node.pointers then handle_pointers(state, node) end

		if node.arguments then handle_function(state, node) end

		if node.modifiers then handle_modifiers(state, node) end

		if node:GetToken("...") and node:IsExpression() then
			state.cdecl.of = {
				type = "va_list",
			}
			state.cdecl = assert(state.cdecl.of)
		end

		if node == real_node or node.parent.Type ~= "expression_c_declaration" then break end

		node = node.parent
	end

	return node, cdecl, real_node
end

local function find_ident(node, real_node)
	if
		node.modifiers and
		node.modifiers[#node.modifiers] and
		type(node.modifiers[#node.modifiers]) == "string"
	then
		return node.modifiers[#node.modifiers]
	end

	if real_node:GetToken("potential_identifier") then
		return real_node:GetToken("potential_identifier"):GetValueString()
	end
end

local function walk_cdeclarations(node, callback, ...)
	local state = {}
	local args = {...}

	for _, node in ipairs(node.statements) do
		if node.Type == "expression_c_declaration" then
			local node, cdecl, real_node = walk_cdecl(state, node)
			local ident = find_ident(cdecl.of, real_node)
			callback(cdecl.of, ident, false, real_node, unpack(args))
		elseif node.Type == "expression_typedef" then
			for _, node in ipairs(node.decls) do
				local node, cdecl, real_node = walk_cdecl(state, node)
				local ident = find_ident(cdecl.of, real_node)
				callback(cdecl.of, ident, true, real_node, unpack(args))
			end
		end
	end
end

return walk_cdeclarations
