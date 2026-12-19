--[[HOTRELOAD
	run_test("test/tests/nattlua/parser.lua")
	run_test("test/performance/parser.lua")
]]
--ANALYZE
local Code = require("nattlua.code").New
local Lexer = require("nattlua.lexer.lexer").New
local Emitter = require("nattlua.emitter.emitter").New
local path_util = require("nattlua.other.path")
local math = _G.math
local math_huge = math.huge
local table_insert = _G.table.insert
local ipairs = _G.ipairs
local pcall = _G.pcall
local xpcall = _G.xpcall
local assert = _G.assert
local debug = _G.debug
local io = _G.io

--[[#local type { Token, TokenType } = import("~/nattlua/lexer/token.lua")]]

--[[#local type { NodeKind, ExpressionKind, StatementKind, Nodes, Node, expression, statement } = import("./node.lua")]]

local META = require("nattlua.parser.base")()
require("nattlua.parser.expressions")(META)
require("nattlua.parser.statements")(META)
require("nattlua.parser.teal")(META)
local teal_translate = require("nattlua.parser.teal_translate")
require("nattlua.parser.lsx")(META)

-- the words that start a statement or end a block, which a modifier is not followed by. The function of
-- ref function=(any)>(any) is not one
local statement_words = {
	["local"] = true,
	["if"] = true,
	["for"] = true,
	["while"] = true,
	["repeat"] = true,
	["return"] = true,
	["break"] = true,
	["do"] = true,
	["end"] = true,
	["else"] = true,
	["elseif"] = true,
	["until"] = true,
}

local function starts_statement_or_ends_block(self--[[#: META.@SelfArgument]])--[[#: boolean]]
	local tk = self:GetTokenOffset(1)

	if tk.type ~= "letter" then return false end

	if tk.sub_type == "function" then return not self:IsTokenOffset("=", 2) end

	return statement_words[tk.sub_type or ""] == true
end

-- the modifiers are in order and also by their name
function META:ParseModifiers()--[[#: {[number | string] = any} | nil]]
	local modifiers--[[#: {[number | string] = any} | nil]]

	while
		self:IsToken("<") and
		self:IsTokenTypeOffset("letter", 1) and
		self:IsTokenOffset(">", 2)
	do
		local tk_left = self:ParseToken()
		local tk = self:ParseToken()
		local tk_right = self:ParseToken()

		if not modifiers then modifiers = {} end

		modifiers[tk.value] = tk_left
		modifiers[#modifiers + 1] = {tk_left, tk, tk_right}
	end

	while self:IsTokenType("letter") do
		local tk = self:GetToken()

		if tk.sub_type == "ref" or tk.sub_type == "literal" then
			-- a modifier is followed by what it is for, which is not a keyword like the local of the statement after
			if
				self:IsTokenOffset("=", 1) or
				self:IsTokenOffset(",", 1) or
				self:IsTokenOffset(")", 1) or
				self:IsTokenOffset("in", 1) or
				self:IsTokenOffset(":", 1) or
				self:IsTokenOffset(";", 1) or
				self:IsTokenTypeOffset("end_of_file", 1) or
				starts_statement_or_ends_block(self)
			then
				break
			end

			if not modifiers then modifiers = {} end

			modifiers[tk.sub_type] = tk
			modifiers[#modifiers + 1] = tk
			self:Advance(1)
		else
			break
		end
	end

	return modifiers
end

function META:ParseIdentifier(expect_type--[[#: nil | boolean]], expect_modifiers--[[#: nil | boolean]])--[[#: Nodes["expression_value"] | nil]]
	local modifiers = expect_modifiers ~= false and self:ParseModifiers()

	if not self:IsTokenType("letter") and not self:IsToken("...") then return end

	local node = self:StartNode("expression_value") -- as ValueExpression ]]
	node.is_identifier = true
	node.modifiers = modifiers

	if self:IsToken("...") then
		node.value = self:ExpectToken("...")
	else
		node.value = self:ExpectName()

		if self:IsToken("<") and not node.modifiers then
			node:SetToken("<", self:ExpectToken("<"))
			node.attribute = self:ExpectTokenType("letter")
			node:SetToken(">", self:ExpectToken(">"))
		end

		-- x?: T in Teal is x: T | nil
		if self.TealCompat and self:IsToken("?") then
			self:ExpectToken("?")
			node.teal_optional = true
		end
	end

	if expect_type ~= false then
		if self:IsToken(":") or expect_type then
			node:SetToken(":", self:ExpectToken(":"))

			if expect_modifiers then
				local more_modifiers = self:ParseModifiers()

				if more_modifiers then
					if node.modifiers then
						for i = 1, #more_modifiers do
							node.modifiers[#node.modifiers + 1] = more_modifiers[i]
						end
					else
						node.modifiers = more_modifiers
					end
				end
			end

			node.type_expression = self:ExpectTypeExpression(0)

			if node.teal_optional then
				node.type_expression.teal = {kind = "optional", type = node.type_expression.teal}
			end

			-- ...: T in Teal is any number of T
			if self.TealCompat and node.value.sub_type == "..." and node.type_expression.teal then
				node.type_expression.teal = {kind = "vararg", type = node.type_expression.teal}
			end
		end
	end

	node = self:EndNode(node)
	return node
end

-- a name that is given to something, like what is after a . or a :
function META:ParseValueExpressionName()--[[#: Nodes["expression_value"] ]]
	local node = self:StartNode("expression_value")
	node.value = self:ExpectName()
	node = self:EndNode(node)
	return node
end

function META:ParseValueExpressionToken(expect_value--[[#: nil | string]])--[[#: Nodes["expression_value"] ]]
	local node = self:StartNode("expression_value")
	node.value = expect_value and self:ExpectToken(expect_value) or self:ParseToken()
	node = self:EndNode(node)
	return node
end

local function is_end(tk--[[#: Token]])
	return tk.sub_type == "end"
end

function META:ParseStatementsUntilEnd(out--[[#: List<|Node|> | nil]])--[[#: List<|Node|>]]
	return self:ParseStatementsUntilCondition(is_end, out)
end

function META:ParseValueExpressionType(expect_value--[[#: TokenType]])--[[#: Node]]
	local node = self:StartNode("expression_value")
	node.value = self:ExpectTokenType(expect_value)
	node = self:EndNode(node)
	return node
end

function META:ParseReturnTypeWithPotentialModifier()--[[#: Node | nil]]
	local modifiers = self:ParseModifiers()
	local node = self:ExpectTypeExpression(0)
	node.modifiers = modifiers
	return node
end

function META:ParseFunctionBody(
	node--[[#: Nodes["expression_function"] | Nodes["statement_function"] | Nodes["statement_type_function"] | Nodes["statement_local_function"] ]]
)
	-- function<|T: any|>(x: T) is a generic function, like local function f<|T: any|>(x: T)
	if self:IsToken("<|") then
		node:SetToken("arguments_typesystem(", self:ExpectToken("<|"))
		node.identifiers_typesystem = self:ParseMultipleValues(self.ParseIdentifier, true)
		node:SetToken("arguments_typesystem)", self:ExpectToken("|>"))
	elseif self.TealCompat and self:IsToken("<") then
		node:SetToken("arguments_typesystem(", self:NewToken("symbol", "<|"))
		node.identifiers_typesystem = self:ParseTealFunctionTypeArguments()
		node:SetToken("arguments_typesystem)", self:NewToken("symbol", "|>"))
	end

	node:SetToken("arguments(", self:ExpectToken("("))
	node.identifiers = self:ParseMultipleValues(self.ParseIdentifier, nil, true)
	node:SetToken("arguments)", self:ExpectToken(")", node:GetToken("arguments(")))

	if self:IsToken(":") then
		node:SetToken("return:", self:ExpectToken(":"))
		self:PushParserEnvironment("typesystem")

		if self.TealCompat then
			node.return_types = self:ParseTealReturnTypes()
		else
			node.return_types = self:ParseMultipleValues(self.ParseReturnTypeWithPotentialModifier, 0)
		end

		self:PopParserEnvironment()
	end

	local in_ternary_middle = self.in_ternary_middle
	self.in_ternary_middle = nil
	node.statements = self:ParseStatementsUntilEnd()
	self.in_ternary_middle = in_ternary_middle
	node:SetToken("end", self:ExpectToken("end", node:GetToken("function")))
	return node
end

function META:ParseTypeFunctionBody(
	node--[[#: Nodes["expression_type_function"] | Nodes["statement_type_function"] | Nodes["statement_function"] | Nodes["statement_local_type_function"] ]]
)
	if self:IsToken("!") then
		node:SetToken("!", self:ExpectToken("!"))
		node:SetToken("arguments(", self:ExpectToken("("))
		node.identifiers = self:ParseMultipleValues(self.ParseIdentifier, true)

		if self:IsToken("...") then
			table_insert(node.identifiers, self:ParseValueExpressionToken("..."))
		end

		node:SetToken("arguments)", self:ExpectToken(")"))
	else
		node:SetToken("arguments(", self:ExpectToken("<|"))
		node.identifiers = self:ParseMultipleValues(self.ParseIdentifier, true, true)

		if self:IsToken("...") then
			table_insert(node.identifiers, self:ParseValueExpressionToken("..."))
		end

		node:SetToken("arguments)", self:ExpectToken("|>", node:GetToken("arguments(")))

		if self:IsToken("(") then
			local lparen = self:ExpectToken("(")
			local identifiers = self:ParseMultipleValues(self.ParseIdentifier, true, true)
			local rparen = self:ExpectToken(")")
			node.identifiers_typesystem = node.identifiers or false
			node.identifiers = identifiers
			node:SetToken("arguments_typesystem(", node:GetToken("arguments("))
			node:SetToken("arguments_typesystem)", node:GetToken("arguments)"))
			node:SetToken("arguments(", lparen)
			node:SetToken("arguments)", rparen)
		end
	end

	if self:IsToken(":") then
		node:SetToken("return:", self:ExpectToken(":"))
		self:PushParserEnvironment("typesystem")
		node.return_types = self:ParseMultipleValues(self.ExpectTypeExpression, 0)
		self:PopParserEnvironment()
	end

	if node.identifiers_typesystem then
		node.environment = "runtime"
		self:PushParserEnvironment("runtime")
	else
		node.environment = "typesystem"
		self:PushParserEnvironment("typesystem")
	end

	local start = self:GetToken()
	node.statements = self:ParseStatementsUntilEnd()
	node:SetToken("end", self:ExpectToken("end", start, start))
	self:PopParserEnvironment()
	return node
end

function META:ParseTypeFunctionArgument(expect_type--[[#: nil | boolean]])--[[#: Node | nil]]
	if self:IsToken(")") then return end

	if self:IsToken("...") then return end

	if expect_type or self:IsTokenType("letter") and self:IsTokenOffset(":", 1) then
		local identifier = self:ParseToken()
		local token = self:ExpectToken(":")
		local exp = self:ExpectTypeExpression(0)
		exp:SetToken(":", token)
		exp.identifier = identifier
		return exp
	end

	return self:ExpectTypeExpression(0)
end

function META:ParseAnalyzerFunctionBody(
	node--[[#: Nodes["expression_analyzer_function"] | Nodes["statement_analyzer_function"] | Nodes["statement_local_analyzer_function"] ]],
	type_args--[[#: boolean | nil]]
)
	self:PushParserEnvironment("runtime")
	node:SetToken("arguments(", self:ExpectToken("("))
	node.identifiers = self:ParseMultipleValues(self.ParseTypeFunctionArgument, type_args)

	if self:IsToken("...") then
		local vararg = self:StartNode("expression_value")
		vararg.value = self:ExpectToken("...")

		if self:IsToken(":") or type_args then
			vararg:SetToken(":", self:ExpectToken(":"))
			vararg.type_expression = self:ExpectTypeExpression(0)
		else
			if self:IsTokenType("letter") then
				vararg.type_expression = self:ExpectTypeExpression(0)
			end
		end

		vararg = self:EndNode(vararg)
		table_insert(node.identifiers, vararg)
	end

	node:SetToken("arguments)", self:ExpectToken(")", node:GetToken("arguments(")))

	if self:IsToken(":") then
		node:SetToken("return:", self:ExpectToken(":"))
		self:PushParserEnvironment("typesystem")
		node.return_types = self:ParseMultipleValues(self.ParseTypeExpression, 0)
		self:PopParserEnvironment()
		local start = self:GetToken()
		_G.dont_hoist_import = (_G.dont_hoist_import or 0) + 1
		node.statements = self:ParseStatementsUntilEnd()
		_G.dont_hoist_import = (_G.dont_hoist_import or 0) - 1
		node:SetToken("end", self:ExpectToken("end", start, start))
	elseif not self:IsToken(",") then
		local start = self:GetToken()
		_G.dont_hoist_import = (_G.dont_hoist_import or 0) + 1
		node.statements = self:ParseStatementsUntilEnd()
		_G.dont_hoist_import = (_G.dont_hoist_import or 0) - 1
		node:SetToken("end", self:ExpectToken("end", start, start))
	end

	self:PopParserEnvironment()

	do
		local em = Emitter({type_annotations = false})
		em:EmitFunctionBody(node, true)
		em:EmitToken(node:GetToken("end"))
		local func, code = self:CompileLuaAnalyzerDebugCode(
			"return function " .. em:Concat(),
			node,
			node:GetToken("arguments)"),
			node:GetToken("end")
		)
		node.compiled_function = func()
	end

	return node
end

function META:LexString(str--[[#: string]], config--[[#: nil | any]])
	config = config or {}
	local code = Code(str, config.file_path or str:sub(1, 20))
	local lexer = Lexer(code)
	lexer.OnError = self.OnError
	local ok, tokens = xpcall(lexer.GetTokens, debug.traceback, lexer)

	if not ok then return nil, tokens end

	return tokens, code
end

function META:ParseString(str--[[#: string]], config--[[#: nil | any]])--[[#: Node | nil, any]]
	local tokens, code = self:LexString(str, config)

	if not tokens then return nil, code end

	local parser = self.New(tokens, code, config)
	parser.OnError = self.OnError
	local ok, node = xpcall(parser.ParseRootNode, debug.traceback, parser)

	if not ok then return nil, node end

	if self.config.on_parsed_file then
		self.config.on_parsed_file(config and config.file_path or nil, {
			Tokens = tokens,
			Code = code,
			SyntaxTree = node,
		})
	end

	node.lexer_tokens = tokens
	node.parser = parser
	node.code = code
	return node
end

local function read_file(self, path--[[#: string]])
	path = path_util.Resolve(
		path,
		self.config.root_directory,
		self.config.working_directory,
		self.config.file_path
	)

	if self.config.pre_read_file then
		local code = self.config.pre_read_file(self, path)

		if code then return code end
	end

	local f = assert(io.open(path, "rb"))
	local code = f:read("*a")
	f:close()

	if not code then
		debug.trace()
		error(path .. " is empty", 2)
	end

	if self.config.on_read_file then self.config.on_read_file(self, path, code) end

	return code
end

local function format_parse_file_error(path--[[#: string]], err)
	err = err == nil and "parser returned no error details" or tostring(err)
	return err .. " path: " .. tostring(path)
end

function META:ParseFile(path--[[#: string]], config--[[#: nil | any]])
	local ok, code = pcall(read_file, self, path)

	if not ok then return nil, format_parse_file_error(path, code) end

	config = config or {}
	config.file_path = config.file_path or path
	config.file_name = config.file_name or "@" .. path
	local root, err = self:ParseString(code, config)

	if not root then return nil, format_parse_file_error(path, err) end

	return root
end

local imported_index = nil

function META:ParseRootNode()--[[#: Node]]
	local node = self:StartNode("statement_root")
	self.RootStatement = self.config and self.config.root_statement_override or node
	local shebang
	local statements = {}
	node.statements = statements

	if self:IsTokenType("shebang") then
		shebang = self:StartNode("statement_shebang")
		shebang:SetToken("shebang", self:ExpectTokenType("shebang"))
		shebang = self:EndNode(shebang)
		node:SetToken("shebang", shebang:GetToken("shebang"))
		table_insert(statements, shebang)
	end

	if self.config.emit_environment and not self.config.skip_import then
		if not imported_index then
			imported_index = true
			imported_index = self:ParseString([[import("nattlua/definitions/index.nlua")]])
		end

		if imported_index and imported_index ~= true then
			local root = assert(self.RootStatement, "parsed outside of a root")
			root.imports = root.imports or {}

			for _, import in ipairs(imported_index.imports) do
				table_insert(root.imports, import)
			end

			table_insert(statements, imported_index.statements[1])
		end
	end

	self:ParseStatementsUntilCondition(nil, statements)

	if self:IsTokenType("end_of_file") then
		local eof = self:StartNode("statement_end_of_file")
		eof:SetToken("end_of_file", self.tokens[#self.tokens])
		eof = self:EndNode(eof)
		table_insert(statements, eof)
		node:SetToken("eof", eof:GetToken("end_of_file"))
	end

	if self.teal_used and not self.config.skip_teal_translate then
		teal_translate.Translate(node, self)
	end

	node = self:EndNode(node)
	return node
end

function META:ParseStatement()--[[#: Node | false]]
	if self:IsTokenType("end_of_file") then return false end

	local node = self:ParseDebugCodeStatement() or
		self:ParseReturnStatement() or
		self:ParseBreakStatement() or
		self:ParseContinueStatement() or
		self:ParseSemicolonStatement() or
		self:ParseGotoStatement() or
		self:ParseGotoLabelStatement() or
		self:ParseRepeatStatement() or
		self:ParseTealStatement() or
		self:ParseAnalyzerFunctionStatement() or
		self:ParseFunctionStatement() or
		self:ParseLocalTypeFunctionStatement() or
		self:ParseLocalFunctionStatement() or
		self:ParseLocalAnalyzerFunctionStatement() or
		self:ParseLocalTypeAssignmentStatement() or
		self:ParseLocalDestructureAssignmentStatement() or
		self:ParseLocalAssignmentStatement() or
		self:ParseTypeAssignmentStatement() or
		self:ParseDoStatement() or
		self:ParseIfStatement() or
		self:ParseWhileStatement() or
		self:ParseNumericForStatement() or
		self:ParseGenericForStatement() or
		self:ParseDestructureAssignmentStatement() or
		self:ParseCallOrAssignmentStatement()
	return node
end

return META
