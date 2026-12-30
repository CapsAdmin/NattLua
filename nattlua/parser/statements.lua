--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]
local runtime_syntax = require("nattlua.syntax.runtime")
local typesystem_syntax = require("nattlua.syntax.typesystem")
local loadstring = require("nattlua.other.loadstring")
local formating = require("nattlua.other.formating")
local math_huge = _G.math.huge
local ipairs = _G.ipairs
local assert = _G.assert
local tostring = _G.tostring
return function(META--[[#: ref any]])
	do -- destructure statement
		function META:IsDestructureStatement(offset--[[#: number | nil]])--[[#: boolean]]
			offset = offset or 0
			return (
					self:IsTokenOffset("{", offset + 0) and
					self:IsTokenTypeOffset("letter", offset + 1)
				) or
				(
					self:IsTokenTypeOffset("letter", offset + 0) and
					self:IsTokenOffset(",", offset + 1) and
					self:IsTokenOffset("{", offset + 2)
				)
		end

		function META:IsLocalDestructureAssignmentStatement()--[[#: boolean]]
			if self:IsToken("local") then
				if self:IsTokenOffset("type", 1) then
					return self:IsDestructureStatement(2)
				end

				return self:IsDestructureStatement(1)
			end

			return false
		end

		function META:ParseDestructureAssignmentStatement()--[[#: Node | false]]
			if not self:IsDestructureStatement() then return false end

			local node = self:StartNode("statement_destructure_assignment")

			do
				if self:IsTokenType("letter") then
					node.default = self:ParseValueExpressionToken()
					node.default_comma = self:ExpectToken(",")
				end

				node:SetToken("{", self:ExpectToken("{"))
				node.left = self:ParseMultipleValues(self.ParseIdentifier)
				node:SetToken("}", self:ExpectToken("}"))
				node:SetToken("=", self:ExpectToken("="))
				node.right = self:ExpectRuntimeExpression(0)
			end

			node = self:EndNode(node)
			return node
		end

		function META:ParseLocalDestructureAssignmentStatement()--[[#: Node | false]]
			if not self:IsLocalDestructureAssignmentStatement() then return false end

			local node = self:StartNode("statement_local_destructure_assignment")
			node:SetToken("local", self:ExpectToken("local"))

			if self:IsToken("type") then
				node:SetToken("type", self:ExpectToken("type"))
				node.environment = "typesystem"
			end

			do -- remaining
				if self:IsTokenType("letter") then
					node.default = self:ParseValueExpressionToken()
					node.default_comma = self:ExpectToken(",")
				end

				node:SetToken("{", self:ExpectToken("{"))
				node.left = self:ParseMultipleValues(self.ParseIdentifier)
				node:SetToken("}", self:ExpectToken("}"))
				node:SetToken("=", self:ExpectToken("="))
				node.right = self:ExpectRuntimeExpression(0)
			end

			node = self:EndNode(node)
			return node
		end
	end

	do
		function META:ParseFunctionNameIndex()--[[#: Nodes["expression_value"] | Nodes["expression_binary_operator"] | false]]
			if not runtime_syntax:IsValue(self:GetToken()) then
				-- a keyword is where the name should be
				if self:IsTokenType("letter") then return self:ParseValueExpressionName() end

				return false
			end

			local node--[[#: Nodes["expression_value"] | Nodes["expression_binary_operator"] ]] = self:ParseValueExpressionToken()
			local first = node
			first.standalone_letter = node

			for _ = self:GetPosition(), self:GetLength() do
				if not (self:IsToken(".") or self:IsToken(":")) then break end

				local left = node
				local self_call = self:IsToken(":")
				node = self:StartNode("expression_binary_operator")
				node.value = self:ParseToken()
				node.right = self:ParseValueExpressionName()
				node.left = left
				node.right.self_call = self_call
				node.is_left_assignment = true
				node = self:EndNode(node)
			end

			return node
		end

		-- function a.b:c<|T|> is a type function, which is known after the name
		local function is_type_function_statement(self--[[#: META.@SelfArgument]])--[[#: boolean]]
			local offset = 2

			while self:IsTokenOffset(".", offset) or self:IsTokenOffset(":", offset) do
				offset = offset + 2
			end

			return self:IsTokenOffset("<|", offset)
		end

		-- a function statement has a name, which is an empty one where it is missing
		local function expect_function_name(self--[[#: META.@SelfArgument]])--[[#: Nodes["expression_value"] | Nodes["expression_binary_operator"] ]]
			local name = self:ParseFunctionNameIndex()

			if name then return name end

			self:ErrorExpected("a name")
			local node = self:StartNode("expression_value")
			node.value = self:NewToken("letter", "")
			return self:EndNode(node)
		end

		function META:ParseFunctionStatement()--[[#: Node | false]]
			if not self:IsToken("function") then return false end

			local node = self:StartNode(is_type_function_statement(self) and "statement_type_function" or "statement_function")
			node:SetToken("function", self:ExpectToken("function"))
			node.expression = expect_function_name(self)

			if node.expression.Type == "expression_binary_operator" then
				node.self_call = node.expression.value.sub_type == ":"
			end

			if self:IsToken("<|") then
				self:ParseTypeFunctionBody(node)
			else
				self:ParseFunctionBody(node)
			end

			node = self:EndNode(node)
			return node
		end

		function META:ParseAnalyzerFunctionStatement()--[[#: Node | false]]
			if
				not (
					self:IsToken("analyzer") and
					self:IsTokenOffset("function", 1)
				)
			then
				return false
			end

			local node = self:StartNode("statement_analyzer_function")
			node:SetToken("analyzer", self:ExpectToken("analyzer"))
			node:SetToken("function", self:ExpectToken("function"))
			local force_upvalue = false

			if self:IsToken("^") then
				force_upvalue = true
				node:SetToken("^", self:ParseToken())
			end

			node.expression = expect_function_name(self)

			do -- hacky
				-- the a of a.b.c
				local first--[[#: Node]] = node.expression

				while first.Type == "expression_binary_operator" do
					first = first.left
				end

				if first.Type == "expression_value" then
					first.standalone_letter = node
					first.force_upvalue = force_upvalue
				end

				if node.expression.value.sub_type == ":" then node.self_call = true end
			end

			self:ParseAnalyzerFunctionBody(node, true)
			node = self:EndNode(node)
			return node
		end
	end

	function META:ParseLocalFunctionStatement()--[[#: Node | false]]
		if
			not (
				(
					self:IsToken("local") or
					self:IsToken("const")
				) and
				self:IsTokenOffset("function", 1)
			)
		then
			return false
		end

		local node = self:StartNode("statement_local_function")

		if self:IsToken("local") then
			node:SetToken("local", self:ExpectToken("local"))
		else
			node:SetToken("const", self:ExpectToken("const"))
		end

		node:SetToken("function", self:ExpectToken("function"))
		node:SetToken("identifier", self:ExpectName())
		self:ParseFunctionBody(node)
		node = self:EndNode(node)
		return node
	end

	function META:ParseLocalAnalyzerFunctionStatement()--[[#: Node | false]]
		if
			not (
				self:IsToken("local") and
				self:IsTokenOffset("analyzer", 1) and
				self:IsTokenOffset("function", 2)
			)
		then
			return false
		end

		local node = self:StartNode("statement_local_analyzer_function")
		node:SetToken("local", self:ExpectToken("local"))
		node:SetToken("analyzer", self:ExpectToken("analyzer"))
		node:SetToken("function", self:ExpectToken("function"))
		node:SetToken("identifier", self:ExpectName())
		self:ParseAnalyzerFunctionBody(node, true)
		node = self:EndNode(node)
		return node
	end

	function META:ParseLocalTypeFunctionStatement()--[[#: Node | false]]
		if
			not (
				self:IsToken("local") and
				self:IsTokenOffset("function", 1) and
				(
					self:IsTokenOffset("<|", 3) or
					self:IsTokenOffset("!", 3)
				)
			)
		then
			return false
		end

		local node = self:StartNode("statement_local_type_function")
		node:SetToken("local", self:ExpectToken("local"))
		node:SetToken("function", self:ExpectToken("function"))
		node:SetToken("identifier", self:ExpectName())
		self:ParseTypeFunctionBody(node)
		node = self:EndNode(node)
		return node
	end

	do
		local loops = {
			statement_while = true,
			statement_repeat = true,
			statement_numeric_for = true,
			statement_generic_for = true,
		}

		-- a break ends the loop that it is in, which is not any loop that is around the function
		local function is_in_loop(self--[[#: META.@SelfArgument]])--[[#: boolean]]
			for level = 1, 1000 do
				local parent = self:GetParentNodeOffset(level)

				if not parent then return false end

				if parent.Type:find("function", 1, true) then return false end

				if loops[parent.Type] then return true end
			end

			return false
		end

		function META:ParseBreakStatement()--[[#: Node | false]]
			if not self:IsToken("break") then return false end

			local node = self:StartNode("statement_break")
			node:SetToken("break", self:ExpectToken("break"))

			if not is_in_loop(self) then
				self:Error("$1 is not inside a loop", node:GetToken("break"), node:GetToken("break"), "break")
			end

			node = self:EndNode(node)
			return node
		end
	end

	function META:ParseDoStatement()--[[#: Node | false]]
		if not self:IsToken("do") then return false end

		local node = self:StartNode("statement_do")
		node:SetToken("do", self:ExpectToken("do"))
		node.statements = self:ParseStatementsUntilEnd()
		node:SetToken("end", self:ExpectToken("end", node:GetToken("do")))
		node = self:EndNode(node)
		return node
	end

	function META:ParseGenericForStatement()--[[#: Node | false]]
		if not self:IsToken("for") then return false end

		local node = self:StartNode("statement_generic_for")
		node:SetToken("for", self:ExpectToken("for"))
		node.identifiers = self:ParseMultipleValues(self.ParseIdentifier)
		node:SetToken("in", self:ExpectToken("in"))
		node.expressions = self:ParseMultipleValues(self.ExpectRuntimeExpression, 0)
		node:SetToken("do", self:ExpectToken("do"))
		node.statements = self:ParseStatementsUntilEnd()
		node:SetToken("end", self:ExpectToken("end", node:GetToken("do")))
		node = self:EndNode(node)
		return node
	end

	function META:ParseGotoLabelStatement()--[[#: Node | false]]
		if not self:IsToken("::") then return false end

		local node = self:StartNode("statement_goto_label")
		node:SetToken("::", self:ExpectToken("::"))
		node:SetToken("identifier", self:ExpectName())
		node:SetToken("::", self:ExpectToken("::"))
		node = self:EndNode(node)
		return node
	end

	function META:ParseGotoStatement()--[[#: Node | false]]
		if not self:IsToken("goto") or not self:IsTokenTypeOffset("letter", 1) then
			return false
		end

		local node = self:StartNode("statement_goto")
		node:SetToken("goto", self:ExpectToken("goto"))
		node:SetToken("identifier", self:ExpectName())
		node = self:EndNode(node)
		return node
	end

	do
		local function condition(token--[[#: Token]])
			return token.type == "letter" and
				(
					token.sub_type == (
						"end"
					)
					or
					token.sub_type == (
						"else"
					)
					or
					token.sub_type == (
						"elseif"
					)
				)
		end

		function META:ParseIfStatement()--[[#: Node | false]]
			if not self:IsToken("if") then return false end

			local node = self:StartNode("statement_if")
			node.expressions = {}
			node.statements = {}
			node:SetToken("if/else/elseif", {})
			node:SetToken("then", {})
			local i = 1--[[# as number]]

			for _ = self:GetPosition(), self:GetLength() do
				local token

				if i == 1 then
					token = self:ExpectToken("if")
				elseif self:IsToken("elseif") or self:IsToken("else") or self:IsToken("end") then
					token = self:GetToken()
					self:Advance(1)
				else
					self:ErrorExpected(formating.QuoteTokens({"elseif", "else", "end"}))
				end

				if not token then return false end -- TODO: what happens here? :End is never called
				node:GetToken("if/else/elseif")[i] = token

				if token.sub_type ~= "else" then
					node.expressions[i] = self:ExpectRuntimeExpression(0)
					node:GetToken("then")[i] = self:ExpectToken("then")
				end

				node.statements[i] = self:ParseStatementsUntilCondition(condition)

				if self:IsToken("end") then break end

				i = i + 1
			end

			node:SetToken("end", self:ExpectToken("end"))
			node = self:EndNode(node)
			return node
		end
	end

	function META:ParseLocalAssignmentStatement()--[[#: Node | false]]
		if not (self:IsToken("local") or self:IsToken("const")) then return false end

		-- const is a name when nothing that is declared follows it, like in const = 1
		if self:IsToken("const") and not self:IsName(1) and not self:IsTokenOffset("{", 1) then
			return false
		end

		local node = self:StartNode("statement_local_assignment")

		if self:IsToken("local") then
			node:SetToken("local", self:ExpectToken("local"))
		else
			node:SetToken("const", self:ExpectToken("const"))
		end

		if self.TealCompat and self:IsTokenOffset(",", 1) then
			node.left = self:ParseMultipleValues(self.ParseIdentifier, false)

			if self:IsToken(":") then
				self:Advance(1)
				local expressions = self:ParseMultipleValues(self.ParseTealExpression, 0)

				for i, v in ipairs(node.left) do
					local type_expression = expressions[i]

					-- local a, b: number is only a type for a
					if type_expression then
						v.type_expression = type_expression
						v:SetToken(":", self:NewToken("symbol", ":"))
					end
				end
			end
		else
			node.left = self:ParseMultipleValues(self.ParseIdentifier)
		end

		if not node.left[1] then self:ErrorExpected("a name") end

		if self:IsToken("=") then
			node:SetToken("=", self:ExpectToken("="))
			node.right = self:ParseMultipleValues(self.ExpectRuntimeExpression, 0)
		end

		-- a Teal local that is not given a value is nil until it is
		if self.TealCompat and not node.right then
			for _, ident in ipairs(node.left) do
				local typ = ident.type_expression

				if typ and typ.Type == "expression_teal_type" then
					typ.teal = {kind = "nilable", type = typ.teal}
				end
			end
		end

		node = self:EndNode(node)
		return node
	end

	function META:ParseNumericForStatement()--[[#: Node | false]]
		if not (self:IsToken("for") and self:IsTokenOffset("=", 2)) then
			return false
		end

		local node = self:StartNode("statement_numeric_for")
		node:SetToken("for", self:ExpectToken("for"))
		node.identifiers = self:ParseFixedMultipleValues(1, self.ParseIdentifier)
		node:SetToken("=", self:ExpectToken("="))
		node.expressions = self:ParseFixedMultipleValues(3, self.ExpectRuntimeExpression, 0)

		-- there is a start and a limit, the step is optional
		if not node.expressions[2] then self:ErrorExpected(formating.QuoteToken(",")) end

		node:SetToken("do", self:ExpectToken("do"))
		node.statements = self:ParseStatementsUntilEnd()
		node:SetToken("end", self:ExpectToken("end", node:GetToken("do")))
		node = self:EndNode(node)
		return node
	end

	do
		local function condition(token--[[#: Token]])
			return token.sub_type == "until"
		end

		function META:ParseRepeatStatement()--[[#: Node | false]]
			if not self:IsToken("repeat") then return false end

			local node = self:StartNode("statement_repeat")
			node:SetToken("repeat", self:ExpectToken("repeat"))
			node.statements = self:ParseStatementsUntilCondition(condition)
			node:SetToken("until", self:ExpectToken("until"))
			node.expression = self:ExpectRuntimeExpression()
			node = self:EndNode(node)
			return node
		end
	end

	function META:ParseSemicolonStatement()--[[#: Node | false]]
		if not self:IsToken(";") then return false end

		local node = self:StartNode("statement_semicolon")
		node:SetToken(";", self:ExpectToken(";"))
		node = self:EndNode(node)
		return node
	end

	function META:ParseReturnStatement()--[[#: Node | false]]
		if not self:IsToken("return") then return false end

		local node = self:StartNode("statement_return")
		node:SetToken("return", self:ExpectToken("return"))
		node.expressions = self:ParseMultipleValues(self.ParseRuntimeExpression, 0)
		node = self:EndNode(node)
		return node
	end

	function META:ParseWhileStatement()--[[#: Node | false]]
		if not self:IsToken("while") then return false end

		local node = self:StartNode("statement_while")
		node:SetToken("while", self:ExpectToken("while"))
		node.expression = self:ExpectRuntimeExpression()
		node:SetToken("do", self:ExpectToken("do"))
		node.statements = self:ParseStatementsUntilEnd()
		node:SetToken("end", self:ExpectToken("end", node:GetToken("do")))
		node = self:EndNode(node)
		return node
	end

	function META:ParseContinueStatement()--[[#: Node | false]]
		if not self:IsToken("continue") then return false end

		local node = self:StartNode("statement_continue")
		node:SetToken("continue", self:ExpectToken("continue"))
		node = self:EndNode(node)
		return node
	end

	function META:ParseDebugCodeStatement()--[[#: Node | false]]
		if self:IsTokenType("analyzer_debug_code") then
			local node = self:StartNode("statement_analyzer_debug_code")
			node.lua_code = self:ParseValueExpressionType("analyzer_debug_code")
			node = self:EndNode(node)
			return node
		elseif self:IsTokenType("parser_debug_code") then
			local token = self:ExpectTokenType("parser_debug_code")
			assert(loadstring("local parser = ...;" .. token:GetValueString():sub(3)))(self)
			local node = self:StartNode("statement_parser_debug_code")
			local code = self:StartNode("expression_value")
			code.value = token
			code = self:EndNode(code)
			node.lua_code = code
			node = self:EndNode(node)
			return node
		end

		return false
	end

	function META:ParseLocalTypeAssignmentStatement()--[[#: Node | false]]
		if
			not (
				self:IsToken("local") and
				self:IsTokenOffset("type", 1) and
				runtime_syntax:GetTokenType(self:GetTokenOffset(2)) == "letter"
			)
		then
			return false
		end

		local node = self:StartNode("statement_local_assignment")
		node:SetToken("local", self:ExpectToken("local"))
		node:SetToken("type", self:ExpectToken("type"))
		node.left = self:ParseMultipleValues(self.ParseIdentifier)
		node.environment = "typesystem"

		if self:IsToken("=") then
			node:SetToken("=", self:ExpectToken("="))
			self:PushParserEnvironment("typesystem")
			node.right = self:ParseMultipleValues(self.ExpectTypeExpression, 0)
			self:PopParserEnvironment()
		end

		node = self:EndNode(node)
		return node
	end

	function META:ParseTypeAssignmentStatement()--[[#: Node | false]]
		if
			not (
				self:IsToken("type") and
				(
					self:IsTokenTypeOffset("letter", 1) or
					self:IsTokenOffset("^", 1)
				)
			)
		then
			return false
		end

		local node = self:StartNode("statement_assignment")
		node:SetToken("type", self:ExpectToken("type"))
		node.left = self:ParseMultipleValues(self.ExpectTypeExpression, 0)
		node.environment = "typesystem"

		if self:IsToken("=") then
			node:SetToken("=", self:ExpectToken("="))
			self:PushParserEnvironment("typesystem")
			node.right = self:ParseMultipleValues(self.ExpectTypeExpression, 0)
			self:PopParserEnvironment()
		end

		node = self:EndNode(node)
		return node
	end

	local function mark_as_assigned(nodes--[[#: List<|Node|>]])
		for _, node in ipairs(nodes) do
			if
				node.Type == "expression_value" or
				node.Type == "expression_binary_operator" or
				node.Type == "expression_postfix_expression_index"
			then
				node.is_left_assignment = true
			end
		end
	end

	function META:ParseCallOrAssignmentStatement()--[[#: Node | false]]
		local start = self:GetToken()
		self:SuppressOnNode()
		local left = self:ParseMultipleValues(self.ExpectRuntimeExpression, 0)

		if
			(
				self:IsToken("+=") or
				self:IsToken("-=") or
				self:IsToken("*=") or
				self:IsToken("/=") or
				self:IsToken("%=") or
				self:IsToken("..=") or
				self:IsToken("&=") or
				self:IsToken("|=") or
				self:IsToken("<<=") or
				self:IsToken(">>=") or
				self:IsToken("//=")
			)
		then
			if #left > 1 then
				self:Error("parallel compound assignment is not supported")
				return self:ErrorStatement()
			end

			local compound_token = self:ParseToken()
			local node = self:StartNode("statement_assignment", left[1])
			node:SetToken("=", compound_token)
			node.left = left
			node.is_compound_assignment = true

			mark_as_assigned(left)
			node.right = self:ParseMultipleValues(self.ExpectRuntimeExpression, 0)
			self:ReRunOnNode(node.left)
			node = self:EndNode(node)
			return node
		end

		if self:IsToken("=") then
			local node = self:StartNode("statement_assignment", left[1])
			node:SetToken("=", self:ExpectToken("="))
			node.left = left

			mark_as_assigned(left)
			node.right = self:ParseMultipleValues(self.ExpectRuntimeExpression, 0)
			self:ReRunOnNode(node.left)
			node = self:EndNode(node)
			return node
		end

		if left[1] and left[1].Type == "expression_short_function" and not left[2] then
			local node = self:StartNode("statement_expression", left[1])
			node.value = left[1]
			self:ReRunOnNode(left)
			node = self:EndNode(node)
			return node
		end

		if left[1] and left[1].Type == "expression_postfix_call" and not left[2] then
			local node = self:StartNode("statement_call_expression", left[1])
			node.value = left[1]
			self:ReRunOnNode(left)
			node = self:EndNode(node)
			return node
		end

		-- what was found is after the expression, so the expression is what the message starts from
		local last = self.tokens[self.TokenPosition - 1] or start
		local text = self.Code:GetString():sub(start.start, last.stop):gsub("%s+", " ")

		if #text > 30 then text = text:sub(1, 30) .. "..." end

		self:ErrorExpected("an assignment or a call after " .. formating.QuoteToken(text), start, self:GetToken())

		if left and left[1] and left[1].Type ~= "expression_postfix_call" then
			local node = self:StartNode("statement_call_expression", left[1])
			node.value = left[1]
			node = self:EndNode(node)
			return node
		end

		return self:ErrorStatement()
	end
end
