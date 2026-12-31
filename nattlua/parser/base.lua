--[[#local type { Token, TokenType } = import("~/nattlua/lexer/token.lua")]]

--[[#local type { NodeKind, Nodes, Node, RootNode } = import("~/nattlua/parser/node.lua")]]

--[[#local type ParserConfig = import("~/nattlua/parser/config.nlua")]]

--[[#local type { Code } = import<|"~/nattlua/code.lua"|>]]

--[[#local type NodeType = "expression" | "statement"]]
local NewNode = require("nattlua.parser.node").New
local ipairs = _G.ipairs
local assert = _G.assert
local type = _G.type
local table = _G.table
local math_min = math.min
local select = _G.select
local os_clock = os.clock
local class = require("nattlua.other.class")
local formating = require("nattlua.other.formating")
local VirtualToken = require("nattlua.lexer.token").NewVirtualToken
local runtime_syntax = require("nattlua.syntax.runtime")
return function()
	local META = class.CreateTemplate("parser")
	--[[#type META.@SelfArgument = {
		@Name = "Parser",
		config = ParserConfig,
		Code = Code,
		tokens = List<|Token|>,
		TokenPosition = number,
		suppress_on_parsed_node = false | {parent = Node | false, node_stack = List<|Node|>},
		RootStatement = false | RootNode,
		-- for the timeout check
		in_ternary_middle = boolean | nil,
		-- the labels and the gotos of the blocks that are being parsed, the innermost last, with the index of the statement
		-- that they are, or that the goto is in
		goto_blocks = List<|{labels = Map<|string, number|>, gotos = List<|{node = Nodes["statement_goto"], index = number}|>}|>,
		check_count = number,
		start_time = false | number,
		last_checkpoint_count = number,
		last_checkpoint_time = false | number,
		-- the code is Teal
		TealCompat = boolean,
		-- Teal syntax was parsed, which nattlua/parser/teal_translate.lua makes NattLua of
		teal_used = boolean,
		dont_hoist_next_import = boolean,
		-- the ? and $ of the ffi definitions, in the order that they are given values
		dollar_signs = false | List<|Node|>,
		OnPreCreateNode = function=(self, Node)>(),
		-- self is the parser or a lexer, it is given to the lexer of what the parser parses too
		OnError = function=(
			self: any,
			code: Code,
			message: string,
			start: number,
			stop: number,
			...: ...any
		)>(),
	}]]
	-- a statement of the language of the parser, which each parser that is made from this has
	--[[#type META.ParseStatement = function=(META.@SelfArgument)>(Node | false)]]
	--[[#type META.@Name = "Parser"]]
	require("nattlua.other.context_mixin")(META)
	--[[#local type Parser = META.@SelfArgument]]

	function META:OnPreCreateNode(node--[[#: Node]])--[[#: nil]] end

	function META:OnParsedNode(node--[[#: Node]])--[[#: nil]] end

	function META.New(
		tokens--[[#: List<|Token|>]],
		code--[[#: Code]],
		config--[[#: nil | false | ParserConfig]]
	)
		return META.NewObject(
			{
				config = config or {},
				Code = code,
				TokenPosition = 1,
				tokens = tokens,
				suppress_on_parsed_node = false,
				RootStatement = false,
				goto_blocks = {}--[[# as List<|{labels = Map<|string, number|>, gotos = List<|{node = Nodes["statement_goto"], index = number}|>}|>]],
				TealCompat = config and config.teal or false,
				teal_used = false,
				dont_hoist_next_import = false,
				check_count = 0,
				start_time = false,
				last_checkpoint_count = 0,
				last_checkpoint_time = false,
				dollar_signs = false--[[# as false | List<|Node|>]],
				-- the values of the contexts are made when it is made, they are here for what it is
				context_ref = {},
				context_value_parser_environment = {}--[[# as List<|"typesystem" | "runtime"|>]],
				context_value_parser_environment_i = 0--[[# as number]],
				context_value_parent_node = {}--[[# as List<|Node | false|>]],
				context_value_parent_node_i = 0--[[# as number]],
				OnPreCreateNode = META.OnPreCreateNode,
				OnError = META.OnError,
			},
			true
		)
	end

	do
		local push, get, get_offset, pop = META:SetupContextValue("parser_environment")

		function META:PushParserEnvironment(env--[[#: "typesystem" | "runtime"]])--[[#: nil]]
			push(self, env)
		end

		function META:GetCurrentParserEnvironment()--[[#: "runtime" | "typesystem"]]
			return get(self) or "runtime"
		end

		function META:PopParserEnvironment()--[[#: nil]]
			pop(self)
		end
	end

	do
		local push, get, get_offset, pop = META:SetupContextValue("parent_node")

		function META:PushParentNode(node--[[#: Node | false]])--[[#: nil]]
			push(self, node)
		end

		function META:GetParentNode()--[[#: Node | false]]
			return get(self) or false--[[# as Node | false]]
		end

		function META:GetParentNodeOffset(level--[[#: number]])--[[#: Node | false]]
			return get_offset(self, level) or false--[[# as Node | false]]
		end

		function META:PopParentNode()--[[#: nil]]
			pop(self)
		end
	end

	-- the node is of the kind it is made as, the fields of which the parser fills in (see all_nodes in node.lua)
	function META:StartNode(node_type--[[#: ref NodeKind]], start_node--[[#: nil | Node]])--[[#: Nodes[node_type] ]]
		local code_start = start_node and start_node.code_start or assert(self:GetToken()).start
		local node = NewNode(
			node_type,
			self:GetCurrentParserEnvironment(),
			code_start,
			code_start,
			self:GetParentNode()
		)
		-- the node it starts at was parsed before it and is its first child, a.b of a.b.c
		if start_node then start_node.parent = node end

		self:OnPreCreateNode(node)
		self:PushParentNode(node)
		return node
	end

	-- what replaces the node is taken to be of the same kind
	function META:EndNode(node--[[#: ref Node]])--[[#: typeof node]]
		node.code_stop = self:GetTokenOffset(-1).stop

		self:PopParentNode()
		self:OnParsedNode(node)

		if self.config.on_parsed_node then
			if
				node:IsExpression() and
				self.suppress_on_parsed_node and
				self.suppress_on_parsed_node.parent == self:GetParentNode()
			then
				table.insert(self.suppress_on_parsed_node.node_stack, node)
			else
				local new_node = self.config.on_parsed_node(self, node)

				if new_node then
					node = new_node--[[# as typeof node]]
					node.parent = self:GetParentNode()
				end
			end
		end

		return node
	end

	function META:SuppressOnNode()
		self.suppress_on_parsed_node = {parent = self:GetParentNode(), node_stack = {}}
	end

	function META:ReRunOnNode(node_stack--[[#: List<|Node|>]])
		if not self.suppress_on_parsed_node then return end

		for _, node_a in ipairs(self.suppress_on_parsed_node.node_stack) do
			for i, node_b in ipairs(node_stack) do
				if node_a == node_b and self.config.on_parsed_node then
					local new_node = self.config.on_parsed_node(self, node_a)

					if new_node then
						node_stack[i] = new_node
						new_node.parent = self:GetParentNode()
					end
				end
			end
		end

		self.suppress_on_parsed_node = false
	end

	function META:Error(
		msg--[[#: string]],
		start_token--[[#: Token | nil]],
		stop_token--[[#: Token | nil]],
		...--[[#: ...any]]
	)
		local tk = self:GetToken()
		local start = 0
		local stop = 0

		if start_token then start = start_token.start else start = tk.start end

		if stop_token then stop = stop_token.stop else stop = tk.stop end

		for i = 1, select("#", ...) do
			if select(i, ...) == "see previous parser error" then return end
		end

		self:OnError(self.Code, msg, start, stop, ...)
	end

	-- says what the parser got where it expected something else, the end of the file is not something to quote
	function META:ErrorExpected(expected--[[#: string]], start_token--[[#: Token | nil]], stop_token--[[#: Token | nil]])
		local tk = self:GetToken()
		local found = tk.type == "end_of_file" and "the end of the file" or formating.QuoteToken(tk:GetValueString())
		self:Error("expected " .. expected .. " but got " .. found, start_token, stop_token)
	end

	function META:OnError(
		code--[[#: Code]],
		message--[[#: string]],
		start--[[#: number]],
		stop--[[#: number]],
		...--[[#: ...any]]
	) end

	function META:GetToken()--[[#: Token]]
		return self.tokens[self.TokenPosition] or
			self:NewToken("end_of_file", "see previous parser error")
	end

	function META:GetTokenOffset(offset--[[#: number]])--[[#: Token]]
		return self.tokens[self.TokenPosition + offset] or
			self:NewToken("end_of_file", "see previous parser error")
	end

	function META:GetPosition()--[[#: number]]
		return self.TokenPosition
	end

	function META:SetPosition(pos--[[#: number]])--[[#: nil]]
		self.TokenPosition = pos
	end

	function META:GetLength()--[[#: number]]
		return #self.tokens
	end

	do
		local checkpoint_iterations = 2048
		local checkpoint_seconds = 0.01

		function META:CheckTimeout()--[[#: nil]]
			local callback = self.config and self.config.check_timeout

			if not callback then return end

			local now = os_clock()

			if not self.start_time then
				self.start_time = now
				self.last_checkpoint_time = now
			end

			self.check_count = self.check_count + 1

			if
				self.check_count - self.last_checkpoint_count < checkpoint_iterations and
				now - (
					self.last_checkpoint_time or
					now
				) < checkpoint_seconds
			then
				return
			end

			self.last_checkpoint_count = self.check_count
			self.last_checkpoint_time = now
			callback(self, self.check_count, now - (self.start_time or now))
		end
	end

	function META:Advance(offset--[[#: number]])--[[#: nil]]
		self.TokenPosition = self.TokenPosition + offset
		self:CheckTimeout()
	end

	function META:ConsumeToken()--[[#: Token]]
		local tk = self:GetToken()
		self:Advance(1)
		return tk
	end

	function META:IsToken(str--[[#: string]])--[[#: boolean]]
		if self.tokens[self.TokenPosition] then
			return self.tokens[self.TokenPosition].sub_type == str
		end

		return false
	end

	function META:IsTokenOffset(str--[[#: string]], offset--[[#: number]])--[[#: boolean]]
		local token = self.tokens[self.TokenPosition + offset]

		if token then return token.sub_type == str end

		return false
	end

	function META:IsTokenValue(str--[[#: string]])--[[#: boolean]]
		if self.tokens[self.TokenPosition] then
			return self.tokens[self.TokenPosition]:ValueEquals(str)
		end

		return false
	end

	function META:IsTokenType(token_type--[[#: TokenType]])--[[#: boolean]]
		if not self.tokens[self.TokenPosition] then
			return token_type == "end_of_file"
		end

		return self.tokens[self.TokenPosition].type == token_type
	end

	function META:IsTokenValueOffset(str--[[#: string]], offset--[[#: number]])--[[#: boolean]]
		local token = self.tokens[self.TokenPosition + offset]

		if token then return token:ValueEquals(str) end

		return false
	end

	function META:IsTokenTypeOffset(token_type--[[#: TokenType]], offset--[[#: number]])--[[#: boolean]]
		local token = self.tokens[self.TokenPosition + offset]

		if not token then return token_type == "end_of_file" end

		return token.type == token_type
	end

	-- a name is a word that is not a keyword of the language. The words that are keywords of nattlua only, like
	-- import and ref, can still be names
	function META:IsName(offset--[[#: number | nil]])--[[#: boolean]]
		local token = self.tokens[self.TokenPosition + (offset or 0)]
		return token ~= nil and
			token.type == "letter" and
			not runtime_syntax:IsKeyword(token) and
			not runtime_syntax:IsKeywordValue(token)
	end

	function META:ExpectName()--[[#: Token]]
		if self:IsTokenType("letter") and not self:IsName() then
			self:ErrorExpected("a name")
			return self:NewToken("letter", "")
		end

		return self:ExpectTokenType("letter")
	end

	function META:ParseToken()--[[#: Token]]
		local tk = self:GetToken()
		self:Advance(1)
		tk.parent = self:GetParentNode()
		return tk
	end

	function META:RemoveToken(i--[[#: number]])--[[#: Token | VirtualToken | nil]]
		local t = self.tokens[i]
		table.remove(self.tokens, i)
		return t
	end

	function META:AddTokens(tokens--[[#: {[1 .. max] = Token}]])--[[#: nil]]
		local eof = assert(table.remove(self.tokens))

		for i, token in ipairs(tokens) do
			if token.type == "end_of_file" then break end

			table.insert(self.tokens, self.TokenPosition + i - 1, token)
		end

		table.insert(self.tokens, eof)
	end

	do
		local token_type_names = {
			letter = "a name",
			number = "a number",
			string = "a string",
			symbol = "a symbol",
			end_of_file = "the end of the file",
		}

		local function error_expect(
			self--[[#: META.@SelfArgument]],
			str--[[#: string]],
			what--[[#: string]],
			start--[[#: Token | nil]],
			stop--[[#: Token | nil]]
		)
			-- a token type is not something to quote, it is what kind of thing it is that is expected
			local expected = token_type_names[str]

			if what ~= "type" or not expected then expected = formating.QuoteToken(str) end

			self:ErrorExpected(expected, start, stop)
		end

		function META:ExpectTokenValue(str--[[#: string]], error_start--[[#: Token | nil]], error_stop--[[#: Token | nil]])--[[#: Token]]
			if not self:IsTokenValue(str) then
				error_expect(self, str, "value", error_start, error_stop)
				return self:NewToken("letter", str)
			end

			return self:ParseToken()
		end

		function META:ExpectToken(str--[[#: string]], error_start--[[#: Token | nil]], error_stop--[[#: Token | nil]])--[[#: Token]]
			if not self:IsToken(str) then
				error_expect(self, str, "sub_type", error_start, error_stop)
				return self:NewToken("letter", str)
			end

			return self:ParseToken()
		end

		function META:ExpectTokenType(
			str--[[#: TokenType]],
			error_start--[[#: Token | nil]],
			error_stop--[[#: Token | nil]]
		)--[[#: Token]]
			if not self:IsTokenType(str) then
				error_expect(self, str, "type", error_start, error_stop)
				return self:NewToken(str, "")
			end

			return self:ParseToken()
		end

		function META:NewToken(type--[[#: TokenType]], value--[[#: string]])--[[#: Token]]
			return VirtualToken(type, value, 0, 0)
		end
	end

	-- a function and the root are where the labels that a goto can go to stop
	local function is_function_boundary(owner--[[#: Node | false]])--[[#: boolean]]
		return not owner or owner.Type == "statement_root" or owner.Type:find("function", 1, true) ~= nil
	end

	-- whether there is nothing after the label in the block. The condition of a repeat sees the locals of its body
	local function ends_block(statements--[[#: List<|Node|>]], label--[[#: number]], owner--[[#: Node | false]])--[[#: boolean]]
		if owner and owner.Type == "statement_repeat" then return false end

		for i = label + 1, #statements do
			local kind = assert(statements[i]).Type

			if
				kind ~= "statement_goto_label" and
				kind ~= "statement_semicolon" and
				kind ~= "statement_end_of_file"
			then
				return false
			end
		end

		return true
	end

	-- a local that the statement makes at runtime
	local function get_local_name(node--[[#: Node]])--[[#: string | nil]]
		if node.Type == "statement_local_function" then
			return node:GetToken("identifier"):GetValueString()
		end

		if node.Type == "statement_local_assignment" and node.environment == "runtime" then
			return assert(node.left[1]).value:GetValueString()
		end

		if node.Type == "statement_local_destructure_assignment" and node.environment == "runtime" then
			return assert(node.left[1]).value:GetValueString()
		end

		return nil
	end

	-- these end the block that the statement is in, so there is nothing wrong with a return before them
	local block_end = {["end"] = true, ["else"] = true, ["elseif"] = true, ["until"] = true}

	function META:ParseStatementsUntilCondition(condition--[[#: function=(Token)>(boolean) | nil]], out--[[#: List<|Node|> | nil]])--[[#: List<|Node|>]]
		out = out or {}
		local i = #out
		local owner = self:GetParentNode()
		local block = {
			labels = {}--[[# as Map<|string, number|>]],
			gotos = {}--[[# as List<|{node = Nodes["statement_goto"], index = number}|>]],
		}
		local blocks = self.goto_blocks
		blocks[#blocks + 1] = block

		for _ = self:GetPosition(), self:GetLength() do
			local tk = self:GetToken()

			if not tk or (condition and condition(tk)) then break end

			local node = self:ParseStatement()

			if not node then break end

			i = i + 1
			out[i] = node

			for j = #block.gotos, 1, -1 do
				local found = assert(block.gotos[j])

				if found.index ~= 0 then break end

				found.index = i
			end

			if node.Type == "statement_goto_label" then
				local identifier = node:GetToken("identifier")
				local name = identifier:GetValueString()

				if block.labels[name] then
					self:Error("the label $1 is already in this block", identifier, identifier, name)
				end

				block.labels[name] = i
			elseif node.Type == "statement_goto" then
				table.insert(block.gotos, {node = node, index = i})
			elseif node.Type == "statement_return" then
				-- the return can end with a ;
				if self:IsToken(";") then
					local semicolon = assert(self:ParseStatement())
					i = i + 1
					out[i] = semicolon
				end

				local next_token = self:GetToken()

				if
					next_token and
					next_token.type ~= "end_of_file" and
					not (
						condition and
						condition(next_token)
					)
					and
					not (
						next_token.type == "letter" and
						block_end[next_token.sub_type or ""]
					)
				then
					self:Error("$1 has to be the last statement of a block", node:GetToken("return"), self:GetTokenOffset(-1), "return")
				end
			end
		end

		table.remove(blocks)

		-- a goto goes to a label that is in the block of it or in a block around that in the same function
		for _, found in ipairs(block.gotos) do
			local identifier = found.node:GetToken("identifier")
			local label = block.labels[identifier:GetValueString()]

			if label then
				-- the locals between them are not made when it is taken, which is fine when nothing after the label sees them
				if label > found.index and not ends_block(out, label, owner) then
					for index = found.index + 1, label - 1 do
						local name = get_local_name(assert(out[index]))

						if name then
							self:Error("this goto jumps over the local $1, which the code after the label can see", identifier, identifier, name)

							break
						end
					end
				end
			else
				if is_function_boundary(owner) or not blocks[#blocks] then
					self:Error("no visible label $1 for goto", identifier, identifier, identifier:GetValueString())
				else
					-- the index is known when the statement that this block is in is done
					found.index = 0
					table.insert(blocks[#blocks].gotos, found)
				end
			end
		end

		return out
	end

	-- a, b and c are what the reader takes after the parser, which each reader has its own of
	function META:ParseMultipleValues(
		reader--[[#: ref function=(Parser, ...: ref ...any)>(ref (nil | false | Node))]],
		a--[[#: ref any]],
		b--[[#: ref any]],
		c--[[#: ref any]]
	)
		local out = {}

		for i = 1, math_min(self:GetLength(), 200) do
			local node = reader(self, a, b, c)

			if not node then break end

			out[i] = node

			if not self:IsToken(",") then break end

			node:SetToken(",", self:ExpectTokenValue(","))
		end

		return out
	end

	function META:ParseFixedMultipleValues(
		max--[[#: number]],
		reader--[[#: ref function=(Parser, ...: ref ...any)>(ref (nil | false | Node))]],
		a--[[#: ref any]],
		b--[[#: ref any]],
		c--[[#: ref any]]
	)
		local out = {}

		for i = 1, max do
			local node = reader(self, a, b, c)

			if not node then break end

			out[i] = node

			if not self:IsToken(",") then break end

			node:SetToken(",", self:ExpectTokenValue(","))
		end

		return out
	end

	function META:ParseMultipleValuesAppend(
		reader--[[#: ref function=(Parser, ...: ref ...any)>(ref (nil | false | Node))]],
		out--[[#: List<|Node|>]],
		a--[[#: ref any]],
		b--[[#: ref any]],
		c--[[#: ref any]]
	)
		for i = #out + 1, math_min(self:GetLength(), 20) do
			local node = reader(self, a, b, c)

			if not node then break end

			out[i] = node

			if not self:IsToken(",") then break end

			node:SetToken(",", self:ExpectTokenValue(","))
		end

		return out
	end

	function META:ErrorExpression()--[[#: Node]]
		local node = self:StartNode("expression_error")
		node = self:EndNode(node)
		self:Advance(1)
		return node
	end

	function META:ErrorStatement()--[[#: Node]]
		local node = self:StartNode("statement_error")
		node = self:EndNode(node)
		self:Advance(1)
		return node
	end

	return META
end
