--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]

--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]

--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]

--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]

-- what an analyzer found out about the nodes and tokens it analyzed. It is kept by the analyzer and not on the
-- nodes, so a syntax tree is the same data whatever analyzed it, and nodes that are shared between analyses (the
-- ones of the base environment) do not keep what each of them found
local ipairs = _G.ipairs
local setmetatable = _G.setmetatable
local assert = _G.assert
local node_results = {}

do
	local STRING_TYPE = {}
	local NUMBER_TYPE = {}
	local NAN_TYPE = {}
	local ANY_TYPE = {}
	local SETS_FROM = 8
	--[[#local type TypeKey = string | number | TypeObject | TUpvalue | {Type = "true" | "false" | "nil"} | {}]]
	-- the types of a long list by their key, which a short list is searched for instead
	local sets = setmetatable({}--[[# as Map<|List<|TypeObject | TUpvalue|>, Map<|TypeKey, true|>|>]], {__mode = "k"})
	local no_types = {}

	-- a type is associated once: literals by their value, others by themselves
	local function type_key(obj--[[#: TypeObject | TUpvalue]])--[[#: TypeKey]]
		if obj.Type == "symbol" then
			return obj.Data
		elseif obj.Type == "string" then
			return obj.Data or STRING_TYPE
		elseif obj.Type == "number" then
			local data = obj.Data

			if not data then return NUMBER_TYPE end

			if data ~= data then return NAN_TYPE end

			return data
		elseif obj.Type == "any" then
			return ANY_TYPE
		end

		return obj
	end

	-- the types of a node are one type, which most have, or a list of them
	function node_results.AssociateType(self--[[#: Analyzer]], node--[[#: Node | Token]], obj--[[#: TypeObject | TUpvalue]])
		local node_types = self.node_types
		local types = node_types[node]

		if not types then
			node_types[node] = obj
			return
		end

		local key = type_key(obj)

		-- a type object has a Type, a list of them has not
		if types.Type then
			if type_key(types) == key then return end

			node_types[node] = {types, obj}
			return
		end

		local len = #types

		if len < SETS_FROM then
			for _, other in ipairs(types) do
				if type_key(other) == key then return end
			end

			types[len + 1] = obj

			if len + 1 == SETS_FROM then
				local set = {}

				for _, other in ipairs(types) do
					set[type_key(other)] = true
				end

				sets[types] = set
			end

			return
		end

		local set = assert(sets[types])

		if set[key] then return end

		set[key] = true
		types[len + 1] = obj
	end

	function node_results.GetAssociatedTypes(self--[[#: Analyzer]], node--[[#: Node | Token]])--[[#: List<|TypeObject | TUpvalue|>]]
		local types = self.node_types[node]

		if not types then return no_types end

		if types.Type then return {types} end

		return types
	end

	-- a name also has its variable among its types, which is not a type
	function node_results.GetLastAssociatedType(self--[[#: Analyzer]], node--[[#: Node]])--[[#: TypeObject | nil]]
		local types = self.node_types[node]

		if not types then return nil end

		if types.Type then return types.Type ~= "upvalue" and types or nil end

		for i = #types, 1, -1 do
			local obj = types[i]

			if obj.Type ~= "upvalue" then return obj end
		end

		return nil
	end
end

-- the scope a node was analyzed in, the last time it was
function node_results.SetScope(self--[[#: Analyzer]], node--[[#: Node]], scope--[[#: LexicalScope]])
	self.node_scopes[node] = scope
end

function node_results.GetScope(self--[[#: Analyzer]], node--[[#: Node]])--[[#: LexicalScope | nil]]
	return self.node_scopes[node]
end

-- the scopes that were made while a statement was analyzed
function node_results.AddStatementScope(self--[[#: Analyzer]], statement--[[#: Node]], scope--[[#: LexicalScope]])
	local list = self.statement_scopes[statement]

	if not list then
		list = {}
		self.statement_scopes[statement] = list
	end

	list[#list + 1] = scope
end

function node_results.GetStatementScopes(self--[[#: Analyzer]], statement--[[#: Node]])--[[#: List<|LexicalScope|> | nil]]
	return self.statement_scopes[statement]
end

-- nil until it is known, true when the statement is never reached and false when it is
function node_results.SetUnreachable(self--[[#: Analyzer]], statement--[[#: Node]], unreachable--[[#: boolean]])
	self.unreachable_statements[statement] = unreachable
end

function node_results.GetUnreachable(self--[[#: Analyzer]], statement--[[#: Node]])--[[#: boolean | nil]]
	return self.unreachable_statements[statement]
end

return node_results
