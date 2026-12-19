local ipairs = _G.ipairs
local error = _G.error
local META = require("nattlua.emitter.base")()

function META:BuildCode(block)
	self:EmitStatements(block.statements)
	return self:Concat()
end

function META:EmitStatement(node)
	if node.Type == "expression_c_declaration" then
		self:EmitCDeclaration(node)
	elseif node.Type == "statement_c_directive" then
		self:EmitToken(node:GetToken("#"))

		for _, tk in ipairs(node.directive) do
			self:EmitToken(tk)
		end
	elseif node.Type == "statement_end_of_file" then
		self:EmitToken(node:GetToken("end_of_file"))
	end
end

function META:EmitCDeclaration(node)
	if node:GetToken("...") then
		self:EmitToken(node:GetToken("..."))
	else
		local commented = false

		if self.config.comment_c_variables then
			for _, decl in ipairs(node.declarators) do
				if decl.default_expression then commented = true end
			end
		end

		if commented then self:Emit("/*") end

		self:EmitCAttributes(node.specifiers)

		for _, decl in ipairs(node.declarators) do
			self:EmitCInitDeclarator(decl)
		end

		if node:GetToken(";") then self:EmitToken(node:GetToken(";")) end

		if commented then self:Emit("*/") end
	end

	if node:GetToken(",") then self:EmitToken(node:GetToken(",")) end
end

-- specifiers and attributes are tokens or the nodes of struct, union, enum, $ and __attribute__
function META:EmitCAttributes(list)
	for _, v in ipairs(list) do
		if v.is_token then
			self:EmitToken(v)
		elseif v.Type == "expression_attribute_expression" then
			self:EmitToken(v:GetToken("__attribute__"))

			for _, tk in ipairs(v.attribute_tokens) do
				self:EmitToken(tk)
			end
		elseif v.Type == "expression_struct" or v.Type == "expression_union" then

			self:EmitCRecord(v)
		elseif v.Type == "expression_enum" then
			self:EmitCEnum(v)
		elseif v.Type == "expression_dollar_sign" then
			self:EmitToken(v:GetToken("$"))
		end
	end
end

function META:EmitCInitDeclarator(node)
	if node.declarator then self:EmitCDeclarator(node.declarator) end

	if node:GetToken(":") then
		self:EmitToken(node:GetToken(":"))
		self:EmitCExpression(node.bitfield_expression)
	end

	self:EmitCAttributes(node.attributes)

	if node:GetToken("=") then
		self:EmitToken(node:GetToken("="))
		self:EmitCExpression(node.default_expression)
	end

	if node:GetToken(",") then self:EmitToken(node:GetToken(",")) end
end

function META:EmitCDeclarator(node)
	if node.Type == "expression_c_identifier" then
		self:EmitToken(node:GetToken("identifier"))
	elseif node.Type == "expression_dollar_sign" then
		self:EmitToken(node:GetToken("$"))
	elseif node.Type == "expression_c_reference" then
		self:EmitToken(node:GetToken("&"))

		if node.declarator then self:EmitCDeclarator(node.declarator) end
	elseif node.Type == "expression_c_pointer" then
		self:EmitToken(node:GetToken("*"))
		self:EmitCAttributes(node.attributes)

		if node.declarator then self:EmitCDeclarator(node.declarator) end
	elseif node.Type == "expression_c_group" then
		self:EmitToken(node:GetToken("("))
		self:EmitCAttributes(node.attributes)
		self:EmitCDeclarator(node.declarator)
		self:EmitToken(node:GetToken(")"))
	elseif node.Type == "expression_c_array" then
		if node.declarator then self:EmitCDeclarator(node.declarator) end

		self:EmitToken(node:GetToken("["))
		self:EmitCAttributes(node.attributes)

		if node.expression then self:EmitCExpression(node.expression) end

		self:EmitToken(node:GetToken("]"))
	elseif node.Type == "expression_c_function" then
		if node.declarator then self:EmitCDeclarator(node.declarator) end

		self:EmitToken(node:GetToken("("))
		self:EmitCAttributes(node.attributes)

		for _, param in ipairs(node.parameters) do
			self:EmitCDeclaration(param)
		end

		self:EmitToken(node:GetToken(")"))

		if node.body then
			for _, tk in ipairs(node.body) do
				self:EmitToken(tk)
			end
		end
	end
