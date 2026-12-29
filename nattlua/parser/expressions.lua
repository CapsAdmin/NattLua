--[[#local type { Token, TokenType } = import("~/nattlua/lexer/token.lua")]]

--[[#local type { Node, Nodes, CallNode } = import("~/nattlua/parser/node.lua")]]

--[[#local type ParserConfig = import("~/nattlua/parser/config.nlua")]]
local table_insert = _G.table.insert
local table_remove = _G.table.remove
local ipairs = _G.ipairs
local math_huge = math.huge
local io_open = _G.io.open
local package = _G.package
local runtime_syntax = require("nattlua.syntax.runtime")
local typesystem_syntax = require("nattlua.syntax.typesystem")
local path_util = require("nattlua.other.path")
local fs = require("nattlua.other.fs")
local memory = require("nattlua.other.memory")
local formating = require("nattlua.other.formating")
local NewNode = require("nattlua.parser.node").New

local function get_import_error_details(
	requested_path--[[#: string | nil]],
	resolved_path--[[#: string | nil]],
	err--[[#: string | nil]]
)
	local lines = {
		"requested path: " .. tostring(requested_path or resolved_path or "unknown"),
	}

	if resolved_path and resolved_path ~= requested_path then
		lines[#lines + 1] = "resolved path: " .. tostring(resolved_path)
	end

	lines[#lines + 1] = "reason: " .. tostring(err or "parser returned no error details")
	return table.concat(lines, "\n")
end

-- what it needs of the parser
--[[#local type ImportValidator = {
	config = ParserConfig,
	Error = function=(any, string, Token | nil, Token | nil, ...: ...any)>(nil),
}]]

local function validate_import_path(
	self--[[#: ImportValidator]],
	requested_path--[[#: string]],
	resolved_path--[[#: string]],
	start--[[#: Token]]
)
	if
		self.config.pre_read_file and
		self.config.pre_read_file(self, resolved_path) ~= nil
	then
		return true
	end

	if path_util.Exists(resolved_path) then return true end

	self:Error(
		"error importing file: $1",
		start,
		start,
		get_import_error_details(requested_path, resolved_path, "file not found")
	)
	return false
end

local function should_follow_import(self--[[#: {config = ParserConfig}]], path--[[#: string]])--[[#: boolean]]
	local budget = self.config.import_budget

	if not budget then return true end

	-- the text that is read, which the editor can have another of than what is on disk
	local code = self.config.pre_read_file and self.config.pre_read_file(self, path)
	local info = not code and fs.get_attributes(path)
	local size = code and #code or info and info.size or 0

	-- once there is no more memory nothing more is followed, so it is not looked into for each file
	if budget.max_bytes > 0 and memory.is_heap_over(budget.max_memory_mb) then
		budget.max_bytes = 0
	end

	if size > budget.max_file_bytes or budget.bytes + size > budget.max_bytes then
		budget.skipped = budget.skipped + 1
		return false
	end

	budget.bytes = budget.bytes + size
	return true
end

return function(META--[[#: ref any]])
	function META:ParseValueExpressionToken(expect_value--[[#: nil | string]])--[[#: Nodes["expression_value"] ]]
		local node = self:StartNode("expression_value")
		node.value = expect_value and self:ExpectToken(expect_value) or self:ParseToken()
		node = self:EndNode(node)
		return node
	end

	function META:ParseAnalyzerFunctionExpression()--[[#: Node | nil]]
		if not (self:IsToken("analyzer") and self:IsTokenOffset("function", 1)) then
			return
		end

		local node = self:StartNode("expression_analyzer_function")
		node:SetToken("analyzer", self:ExpectToken("analyzer"))
		node:SetToken("function", self:ExpectToken("function"))
		self:ParseAnalyzerFunctionBody(node)
		node = self:EndNode(node)
		return node
	end

	function META:ParseFunctionExpression()--[[#: Node | nil]]
		if not self:IsToken("function") then return end

		local node = self:StartNode("expression_function")
		node:SetToken("function", self:ExpectToken("function"))
		self:ParseFunctionBody(node)
		node = self:EndNode(node)
		return node
	end

	-- the analyzer takes a short function for a function: what it takes is the parameters, and what an
	-- expression gives is what it returns
	local function make_function_of(node--[[#: Nodes["expression_short_function"] ]])
		node.identifiers = node.parameters

		if node.body_type == "expression" then
			local expression = assert(node.expression)
			local return_node = NewNode(
				"statement_return",
				node.environment,
				expression.code_start,
				expression.code_stop,
				node
			)
			return_node.expressions = {expression}
			node.statements = {return_node}
		end
	end

	function META:ParseShortFunctionExpression()--[[#: Node | nil]]
		-- || -> expr (no params)
		if self:IsToken("||") and self:IsTokenOffset("->", 1) then
			local node = self:StartNode("expression_short_function")
			node.parameters = {}
			node:SetToken("||", self:ParseToken()) -- consume ||
			node:SetToken("->", self:ExpectToken("->"))

			if self:IsToken("do") then
				node.body_type = "block"
				node:SetToken("do", self:ExpectToken("do"))
				node.statements = self:ParseStatementsUntilEnd()
				node:SetToken("end", self:ExpectToken("end"))
			else
				node.body_type = "expression"
				node.expression = self:ExpectRuntimeExpression(0)
			end

			make_function_of(node)
			node = self:EndNode(node)
			return node
		end

		-- |a, b| -> expr (with params)
		if self:IsToken("|") then
			local found_closing = false
			local offset = 2

			while offset <= 10 do
				if
					self:GetTokenOffset(offset) and
					self:GetTokenOffset(offset):GetValueString() == "|"
				then
					if self:IsTokenOffset("->", offset + 1) then
						found_closing = true

						break
					end
				end

				offset = offset + 1
			end

			if not found_closing then return end

			local node = self:StartNode("expression_short_function")
			node:SetToken("|", self:ParseToken()) -- consume opening |
			node.parameters = {}

			while true do
				if not self:IsName() then
					self:ErrorExpected("a parameter name")
					return self:ErrorExpression()
				end

				table.insert(node.parameters, self:ParseValueExpressionToken())

				if not self:IsToken(",") then break end

				self:ParseToken() -- consume comma
			end

			node:SetToken("|", self:ExpectToken("|"))
			node:SetToken("->", self:ExpectToken("->"))

			if self:IsToken("do") then
				node.body_type = "block"
				node:SetToken("do", self:ExpectToken("do"))
				node.statements = self:ParseStatementsUntilEnd()
				node:SetToken("end", self:ExpectToken("end"))
			else
				node.body_type = "expression"
				node.expression = self:ExpectRuntimeExpression(0)
			end

			make_function_of(node)
			node = self:EndNode(node)
			return node
		end

		-- x -> expr (single param, no pipes)
		if self:IsTokenType("letter") and self:IsTokenOffset("->", 1) then
			local node = self:StartNode("expression_short_function")
			node.parameters = {self:ParseValueExpressionToken()}
			node:SetToken("->", self:ExpectToken("->"))

			if self:IsToken("do") then
				node.body_type = "block"
				node:SetToken("do", self:ExpectToken("do"))
				node.statements = self:ParseStatementsUntilEnd()
				node:SetToken("end", self:ExpectToken("end"))
			else
				node.body_type = "expression"
				node.expression = self:ExpectRuntimeExpression(0)
			end

			make_function_of(node)
			node = self:EndNode(node)
			return node
		end

		return nil
	end

	function META:ParseIndexSubExpression(left_node--[[#: Node]])--[[#: Node | nil]]
		if not (self:IsToken(".") and self:IsTokenTypeOffset("letter", 1)) then
			return
		end

		local node = self:StartNode("expression_binary_operator", left_node)
		node.value = self:ParseToken()
		node.right = self:ParseValueExpressionName()
		node.left = left_node
		node = self:EndNode(node)
		return node
	end

	function META:IsCallExpression(offset--[[#: number]])--[[#: boolean]]
		local tk = self:GetTokenOffset(offset)
		return (
				tk.sub_type == "(" or
				tk.sub_type == "<|" or
				tk.sub_type == "{"
			)
			or
			tk.type == "string" or
			(
				tk.sub_type == "!" and
				self:IsTokenOffset("(", offset + 1)
			)
	end

	function META:ParseSelfCallSubExpression(left_node--[[#: Node]])--[[#: Node | nil]]
		if
			self.in_ternary_middle or
			not (
				self:IsToken(":") and
				self:IsTokenTypeOffset("letter", 1) and
				self:IsCallExpression(2)
			)
		then
			return
		end

		local node = self:StartNode("expression_binary_operator", left_node)
		node.value = self:ParseToken()
		node.right = self:ParseValueExpressionName()
		node.left = left_node
		node = self:EndNode(node)
		return node
	end

	local function wrap_in_parentheses(node--[[#: Node]], left--[[#: Token]], right--[[#: Token]])
		local lefts, rights = node:GetToken("wrap("), node:GetToken("wrap)")

		if not lefts or not rights then
			lefts, rights = {}, {}
			node:SetToken("wrap(", lefts)
			node:SetToken("wrap)", rights)
		end

		table_insert(lefts, left)
		table_insert(rights, right)
	end

	do -- typesystem
		function META:ParseParenthesisOrTupleTypeExpression()--[[#: Node | nil]]
			if not self:IsToken("(") then return end

			local pleft = self:ExpectToken("(")
			local node = self:ParseTypeExpression(0)

			-- (, a) has nothing before the comma, which is reported where the type should be
			if not node and self:IsToken(",") then node = self:ExpectTypeExpression(0) end

			if not node or self:IsToken(",") then
				local first_expression = node
				local node = self:StartNode("expression_tuple", first_expression)

				if first_expression and self:IsToken(",") then
					first_expression:SetToken(",", self:ExpectToken(","))
					node.expressions = {first_expression}
					self:ParseMultipleValuesAppend(self.ParseTypeExpression, node.expressions, 0)
				else
					node.expressions = {first_expression}
				end

				node:SetToken("(", pleft)
				node:SetToken(")", self:ExpectToken(")", pleft))
				node = self:EndNode(node)
				return node
			end

			wrap_in_parentheses(node, pleft, self:ExpectToken(")"))
			return node
		end

		function META:ParsePrefixOperatorTypeExpression()--[[#: Node | nil]]
			if not typesystem_syntax:IsPrefixOperator(self:GetToken()) then return end

			local node = self:StartNode("expression_prefix_operator")
			node.value = self:ParseToken()
			node:SetToken(1, node.value)

			if node.value.sub_type == "expand" then
				self:PushParserEnvironment("runtime")
			end

			node.right = self:ExpectTypeExpression(math_huge)

			if node.value.sub_type == "expand" then self:PopParserEnvironment() end

			node = self:EndNode(node)
			return node
		end

		function META:ParseValueTypeExpression()--[[#: Node | nil]]
			if not self:IsToken("...") then return end

			local node = self:StartNode("expression_vararg")
			node:SetToken("...", self:ExpectToken("..."))

			if not self:GetToken():HasWhitespace() then
				node.value = self:ParseTypeExpression(0) or false
			end

			node = self:EndNode(node)
			return node
		end

		function META:ParseTypeSignatureFunctionArgument(expect_type)--[[#: Node | nil]]
			if self:IsToken(")") then return end

			if
				expect_type or
				(
					(
						self:IsTokenType("letter") or
						self:IsToken("...")
					) and
					self:IsTokenOffset(":", 1)
				)
			then
				local identifier = self:ParseToken()
				local token = self:ExpectToken(":")
				local modifiers = self:ParseModifiers()
				local exp = self:ExpectTypeExpression(0)
				exp:SetToken(":", token)
				exp.identifier = identifier
				exp.modifiers = modifiers
				return exp
			end

			local modifiers = self:ParseModifiers()
			local exp = self:ExpectTypeExpression(0)
			exp.modifiers = modifiers
			return exp
		end

		function META:ParseFunctionSignatureExpression()--[[#: Node | nil]]
			if not (self:IsToken("function") and self:IsTokenOffset("=", 1)) then
				return
			end

			local node = self:StartNode("expression_function_signature")
			node:SetToken("function", self:ExpectToken("function"))
			node:SetToken("=", self:ExpectToken("="))
			node:SetToken("arguments(", self:ExpectToken("("))
			node.identifiers = self:ParseMultipleValues(self.ParseTypeSignatureFunctionArgument)
			node:SetToken("arguments)", self:ExpectToken(")"))
			node:SetToken(">", self:ExpectToken(">"))
			node:SetToken("return(", self:ExpectToken("("))
			node.return_types = self:ParseMultipleValues(self.ParseTypeSignatureFunctionArgument)
			node:SetToken("return)", self:ExpectToken(")"))
			node = self:EndNode(node)
			return node
		end

		function META:ParseTypeFunctionExpression()--[[#: Node | nil]]
			if not (self:IsToken("function") and self:IsTokenOffset("<|", 1)) then
				return
			end

			local node = self:StartNode("expression_type_function")
			node:SetToken("function", self:ExpectToken("function"))
			self:ParseTypeFunctionBody(node)
			node = self:EndNode(node)
			return node
		end

		function META:ParseKeywordValueTypeExpression()--[[#: Node | nil]]
			if not typesystem_syntax:IsValue(self:GetToken()) then return end

			local node = self:StartNode("expression_value")
			node.value = self:ParseToken()
			node = self:EndNode(node)
			return node
		end

		do
			function META:read_type_table_entry(i--[[#: number]])--[[#: Node]]
				if self:IsToken("[") then
					local node = self:StartNode("sub_statement_table_expression_value")
					node:SetToken("[", self:ExpectToken("["))
					node.key_expression = self:ExpectTypeExpression(0)
					node:SetToken("]", self:ExpectToken("]"))
					node:SetToken("=", self:ExpectToken("="))
					node.value_expression = self:ExpectTypeExpression(0)
					node = self:EndNode(node)
					return node
				elseif
					self:IsTokenType("letter") and
					self:IsTokenOffset("=", 1) or
					self:IsTokenValue("readonly") and
					self:IsTokenTypeOffset("letter", 1) and
					self:IsTokenOffset("=", 2)
				then
					local node = self:StartNode("sub_statement_table_key_value")

					-- a field that is set when the table is made and not written to after
					if self:IsTokenValue("readonly") and not self:IsTokenOffset("=", 1) then
						node:SetToken("readonly", self:ParseToken())
					end

					node:SetToken("identifier", self:ExpectName())
					node:SetToken("=", self:ExpectToken("="))
					node.value_expression = self:ExpectTypeExpression(0)
					node = self:EndNode(node)
					return node
				end

				local node = self:StartNode("sub_statement_table_index_value")
				local spread = self:read_table_spread()

				if spread then
					node.spread = spread
				else
					node.key = i
					node.value_expression = self:ExpectTypeExpression(0)
				end

				node = self:EndNode(node)
				return node
			end

			function META:ParseTableTypeExpression()--[[#: Node | nil]]
				if not self:IsToken("{") then return end

				local tree = self:StartNode("expression_type_table")
				tree:SetToken("{", self:ExpectToken("{"))
				tree.children = {}
				tree:SetToken("separators", {})
				local i = 1

				for _ = self:GetPosition(), self:GetLength() do
					if self:IsToken("}") then break end

					local entry = self:read_type_table_entry(i)

					if entry.Type == "sub_statement_table_index_value" and entry.spread then
						tree.spread = true
					end

					tree.children[i] = entry

					if
						not self:IsToken(",") and
						not self:IsToken(";")
						and
						not self:IsToken("}")
					then
						self:ErrorExpected(formating.QuoteTokens({",", ";", "}"}))
						tree:GetToken("separators")[i] = self:NewToken("symbol", ",")
					else
						if not self:IsToken("}") then
							tree:GetToken("separators")[i] = self:ParseToken()
						end
					end

					i = i + 1
				end

				tree:SetToken("}", self:ExpectToken("}"))
				tree = self:EndNode(tree)
				return tree
			end
		end

		function META:ParseEmptyUnionTypeExpression()--[[#: Node | nil]]
			if not self:IsToken("|") then return end

			local node = self:StartNode("expression_empty_union")
			node:SetToken("|", self:ParseToken("|"))
			node = self:EndNode(node)
			return node
		end

		function META:ParseAsSubExpression(node--[[#: Node]])--[[#: Node | nil]]
			if not self:IsToken("as") then return end

			node:SetToken("as", self:ExpectToken("as"))
			node.type_expression = self:ExpectTypeExpression(0)
		end

		function META:ParsePostfixTypeOperatorSubExpression(left_node--[[#: Node]])--[[#: Node | nil]]
			if not typesystem_syntax:IsPostfixOperator(self:GetToken()) then return end

			local node = self:StartNode("expression_postfix_operator", left_node)
			node.value = self:ParseToken()
			node.left = left_node
			node = self:EndNode(node)
			return node
		end

		function META:ParseTypeCallSubExpression(left_node--[[#: Node]], primary_node--[[#: Node]])--[[#: Node | nil]]
			if not self:IsCallExpression(0) then return end

			local node = self:StartNode("expression_postfix_call", left_node)
			local start = self:GetToken()

			if self:IsToken("{") then
				node.expressions = {self:ParseTableTypeExpression()}
			elseif self:IsTokenType("string") then
				node.expressions = {self:ParseValueExpressionToken()}
			elseif self:IsToken("<|") then
				node:SetToken("call(", self:ExpectToken("<|"))
				node.expressions = self:ParseMultipleValues(self.ParseTypeExpression, 0)
				node:SetToken("call)", self:ExpectToken("|>"))
			else
				node:SetToken("call(", self:ExpectToken("("))
				node.expressions = self:ParseMultipleValues(self.ParseTypeExpression, 0)
				node:SetToken("call)", self:ExpectToken(")"))
			end

			local first = node.expressions[1]

			if
				primary_node.Type == "expression_value" and
				first and
				first.Type == "expression_value" and
				first.value.type == "string"
			then
				if primary_node.value.sub_type == "import" then
					self:HandleImportExpression(node, primary_node.value, first.value, start)
				elseif primary_node.value.sub_type == "import_data" then
					self:HandleImportDataExpression(node, first.value, start)
				end
			end

			node.left = left_node
			node.type_call = true
			node = self:EndNode(node)
			return node
		end

		function META:ParsePostfixTypeIndexExpressionSubExpression(left_node--[[#: Node]])--[[#: Node | nil]]
			if not self:IsToken("[") then return end

			local node = self:StartNode("expression_postfix_expression_index", left_node)
			node:SetToken("[", self:ExpectToken("["))
			node.expression = self:ExpectTypeExpression(0)
			node:SetToken("]", self:ExpectToken("]"))
			node.left = left_node
			node = self:EndNode(node)
			return node
		end

		-- x--[[# as T]] or y: the type ends where the comment does, or would be T or y
		function META:IsAfterCommentTypeEnd()--[[#: boolean]]
			local whitespace = self:GetToken().whitespace_text
			return whitespace ~= nil and whitespace:byte(1) == 93 -- ]
		end

		function META:ParseTypeSubExpression(node--[[#: Node]])--[[#: Node]]
			for _ = self:GetPosition(), self:GetLength() do
				if self:IsAfterCommentTypeEnd() then break end

				local left_node = node
				local found = self:ParseIndexSubExpression(left_node) or
					self:ParseSelfCallSubExpression(left_node) or
					self:ParsePostfixTypeOperatorSubExpression(left_node) or
					self:ParseTypeCallSubExpression(left_node, node) or
					self:ParsePostfixTypeIndexExpressionSubExpression(left_node) or
					self:ParseAsSubExpression(left_node)

				if not found then break end

				node = found
			end

			return node
		end

		function META:ParseTypeExpression(priority--[[#: number | nil]])--[[#: Node | nil]]
			if self.TealCompat then return self:ParseTealExpression(priority) end

			priority = priority or 0
			self:PushParserEnvironment("typesystem")
			local node--[[#: any]]
			local force_upvalue

			if self:IsToken("^") then force_upvalue = self:ExpectToken("^") end

			if
				self:IsToken("|") and
				not self:IsTokenOffset("|", 1)
				and
				typesystem_syntax:IsTypesystemExpression(self:GetTokenOffset(1)) and
				not self.Code:GetStringSlice(self:GetToken().stop + 1, self:GetTokenOffset(1).start - 1):find("\n")
			then
				self:ParseToken()
			end

			node = self:ParseParenthesisOrTupleTypeExpression() or
				self:ParseEmptyUnionTypeExpression() or
				self:ParsePrefixOperatorTypeExpression() or
				self:ParseAnalyzerFunctionExpression() or -- shared
				self:ParseFunctionSignatureExpression() or
				self:ParseTypeFunctionExpression() or -- shared
				self:ParseFunctionExpression() or -- shared
				self:ParseValueTypeExpression() or
				self:ParseKeywordValueTypeExpression() or
				self:ParseTableTypeExpression()
			local first = node

			if first then
				node = self:ParseTypeSubExpression(first)

				if
					first.Type == "expression_value" and
					(
						first.value.type == "letter" or
						first.value.sub_type == "..."
					)
				then
					first.standalone_letter = node or false

					if force_upvalue then
						first.force_upvalue = true
						first:SetToken("^", force_upvalue)
					end
				end
			end

			for _ = self:GetPosition(), self:GetLength() do
				-- 0<..1 and 0..<1 are ranges without the end the < is at, they are read here and not by the lexer
				-- as x<...y is code
				local exclusive_min = self:IsToken("<") and self:IsTokenOffset("..", 1)
				local info = typesystem_syntax:GetBinaryOperatorInfo(exclusive_min and self:GetTokenOffset(1) or self:GetToken())

				if not info then break end

				if self:IsAfterCommentTypeEnd() then break end

				if info.left_priority <= priority then break end

				if not node then break end

				local left_node = node
				node = self:StartNode("expression_binary_operator", left_node)

				if exclusive_min then node:SetToken("<..", self:ParseToken()) end

				node.value = self:ParseToken()

				if node.value.sub_type == ".." and self:IsToken("<") then
					node:SetToken("..<", self:ParseToken())
				end

				node.left = left_node
				node.right = self:ExpectTypeExpression(info.right_priority)
				node = self:EndNode(node)
			end

			self:PopParserEnvironment()

			return node
		end

		function META:IsTypeExpression()--[[#: boolean]]
			local token = self:GetToken()

			if token.type == "string" or token.type == "number" then return true end

			return not (
				not token or
				token.type == "end_of_file" or
				token.sub_type == (
					"}"
				)
				or
				token.sub_type == (
					","
				)
				or
				token.sub_type == (
					"]"
				)
				or
				(
					typesystem_syntax:IsKeyword(token) and
					not typesystem_syntax:IsPrefixOperator(token)
					and
					not typesystem_syntax:IsValue(token)
					and
					token.sub_type ~= "function"
				)
			)
		end

		function META:ExpectTypeExpression(priority--[[#: number | nil]])--[[#: Node]]
			local token = self:GetToken()

			if not typesystem_syntax:IsTypesystemExpression(token) then
				self:ErrorExpected("a type")
				return self:ErrorExpression()
			end

			local exp = self:ParseTypeExpression(priority)

			if not exp then
				self:ErrorExpected("a type")
				return self:ErrorExpression()
			end

			return exp
		end
	end

	do -- runtime
		local ParseTableExpression

		do
			function META:read_table_spread()--[[#: Nodes["expression_table_spread"] | nil]]
				if
					not (
						self:IsToken("...") and
						(
							self:IsTokenTypeOffset("letter", 1) or
							(
								self:IsTokenOffset("{", 1) or
								self:IsTokenOffset("(", 1)
							)
						)
					)
				then
					return
				end

				local node = self:StartNode("expression_table_spread")
				node:SetToken("...", self:ExpectToken("..."))
				node.expression = self:ExpectRuntimeExpression()
				node = self:EndNode(node)
				return node
			end

			function META:read_table_entry(i--[[#: number]])--[[#: Node]]
				if self:IsToken("[") then
					local node = self:StartNode("sub_statement_table_expression_value")
					node:SetToken("[", self:ExpectToken("["))
					node.key_expression = self:ExpectRuntimeExpression(0)
					node:SetToken("]", self:ExpectToken("]"))

					if self:IsToken(":") and not self:IsTokenOffset("(", 2) then
						node:SetToken(":", self:ExpectToken(":"))
						node.type_expression = self:ExpectTypeExpression(0)
					end

					if self:IsToken("=") then
						node:SetToken("=", self:ExpectToken("="))
						node.value_expression = self:ExpectRuntimeExpression(0)
					end

					node = self:EndNode(node)
					return node
				elseif
					self:IsTokenType("letter") and
					self:IsTokenOffset("=", 1) or
					self:IsTokenValue("readonly") and
					self:IsTokenTypeOffset("letter", 1) and
					self:IsTokenOffset("=", 2)
				then
					local node = self:StartNode("sub_statement_table_key_value")

					-- a field that is set when the table is made and not written to after
					if self:IsTokenValue("readonly") and not self:IsTokenOffset("=", 1) then
						node:SetToken("readonly", self:ParseToken())
					end

					node:SetToken("identifier", self:ExpectName())

					if self:IsToken(":") and not self:IsTokenOffset("(", 2) then
						node:SetToken(":", self:ExpectToken(":"))
						node.type_expression = self:ExpectTypeExpression(0)
					end

					node:SetToken("=", self:ExpectToken("="))
					local spread = self:read_table_spread()

					if spread then
						node.spread = spread
					else
						node.value_expression = self:ExpectRuntimeExpression()
					end

					node = self:EndNode(node)
					return node
				elseif
					self:IsTokenType("letter") and
					self:IsTokenOffset(":", 1) and
					not self:IsTokenOffset("(", 3)
				then
					local node = self:StartNode("sub_statement_table_key_value")
					node:SetToken("identifier", self:ExpectName())
					node:SetToken(":", self:ExpectToken(":"))
					node.type_expression = self:ExpectTypeExpression(0)

					if self:IsToken("=") then
						node:SetToken("=", self:ExpectToken("="))
						local spread = self:read_table_spread()

						if spread then
							node.spread = spread
						else
							node.value_expression = self:ExpectRuntimeExpression()
						end
					end

					node = self:EndNode(node)
					return node
				end

				local node = self:StartNode("sub_statement_table_index_value")
				local spread = self:read_table_spread()

				if spread then
					node.spread = spread
				else
					node.value_expression = self:ExpectRuntimeExpression()
				end

				node.key = i
				node = self:EndNode(node)
				return node
			end

			function META:ParseTableExpression()--[[#: Node | nil]]
				if not self:IsToken("{") then return end

				local tree = self:StartNode("expression_table")
				local in_ternary_middle = self.in_ternary_middle
				self.in_ternary_middle = nil
				tree:SetToken("{", self:ExpectToken("{"))
				tree.children = {}
				tree:SetToken("separators", {})
				local i = 1

				for _ = self:GetPosition(), self:GetLength() do
					if self:IsToken("}") then break end

					local entry = self:read_table_entry(i)

					if entry.Type == "sub_statement_table_index_value" and entry.spread then
						tree.spread = true
					end

					tree.children[i] = entry

					if
						not self:IsToken(",") and
						not self:IsToken(";")
						and
						not self:IsToken("}")
					then
						self:ErrorExpected(formating.QuoteTokens({",", ";", "}"}))
						tree:GetToken("separators")[i] = self:NewToken("symbol", ",")
					else
						if not self:IsToken("}") then
							tree:GetToken("separators")[i] = self:ParseToken()
						end
					end

					i = i + 1
				end

				tree:SetToken("}", self:ExpectToken("}"))
				self.in_ternary_middle = in_ternary_middle
				tree = self:EndNode(tree)
				return tree
			end
		end

		function META:ParsePostfixOperatorSubExpression(left_node--[[#: Node]])--[[#: Node | nil]]
			if not runtime_syntax:IsPostfixOperator(self:GetToken()) then return end

			local node = self:StartNode("expression_postfix_operator", left_node)
			node.value = self:ParseToken()
			node.left = left_node
			node = self:EndNode(node)
			return node
		end

		function META:ParsePostfixCalls(node--[[#: ref any]], primary_node--[[#: Node]])--[[#: nil]]
			local start = self:GetToken()

			if self:IsToken("{") then
				node.expressions = {self:ParseTableExpression()}
			elseif self:IsTokenType("string") then
				node.expressions = {self:ParseValueExpressionToken()}
			elseif self:IsToken("<|") then
				node:SetToken("call(", self:ExpectToken("<|"))
				node.expressions = self:ParseMultipleValues(self.ParseTypeExpression, 0)
				node:SetToken("call)", self:ExpectToken("|>"))
				node.type_call = true

				if self:IsToken("(") then
					local lparen = self:ExpectToken("(")
					-- f<|T|>(x) in code is a call of a generic function with x, which is code
					local runtime = self:GetCurrentParserEnvironment() == "runtime"
					local expressions = self:ParseMultipleValues(runtime and self.ParseRuntimeExpression or self.ParseTypeExpression, 0)
					local rparen = self:ExpectToken(")")

					if runtime then node.type_call = false end

					node.expressions_typesystem = node.expressions
					node.expressions = expressions
					node:SetToken("call_typesystem(", node:GetToken("call("))
					node:SetToken("call_typesystem)", node:GetToken("call)"))
					node:SetToken("call(", lparen)
					node:SetToken("call)", rparen)
				end
			elseif self:IsToken("!") then
				node:SetToken("!", self:ExpectToken("!"))
				node:SetToken("call(", self:ExpectToken("("))
				node.expressions = self:ParseMultipleValues(self.ParseTypeExpression, 0)
				node:SetToken("call)", self:ExpectToken(")"))
				node.type_call = true
			else
				node:SetToken("call(", self:ExpectToken("("))

				node.expressions = self:ParseMultipleValues(self.ParseRuntimeExpression, 0)

				node:SetToken("call)", self:ExpectToken(")"))
			end

			local first = node.expressions[1]

			if
				primary_node.Type == "expression_value" and
				first and
				first.Type == "expression_value" and
				first.value.type == "string" and
				(
					primary_node.value.sub_type == "import" or
					primary_node.value.sub_type == "dofile" or
					primary_node.value.sub_type == "loadfile" or
					primary_node.value.sub_type == "require" or
					primary_node.value.sub_type == "import_data"
				)
			then
				if primary_node.value.sub_type == "import_data" then
					self:HandleImportDataExpression(node, first.value, start)
				else
					self:HandleImportExpression(node, primary_node.value, first.value, start)
				end
			end
		end

		function META:ParseCallSubExpression(left_node--[[#: Node]], primary_node--[[#: Node]])--[[#: Node | nil]]
			if not self:IsCallExpression(0) then return end

			-- in Teal a ( on a new line starts a new statement
			if self.TealCompat and self:IsToken("(") then
				local prev = self:GetTokenOffset(-1)

				if self.Code:GetStringSlice(prev.stop + 1, self:GetToken().start - 1):find("\n") then
					self.teal_used = true
					return
				end
			end

			if primary_node and primary_node.Type == "expression_function" then
				if not primary_node:GetToken("wrap)") then return end
			end

			local node = self:StartNode("expression_postfix_call", left_node)
			-- a?.b(), the call is not made either when a is nil
			node.safe_navigation = (
					left_node.Type == "expression_binary_operator" or
					left_node.Type == "expression_postfix_expression_index" or
					left_node.Type == "expression_postfix_call"
				)
				and
				left_node.safe_navigation
			local in_ternary_middle = self.in_ternary_middle
			self.in_ternary_middle = nil
			self:ParsePostfixCalls(node, primary_node)
			self.in_ternary_middle = in_ternary_middle
			node.left = left_node
			node = self:EndNode(node)
			return node
		end

		function META:ParsePostfixIndexExpressionSubExpression(left_node--[[#: Node]])--[[#: Node | nil]]
			if not self:IsToken("[") then return end

			local node = self:StartNode("expression_postfix_expression_index", left_node)
			node:SetToken("[", self:ExpectToken("["))
			local in_ternary_middle = self.in_ternary_middle
			self.in_ternary_middle = nil
			node.expression = self:ExpectRuntimeExpression()
			self.in_ternary_middle = in_ternary_middle
			node:SetToken("]", self:ExpectToken("]"))
			node.left = left_node
			node = self:EndNode(node)
			return node
		end

		function META:ParseSafeNavigationIndexSubExpression(left_node--[[#: Node]])--[[#: Node | nil]]
			-- a?.field
			if not (self:IsToken("?.") and self:IsTokenTypeOffset("letter", 1)) then
				return
			end

			local node = self:StartNode("expression_binary_operator", left_node)
			node.value = self:ParseToken()
			node.right = self:ParseValueExpressionName()
			node.left = left_node
			node.safe_navigation = true
			node = self:EndNode(node)
			return node
		end

		function META:ParseSafeNavigationPostfixIndexSubExpression(left_node--[[#: Node]])--[[#: Node | nil]]
			-- a?.[key]
			if not (self:IsToken("?.") and self:IsTokenOffset("[", 1)) then return end

			local node = self:StartNode("expression_postfix_expression_index", left_node)
			node.value = self:ParseToken() -- consume ?. (will be used as safe navigation marker)
			node:SetToken("[", self:ExpectToken("["))
			node.expression = self:ExpectRuntimeExpression()
			node:SetToken("]", self:ExpectToken("]"))
			node.left = left_node
			node.safe_navigation = true
			node = self:EndNode(node)
			return node
		end

		function META:ParseSafeNavigationCallSubExpression(left_node--[[#: Node]], primary_node--[[#: Node]])--[[#: Node | nil]]
			if not (self:IsToken("?.") and self:IsCallExpression(1)) then return end

			if primary_node and primary_node.Type == "expression_function" then
				if not primary_node:GetToken("wrap)") then return end
			end

			local node = self:StartNode("expression_postfix_call", left_node)
			node.value = self:ParseToken() -- consume ?. (will be used as safe navigation marker)
			self:ParsePostfixCalls(node, primary_node)
			node.left = left_node
			node.safe_navigation = true
			node = self:EndNode(node)
			return node
		end

		function META:ParseSafeNavigationSelfCallSubExpression(left_node--[[#: Node]])--[[#: Node | nil]]
			-- obj?.:method(...)
			if
				not (
					self:IsToken("?.") and
					self:IsTokenOffset(":", 1) and
					self:IsTokenTypeOffset("letter", 2) and
					self:IsCallExpression(3)
				)
			then
				return
			end

			local node = self:StartNode("expression_binary_operator", left_node)
			node.value = self:ParseToken() -- consume ?. (will be used as safe navigation marker)
			node.value = self:ParseToken() -- consume :
			node.right = self:ParseValueExpressionName()
			node.left = left_node
			node.safe_navigation = true
			node = self:EndNode(node)
			return node
		end

		function META:ParseSubExpression(node--[[#: Node]])--[[#: Node | nil]]
			for _ = self:GetPosition(), self:GetLength() do
				local left_node = node

				if
					self:IsToken(":") and
					(
						not self:IsTokenTypeOffset("letter", 1) or
						not self:IsCallExpression(2)
					)
					and
					-- special case for autocompletion to work while typing and : is the last character of the code
					not self:IsTokenTypeOffset("end_of_file", 2)
					and
					-- don't consume : in ternary middle expression (spec: b cannot contain method calls)
					not self.in_ternary_middle
				then
					node:SetToken(":", self:ExpectToken(":"))
					node.type_expression = self:ExpectTypeExpression(0)
				elseif self:IsToken("as") then
					node:SetToken("as", self:ExpectToken("as"))
					node.type_expression = self:ExpectTypeExpression(0)
				elseif self.TealCompat and self:IsTokenValue("is") then
					-- x is T in Teal binds like a call, not t is T is not (t is T)
					node = self:ParseTealIsExpression(node)

					break
				end

				local found = self:ParseSafeNavigationIndexSubExpression(left_node) or
					self:ParseSafeNavigationPostfixIndexSubExpression(left_node) or
					self:ParseSafeNavigationCallSubExpression(left_node, node) or
					self:ParseSafeNavigationSelfCallSubExpression(left_node) or
					self:ParseIndexSubExpression(left_node) or
					self:ParseSelfCallSubExpression(left_node) or
					self:ParseCallSubExpression(left_node, node) or
					self:ParsePostfixOperatorSubExpression(left_node) or
					self:ParsePostfixIndexExpressionSubExpression(left_node)

				if not found then break end

				node = found
			end

			return node
		end

		function META:ParsePrefixOperatorExpression()--[[#: Node | nil]]
			if not runtime_syntax:IsPrefixOperator(self:GetToken()) then return end

			local node = self:StartNode("expression_prefix_operator")
			node.value = self:ParseToken()
			node:SetToken(1, node.value)
			node.right = self:ExpectRuntimeExpression(math_huge)
			node = self:EndNode(node)
			return node
		end

		function META:ParseParenthesisExpression()--[[#: Node | nil]]
			if not self:IsToken("(") then return end

			local pleft = self:ExpectToken("(")
			local in_ternary_middle = self.in_ternary_middle
			self.in_ternary_middle = nil
			local node = self:ExpectRuntimeExpression(0)
			self.in_ternary_middle = in_ternary_middle
			wrap_in_parentheses(node, pleft, self:ExpectToken(")"))
			return node
		end

		function META:ParseValueExpression()--[[#: Node | nil]]
			if not runtime_syntax:IsValue(self:GetToken()) then return end

			return self:ParseValueExpressionToken()
		end

		function META:HandleImportExpression(
			node--[[#: Nodes["expression_postfix_call"] ]],
			tkname--[[#: Token]],
			tk_path--[[#: Token]],
			start--[[#: Token]]
		)
			assert(tk_path.type == "string", "expected string token for import path")

			if self.config.skip_import and not self.config.import_validation_only then
				return
			end

			if self.dont_hoist_next_import then
				self.dont_hoist_next_import = false
				return
			end

			local str = tk_path:GetStringValue()
			local path

			-- the libraries of luajit are not part of the code that is analyzed, what they provide is
			-- in the definitions of the analyzer
			if tkname.sub_type == "require" and str:sub(1, 4) == "jit." then return end

			-- the body of an analyzer function is run by the analyzer, where require is the require of luajit
			if
				tkname.sub_type == "require" and
				(
					_G.dont_hoist_import--[[# as number | nil]]
				) and
				(
					_G.dont_hoist_import--[[# as number]]
				) > 0
			then
				return
			end

			if tkname.sub_type == "require" then path = path_util.ResolveRequire(str) end

			path = path_util.Resolve(
				path or str,
				self.config.root_directory,
				self.config.working_directory,
				self.config.file_path
			)

			if tkname.sub_type == "require" then
				if not path_util.Exists(path) then return end
			end

			local dont_hoist_count = _G.dont_hoist_import--[[# as number | nil]]
			local dont_hoist_import = dont_hoist_count and dont_hoist_count > 0
			node.require_expression = tkname.sub_type == "require"
			node.import_expression = not node.require_expression
			node.cache_imports_like_require = node.import_expression and self.config.cache_imports_like_require or false
			node.path = path
			local root_node = assert(
				self.config.root_statement_override_data or
					self.config.root_statement_override or
					self.RootStatement,
				"parsed outside of a root"
			)
			root_node.imported = root_node.imported or {}
			local imported = root_node.imported
			node.key = tkname.sub_type == "require" and
				str or
				(
					self.config.cache_imports_like_require and
					str or
					path
				)
			local key = node.key

			if tkname.sub_type ~= "require" and key:sub(1, 2) == "./" then
				key = key:sub(3)
			end

			if self.config.import_validation_only then
				imported[key] = false
				node.RootStatement = false
				validate_import_path(self, str, path, start)
			else
				if imported[key] == nil and not should_follow_import(self, path) then
					imported[key] = false
					node.RootStatement = false
				elseif imported[key] == nil then
					imported[key] = node
					local root, err = self:ParseFile(
						path,
						{
							root_statement_override = root_node,
							path = node.path,
							working_directory = self.config.working_directory,
							inline_require = not root_node.data_import,
							cache_imports_like_require = self.config.cache_imports_like_require,
							on_parsed_node = self.config.on_parsed_node,
							pre_read_file = self.config.pre_read_file,
							on_read_file = self.config.on_read_file,
							on_parsed_file = self.config.on_parsed_file,
							root_directory = self.config.root_directory,
							import_budget = self.config.import_budget,
						}
					)

					if not root then
						self:Error(
							"error importing file: $1",
							start,
							start,
							get_import_error_details(str, path, err)
						)
					end

					imported[key] = root
					node.RootStatement = root or false
				else
					-- ugly way of dealing with recursive require
					node.RootStatement = imported[key]
				end
			end

			if root_node.data_import and dont_hoist_import then
				root_node.imports = root_node.imports or {}
				table_insert(root_node.imports, node)
				return
			end

			if tkname.sub_type == "require" and not self.config.inline_require then
				root_node.imports = root_node.imports or {}
				table_insert(root_node.imports, node)
				return
			end

			local root = assert(self.RootStatement, "parsed outside of a root")
			root.imports = root.imports or {}
			table_insert(root.imports, node)
		end

		function META:HandleImportDataExpression(node--[[#: Nodes["expression_postfix_call"] ]], tk_path--[[#: Token]], start--[[#: Token]])
			assert(tk_path.type == "string", "expected string token for import path")

			if self.config.skip_import and not self.config.import_validation_only then
				return
			end

			local path = tk_path:GetStringValue()
			node.import_expression = true
			node.cache_imports_like_require = self.config.cache_imports_like_require or false
			node.path = path_util.Resolve(
				path,
				self.config.root_directory,
				self.config.working_directory,
				self.config.file_path
			)
			local key = "DATA_" .. node.path
			node.key = key
			local root_node = assert(self.config.root_statement_override or self.RootStatement, "parsed outside of a root")
			root_node.imported = root_node.imported or {}
			local imported = root_node.imported
			root_node.data_import = true
			local data
			local err

			if self.config.import_validation_only then
				validate_import_path(self, path, node.path, start)
				node.data = node.data or ""
			elseif not imported[key] then
				imported[key] = node

				if node.path:sub(-3) == "lua" then
					local root, err = self:ParseFile(
						node.path,
						{
							root_statement_override_data = root_node,
							path = node.path,
							working_directory = self.config.working_directory,
							cache_imports_like_require = self.config.cache_imports_like_require,
							on_parsed_node = self.config.on_parsed_node,
							pre_read_file = self.config.pre_read_file,
							on_read_file = self.config.on_read_file,
							on_parsed_file = self.config.on_parsed_file,
							root_directory = self.config.root_directory,
							import_budget = self.config.import_budget,
						--inline_require = true,
						}
					)

					if not root then
						self:Error(
							"error importing file: $1",
							start,
							start,
							get_import_error_details(path, node.path, err)
						)
						-- there is no data, what is wrong is said by the error
						data = ""
					else
						data = root:Render{
							pretty_print = true,
							comment_type_annotations = false,
							type_annotations = true,
							inside_data_import = true,
							no_newlines = false,
						}
					end
				else
					local f
					f, err = io_open(node.path, "rb")

					if f then
						data = f:read("*a")
						f:close()
					end
				end

				if not data then
					self:Error(
						"error importing file: $1",
						start,
						start,
						get_import_error_details(path, node.path, err or "failed to read import data")
					)
					data = ""
				end

				node.data = data
			else
				-- the key is only of what is imported as data, the file itself is imported by its path
				node.data = (imported[key]--[[# as CallNode]]).data
			end

			if (_G.dont_hoist_import--[[# as number | nil]]) and (_G.dont_hoist_import--[[# as number]]) > 0 then return end

			local root = assert(self.RootStatement, "parsed outside of a root")
			root.imports = root.imports or {}
			table_insert(root.imports, node)
			return node
		end

		function META:ParseTernaryExpression(condition--[[#: Node]])--[[#: Node]]
			local node = self:StartNode("expression_ternary")
			node.condition = condition
			node:SetToken("?", self:ExpectToken("?"))
			-- Parse middle expression (cannot contain method calls due to : ambiguity)
			local in_ternary_middle = self.in_ternary_middle
			self.in_ternary_middle = true
			node.then_expr = self:ExpectRuntimeExpression(0)
			self.in_ternary_middle = in_ternary_middle

			-- The : is required for ternary operator
			if not self:IsToken(":") then
				self:ErrorExpected(formating.QuoteToken(":") .. " in the ternary expression")
				return self:ErrorExpression()
			end

			node:SetToken(":", self:ExpectToken(":"))
			node.else_expr = self:ExpectRuntimeExpression(0)

			node = self:EndNode(node)
			return node
		end

		function META:ParseRuntimeExpression(priority--[[#: number | nil]])--[[#: Node | false]]
			if self:GetCurrentParserEnvironment() == "typesystem" then
				return self:ParseTypeExpression(priority) or false
			end

			priority = priority or 0
			local node = self:ParseParenthesisExpression() or
				self:ParsePrefixOperatorExpression() or
				self:ParseAnalyzerFunctionExpression() or
				self:ParseFunctionExpression() or
				self:ParseShortFunctionExpression() or
				self:ParseValueExpression() or
				self:ParseTableExpression() or
				self:ParseLSXExpression()
			local first = node

			if first then
				node = self:ParseSubExpression(first)

				if
					first.Type == "expression_value" and
					(
						first.value.type == "letter" or
						first.value.sub_type == "..."
					)
				then
					first.standalone_letter = node or false
				end
			end

			for _ = self:GetPosition(), self:GetLength() do
				if self:IsTokenOffset("=", 1) then break end

				-- Check for ternary operator ? (lowest precedence, right-assoc)
				-- Exclude ?. (safe navigation) from being treated as ternary
				if node and self:IsToken("?") and not self:IsToken("?.") and not self.in_ternary_middle then
					node = self:ParseTernaryExpression(node)

					break
				end

				local info = runtime_syntax:GetBinaryOperatorInfo(self:GetToken())

				if not info then break end

				if info.left_priority <= priority then break end

				if not node then break end

				local left_node = node
				node = self:StartNode("expression_binary_operator", left_node)
				node.value = self:ParseToken()
				node.left = left_node
				left_node.parent = node
				node.right = self:ExpectRuntimeExpression(info.right_priority)
				node = self:EndNode(node)
			end

			return node or false
		end

		function META:ExpectRuntimeExpression(priority--[[#: number | nil]])--[[#: Node]]
			local token = self:GetToken()
			local exp = self:ParseRuntimeExpression(priority)

			if not exp then
				self:ErrorExpected("an expression")
				return self:ErrorExpression()
			end

			return exp
		end
	end
end
