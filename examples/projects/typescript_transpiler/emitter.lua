local runtime_syntax = require("nattlua.syntax.runtime")
local ipairs = ipairs
local assert = assert
local META = loadfile("nattlua/emitter/emitter.lua")()

function META:EmitExpression(node)
	if node:GetToken("(") then
		for i = #node:GetToken("("), 1, -1 do
			self:EmitToken(node:GetToken("(")[i])
		end
	end

	if node.Type == "expression_binary_operator" then
		self:EmitBinaryOperator(node)
	elseif node.Type == "expression_function" then
		self:EmitAnonymousFunction(node)
	elseif node.Type == "expression_analyzer_function" then
		self:EmitTypeFunction(node)
	elseif node.Type == "expression_table" then
		self:EmitTable(node)
	elseif node.Type == "expression_prefix_operator" then
		self:EmitPrefixOperator(node)
	elseif node.Type == "expression_postfix_operator" then
		self:EmitPostfixOperator(node)
	elseif node.Type == "expression_postfix_call" then
		self:EmitCall(node)
	elseif node.Type == "expression_postfix_expression_index" then
		self:EmitExpressionIndex(node)
	elseif node.Type == "expression_value" then
		if node.value.type == "letter" then
			self:EmitToken(node.value, "")
			node.value.whitespace = nil

			if not self:GetLastAssociatedType(node) or not self:GetLastAssociatedType(node):GetUpvalue() then
				self:Emit("globalThis.")
			end

			self:EmitToken(node.value)
		elseif node.value.value == "..." then
			self:EmitToken(node.value, "__args")
		else
			if node:GetToken("is") then
				self:EmitToken(node.value, tostring(node.result_is))
			else
				self:EmitToken(node.value)
			end
		end
	elseif node.Type == "expression_import" then
		self:EmitImportExpression(node)
	elseif node.Type == "expression_type_table" then
		self:EmitTableType(node)
	else
		error("unhandled token type " .. node.kind)
	end

	if node:GetToken(")") then
		for _, node in ipairs(node:GetToken(")")) do
			self:EmitToken(node)
		end
	end
end

function META:EmitVarargTuple(node)
	self:Emit(tostring(self:GetLastAssociatedType(node)))
end

function META:EmitExpressionIndex(node)
	self:Emit("OP['.']")
	self:EmitToken(node:GetToken("["), "(")
	self:EmitExpression(node.left)
	self:Emit(",")
	self:EmitExpression(node.expression)
	self:EmitToken(node:GetToken("]"), ")")
end

function META:EmitCall(node)
	self:Emit("OP['call']")
	self:Emit("(")
	self:EmitExpression(node.left)

	if node.expressions[1] then
		self:Emit(",")

		if node:GetToken("call(") then self:EmitToken(node:GetToken("call("), "") end

		self:EmitExpressionList(node.expressions)

		if node:GetToken("call)") then self:EmitToken(node:GetToken("call)"), "") end
	end

	self:Emit(")")
end

local translate = {
	["and"] = "&&",
	["or"] = "||",
	[".."] = "+",
	["~="] = "!=",
}

function META:EmitBinaryOperator(node)
	local func_chunks = runtime_syntax:GetFunctionForBinaryOperator(node.value)

	if func_chunks then
		self:Emit(func_chunks[1])

		if node.left then self:EmitExpression(node.left) end

		self:Emit(func_chunks[2])

		if node.right then self:EmitExpression(node.right) end

		self:Emit(func_chunks[3])
	else
		-- move whitespace
		if node.left and node.left.value then
			self:EmitToken(node.left.value, "")
			node.left.value.whitespace = nil
		end

		self:Emit("OP['")
		self:Emit(node.value.value)
		self:Emit("'](")

		if node.left then self:EmitExpression(node.left) end

		self:Emit(",")

		if node.right then
			if node.value.value == "." or node.value.value == ":" then
				self:EmitToken(node.right.value, "")
				self:Emit("'")
				self:EmitToken(node.right.value)
				self:Emit("'")
			else
				self:EmitExpression(node.right)
			end
		end

		self:Emit(")")
	end
end

