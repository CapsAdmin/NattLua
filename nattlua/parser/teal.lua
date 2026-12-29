--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]

--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]

-- Teal syntax, parsed as it is written: types are expression_teal_type nodes that hold a TealType, declarations
-- are statement_teal_type, statement_teal_macroexp and statement_teal_global, x is T is expression_teal_is.
-- nattlua/parser/teal_translate.lua turns them into NattLua.
--[[#local type { TealType, TealTypeArg } = import("~/nattlua/parser/node.lua")]]
local table_insert = _G.table.insert
local ipairs = _G.ipairs
local assert = _G.assert
local record_keywords = {
	record = "record",
	interface = "interface",
	enum = "enum",
}--[[# as Map<|string, "record" | "interface" | "enum"|>]]
return function(META--[[#: ref any]])
	-- <A<B>> is lexed as < A < B >>, the first > of >> closes B
	function META:ExpectTealClosingAngle()
		if self:IsToken(">>") then
			local tk = self:GetToken()
			tk:ReplaceValue(">")
			return
		end

		self:ExpectToken(">")
	end

	function META:IsTealClosingAngle()
		return self:IsToken(">") or self:IsToken(">>")
	end

	function META:ReadTealTypeArguments()--[[#: List<|TealTypeArg|>]]
		local list = {}
		self:ExpectToken("<")

		for _ = self:GetPosition(), self:GetLength() do
			local name = self:ExpectTokenType("letter"):GetValueString()
			local constraint

			if self:IsTokenValue("is") then
				self:ExpectTokenValue("is")
				constraint = self:ReadTealNominal()
			end

			table_insert(list, {name = name, constraint = constraint})

			if not self:IsToken(",") then break end

			self:ExpectToken(",")
		end

		self:ExpectTealClosingAngle()
		return list
	end

	function META:ReadTealNominal()--[[#: TealType]]
		local token = self:GetToken()
		local names = {self:ExpectTokenType("letter"):GetValueString()}

		while self:IsToken(".") and self:IsTokenTypeOffset("letter", 1) do
			self:ExpectToken(".")
			table_insert(names, self:ExpectTokenType("letter"):GetValueString())
		end

		local args

		if self:IsToken("<") then
			self:ExpectToken("<")
			args = {}

			for _ = self:GetPosition(), self:GetLength() do
				table_insert(args, self:ReadTealType())

				if not self:IsToken(",") then break end

				self:ExpectToken(",")
			end

			self:ExpectTealClosingAngle()
		end

		return {kind = "nominal", names = names, args = args, token = token}
	end

	-- the types after : of a function, the last can be T... for any number of T
	function META:ReadTealReturnTypes()--[[#: List<|TealType|>, boolean]]
		local list = {}
		local vararg = false
		local paren = false

		if self:IsToken("(") then
			self:ExpectToken("(")
			paren = true
		end

		if not (paren and self:IsToken(")")) then
			for _ = self:GetPosition(), self:GetLength() do
				table_insert(list, self:ReadTealType())

				if self:IsToken("...") then
					self:ExpectToken("...")
					vararg = true

					break
				end

				if not self:IsToken(",") then break end

				self:ExpectToken(",")
			end
		end

		if paren then self:ExpectToken(")") end

		return list, vararg
	end

	function META:ReadTealFunctionType()--[[#: TealType]]
		self:ExpectToken("function")
		local typ = {kind = "function", arguments = {}, returns = {}}

		if self:IsToken("<") then typ.typeargs = self:ReadTealTypeArguments() end

		if not self:IsToken("(") then
			typ.any = true
			return typ
		end

		self:ExpectToken("(")

		if not self:IsToken(")") then
			for _ = self:GetPosition(), self:GetLength() do
				local arg = {optional = false, vararg = false}

				if self:IsTokenType("letter") and self:IsTokenOffset("?", 1) then
					arg.name = self:ExpectTokenType("letter"):GetValueString()
					self:ExpectToken("?")
					arg.optional = true

					if self:IsToken(":") then self:ExpectToken(":") end
				elseif self:IsTokenType("letter") and self:IsTokenOffset(":", 1) then
					arg.name = self:ExpectTokenType("letter"):GetValueString()
					self:ExpectToken(":")
				elseif self:IsToken("?") then
					self:ExpectToken("?")
					arg.optional = true
				elseif self:IsToken("...") then
					self:ExpectToken("...")

					if self:IsTokenType("letter") and self:IsTokenOffset(":", 1) then
						arg.name = self:ExpectTokenType("letter"):GetValueString()
					end

					self:ExpectToken(":")
					arg.vararg = true
				end

				arg.type = self:ReadTealType()

				if self:IsToken("...") then
					self:ExpectToken("...")
					arg.vararg = true
				end

				table_insert(typ.arguments, arg)

				if not self:IsToken(",") then break end

				self:ExpectToken(",")
			end
		end

		self:ExpectToken(")")

		if self:IsToken(":") then
			self:ExpectToken(":")
			typ.returns, typ.returns_vararg = self:ReadTealReturnTypes()
		end

		return typ
	end

	function META:ReadTealBaseType()--[[#: TealType]]
		if self:IsToken("function") then return self:ReadTealFunctionType() end

		if self:IsToken("nil") then
			self:ExpectToken("nil")
			return {kind = "nil"}
		end

		if self:IsTokenValue("table") and not self:IsTokenOffset(".", 1) then
			self:ExpectTokenValue("table")
			return {kind = "table"}
		end

		if self:IsTokenType("letter") then return self:ReadTealNominal() end

		if self:IsToken("{") then
			self:ExpectToken("{")
			local first = self:ReadTealType()

			if self:IsToken(":") then
				self:ExpectToken(":")
				local value = self:ReadTealType()
				self:ExpectToken("}")
				return {kind = "map", key = first, value = value}
			end

			if self:IsToken(",") then
				local types = {first}

				while self:IsToken(",") do
					self:ExpectToken(",")
					table_insert(types, self:ReadTealType())
				end

				self:ExpectToken("}")
				return {kind = "tuple", types = types}
			end

			self:ExpectToken("}")
			return {kind = "array", element = first}
		end

		self:ErrorExpected("a type")
		self:Advance(1)
		return {kind = "nominal", names = {"any"}}
	end

	function META:ReadTealType()--[[#: TealType]]
		if self:IsToken("(") then
			self:ExpectToken("(")
			local typ = self:ReadTealType()

			if self:IsToken(",") then
				local types = {typ}

				while self:IsToken(",") do
					self:ExpectToken(",")
					table_insert(types, self:ReadTealType())
				end

				typ = {kind = "type_list", types = types}
			end

			self:ExpectToken(")")
			return typ
		end

		local typ = self:ReadTealBaseType()

		if self:IsToken("|") then
			local types = {typ}

			while self:IsToken("|") do
				self:ExpectToken("|")
				table_insert(types, self:ReadTealBaseType())
			end

			typ = {kind = "union", types = types}
		end

		return typ
	end

	function META:NewTealTypeNode(typ--[[#: TealType]], start--[[#: Token]])--[[#: Nodes["expression_teal_type"] ]]
		self.teal_used = true
		local node = self:StartNode("expression_teal_type")
		node.teal = typ
		node.code_start = start.start
		node = self:EndNode(node)
		return node
	end

	function META:ParseTealExpression()--[[#: Node]]
		local start = self:GetToken()
		return self:NewTealTypeNode(self:ReadTealType(), start)
	end

	function META:ExpectTealExpression()--[[#: Node]]
		return self:ParseTealExpression()
	end

	-- the generic parameters of a function, as the identifiers of a NattLua generic function
	function META:ParseTealFunctionTypeArguments()--[[#: List<|Nodes["expression_value"]|>]]
		local out = {}
		local start = self:GetToken()

		for _, arg in ipairs(self:ReadTealTypeArguments()) do
			local node = self:StartNode("expression_value")
			node.is_identifier = true
			node.value = self:NewToken("letter", arg.name)
			node:SetToken(":", self:NewToken("symbol", ":"))
			node.type_expression = self:NewTealTypeNode(arg.constraint or {kind = "nominal", names = {"any"}}, start)
			node = self:EndNode(node)

			if out[1] then out[#out]:SetToken(",", self:NewToken("symbol", ",")) end

			table_insert(out, node)
		end

		return out
	end

	function META:ParseTealReturnTypes()--[[#: List<|Node|>]]
		local start = self:GetToken()
		local list, vararg = self:ReadTealReturnTypes()
		local out = {}

		for i, typ in ipairs(list) do
			if vararg and i == #list then
				typ = {kind = "vararg", type = typ}
			else
				typ = {kind = "nilable", type = typ}
			end

			if out[1] then out[#out]:SetToken(",", self:NewToken("symbol", ",")) end

			table_insert(out, self:NewTealTypeNode(typ, start))
		end

		return out
	end

	function META:ParseTealIsExpression(left--[[#: Node]])--[[#: Node]]
		self.teal_used = true
		local node = self:StartNode("expression_teal_is", left)
		node:SetToken("is", self:ExpectTokenValue("is"))
		node.left = left
		left.parent = node
		local start = self:GetToken()
		node.right = self:NewTealTypeNode(self:ReadTealType(), start)
		node = self:EndNode(node)
		return node
	end

	function META:ReadTealEnumBody(node--[[#: Nodes["statement_teal_type"] ]])
		while not self:IsToken("end") and not self:IsTokenType("end_of_file") do
			table_insert(node.values, self:ExpectTokenType("string"))
		end

		self:ExpectToken("end")
	end

	function META:ReadTealRecordBody(node--[[#: Nodes["statement_teal_type"] ]])
		if self:IsToken("<") then node.typeargs = self:ReadTealTypeArguments() end

		if self:IsToken("{") then node.array = self:ReadTealBaseType() end

		if self:IsTokenValue("is") then
			self:ExpectTokenValue("is")

			for _ = self:GetPosition(), self:GetLength() do
				if self:IsToken("{") then
					node.array = self:ReadTealBaseType()
				elseif self:IsTokenValue("userdata") then
					self:ExpectTokenValue("userdata")
				else
					table_insert(node.interfaces, self:ReadTealNominal())
				end

				if not self:IsToken(",") then break end

				self:ExpectToken(",")
			end
		end

		if self:IsTokenValue("where") then
			self:ExpectTokenValue("where")
			node.where = self:ExpectRuntimeExpression(0)
		end

		while not self:IsToken("end") and not self:IsTokenType("end_of_file") do
			if self:IsTokenValue("userdata") and not self:IsTokenOffset(":", 1) then
				self:ExpectTokenValue("userdata")
			elseif self:IsToken("type") and not self:IsTokenOffset(":", 1) then
				local nested = self:StartNode("statement_teal_type")
				nested.scope = "field"
				nested.kind = "alias"
				self:ExpectToken("type")
				self:ReadTealTypeDeclaration(nested)
				nested = self:EndNode(nested)
				table_insert(node.items, nested)
			elseif self:IsTokenType("letter") and record_keywords[self:GetToken():GetValueString()] and not self:IsTokenOffset(":", 1) then
				local nested = self:StartNode("statement_teal_type")
				nested.scope = "field"
				nested.kind = assert(record_keywords[self:ParseToken():GetValueString()])
				nested.name = self:ExpectTokenType("letter"):GetValueString()

				if nested.kind == "enum" then
					self:ReadTealEnumBody(nested)
				else
					self:ReadTealRecordBody(nested)
				end

				nested = self:EndNode(nested)
				table_insert(node.items, nested)
			else
				local field = {metamethod = false}

				if self:IsTokenValue("metamethod") and not self:IsTokenOffset(":", 1) then
					self:ExpectTokenValue("metamethod")
					field.metamethod = true
				end

				if self:IsToken("[") then
					self:ExpectToken("[")
					field.name = self:ExpectTokenType("string"):GetStringValue()
					self:ExpectToken("]")
				else
					field.name = self:ExpectTokenType("letter"):GetValueString()
				end

				self:ExpectToken(":")
				local start = self:GetToken()
				field.type = self:NewTealTypeNode(self:ReadTealType(), start)

				if self:IsToken("=") and self:IsTokenValueOffset("macroexp", 1) then
					self:ExpectToken("=")
					field.macroexp = self:ParseTealMacroexpBody(self:StartNode("statement_teal_macroexp"))
				end

				table_insert(node.items, field)
			end
		end

		self:ExpectToken("end")
	end

	-- type Name<T> = ..., after the keyword
	function META:ReadTealTypeDeclaration(node--[[#: Nodes["statement_teal_type"] ]])
		node.name = self:ExpectTokenType("letter"):GetValueString()

		if self:IsToken("<") then node.typeargs = self:ReadTealTypeArguments() end

		if node.scope == "global" and not self:IsToken("=") then
			node.kind = "declaration"
			return
		end

		self:ExpectToken("=")

		if self:IsToken("require") then
			node.kind = "require"
			node.expression = self:ExpectRuntimeExpression(0)
		elseif self:IsTokenType("letter") and record_keywords[self:GetToken():GetValueString()] then
			node.kind = assert(record_keywords[self:ParseToken():GetValueString()])

			if node.kind == "enum" then
				self:ReadTealEnumBody(node)
			else
				self:ReadTealRecordBody(node)
			end
		else
			local start = self:GetToken()
			node.type = self:NewTealTypeNode(self:ReadTealType(), start)
		end
	end

	function META:ParseTealMacroexpBody(node--[[#: Nodes["statement_teal_macroexp"] ]])--[[#: Nodes["statement_teal_macroexp"] ]]
		node:SetToken("macroexp", self:ExpectTokenValue("macroexp"))

		if self:IsTokenType("letter") then
			node.name = self:ExpectTokenType("letter"):GetValueString()
		end

		if self:IsToken("<") then
			node.identifiers_typesystem = self:ParseTealFunctionTypeArguments()
		end

		self:ExpectToken("(")
		node.identifiers = self:ParseMultipleValues(self.ParseIdentifier, nil, true)
		self:ExpectToken(")")

		if self:IsToken(":") then
			self:ExpectToken(":")
			node.return_types = self:ParseTealReturnTypes()
		end

		self:ExpectToken("return")
		node.expression = self:ExpectRuntimeExpression(0)
		self:ExpectToken("end")
		node = self:EndNode(node)
		return node
	end

	function META:ParseTealStatement()--[[#: Node | nil]]
		if not self.TealCompat then return end

		local scope = self:IsToken("local") and "local" or self:IsTokenValue("global") and "global"

		if not scope then return end

		self.teal_used = true

		local keyword = self:GetTokenOffset(1)
		local word = keyword.type == "letter" and keyword:GetValueString() or ""
		local record_kind = record_keywords[word]

		if (word == "type" or record_kind) and self:IsTokenTypeOffset("letter", 2) then
			local node = self:StartNode("statement_teal_type")
			node.scope = scope
			self:Advance(2)

			if not record_kind then
				node.kind = "alias"
				self:ReadTealTypeDeclaration(node)
			else
				node.kind = record_kind
				node.name = self:ExpectTokenType("letter"):GetValueString()

				if record_kind == "enum" then
					self:ReadTealEnumBody(node)
				else
					self:ReadTealRecordBody(node)
				end
			end

			node = self:EndNode(node)
			return node
		end

		if word == "macroexp" and scope == "local" and self:IsTokenTypeOffset("letter", 2) then
			local node = self:StartNode("statement_teal_macroexp")
			self:ExpectToken("local")
			return self:ParseTealMacroexpBody(node)
		end

		if scope == "global" and keyword.type == "letter" then
			-- global function f() is function f()
			if word == "function" then
				self:ExpectTokenValue("global")
				return self:ParseFunctionStatement() or nil
			end

			local node = self:StartNode("statement_teal_global")
			self:ExpectTokenValue("global")
			node.left = self:ParseMultipleValues(self.ParseIdentifier, false)

			if self:IsToken(":") then
				self:ExpectToken(":")
				local start = self:GetToken()
				local types = self:ReadTealReturnTypes()

				for i, typ in ipairs(types) do
					if node.left[i] then
						node.left[i].type_expression = self:NewTealTypeNode(typ, start)
					end
				end
			end

			if self:IsToken("=") then
				self:ExpectToken("=")
				node.right = self:ParseMultipleValues(self.ExpectRuntimeExpression, 0)
			end

			node = self:EndNode(node)
			return node
		end
	end
end
