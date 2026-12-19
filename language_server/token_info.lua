--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]
-- what the language server shows of a token, which is told by the nodes it is in and the types the analyzer gave them
local runtime_syntax = require("nattlua.syntax.runtime")
local typesystem_syntax = require("nattlua.syntax.typesystem")
local ipairs = _G.ipairs
local table_insert = _G.table.insert
local M = {}

-- the types that the nodes around the token have, the nodes around it, and the scope of the nearest node that has one
function M.FindType(token--[[#: Token]])--[[#: List<|any|>, List<|any|>, any]]
	local found_parents = {}

	do
		local node = token.parent

		while node do
			table_insert(found_parents, node)
			node = node.parent
		end
	end

	local scope

	for _, node in ipairs(found_parents) do
		if node.scope then
			scope = node.scope

			break
		end
	end

	local types = {}

	for _, node in ipairs(found_parents) do
		local found = false--[[# as boolean]]

		if node.GetAssociatedTypes then
			for _, obj in ipairs(node:GetAssociatedTypes()) do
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
		end

		if (found--[[# as boolean]]) then break end
	end

	return types, found_parents, scope
end

function M.FindUpvalue(token--[[#: Token]])
	local node = token--[[# as any]]

	while node do
		local types = node:GetAssociatedTypes()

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

function M.IsUnreachable(token--[[#: Token]])--[[#: boolean]]
	local parent = token.parent

	while parent do
		if parent.IsUnreachable and parent:IsUnreachable() then return true end

		parent = parent.parent
	end

	return false
end

function M.GetMainType(token--[[#: Token]])--[[#: any]]
	local obj = M.FindType(token)[1]

	if not obj then return end

	if obj.Type == "tuple" and obj:HasOneValue() then
		obj = obj:GetFirstValue()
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

function M.IsSymbol(token--[[#: Token]])--[[#: boolean]]
	-- true, false, nil
	if runtime_syntax:IsKeywordValue(token) or typesystem_syntax:IsKeywordValue(token) then
		return true
	end

	local obj = M.GetMainType(token)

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

function M.IsNumber(token--[[#: Token]])--[[#: boolean]]
	if token.type == "number" then return true end

	local obj = M.GetMainType(token)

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

function M.IsString(token--[[#: Token]])--[[#: boolean]]
	if token.type == "string" then return true end

	local obj = M.GetMainType(token)

	if obj then
		if obj.Type == "string" then return true end

		if obj.Type == "union" and obj:IsTypeExceptNil("string") then
			return true
		end
	end

	return false
end

function M.IsAny(token--[[#: Token]])--[[#: boolean]]
	local obj = M.GetMainType(token)

	if obj and obj.Type == "any" then return true end

	return false
end

function M.IsFunction(token--[[#: Token]])--[[#: boolean]]
	if
		token.type == "letter" and
		token.parent and
		token.parent.Type:find("function", nil, true)
	then

	--return true
	end

	local obj = M.GetMainType(token)

	if obj then
		if obj.Type == "function" then return true end

		if obj.Type == "union" and obj:IsTypeExceptNil("function") then
			return true
		end
	end

	return false
end

function M.IsTable(token--[[#: Token]])--[[#: boolean]]
	local obj = M.GetMainType(token)

	if obj and obj.Type == "table" then return true end

	return false
end

function M.IsOtherType(token--[[#: Token]])--[[#: boolean]]
	if token.parent and token.parent.standalone_letter then
		if token.parent.environment == "typesystem" then return true end

		return false
	end

	if token.parent and token.parent.is_identifier then
		if token.parent.environment == "typesystem" then return true end

		return false
	end

	local obj = M.GetMainType(token)

	if obj and (obj.Type == "tuple" or (obj.Type == "union" and obj:IsEmpty())) then
		return true
	end

	return false
end

return M
