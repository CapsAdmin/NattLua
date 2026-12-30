--[[#local type { Node, Nodes, TealType, TealNominalType, TealTypeArg, TealRecordField, TealDeclEntry, TealEntry, TealFrame, RootNode, TealFunctionType } = import("~/nattlua/parser/node.lua")]]

--[[#local type { Parser } = import("~/nattlua/analyzer/forward.lua")]]

-- a Teal type declaration, a record and what is nested in it
--[[#local type Decl = Nodes["statement_teal_type"] ]]
--[[#local type TealItem = TealRecordField | Decl]]
--[[#local type DeclEntry = TealDeclEntry]]
--[[#local type Entry = TealEntry]]
--[[#local type Frame = TealFrame]]
--[[#local type Module = {names = Map<|string, Entry|>, export = string | nil}]]
-- where the names in a declaration are looked up: the records it is in, innermost last, and its module
--[[#local type Scope = {module = Module | nil, parents = List<|Decl|>, alias = Decl | nil}]]
--[[#local type Translator = {
	index = {modules = Map<|string, Module|>},
	frames = List<|Frame|>,
	parser = false | Parser,
	self_path = string | false | nil,
	self_entry = Entry | false | nil,
	keep_generic = boolean | nil,
	resolve_depth = number | nil,
}]]

-- turns the Teal nodes of nattlua/parser/teal.lua into NattLua: declarations become type declarations, x is T
-- becomes the check Teal generates for it, and macroexp calls are replaced by what they expand to. What it makes
-- is written as NattLua code and parsed, so that it is what NattLua would parse from it.
local ipairs = _G.ipairs
local pairs = _G.pairs
local setmetatable = _G.setmetatable
local type = _G.type
local tostring = _G.tostring
local table_insert = _G.table.insert
local table_remove = _G.table.remove
local table_concat = _G.table.concat
local getmetatable = _G.getmetatable
local VirtualToken = require("nattlua.lexer.token").NewVirtualToken
local Node = require("nattlua.parser.node")
local translate = {}
-- fields of a node that are not its children
local not_children = {
	parent = true,
	tokens = true,
	standalone_letter = true,
	teal = true,
}
local lua_keywords = {
	["and"] = true,
	["break"] = true,
	["do"] = true,
	["else"] = true,
	["elseif"] = true,
	["end"] = true,
	["false"] = true,
	["for"] = true,
	["function"] = true,
	["goto"] = true,
	["if"] = true,
	["in"] = true,
	["local"] = true,
	["nil"] = true,
	["not"] = true,
	["or"] = true,
	["repeat"] = true,
	["return"] = true,
	["then"] = true,
	["true"] = true,
	["until"] = true,
	["while"] = true,
}
local primitive_type_names = {
	string = "string",
	number = "number",
	boolean = "boolean",
	thread = "thread",
	userdata = "userdata",
}

-- the types the standard library of Teal declares, as the types of the definitions of NattLua, a function is given
-- the type arguments
local stdlib_type_names = {
	["FILE"] = "File",
	["FILE.SeekWhence"] = "\"set\" | \"cur\" | \"end\"",
	["FILE.SetVBufMode"] = "\"no\" | \"full\" | \"line\"",
	["coroutine.Function"] = "AnyFunction",
	["debug.AnyFunction"] = "AnyFunction",
	["debug.GetInfoTable"] = "DebugGetInfo",
	["debug.HookEvent"] = "DebugHookEvent",
	["debug.HookFunction"] = "DebugHookCallback",
	["io.FileType"] = "\"file\" | \"closed file\"",
	["io.OpenMode"] = "string",
	["math.Numeric"] = "number",
	["os.DateMode"] = "\"!*t\" | \"*t\"",
	["os.DateTable"] = "OsDateTable",
	["table.SortFunction"] = function(args--[[#: List<|string|>]])--[[#: string]]
		local of = assert(args[1], "table.SortFunction has a type argument")
		return "function=(" .. of .. ", " .. of .. ")>(boolean)"
	end,
	["table.PackTable"] = function(args--[[#: List<|string|>]])--[[#: string]]
		return "{[number] = " .. assert(args[1], "table.PackTable has a type argument") .. " | nil, n = number}"
	end,
}

local function is_node(v--[[#: any]])--[[#: v is Node]]
	return type(v) == "table" and getmetatable(v) == Node
end

local function field_key(name--[[#: string]])--[[#: string]]
	if name:match("^[%a_][%w_]*$") and not lua_keywords[name] then return name end

	return "[" .. string.format("%q", name) .. "]"
end

local function field_path(path--[[#: string]], name--[[#: string]])--[[#: string]]
	local key = field_key(name)

	if key:sub(1, 1) == "[" then return path .. key end

	return path .. "." .. key
end

-- the nodes that a node is made of
local function get_children(node--[[#: Node]], with_statements--[[#: boolean]])--[[#: List<|Node|>]]
	local out = {}

	local function add(v--[[#: any]])
		if is_node(v) then
			table_insert(out, v)
		elseif type(v) == "table" then
			-- a list of nodes, or the lists of statements of an if
			for _, child in ipairs(v) do
				add(child)
			end
		end
	end

	for k, v in pairs(node) do
		if not not_children[k] and (with_statements or k ~= "statements") then add(v) end
	end

	return out
end

-- the node becomes the other node, so that what refers to it refers to what it is now. It becomes another kind of
-- node in place, which the type of a node cannot follow, so it is any
local function replace_node(old--[[#: any]], new--[[#: Node]])
	local parent = old.parent
	-- what it becomes was parsed from other code, which its positions are in
	local code = new:GetCode()
	-- the comma after it in a list of nodes and the parentheses around it are its tokens
	local comma = old:GetToken(",")
	local lparen = old:GetToken("wrap(")
	local rparen = old:GetToken("wrap)")

	for k in pairs(old) do
		old[k] = nil
	end

	for k, v in pairs(new) do
		old[k] = v
	end

	old.parent = parent
	old:SetCode(code)

	if comma then old:SetToken(",", comma) end

	if lparen and rparen then
		local lparens = old:GetToken("wrap(") or {}
		local rparens = old:GetToken("wrap)") or {}

		for i, tk in ipairs(lparen) do
			table_insert(lparens, i, tk)
		end

		for _, tk in ipairs(rparen) do
			table_insert(rparens, tk)
		end

		old:SetToken("wrap(", lparens)
		old:SetToken("wrap)", rparens)
	end

	for _, child in ipairs(get_children(old, true)) do
		child.parent = old
	end
end

local function parse_statements(T--[[#: Translator]], code--[[#: string]])--[[#: List<|Node|>]]
	local root, err = assert(T.parser):ParseString(code)

	if not root then error("teal translation made code that does not parse: " .. tostring(err) .. "\n" .. code) end

	local out = {}

	for _, st in ipairs(root.statements) do
		if st.Type ~= "statement_end_of_file" then
			-- it is put in the tree of the teal code, its positions are in the code that is parsed here
			st:SetCode(root:GetCode())
			table_insert(out, st)
		end
	end

	return out
end

-- the expression that is assigned in the code of a local assignment
local function parse_assigned(T--[[#: Translator]], code--[[#: string]])--[[#: Node]]
	local st = assert(parse_statements(T, code)[1])
	assert(st.Type == "statement_local_assignment" and st.right)
	return assert(st.right[1])
end

local function parse_type(T--[[#: Translator]], code--[[#: string]])--[[#: Node]]
	return parse_assigned(T, "local type _ = " .. code)
end

local function parse_expression(T--[[#: Translator]], code--[[#: string]])--[[#: Node]]
	return parse_assigned(T, "local _ = " .. code)
end

-- the name that a node is, the b of a.b too
local function get_name(node--[[#: Node]])--[[#: string]]
	assert(node.Type == "expression_value", "the node is not a name")
	return node.value:GetValueString()
end

-- the Teal type a node was parsed as, a node that is translated or that is NattLua has none
local function get_teal(node--[[#: false | nil | Node]])--[[#: TealType | nil]]
	if node and node.Type == "expression_teal_type" then return node.teal end

	return nil
end

-- the Teal type a declaration is an alias of
local function aliased_type(decl--[[#: Decl]])--[[#: TealType]]
	return assert(decl.type, "the declaration is not an alias").teal
end

local function render(node--[[#: Node]])--[[#: string]]
	return node:Render({pretty_print = true, no_newlines = true, comment_type_annotations = false, type_annotations = true})
end

-- what is not a name or a call needs parentheses to be put where a name was
local function render_operand(node--[[#: Node]])--[[#: string]]
	local str = render(node)

	if
		node.Type == "expression_prefix_operator" or
		(
			node.Type == "expression_binary_operator" and
			node.value.sub_type ~= "." and
			node.value.sub_type ~= ":"
		)
		or
		node.Type == "expression_teal_is"
	then
		return "(" .. str .. ")"
	end

	return str
end

-- the names in an expression that are variables, not the b of a.b, which the arguments of a macroexp or the self of a
-- where clause are put in place of
local function find_names(node--[[#: Node]], names--[[#: Map<|string, string|>]], out--[[#: List<|Nodes["expression_value"]|>]])
	if node.Type == "expression_value" and node.value.type == "letter" and names[node.value:GetValueString()] then
		table_insert(out, node)
		return out
	end

	if node.Type == "expression_binary_operator" and (node.value.sub_type == "." or node.value.sub_type == ":") then
		find_names(node.left, names, out)
		return out
	end

	for _, child in ipairs(get_children(node, true)) do
		find_names(child, names, out)
	end

	return out
end

-- the code of an expression with some of its names being other code
local function render_substituted(node--[[#: Node]], substitutions--[[#: Map<|string, string|>]])--[[#: string]]
	local saved = {}

	for _, name_node in ipairs(find_names(node, substitutions, {})) do
		table_insert(saved, {node = name_node, value = name_node.value})
		name_node.value = VirtualToken("letter", assert(substitutions[get_name(name_node)]), 0, 0)
	end

	local str = render(node)

	for _, entry in ipairs(saved) do
		entry.node.value = entry.value
	end

	return str
end

do -- scopes
	local function push(T--[[#: Translator]], path--[[#: string | nil]])--[[#: Frame]]
		local frame = {names = {}, macros = {}, hoists = {}, path = path}
		table_insert(T.frames, frame)
		return frame
	end

	local function pop(T--[[#: Translator]])
		table_remove(T.frames)
	end

	local function lookup(T--[[#: Translator]], name--[[#: string]])--[[#: Entry | nil]]
		for i = #T.frames, 1, -1 do
			local entry = T.frames[i].names[name]

			if entry then return entry end
		end
	end

	local function lookup_macro(T--[[#: Translator]], name--[[#: string]])
		for i = #T.frames, 1, -1 do
			local macro = T.frames[i].macros[name]

			if macro then return macro end
		end
	end

	translate.push = push
	translate.pop = pop
	translate.lookup = lookup
	translate.lookup_macro = lookup_macro
end

local push, pop, lookup, lookup_macro = translate.push, translate.pop, translate.lookup, translate.lookup_macro

-- the name a type is known as where it is used, Error in a record errors is errors.Error
local function resolve_name(T--[[#: Translator]], name--[[#: string]])--[[#: string]]
	local entry = lookup(T, name)

	if not entry then return name end

	if entry.decl and not entry.done then
		entry.hoist = true
		table_insert(entry.frame.hoists, entry)
	end

	return entry.path
end

-- the record that is being declared, which self in it is. It is not done yet, so it is declared before it is what it is
local function self_reference(T--[[#: Translator]], path--[[#: string]])--[[#: string]]
	local entry = T.self_entry

	if entry and entry.decl and not entry.done and not entry.hoist then
		entry.hoist = true
		table_insert(entry.frame.hoists, entry)
	end

	return path
end

local type_text--[[#: function=(Translator, TealType)>(string)]]

-- the types declared in a record are fields of it only when the record is a table that is used, like a module. In a
-- record of values, like a node, they would be fields every value is checked for, so R.T is declared as R__T beside it
local function keeps_nested_types(entry--[[#: false | nil | DeclEntry]], decl--[[#: Decl]], nested--[[#: boolean]])--[[#: boolean]]
	if nested then return false end

	return decl.scope == "global" or (entry and entry.frame.used and entry.frame.used[decl.name] or false)
end

local function type_list_text(T--[[#: Translator]], list--[[#: List<|TealType|>]], vararg--[[#: boolean | nil]])--[[#: string]]
	local out = {}

	for i, t in ipairs(list) do
		local str = type_text(T, t)

		if vararg and i == #list then
			if t.kind == "union" then str = "(" .. str .. ")" end

			str = "..." .. str
		end

		out[i] = str
	end

	return table_concat(out, ", ")
end

local function typeargs_text(T--[[#: Translator]], typeargs--[[#: List<|TealTypeArg|>]])--[[#: string]]
	local out = {}

	for i, arg in ipairs(typeargs) do
		out[i] = arg.name .. ": " .. (arg.constraint and type_text(T, arg.constraint) or "any")
	end

	return table_concat(out, ", ")
end

local function push_typeargs(T--[[#: Translator]], typeargs--[[#: List<|TealTypeArg|>]])
	local frame = push(T)

	for _, arg in ipairs(typeargs) do
		frame.names[arg.name] = {path = arg.name, done = true}
	end
end

local function function_type_text(T--[[#: Translator]], t--[[#: TealFunctionType]])--[[#: string]]
	if t.any then return "Function" end

	if t.typeargs then push_typeargs(T, t.typeargs) end

	local args = {}

	for i, arg in ipairs(t.arguments) do
		local str = type_text(T, arg.type)

		if arg.optional then str = str .. " | nil" end

		if arg.vararg then
			if arg.type.kind == "union" then str = "(" .. str .. ")" end

			str = "..." .. str
		end

		if arg.vararg then
			if t.typeargs then str = "...: " .. str end
		elseif arg.name then
			str = arg.name .. ": " .. str
		elseif t.typeargs then
			-- the arguments of a generic function type have names
			str = "_" .. i .. ": " .. str
		end

		args[i] = str
	end

	local returns_list = {}

	for i, ret in ipairs(t.returns) do
		returns_list[i] = (t.returns_vararg and i == #t.returns) and ret or {kind = "nilable", type = ret}
	end

	local returns = type_list_text(T, returns_list, t.returns_vararg)
	local str

	if t.typeargs then
		str = "function<|" .. typeargs_text(T, t.typeargs) .. "|>(" .. table_concat(args, ", ") .. ")"

		if returns ~= "" then str = str .. ": " .. returns end

		str = str .. " end"
		pop(T)
	else
		str = "function=(" .. table_concat(args, ", ") .. ")>(" .. returns .. ")"
	end

	return str
end

type_text = function(T--[[#: Translator]], t--[[#: TealType]])--[[#: string]]
	if t.kind == "nominal" then
		local names = t.names
		local first = assert(names[1])

		if first == "self" and #names == 1 and T.self_path then
			return self_reference(T, T.self_path)
		end

		-- the builtin metatable<T> of Teal, unless the code has a type of that name
		if first == "metatable" and #names == 1 and t.args and not lookup(T, first) then
			local of = type_text(T, assert(t.args[1]))
			return "{__index = any, __newindex = any, __call = any, __mode = string | nil, __name = string | nil, __tostring = function=(" .. of .. ")>(string) | nil, __gc = function=(" .. of .. ")>() | nil, __close = function=(" .. of .. ")>() | nil, __len = function=(" .. of .. ")>(any) | nil, __eq = function=(any, any)>(boolean) | nil, __lt = function=(any, any)>(boolean) | nil, __le = function=(any, any)>(boolean) | nil, __concat = any, __unm = any, __add = any, __sub = any, __mul = any, __div = any, __idiv = any, __mod = any, __pow = any, __band = any, __bor = any, __bxor = any, __shl = any, __shr = any, __bnot = any}"
		end

		if not lookup(T, first) then
			local stdlib = stdlib_type_names[table.concat(names, ".")]

			if type(stdlib) == "string" then return stdlib end

			if stdlib then
				local args = {}

				for i, arg in ipairs(t.args or {}) do
					args[i] = type_text(T, arg)
				end

				return stdlib(args)
			end
		end

		local str = resolve_name(T, first)

		for i = 2, #names do
			local prefix = {first}

			for j = 2, i - 1 do
				prefix[j] = names[j]
			end

			local decl, scope = translate.resolve_decl(T, {kind = "nominal", names = prefix})
			local joiner = "."

			if type(decl) == "table" and decl.items then
				for _, item in ipairs(decl.items) do
					if is_node(item) and item.name == names[i] then
						local entry = i == 2 and lookup(T, first)
						-- a record of another module is the table of that module
						local own = entry and entry.decl == decl
						-- a declaration is found with its scope
						local nested = assert(scope).parents[1] ~= nil

						if (nested or own) and not keeps_nested_types(own and entry or nil, decl, nested) then
							joiner = "__"
						end

						break
					end
				end
			end

			str = str .. joiner .. assert(names[i])
		end

		if t.args then
			str = str .. "<|" .. type_list_text(T, t.args) .. "|>"
		elseif not T.keep_generic then
			-- a generic type that is not given its type arguments is of any
			local decl = translate.resolve_decl(T, t)

			if type(decl) == "table" and decl.typeargs then
				local any = {}

				for i in ipairs(decl.typeargs) do
					any[i] = "any"
				end

				str = str .. "<|" .. table_concat(any, ", ") .. "|>"
			end
		end

		return str
	elseif t.kind == "array" then
		return "{[number] = " .. type_text(T, {kind = "nilable", type = t.element}) .. "}"
	elseif t.kind == "map" then
		return "{[" .. type_text(T, t.key) .. "] = " .. type_text(T, {kind = "nilable", type = t.value}) .. "}"
	elseif t.kind == "table" then
		return "{[any] = any}"
	elseif t.kind == "tuple" then
		return "{" .. type_list_text(T, t.types) .. "}"
	elseif t.kind == "nil" then
		return "nil"
	elseif t.kind == "union" then
		local out = {}

		for i, member in ipairs(t.types) do
			out[i] = type_text(T, member)
		end

		return table_concat(out, " | ")
	elseif t.kind == "optional" then
		return type_text(T, t.type) .. " | nil"
	-- where Teal code gets nil without saying so: a field that was not set, an item that is not there and a value a
	-- function did not return
	elseif t.kind == "nilable" then
		local str = type_text(T, t.type)

		if str == "any" or str == "nil" or str:sub(-6) == " | nil" then return str end

		return str .. " | nil"
	elseif t.kind == "vararg" then
		local str = type_text(T, t.type)

		if t.type.kind == "union" then str = "(" .. str .. ")" end

		return "..." .. str
	elseif t.kind == "type_list" then
		return "(" .. type_list_text(T, t.types) .. ")"
	elseif t.kind == "function" then
		return function_type_text(T, t)
	end

	error("unknown teal type " .. tostring(t.kind))
end

local require_call_module

-- the module and the names after it of require("a.b").C.D
local function require_chain(node--[[#: Node]])--[[#: string | nil, List<|string|>]]
	local names = {}

	while node.Type == "expression_binary_operator" and node.value.sub_type == "." do
		table_insert(names, 1, get_name(node.right))
		node = node.left
	end

	return require_call_module(node), names
end

do -- what a name refers to, for x is T
	local function nested_item(decl--[[#: Decl]], name--[[#: string]])--[[#: Decl | nil]]
		for _, item in ipairs(decl.items) do
			if is_node(item) and item.name == name then return item end
		end
	end

	local resolve_decl--[[#: function=(Translator, TealType, Scope | nil)>(string | Decl | nil, Scope | nil)]]

	local function module_export(T--[[#: Translator]], module_name--[[#: string]])--[[#: Entry | nil, Module | nil]]
		local module = T.index.modules[module_name]

		if not module then return end

		return module.export and module.names[module.export], module
	end

	-- follows a.b.c from a declaration, a module or a name in a module. The scope it returns is where the names in the
	-- declaration are looked up: the records it is in, innermost last, and its module
	local function follow(
		T--[[#: Translator]],
		entry--[[#: {decl = Decl | false | nil, module = string | nil}]],
		names--[[#: List<|string|>]],
		i--[[#: number]],
		scope--[[#: Scope | nil]]
	)--[[#: string | Decl | nil, Scope | nil]]
		local obj--[[#: Decl | nil]]
		local parents = {}--[[# as List<|Decl|>]]
		local module = scope and scope.module

		if scope then
			for _, parent in ipairs(scope.parents) do
				table_insert(parents, parent)
			end
		end

		local decl = entry.decl

		if decl and decl.kind == "require" and decl.expression then
			local module_name, more = require_chain(decl.expression)

			if not module_name then return end

			local export, mod = module_export(T, module_name)

			if not export then return end

			module = mod
			parents = {}
			obj = export.decl or nil

			for _, name in ipairs(more) do
				if not obj then return end

				table_insert(parents, obj)
				obj = nested_item(obj, name)
			end
		elseif decl then
			obj = decl
		elseif entry.module then
			local export, mod = module_export(T, entry.module)

			if not export then return end

			module = mod
			parents = {}
			obj = export.decl or nil
		end

		for j = i, #names do
			if not obj then return end

			table_insert(parents, obj)
			obj = nested_item(obj, assert(names[j]))
		end

		scope = {module = module, parents = parents}

		if obj and obj.kind == "alias" and aliased_type(obj).kind == "nominal" then
			-- in type X = X the X it is an alias of is not itself
			scope.alias = obj
			return resolve_decl(T, aliased_type(obj), scope)
		end

		return obj, scope
	end

	-- the declaration or the name of a built in type of a nominal type
	local resolve_nominal--[[#: function=(Translator, TealNominalType, Scope | nil)>(string | Decl | nil, Scope | nil)]]

	-- aliases can go around in a circle, like type A = B and type B = A, which is not a declaration
	resolve_decl = function(T--[[#: Translator]], t--[[#: TealType]], scope--[[#: Scope | nil]])--[[#: string | Decl | nil, Scope | nil]]
		if t.kind ~= "nominal" then return t.kind end

		local depth = T.resolve_depth or 0

		if depth > 16 then return nil end

		T.resolve_depth = depth + 1
		local decl, decl_scope = resolve_nominal(T, t, scope)
		T.resolve_depth = depth
		return decl, decl_scope
	end

	resolve_nominal = function(T--[[#: Translator]], t--[[#: TealNominalType]], scope--[[#: Scope | nil]])--[[#: string | Decl | nil, Scope | nil]]
		local names = t.names
		local first = assert(names[1])
		local entry

		if scope then
			for i = #scope.parents, 1, -1 do
				local item = nested_item(scope.parents[i], first)

				if item and item ~= scope.alias then
					local parents = {}

					for j = 1, i do
						parents[j] = scope.parents[j]
					end

					return follow(T, {decl = item}, names, 2, {module = scope.module, parents = parents})
				end
			end

			if scope.module then
				entry = scope.module.names[first]
			else
				entry = lookup(T, first)
			end
		else
			entry = lookup(T, first)
		end

		if not entry then return first end

		return follow(T, entry, names, 2, scope)
	end

	local function is_check(T--[[#: Translator]], t--[[#: TealType]], x--[[#: string]], scope--[[#: Scope | nil]])--[[#: string]]
		if t.kind == "union" then
			local out = {}

			for i, member in ipairs(t.types) do
				out[i] = is_check(T, member, x, scope)
			end

			return table_concat(out, " or ")
		end

		if t.kind == "nil" then return x .. " == nil" end

		if t.kind == "function" then return "type(" .. x .. ") == \"function\"" end

		local decl, decl_scope = resolve_decl(T, t, scope)

		if type(decl) == "table" and decl.kind == "alias" then
			return is_check(T, aliased_type(decl), x, decl_scope)
		end

		if type(decl) == "string" then
			if primitive_type_names[decl] then
				return "type(" .. x .. ") == \"" .. primitive_type_names[decl] .. "\""
			end

			if decl == "integer" then return "math.type(" .. x .. ") == \"integer\"" end

			if decl == "function" then return "type(" .. x .. ") == \"function\"" end

			return "type(" .. x .. ") == \"table\""
		end

		if decl and decl.where then
			-- the check reads what the type has, which what it is checked of may not have. What it is is the guard
			return render_substituted(decl.where, {self = "(" .. x .. " as any)"})
		end

		if decl and decl.kind == "enum" then return "type(" .. x .. ") == \"string\"" end

		return "type(" .. x .. ") == \"table\""
	end

	translate.is_check = is_check
	translate.resolve_decl = resolve_decl
end

local walk--[[#: function=(Translator, Node)>()]]
local translate_block--[[#: function=(Translator, List<|Node|>)>()]]

local function convert_type_node(T--[[#: Translator]], node--[[#: Nodes["expression_teal_type"] ]])
	replace_node(node, parse_type(T, type_text(T, node.teal)))
end

do -- declarations
	local function record_has_nested(decl--[[#: Decl]])--[[#: boolean]]
		for _, item in ipairs(decl.items) do
			if is_node(item) then return true end
		end

		return false
	end

	-- the field of where self.kind == "x" is "x" | nil in the record, so a check of it tells which record it is
	local function where_field(decl--[[#: Decl]])--[[#: string | nil, string | nil]]
		local where = decl.where

		if
			not where or
			where.Type ~= "expression_binary_operator" or
			where.value.sub_type ~= "=="
		then
			return
		end

		local left, right = where.left, where.right

		if
			left.Type == "expression_binary_operator" and
			left.value.sub_type == "." and
			left.left.Type == "expression_value" and
			get_name(left.left) == "self" and
			right.Type == "expression_value" and
			right.value.type == "string"
		then
			return get_name(left.right), right.value:GetValueString() .. " | nil"
		end
	end

	local function folded_function_type(T--[[#: Translator]], fn--[[#: Nodes["statement_function"] ]], owner_path--[[#: string]], is_method--[[#: boolean]])--[[#: string]]
		local args = {}

		if is_method then
			table_insert(args, "self: " .. (owner_path == T.self_path and self_reference(T, owner_path) or owner_path))
		end

		if fn.identifiers_typesystem then
			local typeargs = {}

			for i, ident in ipairs(fn.identifiers_typesystem) do
				typeargs[i] = {name = get_name(ident), constraint = get_teal(ident.type_expression)}
			end

			push_typeargs(T, typeargs)
		end

		for _, ident in ipairs(fn.identifiers) do
			local name = ident.value:GetValueString()
			local teal = get_teal(ident.type_expression)
			local str = teal and type_text(T, teal) or "any"

			if name == "..." then
				table_insert(args, "...: " .. str)
			else
				table_insert(args, name .. ": " .. str)
			end
		end

		local returns

		if fn.return_types then
			local list = {}

			for i, ret in ipairs(fn.return_types) do
				list[i] = type_text(T, assert(get_teal(ret)))
			end

			returns = table_concat(list, ", ")
		else
			returns = "...any"
		end

		local str

		if fn.identifiers_typesystem then
			local typeargs = {}

			for i, ident in ipairs(fn.identifiers_typesystem) do
				local teal = get_teal(ident.type_expression)
				typeargs[i] = get_name(ident) .. ": " .. (teal and type_text(T, teal) or "any")
			end

			str = "function<|" .. table_concat(typeargs, ", ") .. "|>(" .. table_concat(args, ", ") .. "): " .. returns .. " end"
			pop(T)
		else
			str = "function=(" .. table_concat(args, ", ") .. ")>(" .. returns .. ")"
		end

		return str
	end

	local declaration_lines--[[#: function=(Translator, Decl, string, List<|string|>)>()]]

	-- the fields of a record as name = type
	local function record_fields(T--[[#: Translator]], decl--[[#: Decl]], path--[[#: string]])--[[#: List<|{string, string}|>, List<|{string, string}|>]]
		local fields = {}
		local metamethods = {}
		local declared = {}

		for _, item in ipairs(decl.items) do
			if not is_node(item) then
				local str = type_text(T, item.metamethod and item.type.teal or {kind = "nilable", type = item.type.teal})

				if item.metamethod then
					table_insert(metamethods, {item.name, str})
				else
					declared[item.name] = true
					table_insert(fields, {item.name, str})
				end
			end
		end

		for _, folded in ipairs(decl.folded) do
			if not declared[folded.name] then
				declared[folded.name] = true
				table_insert(fields, {folded.name, folded_function_type(T, folded.node, path, folded.is_method)})
			end
		end

		local key, value = where_field(decl)

		if key then
			local found = false

			for _, field in ipairs(fields) do
				if field[1] == key then
					field[2] = assert(value)
					found = true
				end
			end

			if not found then table_insert(fields, {key, assert(value)}) end
		end

		return fields, metamethods
	end

	local function base_type(T--[[#: Translator]], decl--[[#: Decl]])--[[#: List<|string|>]]
		local parts = {}

		for _, iface in ipairs(decl.interfaces) do
			table_insert(parts, type_text(T, iface))
		end

		return parts
	end

	local function table_text(fields--[[#: List<|{string, string}|>]], metamethods--[[#: List<|{string, string}|>]], array--[[#: string | nil]])--[[#: string]]
		local out = {}

		if array then table_insert(out, "[number] = " .. array) end

		for _, field in ipairs(fields) do
			table_insert(out, field_key(field[1]) .. " = " .. field[2])
		end

		if metamethods[1] then
			local meta = {}

			for _, field in ipairs(metamethods) do
				table_insert(meta, field_key(field[1]) .. " = " .. field[2])
			end

			table_insert(out, "@MetaTable = {" .. table_concat(meta, ", ") .. "}")
		end

		return "{" .. table_concat(out, ", ") .. "}"
	end

	local function array_text(T--[[#: Translator]], decl--[[#: Decl]])--[[#: string | nil]]
		local array = decl.array

		if not array then return end

		if array.kind == "array" then return type_text(T, {kind = "nilable", type = array.element}) end

		return nil
	end

	-- the runtime table of a record, with the tables of the records in it
	local function runtime_table(decl--[[#: Decl]])--[[#: string]]
		local out = {}

		for _, item in ipairs(decl.items) do
			if is_node(item) and item.kind == "record" then
				table_insert(out, field_key(item.name) .. " = " .. runtime_table(item))
			end
		end

		if not out[1] then return "{}" end

		return "{ " .. table_concat(out, ", ") .. " }"
	end

	local function is_used(entry--[[#: false | nil | DeclEntry]], decl--[[#: Decl]])--[[#: boolean]]
		return entry and entry.frame.used and entry.frame.used[decl.name] or false
	end

	local function header(entry--[[#: false | nil | DeclEntry]], decl--[[#: Decl]], path--[[#: string]])--[[#: string]]
		if decl.scope == "local" and not (entry and entry.hoist) then
			return "local type " .. path .. " = "
		end

		return "type " .. path .. " = "
	end

	-- the items of a record, with what the nested declarations in it extend (is X) before them, as X & {...} needs X
	local function extended_first(items--[[#: List<|TealItem|>]])--[[#: List<|TealItem|>]]
		local by_name = {}

		for _, item in ipairs(items) do
			if is_node(item) then by_name[item.name] = item end
		end

		local out = {}
		local placed = {}

		local function place(item--[[#: TealItem]])
			if placed[item] then return end

			placed[item] = true

			if is_node(item) then
				for _, t in ipairs(item.interfaces) do
					local dependency = t.kind == "nominal" and #t.names == 1 and by_name[t.names[1]]

					if dependency then place(dependency) end
				end
			end

			table_insert(out, item)
		end

		for _, item in ipairs(items) do
			place(item)
		end

		return out
	end

	local function record_lines(T--[[#: Translator]], decl--[[#: Decl]], path--[[#: string]], lines--[[#: List<|string|>]])
		local entry = decl.entry
		local previous_self = T.self_path
		local previous_self_entry = T.self_entry
		T.self_path = path
		T.self_entry = entry
		local frame = push(T, path)
		local joiner = keeps_nested_types(entry, decl, previous_self ~= false) and "." or "__"

		for _, item in ipairs(decl.items) do
			if is_node(item) then
				item.entry = {path = path .. joiner .. item.name, decl = item, done = false, frame = frame}
				frame.names[item.name] = item.entry

				-- R__T beside a local record R is local too
				if not item.entry.path:find(".", 1, true) and decl.scope == "local" then item.scope = "local" end
			end
		end

		if decl.typeargs then
			for _, arg in ipairs(decl.typeargs) do
				frame.names[arg.name] = {path = arg.name, done = true}
			end
		end

		local parts = base_type(T, decl)
		local typeargs = decl.typeargs

		if typeargs then
			-- a generic record is a type function, which can call itself with the same arguments
			if entry then entry.done = true end

			local fields, metamethods = record_fields(T, decl, path)
			table_insert(parts, table_text(fields, metamethods, array_text(T, decl)))
			table_insert(
				lines,
				header(entry, decl, path) .. "function<|" .. typeargs_text(T, typeargs) .. "|> return " .. table_concat(parts, " & ") .. " end"
			)
		elseif record_has_nested(decl) then
			-- the record is made first and then what is in it, the types in it can refer to each other through it
			table_insert(parts, table_text({}, {}, array_text(T, decl)))
			local first = #lines + 1
			table_insert(lines, "")

			if entry then entry.done = true end

			local metamethods = {}
			local declared = {}

			for _, item in ipairs(extended_first(decl.items)) do
				if is_node(item) then
					local item_entry = assert(item.entry)

					-- type Node = Node in a record is the Node outside of it
					if item.kind == "alias" then frame.names[item.name] = nil end

					-- Teal resolves type V = other.V where it is declared, so the types declared after it in the record
					-- are not seen yet, and other is what it is outside of the record
					local hidden = {}

					if item.kind == "alias" and aliased_type(item).kind == "nominal" then
						local after = false

						for _, other in ipairs(decl.items) do
							if other == item then
								after = true
							elseif after and is_node(other) and frame.names[other.name] == other.entry then
								frame.names[other.name] = nil
								table_insert(hidden, other)
							end
						end
					end

					declaration_lines(T, item, item_entry.path, lines)

					for _, other in ipairs(hidden) do
						frame.names[other.name] = assert(other.entry)
					end

					frame.names[item.name] = item_entry
					item_entry.done = true
				elseif item.metamethod then
					table_insert(metamethods, {item.name, type_text(T, item.type.teal)})
				else
					declared[item.name] = true
					table_insert(
						lines,
						"type " .. field_path(path, item.name) .. " = " .. type_text(T, {kind = "nilable", type = item.type.teal})
					)
				end
			end

			for _, folded in ipairs(decl.folded) do
				if not declared[folded.name] then
					declared[folded.name] = true
					table_insert(
						lines,
						"type " .. path .. "." .. folded.name .. " = " .. folded_function_type(T, folded.node, path, folded.is_method)
					)
				end
			end

			local key, value = where_field(decl)

			if key then table_insert(lines, "type " .. path .. "." .. key .. " = " .. assert(value)) end

			if metamethods[1] then
				table_insert(lines, "type " .. path .. ".@MetaTable = " .. table_text(metamethods, {}))
			end

			local hoisted = {}
			local is_hoisted = {}

			for _, hoist in ipairs(frame.hoists) do
				if not is_hoisted[hoist] then
					is_hoisted[hoist] = true
					table_insert(
						hoisted,
						(hoist.path:find(".", 1, true) and "type " or "local type ") .. hoist.path .. " = deferred"
					)
				end
			end

			lines[first] = header(entry, decl, path) .. table_concat(parts, " & ") .. (
					hoisted[1] and
					"\n" .. table_concat(hoisted, "\n") or
					""
				)
		else
			local fields, metamethods = record_fields(T, decl, path)
			table_insert(parts, table_text(fields, metamethods, array_text(T, decl)))
			table_insert(lines, header(entry, decl, path) .. table_concat(parts, " & "))
		end

		pop(T)
		T.self_path = previous_self
		T.self_entry = previous_self_entry

		if decl.kind == "record" and (decl.scope == "global" or (decl.scope == "local" and is_used(entry, decl))) then
			local runtime = runtime_table(decl)
			local cast = path

			if decl.typeargs then
				local any = {}

				for i in ipairs(decl.typeargs) do
					any[i] = "any"
				end

				cast = path .. "<|" .. table_concat(any, ", ") .. "|>"
			end

			if decl.scope == "local" then
				table_insert(lines, "local " .. decl.name .. " = " .. runtime .. " as " .. cast)
			else
				table_insert(lines, decl.name .. " = " .. runtime .. " as " .. cast)
			end
		end
	end

	declaration_lines = function(T--[[#: Translator]], decl--[[#: Decl]], path--[[#: string]], lines--[[#: List<|string|>]])
		local kind = decl.kind

		if kind == "record" or kind == "interface" then
			record_lines(T, decl, path, lines)
		elseif kind == "enum" then
			local values = {}

			for i, tk in ipairs(decl.values) do
				values[i] = tk:GetValueString()
			end

			table_insert(lines, header(decl.entry, decl, path) .. table_concat(values, " | "))
		elseif kind == "alias" then
			local typeargs = decl.typeargs

			if typeargs then
				push_typeargs(T, typeargs)
				local str = type_text(T, aliased_type(decl))
				pop(T)
				table_insert(
					lines,
					header(decl.entry, decl, path) .. "function<|" .. typeargs_text(T, typeargs) .. "|> return " .. str .. " end"
				)
			else
				local t = aliased_type(decl)
				-- type V = other.V is V, generic or not
				T.keep_generic = t.kind == "nominal"
				table_insert(lines, header(decl.entry, decl, path) .. type_text(T, t))
				T.keep_generic = false

				-- an alias of a record is the record's table too
				if decl.scope == "local" and t.kind == "nominal" and is_used(decl.entry, decl) then
					local target = translate.resolve_decl(T, t)

					if type(target) == "table" and target.kind == "record" then
						table_insert(lines, "local " .. decl.name .. " = " .. table_concat(t.names, "."))
					end
				end
			end
		elseif kind == "require" then
			table_insert(lines, header(decl.entry, decl, path) .. render(assert(decl.expression)))

			if decl.scope == "local" and is_used(decl.entry, decl) then
				table_insert(lines, "local " .. decl.name .. " = " .. render(assert(decl.expression)))
			end
		end
	end

	function translate.declaration(T--[[#: Translator]], decl--[[#: Decl]])--[[#: List<|Node|>]]
		local lines = {}
		declaration_lines(T, decl, decl.name, lines)

		if decl.entry then decl.entry.done = true end

		return parse_statements(T, table_concat(lines, "\n"))
	end
end

-- the names of a.b.c of function a.b.c() or function a.b:c()
local function function_name_chain(expression--[[#: Node]])--[[#: List<|string|> | nil, boolean]]
	local names = {}
	local is_method = false
	local node = expression

	while node.Type == "expression_binary_operator" do
		if node.value.sub_type == ":" then is_method = true end

		table_insert(names, 1, get_name(node.right))
		node = node.left
	end

	if node.Type ~= "expression_value" then return nil, false end

	table_insert(names, 1, node.value:GetValueString())
	return names, is_method
end

-- the a.b of require("a.b")
require_call_module = function(node--[[#: Node]])--[[#: string | nil]]
	if
		node.Type == "expression_postfix_call" and
		node.left.Type == "expression_value" and
		node.left.value:GetValueString() == "require"
	then
		local path = node.expressions[1]

		if path and path.Type == "expression_value" and path.value.type == "string" then
			return path.value:GetStringValue()
		end
	end

	return nil
end

-- the names that code reads in a block and the blocks in it. Teal only makes the table of a record when its name is
-- used as a value, the other records are types only
local function collect_used_names(node--[[#: Node]], out--[[#: Map<|string, true|>]])
	if node.Type == "statement_teal_type" then return end

	if
		node.Type == "expression_value" and
		node.environment == "runtime" and
		not node.is_identifier and
		node.value.type == "letter"
	then
		out[node.value:GetValueString()] = true
		return
	end

	if node.Type == "expression_binary_operator" and (node.value.sub_type == "." or node.value.sub_type == ":") then
		collect_used_names(node.left, out)
		return
	end

	for _, child in ipairs(get_children(node, true)) do
		collect_used_names(child, out)
	end
end

-- type F = function<T>(x: T): T is used as F<number> in Teal, which is the function type of a number, so it is a
-- generic alias of a function type
local function generic_function_alias(decl--[[#: Decl]])
	if decl.kind == "alias" and not decl.typeargs then
		local node = assert(decl.type)
		local t = node.teal

		if t.kind == "function" and t.typeargs then
			decl.typeargs = t.typeargs
			node.teal = {
				kind = "function",
				any = t.any,
				arguments = t.arguments,
				returns = t.returns,
				returns_vararg = t.returns_vararg,
			}
		end
	end

	for _, item in ipairs(decl.items) do
		if is_node(item) then generic_function_alias(item) end
	end
end

-- function R:m() is a method of the record R, also when it is in a do block of the block R is declared in
local function fold_methods(T--[[#: Translator]], frame--[[#: Frame]], statements--[[#: List<|Node|>]])
	for _, st in ipairs(statements) do
		if st.Type == "statement_do" then
			fold_methods(T, frame, st.statements)
		elseif st.Type == "statement_function" then
			local names, is_method = function_name_chain(st.expression)

		if names and #names > 1 then
			local entry = frame.names[names[1]]
			local decl = entry and entry.decl
			local value_path = not entry and frame.value_paths and frame.value_paths[names[1]]

			if value_path then
				local target = translate.resolve_decl(T, {kind = "nominal", names = value_path})
				decl = type(target) == "table" and target or nil
			end

			-- function Context:f() where local type Context = context.Context is a method of context.Context
			if decl and decl.kind == "alias" and aliased_type(decl).kind == "nominal" then
				local target = translate.resolve_decl(T, aliased_type(decl))
				decl = type(target) == "table" and target or nil
			end

			for i = 2, #names - 1 do
				if not decl then
					decl = nil

					break
				end

				local found

				for _, item in ipairs(decl.items) do
					if is_node(item) and item.name == names[i] then found = item end
				end

				decl = found
			end

			if decl and (decl.kind == "record" or decl.kind == "interface") then
				table_insert(decl.folded, {name = assert(names[#names]), node = st, is_method = is_method})
			end
		end
		end
	end
end

local function prescan(T--[[#: Translator]], frame--[[#: Frame]], statements--[[#: List<|Node|>]])
	frame.used = {}

	for _, st in ipairs(statements) do
		if st.Type == "statement_teal_type" then generic_function_alias(st) end
	end

	for _, st in ipairs(statements) do
		collect_used_names(st, frame.used)
	end

	for _, st in ipairs(statements) do
		if st.Type == "statement_teal_type" and st.scope ~= "global" then
			st.entry = {path = st.name, decl = st, done = false, frame = frame}
			frame.names[st.name] = st.entry
		elseif st.Type == "statement_local_assignment" and st.right then
			-- local x = require("a.b") is the module a.b, which types can be found in
			for i, left in ipairs(st.left) do
				local right = st.right[i]

				local module = right and require_call_module(right)

				if module then
					frame.names[left.value:GetValueString()] = {path = left.value:GetValueString(), module = module, done = true}
				elseif right then
					-- local Errors = type_errors.Errors, what function Errors:f() is a method of
					local dotted = right

					while
						dotted.Type == "expression_binary_operator" and
						dotted.value.sub_type == "." and
						dotted.right.Type == "expression_value"
					do
						dotted = dotted.left
					end

					local chain = dotted.Type == "expression_value" and
						dotted ~= right and
						dotted.value.type == "letter" and
						function_name_chain(right)

					if chain then
						frame.value_paths = frame.value_paths or {}
						frame.value_paths[left.value:GetValueString()] = chain
					end
				end
			end
		end
	end

	fold_methods(T, frame, statements)
end

-- (a).b = 1 starts where a does, after the (
local function starts_with_parenthesis(st--[[#: Node]])--[[#: boolean]]
	if st.code_start < 2 then return false end

	return st:GetCode():GetStringSlice(math.max(1, st.code_start - 64), st.code_start - 1):find("%(%s*$") ~= nil
end

translate_block = function(T--[[#: Translator]], statements--[[#: List<|Node|>]])
	local frame = push(T)
	prescan(T, frame, statements)
	local out = {}

	for _, st in ipairs(statements) do
		if st.Type == "statement_teal_type" then
			if st.kind ~= "declaration" then
				for _, new in ipairs(translate.declaration(T, st)) do
					table_insert(out, new)
				end
			end
		elseif st.Type == "statement_teal_macroexp" then
			walk(T, st.expression)
			frame.macros[st.name] = st
		elseif st.Type == "statement_teal_global" then
			-- global x: T declares the global, what is assigned to it is checked against T
			for _, ident in ipairs(st.left) do
				if ident.type_expression then
					for _, new in ipairs(
						parse_statements(
							T,
							"type _G." .. ident.value:GetValueString() .. " = " .. type_text(T, assert(get_teal(ident.type_expression)))
						)
					) do
						table_insert(out, new)
					end
				end
			end

			if st.right then
				walk(T, st)
				local left, right = {}, {}

				for i, ident in ipairs(st.left) do
					left[i] = ident.value:GetValueString()
				end

				for i, exp in ipairs(st.right) do
					right[i] = render(exp)
				end

				for _, new in ipairs(parse_statements(T, table_concat(left, ", ") .. " = " .. table_concat(right, ", "))) do
					table_insert(out, new)
				end
			end
		else
			walk(T, st)

			if out[1] and starts_with_parenthesis(st) then
				table_insert(out, assert(parse_statements(T, ";")[1]))
			end

			table_insert(out, st)
		end
	end

	local hoisted = {}
	local is_hoisted = {}

	for _, entry in ipairs(frame.hoists) do
		if not is_hoisted[entry] then
			is_hoisted[entry] = true
			table_insert(hoisted, "local type " .. entry.path .. " = deferred")
		end
	end

	if hoisted[1] then
		local new = parse_statements(T, table_concat(hoisted, "\n"))

		for i = #new, 1, -1 do
			table_insert(out, 1, new[i])
		end
	end

	pop(T)

	for i = #statements, 1, -1 do
		statements[i] = nil
	end

	for i, st in ipairs(out) do
		statements[i] = st
	end
end

walk = function(T--[[#: Translator]], node--[[#: Node]])
	if node.Type == "expression_teal_type" then
		convert_type_node(T, node)
		return
	end

	if node.Type == "expression_teal_is" then
		local t = node.right.teal
		walk(T, node.left)
		local operand = render_operand(node.left)
		-- the check Teal makes, cast to what it says of the operand. A cast binds tighter than any operator
		local new = parse_expression(
			T,
			"(" .. translate.is_check(T, t, operand) .. ") as " .. operand .. " is " .. type_text(T, t)
		)
		replace_node(node, new)
		return
	end

	for _, child in ipairs(get_children(node, false)) do
		walk(T, child)
	end

	if
		node.Type == "expression_postfix_call" and
		node.left.Type == "expression_value" and
		node.left.value.type == "letter"
	then
		local macro = lookup_macro(T, node.left.value:GetValueString())

		if macro then
			local substitutions = {}

			for i, ident in ipairs(macro.identifiers) do
				local arg = node.expressions[i]
				substitutions[ident.value:GetValueString()] = arg and render_operand(arg) or "nil"
			end

			local str = render_substituted(macro.expression, substitutions)

			if render_operand(macro.expression):sub(1, 1) == "(" then str = "(" .. str .. ")" end

			replace_node(node, parse_expression(T, str))
			return
		end
	end

	if node.Type == "statement_if" then
		for _, block in ipairs(node.statements) do
			translate_block(T, block)
		end
	elseif node:HasNodes() then
		translate_block(T, node:GetNodes())
	end
end

-- what can be found in each file, for x is T where T is a record of another file
function translate.Index(files--[[#: Map<|string, RootNode|>]])
	local index = {modules = {}}

	for module_name, root in pairs(files) do
		local T = {index = index, frames = {}, parser = false}
		local frame = push(T)
		prescan(T, frame, root.statements)
		local module = {names = frame.names}

		for _, st in ipairs(root.statements) do
			if st.Type == "statement_return" and st.expressions[1] and st.expressions[1].Type == "expression_value" then
				module.export = st.expressions[1].value:GetValueString()
			end
		end

		index.modules[module_name] = module
	end

	return index
end

function translate.Translate(root--[[#: RootNode]], parser--[[#: Parser]], index--[[#: Translator["index"] | nil]])
	local T = {index = index or translate.Index({}), frames = {}, parser = parser, self_path = false, self_entry = false}
	translate_block(T, root.statements)
end

return translate