do
	local function emit_function_body(self, node, analyzer_function)
		self:EmitToken(node:GetToken("arguments("))

		if node.self_call then
			self:Emit("self")

			if #node.identifiers >= 1 then self:Emit(", ") end
		end

		self:EmitIdentifierList(node.identifiers)
		self:EmitToken(node:GetToken("arguments)"))
		self:Emit(" => {")

		if
			self.config.type_annotations and
			self:GetLastAssociatedType(node) and
			not analyzer_function
		then
			--self:Emit(" --[[ : ")
			local str = {}
			-- this iterates the first return tuple
			local obj = self:GetLastAssociatedType(node)

			if obj.Type == "table" then obj = obj:GetContract() or obj end

			if obj.Type == "function" then
				for i, v in ipairs(obj:GetOutputSignature():GetData()) do
					str[i] = tostring(v)
				end
			else
				str[1] = tostring(obj)
			end

			if str[1] then
				self:Emit(": ")
				self:Emit(table.concat(str, ", "))
			end
		--self:Emit(" ]] ")
		end

		self:Whitespace("\n")
		self:EmitBlock(node.statements)
		self:Whitespace("\t")
		self:EmitToken(node:GetToken("end"), "}")
	end

	function META:EmitAnonymousFunction(node)
		emit_function_body(self, node)
	end

	function META:EmitLocalFunction(node)
		self:Whitespace("\t")
		self:EmitToken(node:GetToken("function"), "")
		self:EmitToken(node:GetToken("local"), "let")
		self:EmitToken(node:GetToken("identifier"))
		self:Emit(";")
		self:EmitToken(node:GetToken("identifier"))
		self:Emit("=")
		emit_function_body(self, node)
	end

	function META:EmitLocalTypeFunction(node)
		self:Whitespace("\t")
		self:EmitToken(node:GetToken("local"))
		self:Whitespace(" ")
		self:EmitToken(node:GetToken("type"))
		self:Whitespace(" ")
		self:EmitToken(node:GetToken("function"))
		self:Whitespace(" ")
		self:EmitIdentifier(node.identifier)
		emit_function_body(self, node)
	end

	function META:EmitLocalGenericsTypeFunction(node)
		self:Whitespace("\t")
		self:EmitToken(node:GetToken("local"))
		self:Whitespace(" ")
		self:EmitToken(node:GetToken("function"))
		self:Whitespace(" ")
		self:EmitIdentifier(node.identifier)
		emit_function_body(self, node, true)
	end

	function META:EmitFunction(node)
		self:Whitespace("\t")

		if node:GetToken("local") then
			self:EmitToken(node:GetToken("local"))
			self:Whitespace(" ")
		end

		self:EmitToken(node:GetToken("function"), "")
		self:Whitespace(" ")
		self:EmitToken(node:GetToken("function"), "")

		if
			node.expression and
			node.expression.value.value == "." or
			node.expression.value.value == ":"
		then
			self:Emit("OP['='](")
			self:EmitExpression(node.expression.left)
			self:Emit(",")
			self:Emit("'")
			self:EmitExpression(node.expression.right)
			self:Emit("'")
			self:Emit(",")
		else
			self:EmitExpression(node.expression or node.identifier)
			self:Emit(" = ")
		end

		emit_function_body(self, node)
		self:Emit(")")
	end

	function META:EmitTypeFunctionStatement(node)
		self:Whitespace("\t")

		if node:GetToken("local") then
			self:EmitToken(node:GetToken("local"))
			self:Whitespace(" ")
		end

		self:EmitToken(node:GetToken("function"))
		self:Whitespace(" ")
		self:EmitExpression(node.expression or node.identifier)
		emit_function_body(self, node)
	end
end

