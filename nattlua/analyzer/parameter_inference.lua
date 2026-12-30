--[[#local type { Node, Nodes, CallNode } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Code } = import("~/nattlua/code.lua")]]
--[[#local type { TTuple } = require("nattlua.types.tuple")]]
-- What the parameters without a type of the functions of an analyzed program can be typed as, from how their body uses
-- them: what they are given to, the operators they are used with, what is indexed on them. Where the body says
-- nothing, from what the calls give them. It is a guess for a person to look at, not something the analysis relies on
local node_results = require("nattlua.analyzer.base.node_results")
local shared = require("nattlua.types.shared")
local Union = require("nattlua.types.union").Union
local Boolean = require("nattlua.types.union").Boolean
local Number = require("nattlua.types.number").Number
local String = require("nattlua.types.string").String
local LString = require("nattlua.types.string").LString
local Nil = require("nattlua.types.symbol").Nil
local Table = require("nattlua.types.table").Table
local Any = require("nattlua.types.any").Any
local AnyFunction = require("nattlua.types.function").AnyFunction
local ipairs = _G.ipairs
local pairs = _G.pairs
local tostring = _G.tostring
local table = _G.table
local string = _G.string
local type = _G.type
local math = _G.math
local next = _G.next
local setmetatable = _G.setmetatable
local assert = _G.assert
--[[#local type RuntimeFunctionNode = Nodes["expression_function"] | Nodes["expression_short_function"] | Nodes["statement_function"] | Nodes["statement_local_function"] ]]
--[[#local type Use = {node = Node, reason = string}]]
--[[#local type Inference = {
	-- the parameter, its name token is where the annotation goes
	parameter = Node,
	name = string,
	-- the type to annotate it with, or false when nothing was found or it is not one to annotate
	type = TypeObject | false,
	-- what the type was found from, or why there is none
	reasons = List<|string|>,
	-- the requirements of the body contradict each other
	conflict = boolean,
}]]
-- what the uses of a parameter say of it
--[[#local type State = {
	fields = Map<|string, true|>,
	optional = boolean,
	returned = boolean,
	called = boolean,
	-- the locals it is given to, by the node that declares them
	aliases = Map<|Node, true|>,
	add = function=(TypeObject | false, string)>(),
	hint = function=(TypeObject, string)>(),
}]]
local M = {}
M.__index = M
--[[#type M.@SelfArgument = {
	analyzer = Analyzer,
	uses = Map<|Node, List<|Node|>|>,
	results = Map<|Node, Inference|>,
	@MetaTable = M,
}]]
--[[#type M.Inference = Inference]]
local arithmetic = {
	["+"] = true,
	["-"] = true,
	["*"] = true,
	["/"] = true,
	["%"] = true,
	["^"] = true,
	["//"] = true,
	["&"] = true,
	["|"] = true,
	["~"] = true,
	["<<"] = true,
	[">>"] = true,
}
local comparison = {["<"] = true, [">"] = true, ["<="] = true, [">="] = true}
-- a table that can have anything, as an empty table type would have nothing
local function AnyTable()
	local tbl = Table()
	tbl:Set(Any(), Any())
	return tbl
end

local type_names = {
	number = Number,
	string = String,
	boolean = Boolean,
	table = AnyTable,
	["nil"] = Nil,
}

local function location(node--[[#: Node]])--[[#: string]]
	local data = node:GetCode():SubPosToLineChar(node:GetStartStop())
	return data.line_start .. ":" .. data.character_start
end

-- what a value that was given to a parameter says of the parameter: the kind of value and not the value
local function widen(obj--[[#: TypeObject]])--[[#: TypeObject | false]]
	if obj.Type == "union" then
		local out = Union()

		for _, member in ipairs(obj:GetData()) do
			local widened = widen(member)

			if not widened then return false end

			out:AddType(widened)
		end

		return out
	end

	if obj.Type == "symbol" then
		if obj:IsBoolean() then return Boolean() end

		return obj
	end

	if obj.Type == "number" or obj.Type == "string" then return obj:Widen() end

	if obj.Type == "table" then
		-- a table is written as what it is declared as, the fields of a table that was made are not a type to write
		local contract = obj:GetContract()

		if contract then return contract end

		local name = obj:GetName()

		if name then return obj end

		return false
	end

	if obj.Type == "function" then
		if obj:IsExplicitInputSignature() then return obj end

		return false
	end

	return false
end

local function intersect(a--[[#: TypeObject]], b--[[#: TypeObject]])--[[#: TypeObject | false]]
	if shared.IsSubsetOf(a, b) then return a end

	if shared.IsSubsetOf(b, a) then return b end

	local out = Union()

	for _, member in ipairs(a.Type == "union" and a:GetData() or {a}) do
		if shared.IsSubsetOf(member, b) then out:AddType(member) end
	end

	for _, member in ipairs(b.Type == "union" and b:GetData() or {b}) do
		if shared.IsSubsetOf(member, a) then out:AddType(member) end
	end

	local first = out:GetData()[1]

	if not first then return false end

	if not out:GetData()[2] then return first end

	return out
end

local function is_runtime_function(node--[[#: Node]])--[[#: node is RuntimeFunctionNode]]
	return (
			node.Type == "expression_function" or
			node.Type == "expression_short_function" or
			node.Type == "statement_function" or
			node.Type == "statement_local_function"
		) and
		node.environment == "runtime"
end

-- a parameter that is still ref any, which no contract of where the function was given gave a type
local function is_untyped(analyzer--[[#: Analyzer]], function_node--[[#: Node]], index--[[#: number]])--[[#: boolean]]
	local found = false

	for _, obj in ipairs(node_results.GetAssociatedTypes(analyzer, function_node)) do
		if obj.Type == "function" then
			if not obj:IsInputUntyped(index) or obj:IsArgumentsInferred() then return false end

			found = true
		end
	end

	return found
end

local function sort_by_position(a--[[#: Node]], b--[[#: Node]])
	return a.code_start < b.code_start
end

function M.New(analyzer--[[#: Analyzer]])
	-- the expressions that read a parameter or a local, by the node that declares it
	local uses = {}--[[# as Map<|Node, List<|Node|>|>]]

	for key, types in pairs(analyzer.node_types) do
		if key.is_token and key.parent then
			for _, obj in ipairs(types.Type and {types} or types) do
				if obj.Type == "upvalue" then
					local declaration = obj:GetParameterNode() or obj:GetIdentifier()

					if declaration and not declaration.is_token and key.parent ~= declaration then
						local list = uses[declaration] or {}
						uses[declaration] = list
						local found = false

						for _, node in ipairs(list) do
							if node == key.parent then
								found = true

								break
							end
						end

						if not found then list[#list + 1] = key.parent end
					end
				end
			end
		end
	end

	-- in the order of the code, so what is found does not depend on the order of a hash table
	for _, list in pairs(uses) do
		table.sort(list, sort_by_position)
	end

	local self = {analyzer = analyzer, uses = uses, results = {}}
	return setmetatable(self, M)
end

do
	local callee_requirement

	-- what one use of a variable requires of it, added to the state
	local function visit_use(self--[[#: M.@SelfArgument]], state--[[#: State]], use--[[#: Node]], declaration--[[#: Node]])
		local parent = use.parent

		if not parent then return end

		local at = location(use)

		if parent.Type == "expression_binary_operator" then
			local op = assert(parent.value.sub_type)

			if (op == "." or op == ":") and parent.left == use then
				local field = parent.right
				assert(field.Type == "expression_value")
				local key = field.value:GetValueString()

				if op == ":" and string[key] then
					state.add(String(), "string method :" .. key .. " at " .. at)
				else
					state.fields[key] = true
					state.add(false, "indexed ." .. key .. " at " .. at)
				end
			elseif arithmetic[op] then
				state.add(Number(), "operator " .. op .. " at " .. at)
			elseif op == ".." then
				state.add(Union({String(), Number()}), "operator .. at " .. at)
			elseif comparison[op] then
				local other = parent.left == use and parent.right or parent.left
				local other_type = node_results.GetLastAssociatedType(self.analyzer, other)
				local widened = other_type and widen(other_type)

				if widened and widened.Type ~= "any" then
					state.add(widened, "compared with " .. op .. " at " .. at)
				else
					state.add(Union({String(), Number()}), "compared with " .. op .. " at " .. at)
				end
			elseif op == "==" or op == "~=" then
				local other = parent.left == use and parent.right or parent.left
				local other_type = node_results.GetLastAssociatedType(self.analyzer, other)

				if other_type and other_type.Type == "symbol" and other_type:GetData() == nil then
					state.optional = true
				elseif other_type then
					local widened = widen(other_type)

					if widened and widened.Type ~= "any" then
						state.hint(widened, "compared with " .. tostring(other_type) .. " at " .. at)
					end
				end
			elseif op == "or" and parent.left == use then
				state.optional = true
				local other_type = node_results.GetLastAssociatedType(self.analyzer, parent.right)
				local widened = other_type and widen(other_type)

				if widened and widened.Type ~= "any" then
					state.hint(widened, "defaults to " .. tostring(widened) .. " at " .. at)
				end
			elseif op == "and" and parent.left == use then
				state.optional = true
			end
		elseif parent.Type == "expression_prefix_operator" then
			local op = assert(parent.value.sub_type)

			if op == "-" or op == "~" then
				state.add(Number(), "operator " .. op .. " at " .. at)
			elseif op == "#" then
				state.add(Union({String(), AnyTable()}), "operator # at " .. at)
			elseif op == "not" then
				state.optional = true
			end
		elseif parent.Type == "expression_postfix_call" then
			if parent.left == use then
				state.add(false, "called at " .. at)
				state.called = true
			else
				for i, expression in ipairs(parent.expressions) do
					if expression == use then
						callee_requirement(self, state, parent, i, at)

						break
					end
				end
			end
		elseif parent.Type == "expression_postfix_expression_index" then
			if parent.left == use then
				state.add(AnyTable(), "indexed [] at " .. at)
			end
		elseif parent.Type == "statement_if" or parent.Type == "statement_while" or parent.Type == "statement_repeat" then
			state.optional = true
		elseif parent.Type == "statement_numeric_for" then
			state.add(Number(), "for loop at " .. at)
		elseif parent.Type == "statement_return" then
			state.returned = true
		elseif parent.Type == "statement_local_assignment" then
			for i, right in ipairs(parent.right or {}) do
				if right == use then
					local left = parent.left[i]

					if left and left.type_expression then
						local declared = node_results.GetLastAssociatedType(self.analyzer, left.type_expression)

						if declared and declared.Type ~= "any" then
							state.add(declared, "assigned to " .. left.value:GetValueString() .. " at " .. at)
						end
					elseif left and not state.aliases[left] then
						-- a local that is the parameter is used as the parameter is
						state.aliases[left] = true

						for _, alias_use in ipairs(self.uses[left] or {}) do
							visit_use(self, state, alias_use, left)
						end
					end

					break
				end
			end
		end
	end

	-- type(x) == "number" says the parameter can be a number, and that what is done to it is done to a number
	local function type_guard(use--[[#: Node]])--[[#: string | false]]
		local call = use.parent

		if
			not call or
			call.Type ~= "expression_postfix_call" or
			call.expressions[1] ~= use or
			call.left.Type ~= "expression_value" or
			call.left.value:GetValueString() ~= "type"
		then
			return false
		end

		local compare = call.parent

		if
			not compare or
			compare.Type ~= "expression_binary_operator" or
			(
				compare.value.sub_type ~= "==" and
				compare.value.sub_type ~= "~="
			)
		then
			return false
		end

		local other = compare.left == call and compare.right or compare.left

		if other.Type == "expression_value" and other.value.type == "string" then
			return other.value:GetValueString():sub(2, -2)
		end

		return false
	end

	function M:InferParameter(function_node--[[#: RuntimeFunctionNode]], index--[[#: number]])--[[#: Inference]]
		local parameter = assert(function_node.identifiers[index])

		local known = self.results[parameter]

		if known then return known end

		local name = assert(parameter.value):GetValueString()
		local result = {parameter = parameter, name = name, type = false, reasons = {}, conflict = false}
		-- a parameter that is used by one whose type is being found is untyped to it
		self.results[parameter] = result
		local requirement = false
		local hints = {}
		local guards = {}
		local state = {
			fields = {},
			optional = false,
			returned = false,
			called = false,
			aliases = {},
		}

		function state.add(obj--[[#: TypeObject | false]], reason--[[#: string]])
			table.insert(result.reasons, reason)

			if not obj then return end

			if not requirement then
				requirement = obj
				return
			end

			local both = intersect(requirement, obj)

			if not both then
				result.conflict = true
				table.insert(result.reasons, "conflicts with " .. tostring(requirement))
				return
			end

			requirement = both
		end

		function state.hint(obj--[[#: TypeObject]], reason--[[#: string]])
			table.insert(result.reasons, reason)
			table.insert(hints, obj)
		end

		for _, use in ipairs(self.uses[parameter] or {}) do
			local guard = type_guard(use)

			if guard then
				if guard == "nil" then
					state.optional = true
				elseif type_names[guard] then
					table.insert(guards, type_names[guard]())
					table.insert(result.reasons, "type() is " .. guard .. " at " .. location(use))
				end
			else
				visit_use(self, state, use, parameter)
			end
		end

		local obj = false--[[# as TypeObject | false]]

		if guards[1] then
			-- what is done to it depends on what type() said it is, which is one of these
			obj = Union(guards)
			result.conflict = false
		elseif requirement then
			-- x = x or "default" says which of what the body takes it is
			obj = hints[1] and intersect(requirement, Union(hints)) or requirement
		elseif next(state.fields) then
			local tbl = Table()
			local keys = {}

			for key in pairs(state.fields) do
				keys[#keys + 1] = key
			end

			table.sort(keys)

			for _, key in ipairs(keys) do
				tbl:Set(LString(key), Any())
			end

			obj = tbl
		elseif state.called then
			obj = AnyFunction()
		elseif hints[1] then
			obj = Union(hints)
		elseif state.returned then
			-- what is given back as it is would be what the parameter is typed as, instead of what the call gave
			table.insert(result.reasons, "returned as it is")
		else
			-- the body says nothing, the calls say what it is given
			local from_calls = Union()

			for _, given in ipairs(node_results.GetAssociatedTypes(self.analyzer, parameter)) do
				if given.Type ~= "upvalue" and given.Type ~= "any" then
					local widened = widen(given)

					if not widened then
						from_calls = false

						break
					end

					from_calls:AddType(widened)
				end
			end

			local first = from_calls and from_calls:GetData()[1]

			if from_calls and first then
				obj = from_calls:GetData()[2] and from_calls or first
				table.insert(result.reasons, "given by the calls")
			end
		end

		if not obj and not result.reasons[1] then
			table.insert(result.reasons, "nothing in the body or the calls says what it is")
		end

		if obj and state.optional and not obj:IsNil() and not shared.IsSubsetOf(Nil(), obj) then
			obj = Union({obj, Nil()})
		end

		result.type = obj
		return result
	end

	-- what the parameter at index of the function that is called says the argument is
	function callee_requirement(self--[[#: M.@SelfArgument]], state--[[#: State]], call--[[#: CallNode]], index--[[#: number]], at--[[#: string]])
		-- a:b(x) gives a as the first argument
		local input_index = index

		if call.left.Type == "expression_binary_operator" and call.left.value.sub_type == ":" then
			input_index = input_index + 1
		end

		local found = Union()
		local any_found = false

		for _, callee in ipairs(node_results.GetAssociatedTypes(self.analyzer, call.left)) do
			if callee.Type == "function" then
				local body = callee:GetFunctionBodyNode()
				local parameter_index = body and body.self_call and input_index - 1 or input_index

				if
					body and
					is_runtime_function(body) and
					body.identifiers[parameter_index] and
					callee:IsInputUntyped(parameter_index) and
					body.identifiers[parameter_index].value.sub_type ~= "..."
				then
					local inner = self:InferParameter(body, parameter_index)

					if inner.type then
						found:AddType(inner.type)
						any_found = true
					end
				else
					local param = callee:GetInputSignature():GetWithNumber(input_index)

					if param and param.Type ~= "any" then
						found:AddType(param)
						any_found = true
					end
				end
			end
		end

		if not any_found then return end

		local obj = found:Simplify()
		state.add(obj, "given to " .. call.left:Render() .. " at " .. at)
	end
end

do
	-- node is anything that is in a node
	local function walk(
		node--[[#: any]],
		code--[[#: Code]],
		out--[[#: ref List<|RuntimeFunctionNode|>]],
		seen--[[#: Map<|any, true|>]]
	)
		if seen[node] then return end

		seen[node] = true

		if node.Type and node.code_start then
			local own = node:GetOwnCode()

			if own and own ~= code then return end

			if is_runtime_function(node) then out[#out + 1] = node end
		end

		for key, child in pairs(node) do
			if type(child) == "table" and key ~= "parent" and key ~= "tokens" then
				walk(child, code, out, seen)
			end
		end
	end

	-- the parameters without a type of the functions in the file of the root node, in the order of the code
	function M:InferFile(root--[[#: Node]])--[[#: List<|Inference|>]]
		local functions = {}--[[# as List<|RuntimeFunctionNode|>]]
		walk(root, root:GetCode(), functions, {})
		local out = {}

		for _, function_node in ipairs(functions) do
			for i, parameter in ipairs(function_node.identifiers) do
				local name = assert(parameter.value):GetValueString()

				if
					not parameter.type_expression and
					name ~= "_" and
					name ~= "..." and
					-- what self is, is said by the @SelfArgument of the table the function is in
					name ~= "self" and
					is_untyped(self.analyzer, function_node, i)
				then
					out[#out + 1] = self:InferParameter(function_node, i)
				end
			end
		end

		table.sort(out, function(a, b)
			return a.parameter.code_start < b.parameter.code_start
		end)

		return out
	end
end

local tuple_to_string

-- the type as it is written in an annotation, on one line
function M.TypeToString(obj--[[#: TypeObject]])--[[#: string]]
	if obj.Type == "table" and not obj:GetName() and not obj:GetContract() then
		local fields = {}

		for _, kv in ipairs(obj:GetData()) do
			if kv.key.Type == "string" and kv.key:IsLiteral() and kv.key:GetData():match("^[%a_][%w_]*$") then
				fields[#fields + 1] = kv.key:GetData() .. " = " .. M.TypeToString(kv.val)
			else
				fields[#fields + 1] = "[" .. M.TypeToString(kv.key) .. "] = " .. M.TypeToString(kv.val)
			end
		end

		return "{" .. table.concat(fields, ", ") .. "}"
	end

	if obj.Type == "union" then
		local members = {}

		for _, member in ipairs(obj:GetData()) do
			members[#members + 1] = M.TypeToString(member)
		end

		return table.concat(members, " | ")
	end

	if obj.Type == "function" then
		return "function=(" .. tuple_to_string(obj:GetInputSignature()) .. ")>(" .. tuple_to_string(obj:GetOutputSignature()) .. ")"
	end

	return (tostring(obj):gsub("\n%s*", " "))
end

function tuple_to_string(tup--[[#: TTuple]])--[[#: string]]
	local out = {}

	for _, val in ipairs(tup:GetData()) do
		out[#out + 1] = M.TypeToString(val)
	end

	local remainder = tup.Remainder
	local repeated = remainder and remainder.Repeat == math.huge and remainder:GetData()[1]

	if repeated then out[#out + 1] = "..." .. M.TypeToString(repeated) end

	return table.concat(out, ", ")
end

-- what is written after the parameter, in a comment in a .lua file
function M.AnnotationText(inference--[[#: Inference]], comment_syntax--[[#: boolean]])--[[#: string]]
	local str = M.TypeToString(assert(inference.type))

	if comment_syntax then return "--[[#: " .. str .. "]]" end

	return ": " .. str
end

-- the code with the annotations of the inferences that have a type
function M.Annotate(code--[[#: string]], inferences--[[#: List<|Inference|>]], comment_syntax--[[#: boolean]])--[[#: string]]
	local sorted = {}

	for _, inference in ipairs(inferences) do
		if inference.type then sorted[#sorted + 1] = inference end
	end

	table.sort(sorted, function(a, b)
		return a.parameter.code_stop > b.parameter.code_stop
	end)

	for _, inference in ipairs(sorted) do
		local stop = inference.parameter.code_stop
		code = code:sub(1, stop) .. M.AnnotationText(inference, comment_syntax) .. code:sub(stop + 1)
	end

	return code
end

return M
