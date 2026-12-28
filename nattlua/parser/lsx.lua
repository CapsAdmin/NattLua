--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
local table_insert = _G.table.insert
return function(META--[[#: ref any]])
	function META:ParseLSXExpression()--[[#: Node | nil]]
		if not (self:IsToken("<") and not self:IsTokenOffset("local", -1)) then
			return
		end

		local node = self:StartNode("expression_lsx")
		node:SetToken("<", self:ExpectToken("<"))
		local tag = self:ParseFunctionNameIndex()

		if not tag then
			self:ErrorExpected("a tag name")
			return self:ErrorExpression()
		end

		node.tag = tag
		node.props = {}
		node.children = {}

		for _ = self:GetPosition(), self:GetLength() do
			if self:IsToken("{") and self:IsTokenOffset("...", 1) then
				local left = self:ExpectToken("{")
				local spread = self:read_table_spread()

				if not spread then
					self:Error("expected table spread")
					return self:ErrorExpression()
				end

				local right = self:ExpectToken("}")
				spread:SetToken("{", left)
				spread:SetToken("}", right)
				table_insert(node.props, spread)
			elseif self:IsTokenType("letter") and self:IsTokenOffset("=", 1) then
				if self:IsTokenOffset("{", 2) then
					local keyval = self:StartNode("sub_statement_table_key_value")
					keyval:SetToken("identifier", self:ExpectTokenType("letter"))
					keyval:SetToken("=", self:ExpectToken("="))
					keyval:SetToken("{", self:ExpectToken("{"))
					keyval.value_expression = self:ExpectRuntimeExpression()
					keyval:SetToken("}", self:ExpectToken("}"))
					keyval = self:EndNode(keyval)
					table_insert(node.props, keyval)
				elseif self:IsTokenTypeOffset("string", 2) or self:IsTokenType("number", 2) then
					local keyval = self:StartNode("sub_statement_table_key_value")
					keyval:SetToken("identifier", self:ExpectTokenType("letter"))
					keyval:SetToken("=", self:ExpectToken("="))
					local value = self:ParseKeywordValueTypeExpression()

					if not value then
						self:ErrorExpected("a value")
						value = self:ErrorExpression()
					end

					keyval.value_expression = value
					keyval = self:EndNode(keyval)
					table_insert(node.props, keyval)
				else
					self:Error("expected = { or = string or = number got " .. self:GetTokenOffset(3).type)
					local keyval = self:StartNode("sub_statement_table_key_value")
					keyval:SetToken("identifier", self:NewToken("letter", "_"))
					keyval:SetToken("=", self:NewToken("symbol", "="))
					keyval.value_expression = self:ErrorExpression()
					keyval = self:EndNode(keyval)
					table_insert(node.props, keyval)
				end
			else
				break
			end
		end

		if self:IsToken("/") then
			node:SetToken("/", self:ExpectToken("/"))
			node:SetToken(">", self:ExpectToken(">"))
			node = self:EndNode(node)
			return node
		end

		node:SetToken(">", self:ExpectToken(">"))

		for _ = self:GetPosition(), self:GetLength() do
			if self:IsToken("{") then
				local left = self:ExpectToken("{")
				local child = self:ExpectRuntimeExpression()
				child:SetToken("lsx{", left)
				table_insert(node.children, child)
				child:SetToken("lsx}", self:ExpectToken("}"))
			end

			for _ = self:GetPosition(), self:GetLength() do
				if self:IsToken("<") and self:IsTokenTypeOffset("letter", 1) then
					local child = self:ParseLSXExpression()

					if child then table_insert(node.children, child) end
				else
					break
				end
			end

			if self:IsToken("<") and self:IsTokenOffset("/", 1) then break end

			do
				local string_node = self:StartNode("expression_value")
				string_node.value = self:ExpectTokenType("string")
				string_node = self:EndNode(string_node)
				table_insert(node.children, string_node)
			end
		end

		node:SetToken("<2", self:ExpectToken("<"))
		node:SetToken("/", self:ExpectToken("/"))
		node:SetToken("type2", self:ExpectTokenType("letter"))
		node:SetToken(">2", self:ExpectToken(">"))
		node = self:EndNode(node)
		return node
	end
end