function META:EmitTable(tree)
	if tree.spread then self:Emit("table.mergetables") end

	local is_array = self:GetLastAssociatedType(tree) and
		self:GetLastAssociatedType(tree):IsNumericallyIndexed()
	local during_spread = false

	if is_array then
		self:EmitToken(tree:GetToken("{"), "[")
	else
		self:EmitToken(tree:GetToken("{"))
	end

	if tree.children[1] then
		self:Whitespace("\n")
		self:Indent()

		for i, node in ipairs(tree.children) do
			self:Whitespace("\t")

			if node.Type == "statement_table_index_value" then
				if node.spread then
					if during_spread then
						self:Emit("},")
						during_spread = false
					end

					self:EmitExpression(node.spread.expression)
				else
					self:EmitExpression(node.value_expression)
				end
			elseif node.Type == "sub_statement_table_key_value" then
				if tree.spread and not during_spread then
					during_spread = true
					self:Emit("{")
				end

				self:EmitToken(node:GetToken("identifier"))
				self:EmitToken(node:GetToken("="), ":")
				self:EmitExpression(node.value_expression)
			elseif node.Type == "statement_table_expression_value" then
				self:EmitToken(node:GetToken("["))
				self:Whitespace("(")
				self:EmitExpression(node.expressions[1])
				self:Whitespace(")")
				self:EmitToken(node:GetToken("]"))
				self:EmitToken(node:GetToken("="), ":")
				self:EmitExpression(node.expressions[2])
			end

			if tree:GetToken("separators")[i] then
				self:EmitToken(tree:GetToken("separators")[i])
			else
				self:Emit(",")
			end

			self:Whitespace("\n")
		end

		self:Outdent()
		self:Whitespace("\t")
	end

	if during_spread then self:Emit("}") end

	if is_array then
		self:EmitToken(tree:GetToken("}"), "]")
	else
		self:EmitToken(tree:GetToken("}"))
	end
end

local translate = {
	["not"] = "!",
}

function META:EmitPrefixOperator(node)
	local func_chunks = runtime_syntax:GetFunctionForPrefixOperator(node.value)

	if func_chunks then
		self:Emit(func_chunks[1])
		self:EmitExpression(node.right)
		self:Emit(func_chunks[2])
	else
		if runtime_syntax:IsKeyword(node.value) then
			self:Whitespace("?")

			if translate[node.value.value] then
				self:EmitToken(node.value, translate[node.value.value])
			else
				self:EmitToken(node.value)
			end

			self:Whitespace("?")
			self:EmitExpression(node.right)
		else
			if node.value.value == "#" then
				self:Emit("OP['")
				self:Emit(node.value.value)
				self:Emit("'](")
				self:EmitExpression(node.right)
				self:Emit(")")
			else
				if translate[node.value.value] then
					self:EmitToken(node.value, translate[node.value.value])
				else
					self:EmitToken(node.value)
				end

				self:EmitExpression(node.right)
			end
		end
	end
end

function META:EmitPostfixOperator(node)
	local func_chunks = runtime_syntax:GetFunctionForPostfixOperator(node.value)
	-- no such thing as postfix operator in lua,
	-- so we have to assume that there's a translation
	assert(func_chunks)
	self:Emit(func_chunks[1])
	self:EmitExpression(node.left)
	self:Emit(func_chunks[2])
end

function META:EmitBlock(statements)
	self:Indent()
	self:EmitStatements(statements)
	self:Outdent()
end

function META:TranslateToken(token)
	if token.type == "line_comment" then
		return "//" .. token.value:sub(3)
	elseif token.type == "multiline_comment" then
		local content = token.value:sub(5, -3):gsub("%*/", "* /"):gsub("/%*", "/ *")
		return "/*" .. content .. "*/"
	end
end

function META:EmitIfStatement(node)
	for i = 1, #node.statements do
		self:Whitespace("\t")

		if node.expressions[i] then
			if node:GetToken("if/else/elseif")[i].value == "if" then
				self:EmitToken(node:GetToken("if/else/elseif")[i], "if")
			elseif node:GetToken("if/else/elseif")[i].value == "elseif" then
				self:EmitToken(node:GetToken("if/else/elseif")[i], "else if")
			end

			if not node.expressions[i]:GetToken("(") then self:Emit("(") end

			self:EmitExpression(node.expressions[i])

			if not node.expressions[i]:GetToken(")") then self:Emit(")") end

			self:EmitToken(node:GetToken("then")[i], "{")
		elseif node:GetToken("if/else/elseif")[i] then
			self:EmitToken(node:GetToken("if/else/elseif")[i])
			self:Whitespace(" ")
			self:Emit("{")
		end

		self:Whitespace("\n")
		self:Whitespace("\t")
		self:EmitBlock(node.statements[i])
		self:Whitespace("\t")

		if i ~= #node.statements then self:Emit("}") end
	end

	self:Whitespace("\t")
	self:EmitToken(node:GetToken("end"), "}")
