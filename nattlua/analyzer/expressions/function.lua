--[[#local type { TFunction } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/type_object.lua")]]
--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]
-- the kinds of nodes that make a function
--[[#local type FunctionNode = Nodes["expression_function"] | Nodes["expression_short_function"] | Nodes["expression_analyzer_function"] | Nodes["expression_type_function"] | Nodes["expression_function_signature"] | Nodes["statement_local_function"] | Nodes["statement_local_analyzer_function"] | Nodes["statement_local_type_function"] | Nodes["statement_function"] | Nodes["statement_analyzer_function"] | Nodes["statement_type_function"] ]]
local tostring = tostring
local analysis = require("nattlua.analyzer.base.analysis")
local current_environment = require("nattlua.analyzer.base.current_environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local error_handling = require("nattlua.analyzer.base.error_handling")
local scopes = require("nattlua.analyzer.base.scopes")
local environment = require("nattlua.analyzer.base.environment")
local variables = require("nattlua.analyzer.base.variables")
local Union = require("nattlua.types.union").Union
local Table = require("nattlua.types.table").Table
local Nil = require("nattlua.types.symbol").Nil
local Tuple = require("nattlua.types.tuple").Tuple
local Function = require("nattlua.types.function").Function
local Any = require("nattlua.types.any").Any
local VarArg = require("nattlua.types.tuple").VarArg
local ipairs = _G.ipairs
local analyzer_code = require("nattlua.analyzer.base.analyzer_code")
local assert = _G.assert

local function collect_modifiers(modifiers--[[#: List<|List<|Token|>|>]])--[[#: Map<|string, boolean|>]]
	local out = {}

	for _, tokens in ipairs(modifiers) do
		-- ref or < ref >
		out[assert(tokens[2] or tokens[1]):GetValueString()] = true
	end

	return out
end

local function analyze_arguments(self--[[#: Analyzer]], node--[[#: FunctionNode]], func--[[#: TFunction]])
	local args = {}
	-- the self of a method of a class or of something with a contract is typed by that, otherwise it is any or the
	-- table it is defined on. This is the self of a method that is never called, a call gives it the receiver
	local typed_self = false

	if
		(
			node.Type == "statement_function" or
			node.Type == "statement_type_function" or
			node.Type == "statement_analyzer_function" or
			node.Type == "expression_analyzer_function" or
			node.Type == "expression_type_function" or
			node.Type == "expression_function"
		)
		and
		node.self_call and
		node.expression and
		node.expression.Type == "expression_binary_operator"
	then
		current_environment.PushAnalyzerEnvironment(self, "runtime")
		local val = error_handling.GetFirstValue(self, self:AnalyzeExpression(node.expression.left))
		current_environment.PopAnalyzerEnvironment(self)

		if val then
			local self_argument = val.Type == "table" and val:GetSelfArgument()

			if val.Type == "table" and val:GetContract() then
				args[1] = val
				typed_self = true
			elseif self_argument then
				args[1] = self_argument
				typed_self = true
			else
				args[1] = Union({Any(), val})
			end

			analyzer_state.MapTypeToNode(self, variables.CreateLocalValue(self, "self", args[1]), node.expression.left)
		end
	end

	if
		node.Type == "expression_function" or
		node.Type == "expression_short_function" or
		node.Type == "statement_function" or
		node.Type == "statement_local_function"
	then
		-- the T of function<|T: any|>(x: T) is what a call says it is, the signature is of any T
		if node.identifiers_typesystem then
			for _, generic_type in ipairs(node.identifiers_typesystem) do
				analyzer_state.MapTypeToNode(self, variables.CreateLocalValue(self, generic_type.value:GetValueString(), Any()), generic_type)
			end
		end

		for i, key in ipairs(node.identifiers) do
			if node.self_call then i = i + 1 end

			-- stem type so that we can allow
			-- function(x: foo<x>): nil
			local ident = key.value:GetValueString()
			variables.CreateLocalValue(self, ident, Any(), false, key)

			if key.type_expression then
				if key.modifiers then
					func:SetInputModifier((node.self_call and i - 1) or i, collect_modifiers(key.modifiers))
				end

				args[i] = self:AnalyzeExpression(key.type_expression)
			elseif key.value.sub_type == "..." then
				func:SetInputModifier((node.self_call and i - 1) or i, {untyped = true})
				args[i] = VarArg(Any())
			else
				-- a parameter without a type is ref any: it is what each call gives it
				func:SetInputModifier((node.self_call and i - 1) or i, {ref = true, untyped = true})
				args[i] = Any()
			end

			variables.CreateLocalValue(self, ident, assert(args[i]), false, key)
		end
	elseif
		node.Type == "statement_analyzer_function" or
		node.Type == "expression_analyzer_function" or
		node.Type == "expression_type_function" or
		node.Type == "statement_type_function" or
		node.Type == "statement_local_analyzer_function" or
		node.Type == "statement_local_type_function" or
		node.Type == "expression_function_signature"
	then
		if node.identifiers_typesystem then
			for i, generic_type in ipairs(node.identifiers_typesystem) do
				if generic_type.identifier and not generic_type.identifier.sub_type == "..." then
					analyzer_state.MapTypeToNode(self, 
						error_handling.GetFirstValue(self, 
							variables.CreateLocalValue(self, generic_type.identifier:GetValueString(), self:AnalyzeExpression(generic_type)) or
								Nil()
						),
						generic_type
					)
				elseif generic_type.type_expression then
					analyzer_state.MapTypeToNode(self, 
						variables.CreateLocalValue(self, generic_type.value:GetValueString(), Any()),
						generic_type
					)
				end
			end
		end

		for i, key in ipairs(node.identifiers) do
			if
				node.Type == "statement_function" or
				node.Type == "statement_type_function" or
				node.Type == "expression_function" or
				node.Type == "expression_type_function" or
				node.Type == "statement_type_function" or
				node.Type == "statement_analyzer_function" or
				node.Type == "expression_analyzer_function"
			then
				if node.self_call then i = i + 1 end
			end

			-- a generic function, local function f<|T: any|>(x: ref T), is a function of the runtime and takes x by ref
			if
				(
					node.Type == "expression_function_signature" or
					node.environment == "runtime"
				)
				and
				key.modifiers
			then
				func:SetInputModifier(i, collect_modifiers(key.modifiers))
			end

			if key.identifier and key.identifier.sub_type ~= "..." then
				args[i] = error_handling.GetFirstValue(self, self:AnalyzeExpression(key))
				analyzer_state.MapTypeToNode(self, variables.CreateLocalValue(self, key.identifier:GetValueString(), args[i]), key)
			elseif key.Type == "expression_vararg" then
				args[i] = self:AnalyzeExpression(key)
			elseif key.type_expression then
				analyzer_state.MapTypeToNode(self, variables.CreateLocalValue(self, assert(key.value):GetValueString(), Any()), key)
				args[i] = self:AnalyzeExpression(key.type_expression)
			elseif key.Type == "expression_value" then
				if node.Type == "expression_function_signature" then
					local obj = self:AnalyzeExpression(key)

					if i == 1 and obj and obj.Type == "tuple" and #node.identifiers == 1 then
						-- if we pass in a tuple we override the argument type
						-- function(mytuple): string
						return obj, typed_self
					else
						-- in case the tuple is empty
						args[i] = obj or Any() -- TODO?
					end
				else
					args[i] = Any()
				end
			else
				local obj = self:AnalyzeExpression(key)

				if i == 1 and obj and obj.Type == "tuple" and #node.identifiers == 1 then
					-- if we pass in a tuple we override the argument type
					-- function(mytuple): string
					return obj, typed_self
				else
					local val = error_handling.Assert(self, obj)

					-- in case the tuple is empty
					if val then args[i] = val end
				end
			end
		end
	else
		error_handling.FatalError(self, "unhandled statement " .. tostring(node))
	end

	return Tuple(args), typed_self
end

local function analyze_return_types(self--[[#: Analyzer]], node--[[#: FunctionNode]], func--[[#: TFunction]])
	local ret = {}--[[# as List<|TypeObject|>]]

	if node.return_types then
		-- TODO:
		-- somethings up with function(): (a,b,c)
		-- when doing this vesrus function(): a,b,c
		-- the return tuple becomes a tuple inside a tuple
		for i, type_exp in ipairs(node.return_types) do
			local obj = self:AnalyzeExpression(type_exp)

			if type_exp.modifiers then
				func:SetOutputModifier(i, collect_modifiers(type_exp.modifiers))
			end

			if i == 1 and obj and obj.Type == "tuple" and #node.identifiers == 1 and not obj.Repeat then
				-- if we pass in a tuple, we want to override the return type
				-- function(): mytuple
				return obj
			else
				ret[i] = obj
			end
		end
	end

	return Tuple(ret)
end

local function has_explicit_arguments(node--[[#: FunctionNode]])
	if
		node.Type == "expression_analyzer_function" or
		node.Type == "statement_analyzer_function" or
		node.Type == "statement_local_analyzer_function" or
		node.Type == "statement_local_type_function" or
		node.Type == "expression_type_function" or
		node.Type == "expression_function_signature"
	then
		return true
	end

	if
		node.Type == "statement_function" or
		node.Type == "statement_type_function" or
		node.Type == "expression_function" or
		node.Type == "expression_short_function" or
		node.Type == "statement_local_function" or
		node.Type == "expression_type_function" or
		node.Type == "statement_local_type_function"
	then
		for i, key in ipairs(node.identifiers) do
			if key.type_expression then return true end
		end
	end

	return false
end

local function has_explicit_return_type(node--[[#: FunctionNode]])
	if node.return_types then return true end

	return false
end

return {
	AnalyzeFunction = function(self--[[#: Analyzer]], node--[[#: FunctionNode]])
		local obj = Function()
		obj:SetUpvaluePosition(scopes.IncrementUpvaluePosition(self))
		obj:SetScope(scopes.GetScope(self))
		obj:SetRuntimeEnvironment(environment.GetGlobalEnvironment(self, "runtime"))
		obj:SetTypesystemEnvironment(environment.GetGlobalEnvironment(self, "typesystem"))
		obj:SetInputIdentifiers(node.identifiers)
		analyzer_state.PushCurrentType(self, "function", obj)
		scopes.CreateAndPushFunctionScope(self, obj)
		current_environment.PushAnalyzerEnvironment(self, "typesystem")
		local input_signature, typed_self = analyze_arguments(self, node, obj)
		obj:SetInputSignature(input_signature)
		obj:SetTypedSelf(typed_self)
		obj:SetOutputSignature(analyze_return_types(self, node, obj))
		current_environment.PopAnalyzerEnvironment(self)
		scopes.PopScope(self)
		analyzer_state.PopCurrentType(self, "function")

		if
			node.Type == "expression_analyzer_function" or
			node.Type == "statement_analyzer_function" or
			node.Type == "statement_local_analyzer_function"
		then
			obj:SetAnalyzerFunction(analyzer_code.GetFunction(self, node))
		end

		if node.Type ~= "expression_function_signature" then
			obj:SetFunctionBodyNode(node)
		end

		-- a function that takes nothing, or nothing but a self that is typed, has all that it takes typed.
		-- Without a type for what it returns it is analyzed for every call, as what it returns can be
		-- more precise for the object it is called on, and that object is not checked against the typed self
		obj:SetExplicitInputSignature(
			has_explicit_arguments(node) or
			(
				(
					typed_self or
					not node.self_call
				)
				and
				#node.identifiers == 0 and
				has_explicit_return_type(node)
			)
		)
		obj:SetExplicitOutputSignature(has_explicit_return_type(node))

		if current_environment.IsRuntime(self) then analysis.AddToUnreachableCodeAnalysis(self, obj) end

		return obj
	end,
}
