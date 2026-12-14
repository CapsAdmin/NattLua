--[[#local type { TupleSource } = require("nattlua.analyzer.mutator")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TFunction, TTable } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
local type = type
local ipairs = ipairs
local tostring = tostring
local GetMutatedUpvalue = require("nattlua.analyzer.mutator_helpers").GetMutatedUpvalue
local MutateUpvalue = require("nattlua.analyzer.mutator_helpers").MutateUpvalue
local LexicalScope = require("nattlua.analyzer.base.lexical_scope").New
local Table = require("nattlua.types.table").Table
local LString = require("nattlua.types.string").LString
local table = _G.table
local table_remove = _G.table.remove
local table_insert = _G.table.insert
local error_messages = require("nattlua.error_messages")
return function(META--[[#: ref any]])
	require("nattlua.other.context_mixin")(META)

	META:AddInitializer(function(self)
		self.default_environment = {
			runtime = Table(),
			typesystem = Table(),
		}
		self.environments = {runtime = {}, typesystem = {}}
		self.environments_head = {runtime = {}, typesystem = {}}
		self.scope_stack = {}
		self.environment_nodes = {}
		self.upvalue_position = 0--[[# as number]]
	end)

	function META:PushScope(scope--[[#: LexicalScope]])--[[#: LexicalScope]]
		table_insert(self.scope_stack, self.scope)
		self.scope = scope
		return scope
	end

	local function store_scope(self--[[#: Analyzer]], scope--[[#: LexicalScope]])--[[#: nil]]
		local node = self:GetCurrentStatement()

		if node then
			node.scopes = node.scopes or {}
			table.insert(node.scopes, scope)
		end
	end

	function META:CreateAndPushFunctionScope(obj--[[#: TFunction]])--[[#: LexicalScope]]
		local scope = LexicalScope(obj:GetScope() or self:GetScope(), nil, obj)
		scope.CallerScope = self:GetScope()
		store_scope(self, scope)
		self:PushScope(scope)
		scope.upvalue_position = obj:GetUpvaluePosition() or self:IncrementUpvaluePosition() or 0
		return scope
	end

	function META:CreateAndPushModuleScope()--[[#: LexicalScope]]
		local scope = LexicalScope()
		store_scope(self, scope)
		self:PushScope(scope)
		scope.upvalue_position = self:IncrementUpvaluePosition() or 0
		return scope
	end

	function META:CreateAndPushScope()--[[#: LexicalScope]]
		local scope = LexicalScope(self:GetScope())
		store_scope(self, scope)
		self:PushScope(scope)
		scope.upvalue_position = self:IncrementUpvaluePosition()
		return scope
	end

	function META:PopScope()--[[#: LexicalScope]]
		local new = table_remove(self.scope_stack)--[[# as LexicalScope | nil]]
		local old = self.scope

		if new then self.scope = new end

		return old
	end

	function META:GetScope()--[[#: LexicalScope]]
		return self.scope
	end

	function META:GetScopeStack()--[[#: List<|LexicalScope|>]]
		return self.scope_stack
	end

	function META:IncrementUpvaluePosition()--[[#: number]]
		self.upvalue_position = self.upvalue_position + 1
		return self.upvalue_position
	end

	function META:CreateLocalValue(
		key--[[#: TypeObject | string]],
		obj--[[#: TypeObject]],
		const--[[#: boolean | nil]],
		node--[[#: Node | nil]],
		tuple_source--[[#: TupleSource | nil]]
	)--[[#: TUpvalue]]
		-- check for re-declaration of const variable (const keyword cannot be re-declared)
		local existing = self:FindLocalUpvalue(key)

		if
			existing and
			existing:IsImmutable() and
			existing.statement and
			existing.statement.tokens["const"]
		then
			self:Error(error_messages.const_redeclaration(key))
		end

		local upvalue = self:GetScope():CreateUpvalue(key, obj, self:GetCurrentAnalyzerEnvironment())
		upvalue.statement = self:GetCurrentStatement()
		upvalue:SetPosition(self:IncrementUpvaluePosition())
		upvalue:SetIdentifier(node)
		MutateUpvalue(self, upvalue, obj, nil, nil, tuple_source)
		upvalue:SetImmutable(const or false)

		if node then self:MapTypeToNode(upvalue, node) end

		return upvalue
	end

	function META:FindLocalUpvalue(key--[[#: TypeObject | string]], scope--[[#: LexicalScope | nil]])--[[#: TUpvalue | nil]]
		scope = scope or self:GetScope()

		return scope:FindUpvalue(key, self:GetCurrentAnalyzerEnvironment())
	end

	function META:GetLocalOrGlobalValue(key--[[#: TypeObject]], scope--[[#: LexicalScope | nil]])--[[#: (TypeObject, nil) | (false, Reason)]]
		local upvalue = self:FindLocalUpvalue(key, scope)

		if upvalue then
			if self:IsRuntime() then
				return GetMutatedUpvalue(self, upvalue) or upvalue:GetValue()
			end

			return upvalue:GetValue()
		end

		-- look up in parent if not found
		if self:IsRuntime() then
			local g = self:GetGlobalEnvironment(self:GetCurrentAnalyzerEnvironment())
			local val, err = g:Get(key)

			if not val then
				self:PushAnalyzerEnvironment("typesystem")
				local val, err = self:GetLocalOrGlobalValue(key)
				self:PopAnalyzerEnvironment()
				return val, err
			end

			return self:IndexOperator(g, key)
		end

		return self:IndexOperator(self:GetGlobalEnvironment(self:GetCurrentAnalyzerEnvironment()), key)
	end

	-- a table the tests set to see which globals the analyzed code makes, there is none outside of the tests
local TEST_GARBAGE = _G.TEST_GARBAGE--[[# as any]]

	function META:SetLocalOrGlobalValue(
		key--[[#: TypeObject]],
		val--[[#: TypeObject]],
		scope--[[#: LexicalScope | nil]],
		node--[[#: Node | nil]],
		tuple_source--[[#: TupleSource | nil]]
	)--[[#: TypeObject | TUpvalue | nil]]
		local upvalue = self:FindLocalUpvalue(key, scope)

		if upvalue then
			if upvalue:IsImmutable() then
				return self:Error(error_messages.const_assignment(key))
			end

			MutateUpvalue(self, upvalue, val, nil, nil, tuple_source)
			upvalue:SetValue(val)
			return upvalue
		end

		local g = self:GetGlobalEnvironment(self:GetCurrentAnalyzerEnvironment())

		if not g then
			self:FatalError("tried to set environment value outside of Push/Pop/Environment")
		end

		if self:IsRuntime() then
			self:Warning(error_messages.global_assignment(key, val), node or self:GetCurrentStatement())
		elseif TEST_GARBAGE then
			TEST_GARBAGE[key] = val
		end

		self:NewIndexOperator(g, key, val)
		return val
	end

	do -- environment
		do
			function META:SetEnvironmentOverride(node--[[#: Node]], obj--[[#: TypeObject]], env--[[#: "runtime" | "typesystem"]])--[[#: nil]]
				node.environments_override = node.environments_override or {}
				node.environments_override[env] = obj
			end

			function META:GetGlobalEnvironmentOverride(node--[[#: Node]], env--[[#: "runtime" | "typesystem"]])--[[#: TypeObject | nil]]
				if node.environments_override then return node.environments_override[env] end
			end
		end

		do
			function META:SetDefaultEnvironment(obj--[[#: TypeObject]], env--[[#: "runtime" | "typesystem"]])--[[#: nil]]
				self.default_environment[env] = obj
			end

			function META:GetDefaultEnvironment(env--[[#: "runtime" | "typesystem"]])--[[#: TypeObject]]
				return self.default_environment[env]
			end
		end

		do
			local push_runtime, get_runtime, get_offset_runtime, pop_runtime = META:SetupContextValue("global_environment_runtime")
			local push_typesystem, get_typesystem, get_offset_typesystem, pop_typesystem = META:SetupContextValue("global_environment_typesystem")
			local push_nodes, get_nodes, get_offset_nodes, pop_nodes = META:SetupContextValue("global_environment_nodes")

			function META:PushGlobalEnvironment(node--[[#: Node]], obj--[[#: TypeObject]], env--[[#: "runtime" | "typesystem"]])--[[#: nil]]
				node.environments = node.environments or {}
				node.environments[env] = obj

				if env == "runtime" then
					push_runtime(self, obj)
				else
					push_typesystem(self, obj)
				end

				push_nodes(self, node)
			end

			function META:PopGlobalEnvironment(env--[[#: "runtime" | "typesystem"]])--[[#: nil]]
				if env == "runtime" then
					pop_runtime(self)
				else
					pop_typesystem(self)
				end

				pop_nodes(self)
			end

			function META:GetGlobalEnvironment(env--[[#: "runtime" | "typesystem"]])--[[#: TypeObject]]
				local g

				if env == "runtime" then
					g = get_runtime(self)
				else
					g = get_typesystem(self)
				end

				g = g or self:GetDefaultEnvironment(env)
				local node = get_nodes(self)

				if node and node.environments_override and node.environments_override[env] then
					g = node.environments_override[env]
				end

				return g
			end
		end
	end
end