end

function META:EmitGenericForStatement(node)
	self:Whitespace("\t")
	self:EmitToken(node:GetToken("for"))
	self:Emit("(")
	self:Emit("let ")
	self:Emit("[")
	self:Whitespace(" ")
	self:EmitIdentifierList(node.identifiers)
	self:Whitespace(" ")
	self:Emit("]")
	self:EmitToken(node:GetToken("in"), "of")
	self:Whitespace(" ")
	self:Emit("(")
	self:EmitExpressionList(node.expressions)
	self:Emit(")")
	self:Whitespace(" ")
	self:Emit(")")
	self:EmitToken(node:GetToken("do"), "{")
	self:Whitespace("\n")
	self:EmitBlock(node.statements)
	self:Whitespace("\t")
	self:EmitToken(node:GetToken("end"), "}")
end

function META:EmitNumericForStatement(node)
	self:Whitespace("\t")
	self:EmitToken(node:GetToken("for"))
	self:Emit("(")
	self:Emit("let")
	self:Whitespace(" ")
	self:EmitIdentifier(node.identifiers[1])
	self:Whitespace(" ")
	self:EmitToken(node:GetToken("="))
	self:Whitespace(" ")
	self:EmitExpression(node.expressions[1])
	self:EmitToken(node.expressions[1]:GetToken(","), ";")
	self:EmitIdentifier(node.identifiers[1])
	self:Emit("<=")
	self:EmitExpression(node.expressions[2])

	if node.expressions[2]:GetToken(",") then
		self:EmitToken(node.expressions[2]:GetToken(","), ";")
	else
		self:Emit(";")
	end

	self:EmitIdentifier(node.identifiers[1])

	if node.expressions[3] then
		self:Emit(" ")
		self:Emit("+")
		self:Emit("=")
		self:EmitExpression(node.expressions[3])
	else
		self:Emit("++")
	end

	self:Whitespace(" ")
	self:Emit(")")
	self:EmitToken(node:GetToken("do"), "{")
	self:Whitespace("\n")
	self:EmitBlock(node.statements)
	self:Whitespace("\t")
	self:EmitToken(node:GetToken("end"), "}")
end

function META:EmitWhileStatement(node)
	self:Whitespace("\t")
	self:EmitToken(node:GetToken("while"))
	self:Whitespace(" ")
	self:Emit("(")
	self:EmitExpression(node.expression)
	self:Emit(")")
	self:Whitespace(" ")
	self:EmitToken(node:GetToken("do"), "{")
	self:Whitespace("\n")
	self:EmitBlock(node.statements)
	self:Whitespace("\t")
	self:EmitToken(node:GetToken("end"), "}")
end

function META:EmitRepeatStatement(node)
	self:Whitespace("\t")
	self:EmitToken(node:GetToken("repeat"), "while (true) {")
	self:Whitespace("\n")
	self:EmitBlock(node.statements)
	self:Whitespace("\t")
	self:Emit(";if (")
	self:EmitExpression(node.expression)
	self:Emit(") break;")
	self:EmitToken(node:GetToken("until"), "}")
end

function META:EmitLabelStatement(node)
	self:Whitespace("\t")
	self:EmitToken(node:GetToken("::")[1])
	self:EmitToken(node:GetToken("identifier"))
	self:EmitToken(node:GetToken("::")[2])
end

function META:EmitGotoStatement(node)
	self:Whitespace("\t")
	self:EmitToken(node:GetToken("goto"))
	self:Whitespace(" ")
	self:EmitToken(node:GetToken("identifier"))
end

function META:EmitBreakStatement(node)
	self:Whitespace("\t")
	self:EmitToken(node:GetToken("break"))
end

function META:EmitDoStatement(node)
	self:Whitespace("\t")
	self:EmitToken(node:GetToken("do"), "{")
	self:Whitespace("\n")
	self:EmitBlock(node.statements)
	self:Whitespace("\t")
	self:EmitToken(node:GetToken("end"), "}")
end

function META:EmitReturnStatement(node)
	self:Whitespace("\t")
	self:EmitToken(node:GetToken("return"))
	self:Whitespace(" ")
	self:EmitExpressionList(node.expressions)
end

