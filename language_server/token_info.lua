--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]
-- what the language server shows of a token, which is told by the nodes it is in and the types the analyzer gave them
local runtime_syntax = require("nattlua.syntax.runtime")
local node_results = require("nattlua.analyzer.base.node_results")
local typesystem_syntax = require("nattlua.syntax.typesystem")
local ipairs = _G.ipairs
local table_insert = _G.table.insert
local M = {}

-- a file that was not analyzed has no analyzer, and nothing in it has a type
local function types_of(analyzer--[[#: Analyzer | nil]], node--[[#: Node | Token]])--[[#: List<|TypeObject | TUpvalue|>]]
	if not analyzer then return {} end

	return node_results.GetAssociatedTypes(analyzer, node)
end

-- the types that the nodes around the token have, the nodes around it, and the scope of the nearest node that has one
function M.FindType(analyzer--[[#: Analyzer | nil]], token--[[#: Token]])--[[#: List<|TypeObject | TUpvalue|>, List<|Node|>, LexicalScope | nil]]
	local found_parents = {}--[[# as List<|Node|>]]

	do
		local node = token.parent

		while node do
			table_insert(found_parents, node)
			node = node.parent
		end
	end

	local scope

	if analyzer then
		for _, node in ipairs(found_parents) do
			scope = node_results.GetScope(analyzer, node)

			if scope then break end
		end
	end

	local types = {}--[[# as List<|TypeObject | TUpvalue|>]]

	for _, node in ipairs(found_parents) do
		local found = false--[[# as boolean]]

		for _, obj in ipairs(types_of(analyzer, node)) do
			if
				(
					obj.Type == "string" or
					obj.Type == "number"
				)
				and
				tostring(obj:GetData()) == token:GetValueString()
			then

			else
				table_insert(types, obj)
				found = true
			end
		end

		if (found--[[# as boolean]]) then break end
	end

	return types, found_parents, scope
end

function M.FindUpvalue(analyzer--[[#: Analyzer | nil]], token--[[#: Token]])--[[#: TUpvalue | nil]]
	local node = token--[[# as false | Token | Node]]

	while node do
		local types = types_of(analyzer, node)

		if #types > 0 then
			for i = #types, 1, -1 do
				local v = types[i]
				-- not the variable of a value, which can be the one it was given from (foo = x has the value of x)
				if v.Type == "upvalue" then return v end
			end
		end

		node = node.parent
	end
end

function M.IsUnreachable(analyzer--[[#: Analyzer | nil]], token--[[#: Token]])--[[#: boolean]]
	if not analyzer then return false end

	local parent = token.parent

	while parent do
		if node_results.GetUnreachable(analyzer, parent) == true then return true end

		parent = parent.parent
	end

	return false
end

function M.GetMainType(analyzer--[[#: Analyzer | nil]], token--[[#: Token]])--[[#: TypeObject | TUpvalue | nil]]
	local obj = M.FindType(analyzer, token)[1]

	if not obj then return end

	if obj.Type == "tuple" and obj:HasOneValue() then
		return obj:GetFirstValue() or nil
	elseif obj.Type == "union" and obj:GetCardinality() == 1 then
		obj = obj:GetData()[1]
	end

	return obj
end

function M.IsKeyword(token--[[#: Token]])--[[#: boolean]]
	if token.c_keyword then return true end

	if
		token.parent and
		(
			runtime_syntax:IsNonStandardKeyword(token) or
			typesystem_syntax:IsNonStandardKeyword(token)
		)
		and
		-- check if it's used in a statement, because foo.>>continue<< = true should not highlight as a keyword
		token.parent:IsStatement()
	then
		return true
	end

	if runtime_syntax:IsKeyword(token) or typesystem_syntax:IsKeyword(token) then
		return true
	end

	if token.parent then
		if
			token.parent.Type == "expression_value" and
			token.parent.parent.Type == "expression_binary_operator" and
			(
				token.parent.parent.value and
				token.parent.parent.value.sub_type == "." or
				token.parent.parent.value.sub_type == ":"
			)
		then
			if token:ValueEquals("@") then return true end
		end
	end

	return false
end

function M.IsKeywordValue(token--[[#: Token]])--[[#: boolean]]
	if runtime_syntax:IsKeywordValue(token) or typesystem_syntax:IsKeywordValue(token) then
		return true
	end

	return false
end

function M.IsSymbol(analyzer--[[#: Analyzer | nil]], token--[[#: Token]])--[[#: boolean]]
	-- true, false, nil
	if runtime_syntax:IsKeywordValue(token) or typesystem_syntax:IsKeywordValue(token) then
		return true
	end

	local obj = M.GetMainType(analyzer, token)

	if obj then
		if obj.Type == "symbol" then return true end

		if obj.Type == "union" and obj:IsTypeExceptNil("symbol") then
			return true
		end
	end

	return false
end

function M.IsOperator(token--[[#: Token]])--[[#: boolean]]
	if
		(
			token.type == "symbol" and
			(
				token.sub_type == (
					"."
				)
				or
				token.sub_type == (
					":"
				)
				or
				token.sub_type == (
					"="
				)
			)
		)
		or
		(
			token.type == "letter" and
			(
				token.sub_type == (
					"or"
				)
				or
				token.sub_type == (
					"and"
				)
				or
				token.sub_type == (
					"not"
				)
			)
		)
		or
		runtime_syntax:GetTokenType(token):find("operator", nil, true) or
		typesystem_syntax:GetTokenType(token):find("operator", nil, true)
	then
		return true
	end

	return false
end

function M.IsNumber(analyzer--[[#: Analyzer | nil]], token--[[#: Token]])--[[#: boolean]]
	if token.type == "number" then return true end

	local obj = M.GetMainType(analyzer, token)

	if obj then
		if obj.Type == "number" or obj.Type == "range" then return true end

		if
			obj.Type == "union" and
			(
				obj:IsTypeExceptNil("number") or
				obj:IsTypeExceptNil("range")
			)
		then
			return true
		end
	end

	return false
end

function M.IsString(analyzer--[[#: Analyzer | nil]], token--[[#: Token]])--[[#: boolean]]
	if token.type == "string" then return true end

	local obj = M.GetMainType(analyzer, token)

	if obj then
		if obj.Type == "string" then return true end

		if obj.Type == "union" and obj:IsTypeExceptNil("string") then
			return true
		end
	end

	return false
end

function M.IsAny(analyzer--[[#: Analyzer | nil]], token--[[#: Token]])--[[#: boolean]]
	local obj = M.GetMainType(analyzer, token)

	if obj and obj.Type == "any" then return true end

	return false
end

function M.IsFunction(analyzer--[[#: Analyzer | nil]], token--[[#: Token]])--[[#: boolean]]
	if
		token.type == "letter" and
		token.parent and
		token.parent.Type:find("function", nil, true)
	then

	--return true
	end

	local obj = M.GetMainType(analyzer, token)

	if obj then
		if obj.Type == "function" then return true end

		if obj.Type == "union" and obj:IsTypeExceptNil("function") then
			return true
		end
	end

	return false
end

function M.IsTable(analyzer--[[#: Analyzer | nil]], token--[[#: Token]])--[[#: boolean]]
	local obj = M.GetMainType(analyzer, token)

	if obj and obj.Type == "table" then return true end

	return false
end

function M.IsOtherType(analyzer--[[#: Analyzer | nil]], token--[[#: Token]])--[[#: boolean]]
	if token.parent and token.parent.standalone_letter then
		if token.parent.environment == "typesystem" then return true end

		return false
	end

	if token.parent and token.parent.is_identifier then
		if token.parent.environment == "typesystem" then return true end

		return false
	end

	local obj = M.GetMainType(analyzer, token)

	if obj and (obj.Type == "tuple" or (obj.Type == "union" and obj:IsEmpty())) then
		return true
	end

	return false
end

return M
