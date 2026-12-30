--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
local tostring = _G.tostring
local ipairs = _G.ipairs
local pairs = _G.pairs
local setmetatable = _G.setmetatable
local table = _G.table

--[[#local type { TTuple } = require("nattlua.types.tuple")]]

--[[#local type { Node, FunctionNode } = import("~/nattlua/parser/node.lua")]]

--[[#local type { LexicalScope, Analyzer } = import("~/nattlua/analyzer/forward.lua")]]

local Tuple = require("nattlua.types.tuple").Tuple
local VarArg = require("nattlua.types.tuple").VarArg
local Any = require("nattlua.types.any").Any
local Nil = require("nattlua.types.symbol").Nil
local shared = require("nattlua.types.shared")
--
local error_messages = require("nattlua.error_messages")
local META = require("nattlua.types.base")()
-- a type of any kind, which the code tells apart by its Type
--[[#local type { TypeObject, TTable, CopyMap } = import("~/nattlua/types/type_object.lua")]]
--[[#local type TBaseType = TypeObject]]
--[[#type META.@Name = "TFunction"]]
--[[#local type TFunction = META.@SelfArgument]]
--[[#type TFunction.Type = "function"]]
-- ref and the others that are written before a parameter or a return type, and untyped for a parameter without a type
--[[#local type Modifiers = Map<|string, boolean|>]]
-- the scope of its body, set when that is analyzed
--[[#type TFunction.scope = LexicalScope | nil]]
--[[#type TFunction.InputModifiers = Map<|number, Modifiers|> | false]]
--[[#type TFunction.OutputModifiers = Map<|number, Modifiers|> | false]]
META.Type = "function"
META:IsSet("Called", false--[[# as boolean]])
-- it was only called with the reports off, like __tostring for the text of a type, so what is wrong in it is not reported yet
META:IsSet("CalledQuietly", false--[[# as boolean]])
META:GetSet("CallCount", 0)
META:IsSet("ExplicitInputSignature", false--[[# as boolean]])
META:IsSet("ExplicitOutputSignature", false--[[# as boolean]])
-- a function always has what it takes and gives, the ones made without it take and give nothing
META:GetSet("InputSignature", false--[[# as TTuple]])
META:GetSet("OutputSignature", false--[[# as TTuple]])
META:GetSet("FunctionBodyNode", false--[[# as false | FunctionNode]])
META:GetSet("Scope", false--[[# as false | LexicalScope]])
-- the globals of where the function was made, which its body has like a closure in lua has the environment of the
-- function that made it, also when what the analyzer starts new code with is a different one by then
META:GetSet("RuntimeEnvironment", false--[[# as false | TTable]])
META:GetSet("TypesystemEnvironment", false--[[# as false | TTable]])
META:GetSet("UpvaluePosition", false--[[# as false | number]])
META:GetSet("InputIdentifiers", false--[[# as false | List<|Node|>]])
META:GetSet("AnalyzerFunction", false--[[# as false | Function]])
META:IsSet("ArgumentsInferred", false--[[# as boolean]])
META:IsSet("LiteralFunction", false--[[# as boolean]])
-- a method whose self is typed by its class or contract, which does not depend on which object it is called on
META:IsSet("TypedSelf", false--[[# as boolean]])
META:GetSet("PreventInputArgumentExpansion", false)
-- called with the analyzer, which is not a type this file knows, and the arguments after a function without a body (like
-- a c function) is called
META:GetSet("AfterCall", false--[[# as false | function=(Analyzer, TTuple)>()]])
META:GetSet("InputModifiers", false--[[# as TFunction.InputModifiers]])
META:GetSet("OutputModifiers", false--[[# as TFunction.OutputModifiers]])

function META:__tostring()
	if self:IsSuppressed() then return "current_function" end

	self:PushSuppress()
	local input = self:GetInputSignature()
	local output = self:GetOutputSignature()
	local s = "function=" .. (
			input and
			tostring(input) or
			"nil"
		) .. ">" .. (
			output and
			tostring(output) or
			"nil"
		)
	self:PopSuppress()
	local limit = error_messages.type_string_limit

	if limit and #s > limit then s = s:sub(1, limit + 1) end

	return s
end

function META:IsLiteral()--[[#: boolean]]
	return true
end

local context = require("nattlua.analyzer.context")
local current_environment = require("nattlua.analyzer.base.current_environment")
-- what a function says of itself in the typesystem is what it takes and gives, and how many times it
-- was called. What else it has is what the analyzer keeps to analyze it, which is not types
local special_fields = {CallCount = true, InputSignature = true, OutputSignature = true}

function META:Get(key--[[#: TBaseType]])--[[#: (TBaseType, nil) | (false, Reason)]]
	if
		key.Type == "string" and
		key:IsLiteral() and
		(
			key
		):GetData():sub(1, 1) == "@"
	then
		local a = context:GetCurrentAnalyzer()

		if a and current_environment.GetCurrentAnalyzerEnvironment(a) == "typesystem" then
			local name = key:GetData():sub(2)
			-- the getter that is told by the name, what it gives is made a type of
			local func = special_fields[name] and self["Get" .. name]--[[# as function=(TFunction)>(number | TTuple) | nil]]

			if not func then
				return false, error_messages.unknown_special_field(key)
			end

			-- lua_functions requires the types, so it can not be required at the top
			return require("nattlua.analyzer.base.lua_functions").LuaTypesToTuple({func(self) or Nil()}):GetFirstValue()
		end
	end

	return false, error_messages.undefined_get(self, key)
end

local function copy_val(val--[[#: TBaseType | false]], map--[[#: CopyMap]], copy_tables--[[#: boolean | nil]])
	if not val then return val end

	-- if it's already copied
	if map[val] then return map[val] end

	map[val] = val:Copy(map, copy_tables)
	return map[val]
end

function META:Copy(map--[[#: CopyMap | nil]], copy_tables--[[#: boolean | nil]])--[[#: TFunction]]
	map = map or {}
	local existing = map[self]

	if existing then return existing--[[# as TFunction]] end

	local copy = META.New()
	map[self] = copy

	do
		local input = self.InputSignature
		local mapped = map[input]

		if mapped then
			copy.InputSignature = mapped--[[# as TTuple]]
		else
			local input_copy = input:Copy(map, copy_tables)
			map[input] = input_copy
			copy.InputSignature = input_copy
		end
	end

	do
		local output = self.OutputSignature
		local mapped = map[output]

		if mapped then
			copy.OutputSignature = mapped--[[# as TTuple]]
		else
			local output_copy = output:Copy(map, copy_tables)
			map[output] = output_copy
			copy.OutputSignature = output_copy
		end
	end

	copy.UpvaluePosition = self.UpvaluePosition
	copy.AnalyzerFunction = self.AnalyzerFunction
	copy.Scope = self.Scope
	copy.RuntimeEnvironment = self.RuntimeEnvironment
	copy.TypesystemEnvironment = self.TypesystemEnvironment
	copy.FunctionBodyNode = self.FunctionBodyNode
	copy.InputIdentifiers = self.InputIdentifiers
	copy.Called = self.Called
	copy.CalledQuietly = self.CalledQuietly
	copy.ExplicitInputSignature = self.ExplicitInputSignature
	copy.ExplicitOutputSignature = self.ExplicitOutputSignature
	copy.ArgumentsInferred = self.ArgumentsInferred
	copy.PreventInputArgumentExpansion = self.PreventInputArgumentExpansion
	copy.AfterCall = self.AfterCall
	copy.LiteralFunction = self.LiteralFunction
	copy.TypedSelf = self.TypedSelf
	copy.InputModifiers = self.InputModifiers
	copy.OutputModifiers = self.OutputModifiers
	return copy
end

function META:CopyForReturn(map--[[#: CopyMap | nil]])--[[#: TFunction]]
	map = map or {}
	local existing = map[self]

	if existing then return existing--[[# as TFunction]] end

	local copy = META.New()
	map[self] = copy

	do
		local input = self.InputSignature
		local mapped = map[input]

		if mapped then
			copy.InputSignature = mapped--[[# as TTuple]]
		else
			copy.InputSignature = input:CopyForReturn(map)
		end
	end

	do
		local output = self.OutputSignature
		local mapped = map[output]

		if mapped then
			copy.OutputSignature = mapped--[[# as TTuple]]
		else
			copy.OutputSignature = output:CopyForReturn(map)
		end
	end

	copy.UpvaluePosition = self.UpvaluePosition
	copy.AnalyzerFunction = self.AnalyzerFunction
	copy.Scope = self.Scope
	copy.RuntimeEnvironment = self.RuntimeEnvironment
	copy.TypesystemEnvironment = self.TypesystemEnvironment
	copy.FunctionBodyNode = self.FunctionBodyNode
	copy.InputIdentifiers = self.InputIdentifiers
	copy.Called = self.Called
	copy.CalledQuietly = self.CalledQuietly
	copy.ExplicitInputSignature = self.ExplicitInputSignature
	copy.ExplicitOutputSignature = self.ExplicitOutputSignature
	copy.ArgumentsInferred = self.ArgumentsInferred
	copy.PreventInputArgumentExpansion = self.PreventInputArgumentExpansion
	copy.AfterCall = self.AfterCall
	copy.LiteralFunction = self.LiteralFunction
	copy.TypedSelf = self.TypedSelf
	copy.InputModifiers = self.InputModifiers
	copy.OutputModifiers = self.OutputModifiers
	return copy
end

function META.IsCallbackSubsetOf(a--[[#: TFunction]], b--[[#: TFunction]])
	if
		(
			not b:IsCalled() and
			not b:IsExplicitOutputSignature()
		)
		or
		(
			not a:IsCalled() and
			not a:IsExplicitOutputSignature()
		)
	then
		return true
	end

	local a_input = a:GetInputSignature()
	local b_input = b:GetInputSignature()


	local ok, reason = shared.IsSubsetOf(a_input, b_input, nil, a_input:GetMinimumLength())

	if not ok then
		return false,
		error_messages.because(error_messages.subset(a_input, b_input), reason)
	end

	local a_output = a:GetOutputSignature()
	local b_output = b:GetOutputSignature()


	local ok, reason = shared.IsSubsetOf(a_output, b_output)

	if not ok then
		return false,
		error_messages.because(error_messages.subset(a_output, b_output), reason)
	end

	return true
end

-- what it is depends on what it is called with: a ref parameter or return, or type parameters (function<|T|>(x: T)).
-- A parameter without a type is ref too, which declared_only leaves out
function META:HasReferenceTypes(declared_only--[[#: boolean | nil]])
	local node = self:GetFunctionBodyNode()

	if
		node and
		node.Type ~= "expression_short_function" and
		node.identifiers_typesystem
	then
		return true
	end

	if self.InputModifiers then
		for _, modifiers in pairs(self.InputModifiers) do
			if modifiers.ref and not (declared_only and modifiers.untyped) then return true end
		end
	end

	local output = self:GetOutputSignature()

	if output then
		for i in ipairs(output:GetData()) do
			if self:IsOutputModifier(i, "ref") then return true end
		end
	end

	return false
end

-- a parameter written without a type, which is ref any until a contract says what it is
function META:IsInputUntyped(index--[[#: number]])--[[#: boolean]]
	return self.InputModifiers and
		self.InputModifiers[index] and
		self.InputModifiers[index].untyped or
		false
end

-- the parameters without a type get what the contract a function is given to says they are
function META:SetInferredInputSignature(input--[[#: TTuple]])
	self:SetInputSignature(input)

	if not self.InputModifiers then return end

	local out = false--[[# as false | Map<|number, Modifiers|>]]

	for index, modifiers in pairs(self.InputModifiers) do
		if not modifiers.untyped then
			out = out or {}
			out[index] = modifiers
		end
	end

	self.InputModifiers = out
end

function META:SetInputModifier(index--[[#: number]], modifiers--[[#: Modifiers]])
	local map = self.InputModifiers or {}--[[# as Map<|number, Modifiers|>]]
	self.InputModifiers = map
	map[index] = modifiers
end

function META:SetOutputModifier(index--[[#: number]], modifiers--[[#: Modifiers]])
	local map = self.OutputModifiers or {}--[[# as Map<|number, Modifiers|>]]
	;self.OutputModifiers = map
	map[index] = modifiers
end

function META:IsInputModifier(index--[[#: number]], modifier--[[#: string]])--[[#: boolean]]
	if not self.InputModifiers then return false end

	if not self.InputModifiers[index] then return false end

	return self.InputModifiers[index][modifier] == true
end

function META:IsOutputModifier(index--[[#: number]], modifier--[[#: string]])--[[#: boolean]]
	if not self.OutputModifiers then return false end

	if not self.OutputModifiers[index] then return false end

	return self.OutputModifiers[index][modifier] == true
end

function META.New(input--[[#: TTuple | nil]], output--[[#: TTuple | nil]])
	return META.NewObject{
		TruthyFalsy = "truthy",
		Type = "function",
		Called = false,
		CalledQuietly = false,
		CallCount = 0,
		Hash = false,
		ExplicitInputSignature = false,
		ExplicitOutputSignature = false,
		ArgumentsInferred = false,
		PreventInputArgumentExpansion = false,
		AfterCall = false,
		InputSignature = input or Tuple(),
		OutputSignature = output or Tuple(),
		AnalyzerFunction = false,
		FunctionBodyNode = false,
		Upvalue = false,
		DerivedKey = false,
		UpvaluePosition = false,
		InputIdentifiers = false,
		LiteralFunction = false,
		TypedSelf = false,
		Scope = false,
		InputModifiers = false,
		OutputModifiers = false,
		Data = false,
	}
end

return {
	TFunction = TFunction,
	Function = META.New,
	AnyFunction = function()
		return META.New(
			Tuple{VarArg(Any())}--[[# as TTuple]],
			Tuple{VarArg(Any())}--[[# as TTuple]]
		)
	end,
	LuaTypeFunction = function(
		lua_function--[[#: Function]],
		arg--[[#: List<|TBaseType|>]],
		ret--[[#: List<|TBaseType|>]]
	)
		local self = META.New(Tuple(arg), Tuple(ret))
		self:SetAnalyzerFunction(lua_function)
		return self
	end,
}