function META:EmitSemicolonStatement(node)
	self:EmitToken(node:GetToken(";"))
end

function META:EmitLocalAssignment(node)
	if node.environment == "typesystem" then return end

	self:Whitespace("\t")

	if node.environment == "typesystem" then
		self:EmitToken(node:GetToken("type"))
	end

	self:Whitespace(" ")
	self:EmitToken(node:GetToken("local"), "let")

	for i, left in ipairs(node.left) do
		local right = node.right and node.right[i]
		self:EmitIdentifier(left)

		if right then
			self:EmitToken(node:GetToken("="))
			self:EmitExpression(right)

			if right:GetToken(",") then self:EmitToken(right:GetToken(","), "") end
		end

		if left:GetToken(",") then self:EmitToken(left:GetToken(",")) end
	end
end

function META:EmitAssignment(node)
	if node.environment == "typesystem" then return end

	self:Whitespace("\t")

	if node.environment == "typesystem" then
		self:EmitToken(node:GetToken("type"))
	end

	for i, left in ipairs(node.left) do
		local right = node.right[i]

		if left.Type == "expression_binary_operator" then
			self:Emit("OP['='](")

			if
				left.Type == "expression_binary_operator" and
				(
					left.value.value == "." or
					left.value.value == ":"
				)
			then
				self:EmitExpression(left.left)
				self:Emit(",")
				self:Emit("'")
				self:EmitExpression(left.right)
				self:Emit("'")
			else
				self:EmitExpression(left)
			end

			if right then
				self:Emit(",")
				self:EmitExpression(right)
			end

			self:Emit(");")
		elseif left.Type == "statement_postfix_expression_index" then
			self:Emit("OP['='](")
			self:EmitExpression(left.left)
			self:Emit(",")
			self:EmitExpression(left.expression)

			if right then
				self:Emit(",")
				self:EmitExpression(right)
			end

			self:Emit(");")
		else
			self:EmitExpression(left)
			self:Emit("=")
			self:EmitExpression(right)
		end
	end
end

function META:EmitStatement(node)
	if node.Type == "statement_if" then
		self:EmitIfStatement(node)
	elseif node.Type == "statement_goto" then
		self:EmitGotoStatement(node)
	elseif node.Type == "statement_goto_label" then
		self:EmitLabelStatement(node)
	elseif node.Type == "statement_while" then
		self:EmitWhileStatement(node)
	elseif node.Type == "statement_repeat" then
		self:EmitRepeatStatement(node)
	elseif node.Type == "statement_break" then
		self:EmitBreakStatement(node)
	elseif node.Type == "statement_return" then
		self:EmitReturnStatement(node)
	elseif node.Type == "statement_numeric_for" then
		self:EmitNumericForStatement(node)
	elseif node.Type == "statement_generic_for" then
		self:EmitGenericForStatement(node)
	elseif node.Type == "statement_do" then
		self:EmitDoStatement(node)
	elseif node.Type == "statement_analyzer_function" then
		self:EmitTypeFunctionStatement(node)
	elseif node.Type == "statement_function" then
		self:EmitFunction(node)
	elseif node.Type == "statement_local_function" then
		self:EmitLocalFunction(node)
	elseif node.Type == "statement_local_analyzer_function" then
		self:EmitLocalTypeFunction(node)
	elseif node.Type == "statement_destructure_assignment" then
		self:EmitDestructureAssignment(node)
	elseif node.Type == "statement_assignment" then
		self:EmitAssignment(node)
		self:Emit_ENVFromAssignment(node)
	elseif node.Type == "statement_local_assignment" then
		self:EmitLocalAssignment(node)
	elseif node.Type == "statement_local_destructure_assignment" then
		self:EmitLocalDestructureAssignment(node)
	elseif node.Type == "statement_import" then
		self:Emit("local ")
		self:EmitIdentifierList(node.left)
		self:Emit(" = ")
		self:EmitImportExpression(node)
	elseif node.Type == "statement_call_expression" then
		self:Whitespace("\t")
		self:EmitExpression(node.value)
	elseif node.Type == "statement_shebang" then
		self:EmitToken(node:GetToken("shebang"))
	elseif node.Type == "statement_semicolon" then
		self:EmitSemicolonStatement(node)

		if self.config.pretty_print == true then
			if self.out[self.i - 2] and self.out[self.i - 2] == "\n" then
				self.out[self.i - 2] = ""
			end
		end
	elseif node.Type == "statement_end_of_file" then
		self:EmitToken(node:GetToken("end_of_file"))
	elseif node.Type == "statement_root" then
		self:EmitStatements(node.statements)
	else
		error("unhandled statement: " .. node.kind)
	end

	self:Emit(";")

	if self.OnEmitStatement then
		if node.kind ~= "end_of_file" then self:OnEmitStatement() end
	end