end

function META:EmitCRecord(node)
	self:EmitToken(node:GetToken(node.Type == "expression_union" and "union" or "struct"))
	self:EmitCAttributes(node.attributes)

	if node:GetToken("identifier") then
		self:EmitToken(node:GetToken("identifier"))
	end

	if node:GetToken("{") then
		self:EmitToken(node:GetToken("{"))

		for _, field in ipairs(node.fields) do
			self:EmitCDeclaration(field)
		end

		self:EmitToken(node:GetToken("}"))
		self:EmitCAttributes(node.postfix_attributes)
	end
end

function META:EmitCEnum(node)
	self:EmitToken(node:GetToken("enum"))
	self:EmitCAttributes(node.attributes)

	if node:GetToken("identifier") then
		self:EmitToken(node:GetToken("identifier"))
	end

	if node:GetToken("{") then
		self:EmitToken(node:GetToken("{"))

		for _, v in ipairs(node.fields) do
			self:EmitToken(v:GetToken("identifier"))

			if v:GetToken("=") then
				self:EmitToken(v:GetToken("="))
				self:EmitCExpression(v.expression)
			end

			if v:GetToken(",") then self:EmitToken(v:GetToken(",")) end
		end

		self:EmitToken(node:GetToken("}"))
	end
end

function META:EmitCExpression(node)
	local kind = node.Type

	if kind == "expression_c_value" then
		if node.strings then
			for _, tk in ipairs(node.strings) do
				self:EmitToken(tk)
			end
		else
			self:EmitToken(node:GetToken("value"))
		end
	elseif kind == "expression_dollar_sign" then
		self:EmitToken(node:GetToken("$"))
	elseif kind == "expression_c_prefix" then
		self:EmitToken(node:GetToken("operator"))
		self:EmitCExpression(node.right)
	elseif kind == "expression_c_binary" then
		self:EmitCExpression(node.left)
		self:EmitToken(node:GetToken("operator"))
		self:EmitCExpression(node.right)
	elseif kind == "expression_c_ternary" then
		self:EmitCExpression(node.condition)
		self:EmitToken(node:GetToken("?"))
		self:EmitCExpression(node.then_expr)
		self:EmitToken(node:GetToken(":"))
		self:EmitCExpression(node.else_expr)
	elseif kind == "expression_c_cast" then
		self:EmitToken(node:GetToken("("))
		self:EmitCDeclaration(node.type_name)
		self:EmitToken(node:GetToken(")"))
		self:EmitCExpression(node.expression)
	elseif kind == "expression_c_paren" then
		self:EmitToken(node:GetToken("("))
		self:EmitCExpression(node.expression)
		self:EmitToken(node:GetToken(")"))
	elseif kind == "expression_c_sizeof" then
		self:EmitToken(node:GetToken("sizeof"))

		if node.type_name then
			self:EmitToken(node:GetToken("("))
			self:EmitCDeclaration(node.type_name)
			self:EmitToken(node:GetToken(")"))
		else
			self:EmitCExpression(node.expression)
		end
	elseif kind == "expression_c_member" then
		self:EmitCExpression(node.left)
		self:EmitToken(node:GetToken("operator"))
		self:EmitToken(node:GetToken("identifier"))
	elseif kind == "expression_c_index" then
		self:EmitCExpression(node.left)
		self:EmitToken(node:GetToken("["))
		self:EmitCExpression(node.expression)
		self:EmitToken(node:GetToken("]"))
	else
		error("unhandled C expression " .. kind)
	end
end

return META