end

function META:EmitStatements(tbl)
	for _, node in ipairs(tbl) do
		self:EmitStatement(node)
		self:Whitespace("\n")
	end
end

function META:EmitExpressionList(tbl, delimiter)
	for i = 1, #tbl do
		self:EmitExpression(tbl[i])

		if i ~= #tbl then
			self:EmitToken(tbl[i]:GetToken(","), delimiter)
			self:Whitespace(" ")
		end
	end
end

function META:EmitIdentifier(node)
	self:EmitToken(node.value)

	if node.value.value == "..." then self:Emit("__args") end

	if self.config.type_annotations then
		if node.type_expression then
			self:EmitToken(node:GetToken(":"))
			self:EmitTypeExpression(node.type_expression)
		elseif self:GetLastAssociatedType(node) then
			self:Emit(": ")
			local obj = self:GetLastAssociatedType(node)

			if obj.Type == "table" then obj = obj:GetContract() or obj end

			self:Emit(tostring(obj))
		end
	end
end

function META:EmitIdentifierList(tbl)
	for i = 1, #tbl do
		self:EmitIdentifier(tbl[i])

		if i ~= #tbl then
			self:EmitToken(tbl[i]:GetToken(","))
			self:Whitespace(" ")
		end
	end
end

do -- types
	function META:EmitTypeBinaryOperator(node)
		if node.left then self:EmitTypeExpression(node.left) end

		if node.value.value == "." or node.value.value == ":" then
			self:EmitToken(node.value)
		else
			self:Whitespace(" ")
			self:EmitToken(node.value)
			self:Whitespace(" ")
		end

		if node.right then self:EmitTypeExpression(node.right) end
	end

	function META:EmitType(node)
		self:EmitToken(node.value)

		if node.type_expression then
			self:EmitToken(node:GetToken(":"))
			self:EmitTypeExpression(node.type_expression)
		end
	end

	function META:EmitTypeList(node)
		self:EmitToken(node:GetToken("["))

		for i = 1, #node.types do
			self:EmitTypeExpression(node.types[i])

			if i ~= #node.types then
				self:EmitToken(node.types[i]:GetToken(","))
				self:Whitespace(" ")
			end
		end

		self:EmitToken(node:GetToken("]"))
	end

	function META:EmitListType(node)
		self:EmitTypeExpression(node.left)
		self:EmitTypeList(node)
	end

	function META:EmitTableType(node)
		local tree = node
		self:EmitToken(node:GetToken("{"))

		if node.children[1] then
			self:Whitespace("\n")
			self:Indent()

			for i, node in ipairs(node.children) do
				self:Whitespace("\t")

				if node.Type == "sub_statement_table_index_value" then
					self:EmitTypeExpression(node.value_expression)
				elseif node.Type == "sub_statement_table_key_value" then
					self:EmitToken(node:GetToken("identifier"))
					self:EmitToken(node:GetToken("="), ":")
					self:EmitTypeExpression(node.value_expression)
				elseif node.Type == "sub_statement_table_expression_value" then
					self:EmitToken(node:GetToken("["))
					self:Whitespace("(")
					self:EmitTypeExpression(node.key_expression)
					self:Whitespace(")")
					self:EmitToken(node:GetToken("]"))
					self:EmitToken(node:GetToken("="), ":")
					self:EmitTypeExpression(node.value_expression)
				end

				if tree:GetToken("separators")[i] then
					self:EmitToken(tree:GetToken("separators")[i])
				else
					self:Whitespace(",")
				end

				self:Whitespace("\n")
			end

			self:Outdent()
			self:Whitespace("\t")
		end

		self:EmitToken(node:GetToken("}"))
	end

	function META:EmitTypeFunction(node)
		self:EmitToken(node:GetToken("function"))

		if node:GetToken("(") then self:EmitToken(node:GetToken("(")) end

		for i, exp in ipairs(node.identifiers) do
			if not self.config.type_annotations and node.statements then
				if exp.identifier then
					self:EmitToken(exp.identifier)
				else
					self:EmitTypeExpression(exp)
				end
			else
				if exp.identifier then
					self:EmitToken(exp.identifier)
					self:EmitToken(exp:GetToken(":"))
				end

				self:EmitTypeExpression(exp)
			end

			if i ~= #node.identifiers then
				if exp:GetToken(",") then self:EmitToken(exp:GetToken(",")) end
			end
		end

		if node:GetToken(")") then self:EmitToken(node:GetToken(")")) end

		if node:GetToken(":") then
			self:EmitToken(node:GetToken(":"))

			for i, exp in ipairs(node.return_types) do
				self:EmitTypeExpression(exp)

				if i ~= #node.return_types then self:EmitToken(exp:GetToken(",")) end
			end
		else
			self:Whitespace("\n")
			self:EmitBlock(node.statements)
			self:Whitespace("\t")
			self:EmitToken(node:GetToken("end"))
		end
	end

	function META:EmitTypeExpression(node)
		if node:GetToken("(") then
			for i = #node:GetToken("("), 1, -1 do
				self:EmitToken(node:GetToken("(")[i])
			end
		end

		if node.Type == "expression_binary_operator" then
			self:EmitTypeBinaryOperator(node)
		elseif node.Type == "expression_analyzer_function" then
			self:EmitTypeFunction(node)
		elseif node.Type == "expression_table" then
			self:EmitTable(node)
		elseif node.Type == "expression_prefix_operator" then
			self:EmitPrefixOperator(node)
		elseif node.Type == "expression_postfix_operator" then
			self:EmitPostfixOperator(node)
		elseif node.Type == "expression_postfix_call" then
			self:EmitCall(node)
		elseif node.Type == "expression_postfix_expression_index" then
			self:EmitExpressionIndex(node)
		elseif node.Type == "expression_value" then
			self:EmitToken(node.value)
		elseif node.Type == "expression_type_table" then
			self:EmitTableType(node)
		else
			error("unhandled token type " .. node.kind)
		end

		if node:GetToken(")") then
			for _, node in ipairs(node:GetToken(")")) do
				self:EmitToken(node)
			end
		end
	end
end

do -- extra
	function META:EmitDestructureAssignment(node)
		self:Whitespace("\t")
		self:EmitToken(node:GetToken("{"), "")

		if node.default then
			self:EmitToken(node.default.value)
			self:EmitToken(node.default_comma)
		end

		self:EmitToken(node:GetToken("{"), "")
		self:Whitespace(" ")
		self:EmitIdentifierList(node.left)
		self:EmitToken(node:GetToken("}"), "")
		self:Whitespace(" ")
		self:EmitToken(node:GetToken("="))
		self:Whitespace(" ")
		self:Emit("table.destructure(")
		self:EmitExpression(node.right)
		self:Emit(", ")
		self:Emit("{")

		for i, v in ipairs(node.left) do
			self:Emit("\"")
			self:Emit(v.value.value)
			self:Emit("\"")

			if i ~= #node.left then self:Emit(", ") end
		end

		self:Emit("}")

		if node.default then self:Emit(", true") end

		self:Emit(")")
	end

	function META:EmitLocalDestructureAssignment(node)
		self:Whitespace("\t")
		self:EmitToken(node:GetToken("local"))
		self:EmitDestructureAssignment(node)
	end

	function META:Emit_ENVFromAssignment(node)
		for i, v in ipairs(node.left) do
			if v.Type == "expression_value" and v.value.value == "_ENV" then
				if node.right[i] then
					local key = node.left[i]
					local val = node.right[i]
					self:Emit(";setfenv(1, _ENV);")
				end
			end
		end
	end

	function META:EmitImportExpression(node)
		self:Emit(" IMPORTS['" .. node.path .. "'](")
		self:EmitExpressionList(node.expressions)
		self:Emit(")")
	end
end

function META.New(config)
	local self = META.NewObject({config = config or {}}, true)
	self:Initialize()
	return self
end

return META
