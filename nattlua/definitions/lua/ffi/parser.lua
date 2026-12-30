-- a recursive descent parser for the C declarations LuaJIT's ffi accepts, it follows lj_cparse.c:
--
-- root             = (declaration | ";" | directive)*
-- declaration      = specifier+ (init_declarator ("," init_declarator)*)? ";"
-- specifier        = storage | qualifier | attribute | type_word | typedef_name | record | "$"
-- init_declarator  = declarator (":" expression)? attribute* ("=" expression)?
-- declarator       = ("*" attribute* | "&" | "&&") declarator | direct suffix*
-- direct           = "(" attribute* declarator ")" | identifier | nothing (abstract)
-- suffix           = "[" expression? "]" | "(" parameters ")" body?
-- directive        = "#" pragma or line number, to the end of the line
--
-- The declarator nodes nest the way C reads them: the name is the innermost node and each node
-- around it says what the name is (a pointer to, an array of, a function returning) the type
-- that is outside of it. ast_walker.lua folds them into a type.
--
-- Expressions are constant expressions with the operators and precedence of C, which are not
-- the ones of Lua: ^ is xor, & binds less than ==. constant_expression.lua evaluates them.
local META = require("nattlua.parser.base")()
local Lexer = require("nattlua.lexer.lexer").New
local Code = require("nattlua.code").New
local table = _G.table
local ipairs = _G.ipairs
local assert = _G.assert
local error = _G.error
local tonumber = _G.tonumber
--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]

--[[#local type Source = import("~/nattlua/code.lua").Code]]

--[[#local type { Node, Nodes, RootNode, CDeclaration, CInitDeclarator, CDeclarator, CSpecifier, CRecord, CEnum, CAttribute, CExpression } = import("~/nattlua/parser/node.lua")]]
-- what is being declared: "field" is of a struct or union, "type_name" is of sizeof or a cast
--[[#local type DeclarationMode = "declaration" | "field" | "parameter" | "type_name"]]
-- "direct" when the declarator must have a name, "abstract" when it must not and "either" for parameters
--[[#local type DeclaratorMode = "direct" | "abstract" | "either"]]
--[[#type META.@SelfArgument.typedef_names = Map<|string, true|>]]
-- the most a field of a struct is aligned to in bytes, set by #pragma pack, false is no limit
--[[#type META.@SelfArgument.pack_stack = List<|number | false|>]]
-- set when a function declarator has a body, the declaration ends with it
--[[#type META.@SelfArgument.function_body = false | Nodes["expression_c_function"] ]]
--[[#local type Self = META.@SelfArgument]]
--[[#local type Words = Map<|string, true|>]]
-- the words that make up a type
local type_words = {
	["void"] = true,
	["_Bool"] = true,
	["bool"] = true,
	["char"] = true,
	["int"] = true,
	["__int8"] = true,
	["__int16"] = true,
	["__int32"] = true,
	["__int64"] = true,
	["__int128"] = true,
	["float"] = true,
	["double"] = true,
	["long"] = true,
	["short"] = true,
	["_Complex"] = true,
	["complex"] = true,
	["__complex"] = true,
	["__complex__"] = true,
	["signed"] = true,
	["__signed"] = true,
	["__signed__"] = true,
	["unsigned"] = true,
}--[[# as Words]]
-- the words that change a type or a declaration but are not a type
local qualifier_words = {
	["const"] = true,
	["__const"] = true,
	["__const__"] = true,
	["volatile"] = true,
	["__volatile"] = true,
	["__volatile__"] = true,
	["restrict"] = true,
	["__restrict"] = true,
	["__restrict__"] = true,
	["inline"] = true,
	["__inline"] = true,
	["__inline__"] = true,
	["typedef"] = true,
	["extern"] = true,
	["static"] = true,
	["auto"] = true,
	["register"] = true,
	["__extension__"] = true,
	["__cdecl"] = true,
	["__thiscall"] = true,
	["__fastcall"] = true,
	["__stdcall"] = true,
	["__ptr32"] = true,
	["__ptr64"] = true,
}--[[# as Words]]
-- the storage classes each kind of declaration can have
local storage_words = {
	["typedef"] = true,
	["extern"] = true,
	["static"] = true,
	["auto"] = true,
	["register"] = true,
}--[[# as Words]]
local allowed_storage = {
	declaration = {["typedef"] = true, ["extern"] = true, ["static"] = true},
	field = {["static"] = true},
	parameter = {["register"] = true},
	type_name = {},
}
-- attributes that are followed by what they say in parentheses
local attribute_words = {
	["__attribute"] = true,
	["__attribute__"] = true,
	["asm"] = true,
	["__asm"] = true,
	["__asm__"] = true,
	["__declspec"] = true,
}--[[# as Words]]
local record_words = {
	["struct"] = true,
	["union"] = true,
	["enum"] = true,
}--[[# as Words]]
local sizeof_words = {
	["sizeof"] = true,
	["__alignof"] = true,
	["__alignof__"] = true,
}--[[# as Words]]
local predefined_typedefs = {
	["int8_t"] = true,
	["int16_t"] = true,
	["int32_t"] = true,
	["int64_t"] = true,
	["uint8_t"] = true,
	["uint16_t"] = true,
	["uint32_t"] = true,
	["uint64_t"] = true,
	["intptr_t"] = true,
	["uintptr_t"] = true,
	["ptrdiff_t"] = true,
	["size_t"] = true,
	["ssize_t"] = true,
	["wchar_t"] = true,
	["va_list"] = true,
	["__builtin_va_list"] = true,
	["__gnuc_va_list"] = true,
}--[[# as Words]]

local function is_keyword(word--[[#: string]])--[[#: boolean]]
	return (type_words[word] or
		qualifier_words[word] or
		attribute_words[word] or
		record_words[word] or
		sizeof_words[word]) == true
end

local old_new = META.New

-- typedef_names are the names declared by typedef before this code, they are needed to tell
-- the parameters of an abstract function type from parentheses around a declarator: int (T)
function META.New(
	tokens--[[#: List<|Token|>]],
	code--[[#: Source]],
	typedef_names--[[#: Map<|string, true|> | nil]]
)
	local self = old_new(tokens, code)
	self.typedef_names = typedef_names or {}
	self.dollar_signs = false
	self.pack_stack = {false}
	self.function_body = false
	return self
end

-- a C declaration is not worth reading past its first error, what follows is mostly caused by it
function META:Error(
	msg--[[#: string]],
	start_token--[[#: Token | nil]],
	stop_token--[[#: Token | nil]],
	...--[[#: ...any]]
)
	local tk = self:GetToken()
	local start = start_token and start_token.start or tk.start
	local stop = stop_token and stop_token.stop or tk.stop
	self:OnError(self.Code, msg, start, stop, ...)
	error(msg, 0)
end

function META:OnError(
	code--[[#: Source]],
	msg--[[#: string]],
	start--[[#: number]],
	stop--[[#: number]],
	...--[[#: ...any]]
)
	local pos = code:SubPosToLineChar(start, stop)

	-- throwing is what it is for, and not an error of the analysis
	;
	(error--[[# as any]])(msg .. " at " .. pos.line_start .. ":" .. pos.character_start, 0)
end

-- can the token at offset start the specifiers of a declaration
function META:IsCTypeStart(offset--[[#: number]])--[[#: boolean]]
	local tk = self:GetTokenOffset(offset)

	if tk.sub_type == "$" then return true end

	if tk.type ~= "letter" then return false end

	local word = tk:GetValueString()
	return (
			is_keyword(word) and
			not sizeof_words[word]
		)
		or
		self.typedef_names[word] == true or
		predefined_typedefs[word] == true
end

function META:ParseRootNode()--[[#: RootNode]]
	local node = self:StartNode("statement_root")
	node:SetCode(self.Code)
	node.statements = {}
	-- only the first declaration of the code can leave out its ;, like in LuaJIT
	local first = true

	while not self:IsTokenType("end_of_file") do
		if self:IsTokenType("shebang") or self:IsToken("#") then
			table.insert(node.statements, self:ParseCDirective())
		elseif self:IsToken(";") then
			local empty = self:StartNode("expression_c_declaration")
			empty.specifiers = {}
			empty.declarators = {}
			empty:SetToken(";", self:ParseToken())
			table.insert(node.statements, self:EndNode(empty))
			first = false
		else
			table.insert(node.statements, self:ParseCDeclaration("declaration", first))
			first = false
		end
	end

	local eof = self:StartNode("statement_end_of_file")
	eof:SetToken("end_of_file", self:ExpectTokenType("end_of_file"))
	eof = self:EndNode(eof)
	table.insert(node.statements, eof)
	node:SetToken("eof", eof:GetToken("end_of_file"))
	return self:EndNode(node)
end

-- LuaJIT reads #pragma pack and line numbers (#line 10, # 10 "file.h"), there is no preprocessor
-- the lexer reads a # on the first line as a shebang, which is the whole line in one token
function META:ParseCDirective()--[[#: Nodes["statement_c_directive"] ]]
	local node = self:StartNode("statement_c_directive")
	local words = {}--[[# as List<|Token|>]]
	node.directive = {}

	if self:IsTokenType("shebang") then
		local tk = self:ParseToken()
		node:SetToken("#", tk)

		for _, v in ipairs(Lexer(Code(tk:GetValueString():sub(2), "directive")):GetTokens()) do
			if v.type ~= "end_of_file" then table.insert(words, v) end
		end
	else
		node:SetToken("#", self:ParseToken())

		for _ = self:GetPosition(), self:GetLength() do
			local tk = self:GetToken()

			if
				tk.type == "end_of_file" or
				(
					tk.whitespace_text and
					tk.whitespace_text:find("\n", nil, true)
				)
			then
				break
			end

			table.insert(node.directive, self:ParseToken())
		end

		words = node.directive
	end

	local word = words[1]

	if not word then self:Error("expected a directive after #", node:GetToken("#")) end

	if word.type == "number" then
		-- a line number, it does not change what is declared
	elseif word:ValueEquals("line") then
		if not words[2] or words[2].type ~= "number" then
			self:Error("expected a line number after #line", word)
		end
	elseif word:ValueEquals("pragma") then
		if words[2] and words[2]:ValueEquals("pack") then
			-- pack(push), pack(pop), pack(n), pack(push, n) and pack()
			local stack = self.pack_stack
			local i = 3

			if not (words[i] and words[i]:ValueEquals("(")) then
				self:Error("expected '(' after #pragma pack", words[i] or word)
			end

			i = i + 1

			if words[i] and words[i]:ValueEquals("push") then
				table.insert(stack, stack[#stack] or false)
				i = i + 1

				if words[i] and words[i]:ValueEquals(",") then i = i + 1 end
			elseif words[i] and words[i]:ValueEquals("pop") then
				if stack[2] then table.remove(stack) end

				i = i + 1

				if words[i] and words[i]:ValueEquals(",") then i = i + 1 end
			end

			if words[i] and words[i].type == "number" then
				stack[#stack] = tonumber(words[i]:GetValueString()) or false

				if stack[#stack] == 0 then stack[#stack] = 1 end

				i = i + 1
			elseif assert(words[i - 1]):ValueEquals("(") then
				stack[#stack] = false
			end

			if not (words[i] and words[i]:ValueEquals(")")) then
				self:Error("expected ')' to end #pragma pack", words[i] or words[i - 1])
			end
		end
	-- other pragmas are ignored
	else
		self:Error("unexpected #" .. word:GetValueString() .. ", there is no preprocessor", word)
	end

	return self:EndNode(node)
end

do
	local function get_name(declarator--[[#: false | CDeclarator]])--[[#: string | nil]]
		while declarator do
			if declarator.Type == "expression_c_identifier" then
				return declarator:GetToken("identifier"):GetValueString()
			end

			-- a name that is given as an argument is not known here
			if declarator.Type == "expression_dollar_sign" then return end

			declarator = declarator.declarator
		end
	end

	local function has_word(list--[[#: List<|CSpecifier|>]], word--[[#: string]])--[[#: boolean]]
		for _, v in ipairs(list) do
			if v.is_token and v:ValueEquals(word) then return true end
		end

		return false
	end

	local declarator_modes = {
		declaration = "direct",
		field = "direct",
		parameter = "either",
		type_name = "abstract",
	}

	function META:ParseCDeclaration(mode--[[#: DeclarationMode]], first--[[#: boolean | nil]])--[[#: CDeclaration]]
		local node = self:StartNode("expression_c_declaration")
		node.declarators = {}

		if mode == "parameter" and self:IsToken("...") then
			node.specifiers = {}
			node:SetToken("...", self:ParseToken())
			return self:EndNode(node)
		end

		local specifiers, has_record = self:ParseCSpecifiers(mode)
		node.specifiers = specifiers

		if mode == "parameter" or mode == "type_name" then
			if
				self:IsToken("*") or
				self:IsToken("&") or
				self:IsToken("&&") or
				self:IsToken("(") or
				self:IsToken("[") or
				self:IsToken("$") or
				self:IsTokenType("letter")
			then
				table.insert(node.declarators, self:ParseCInitDeclarator(mode, declarator_modes[mode], false))
			end

			return self:EndNode(node)
		end

		local last = first and mode == "declaration" and self:IsTokenType("end_of_file")
		local has_body = false

		-- struct foo; enum {A, B}; and the anonymous struct or union of a field declare no name
		if not (has_record and (self:IsToken(";") or last)) then
			-- LuaJIT only gives values to constants: static const int K = 1;
			local can_initialize = has_word(specifiers, "static")

			for _ = self:GetPosition(), self:GetLength() do
				local decl = self:ParseCInitDeclarator(mode, declarator_modes[mode], can_initialize)
				table.insert(node.declarators, decl)

				-- int f(void) { ... } is read as a declaration of f, like LuaJIT does
				if self.function_body then
					self.function_body = false
					has_body = true

					break
				end

				if not self:IsToken(",") then break end

				decl:SetToken(",", self:ParseToken())
			end
		end

		if has_word(specifiers, "typedef") then
			for _, decl in ipairs(node.declarators) do
				local name = get_name(decl.declarator)

				if name then self.typedef_names[name] = true end
			end
		end

		if
			not has_body and
			not (
				first and
				mode == "declaration" and
				self:IsTokenType("end_of_file")
			)
		then
			node:SetToken(";", self:ExpectToken(";"))
		end

		return self:EndNode(node)
	end
end

-- returns the specifiers and whether one of them is a struct, union or enum
function META:ParseCSpecifiers(mode--[[#: DeclarationMode]])--[[#: List<|CSpecifier|>, boolean]]
	local out = {}--[[# as List<|CSpecifier|>]]
	-- a typedef name is the type only if there is no type yet, otherwise it is the declared name:
	-- in "foo_t x" foo_t is the type, in "int foo_t" it is the name
	local type_kind = false--[[# as false | "named" | "words"]]
	local has_record = false
	local start = self:GetToken()

	for _ = self:GetPosition(), self:GetLength() do
		local tk = self:GetToken()

		if tk.sub_type == "$" then
			-- int $ is a name that is given as an argument
			if type_kind then break end

			table.insert(out, self:ParseDollarSign())
			type_kind = "named"
		elseif tk.type == "letter" then
			local word = tk:GetValueString()

			if attribute_words[word] then
				table.insert(out, self:ParseCAttribute())
			elseif qualifier_words[word] then
				if storage_words[word] and not allowed_storage[mode][word] then
					self:Error("a " .. mode:gsub("_", " ") .. " can't be " .. word)
				end

				table.insert(out, self:ParseToken())
			elseif record_words[word] then
				if type_kind then
					self:Error("unexpected " .. word .. " after the type")
				end

				if word == "enum" then
					table.insert(out, self:ParseCEnum())
				else
					table.insert(out, self:ParseCRecord())
				end

				type_kind = "named"
				has_record = true
			elseif type_words[word] then
				if type_kind == "named" then
					self:Error("unexpected " .. word .. " after the type")
				end

				table.insert(out, self:ParseToken())
				type_kind = "words"
			elseif not type_kind and not sizeof_words[word] then
				table.insert(out, self:ParseToken())
				type_kind = "named"
			else
				break
			end
		else
			break
		end
	end

	if not type_kind then self:ErrorExpected("a type", start) end

	return out, has_record
end

function META:ParseCAttributes()--[[#: List<|CSpecifier|>]]
	local out = {}--[[# as List<|CSpecifier|>]]

	for _ = self:GetPosition(), self:GetLength() do
		local tk = self:GetToken()

		if tk.type ~= "letter" then break end

		local word = tk:GetValueString()

		if attribute_words[word] then
			table.insert(out, self:ParseCAttribute())
		elseif qualifier_words[word] and not storage_words[word] then
			table.insert(out, self:ParseToken())
		else
			break
		end
	end

	return out
end

do
	-- the GCC attributes that change the type, the others are skipped
	local gcc_attributes = {
		["aligned"] = "aligned",
		["__aligned__"] = "aligned",
		["packed"] = "packed",
		["__packed__"] = "packed",
		["mode"] = "mode",
		["__mode__"] = "mode",
		["vector_size"] = "vector_size",
		["__vector_size__"] = "vector_size",
	}

	-- what is in parentheses that is not read, like the arguments of __attribute__((format(printf, 1, 2)))
	local function skip_balanced(self--[[#: Self]])
		local start = self:GetToken()
		local depth = 0

		for _ = self:GetPosition(), self:GetLength() do
			if self:IsTokenType("end_of_file") then self:ErrorExpected("')'", start) end

			if self:IsToken("(") then
				depth = depth + 1
			elseif self:IsToken(")") then
				depth = depth - 1
			end

			self:ParseToken()

			if depth == 0 then break end
		end
	end

	-- __attribute__((packed, aligned(4))), __declspec(align(16)) and asm("name")
	-- what the attribute says is in .attribute_values, the tokens it is written with in .attribute_tokens
	function META:ParseCAttribute()--[[#: CAttribute]]
		local node = self:StartNode("expression_attribute_expression")
		local word = self:GetToken():GetValueString()
		node:SetToken("__attribute__", self:ParseToken())
		local values = {}--[[# as CAttribute["attribute_values"] ]]
		node.attribute_values = values
		local start = self:GetPosition()

		if word == "__declspec" then
			self:ExpectToken("(")

			for _ = self:GetPosition(), self:GetLength() do
				if not self:IsTokenType("letter") then break end

				local name = self:ParseToken():GetValueString()

				if name == "align" and self:IsToken("(") then
					self:ParseToken()
					values.aligned = self:ParseCExpression(0)
					self:ExpectToken(")")
				elseif self:IsToken("(") then
					skip_balanced(self)
				end
			end

			self:ExpectToken(")")
		elseif word == "__attribute" or word == "__attribute__" then
			self:ExpectToken("(")
			self:ExpectToken("(")

			for _ = self:GetPosition(), self:GetLength() do
				if not self:IsTokenType("letter") then break end

				local name = gcc_attributes[self:ParseToken():GetValueString()]

				if name == "packed" then
					values.packed = true
				elseif name == "aligned" and not self:IsToken("(") then
					-- the largest alignment of the target, LuaJIT takes 16
					values.aligned = true
				elseif (name == "aligned" or name == "vector_size") and self:IsToken("(") then
					self:ParseToken()
					values[name] = self:ParseCExpression(0)
					self:ExpectToken(")")
				elseif name == "mode" and self:IsToken("(") then
					self:ParseToken()
					values.mode = self:ExpectTokenType("letter"):GetValueString()
					self:ExpectToken(")")
				elseif self:IsToken("(") then
					skip_balanced(self)
				end

				if not self:IsToken(",") then break end

				self:ParseToken()
			end

			self:ExpectToken(")")
			self:ExpectToken(")")
		else
			if not self:IsToken("(") then self:ErrorExpected("'('") end

			skip_balanced(self)
		end

		local tokens = {}--[[# as List<|Token|>]]

		for i = start, self:GetPosition() - 1 do
			table.insert(tokens, assert(self.tokens[i]))
		end

		node.attribute_tokens = tokens
		return self:EndNode(node)
	end
end

function META:ParseDollarSign()--[[#: Nodes["expression_dollar_sign"] ]]
	local node = self:StartNode("expression_dollar_sign")
	node:SetToken("$", self:ParseToken())
	node = self:EndNode(node)
	-- the arguments that fill them are given in the order they are written
	self.dollar_signs = self.dollar_signs or {}
	table.insert(self.dollar_signs, node)
	return node
end

function META:ParseCInitDeclarator(
	mode--[[#: DeclarationMode]],
	declarator_mode--[[#: DeclaratorMode]],
	can_initialize--[[#: boolean]]
)--[[#: CInitDeclarator]]
	local node = self:StartNode("expression_c_init_declarator")

	-- int : 3; is an unnamed bitfield
	if mode == "field" and self:IsToken(":") then
		node.declarator = false
	else
		node.declarator = self:ParseCDeclarator(declarator_mode)
	end

	if self.function_body then
		node.attributes = {}
		return self:EndNode(node)
	end

	if mode == "field" and self:IsToken(":") then
		node:SetToken(":", self:ParseToken())
		node.bitfield_expression = self:ParseCExpression(0)
	end

	node.attributes = self:ParseCAttributes()

	if can_initialize and self:IsToken("=") then
		node:SetToken("=", self:ParseToken())
		node.default_expression = self:ParseCExpression(0)
	end

	return self:EndNode(node)
end

function META:ParseCDeclarator(mode--[[#: DeclaratorMode]])--[[#: false | CDeclarator]]
	if self:IsToken("*") then
		local node = self:StartNode("expression_c_pointer")
		node:SetToken("*", self:ParseToken())
		node.attributes = self:ParseCAttributes()
		node.declarator = self:ParseCDeclarator(mode)
		return self:EndNode(node)
	end

	-- a C++ reference, && is read as one reference like LuaJIT does
	if self:IsToken("&") or self:IsToken("&&") then
		local node = self:StartNode("expression_c_reference")
		node:SetToken("&", self:ParseToken())
		node.declarator = self:ParseCDeclarator(mode)
		return self:EndNode(node)
	end

	local node = false--[[# as false | CDeclarator]]

	if self:IsToken("(") then
		local paren = self:ParseToken()
		local attributes = self:ParseCAttributes()

		-- int (*)(int) has a declarator in parentheses, int (int) is a function that takes an int
		if mode ~= "direct" and (self:IsToken(")") or self:IsCTypeStart(0)) then
			node = self:StartNode("expression_c_function")
			node.code_start = paren.start
			node.declarator = false
			node:SetToken("(", paren)
			node.attributes = attributes
			self:ParseCParameters(node, false)
			node = self:EndNode(node)
		else
			node = self:StartNode("expression_c_group")
			node.code_start = paren.start
			node:SetToken("(", paren)
			node.attributes = attributes
			node.declarator = self:ParseCDeclarator(mode)
			node:SetToken(")", self:ExpectToken(")"))
			node = self:EndNode(node)

			if not node.declarator then self:Error("expected a declarator in the parentheses", paren) end
		end
	elseif self:IsTokenType("letter") and not is_keyword(self:GetToken():GetValueString()) then
		if mode == "abstract" then self:Error("a type name can't declare a name") end

		node = self:StartNode("expression_c_identifier")
		node:SetToken("identifier", self:ParseToken())
		node = self:EndNode(node)
	elseif self:IsToken("$") and mode ~= "abstract" then
		node = self:ParseDollarSign()
	elseif mode == "direct" then
		self:ErrorExpected("a name")
	end

	for _ = self:GetPosition(), self:GetLength() do
		if self:IsToken("[") then
			local array = node and
				self:StartNode("expression_c_array", node) or
				self:StartNode("expression_c_array")
			array.declarator = node
			array:SetToken("[", self:ParseToken())
			array.attributes = self:ParseCAttributes()

			if self:IsToken("]") then
				array.expression = false
			elseif (self:IsToken("?") or self:IsToken("$")) and self:IsTokenOffset("]", 1) then
				array.expression = self:ParseDollarSign()
			else
				array.expression = self:ParseCExpression(0)
			end

			array:SetToken("]", self:ExpectToken("]"))
			node = self:EndNode(array)
		elseif self:IsToken("(") then
			local func = node and
				self:StartNode("expression_c_function", node) or
				self:StartNode("expression_c_function")
			func.declarator = node
			func:SetToken("(", self:ParseToken())
			func.attributes = {}
			self:ParseCParameters(func, mode == "direct")
			node = self:EndNode(func)

			if self.function_body then break end
		else
			break
		end
	end

	return node
end

-- the ( is already read
function META:ParseCParameters(node--[[#: Nodes["expression_c_function"] ]], can_have_body--[[#: boolean]])--[[#: nil]]
	node.parameters = {}

	if not self:IsToken(")") then
		for _ = self:GetPosition(), self:GetLength() do
			local param = self:ParseCDeclaration("parameter")
			table.insert(node.parameters, param)

			if param:GetToken("...") or not self:IsToken(",") then break end

			param:SetToken(",", self:ParseToken())
		end
	end

	-- (void) is the only place void can be a parameter
	local first = node.parameters[1]

	if first and node.parameters[2] and not first.declarators[1] then
		local specifier = first.specifiers[#first.specifiers]

		if specifier and specifier.is_token and specifier:ValueEquals("void") then
			self:Error("void must be the only parameter", specifier)
		end
	end

	node:SetToken(")", self:ExpectToken(")"))

	-- the body of a function is skipped
	if can_have_body and self:IsToken("{") then
		local start = self:GetToken()
		local depth = 0
		local body = {}--[[# as List<|Token|>]]

		for _ = self:GetPosition(), self:GetLength() do
			if self:IsTokenType("end_of_file") then self:ErrorExpected("'}'", start) end

			if self:IsToken("{") then
				depth = depth + 1
			elseif self:IsToken("}") then
				depth = depth - 1
			end

			table.insert(body, self:ParseToken())

			if depth == 0 then break end
		end

		node.body = body
		self.function_body = node
	end
end

-- struct or union
function META:ParseCRecord()--[[#: CRecord]]
	local word = self:GetToken():GetValueString()
	local node = self:StartNode(word == "union" and "expression_union" or "expression_struct")
	node:SetToken(word, self:ParseToken())
	node.attributes = self:ParseCAttributes()

	if self:IsTokenType("letter") and not is_keyword(self:GetToken():GetValueString()) then
		node:SetToken("identifier", self:ParseToken())
	end

	if self:IsToken("{") then
		node:SetToken("{", self:ParseToken())
		node.fields = {}

		for _ = self:GetPosition(), self:GetLength() do
			if self:IsToken("}") then break end

			if self:IsTokenType("end_of_file") then self:ErrorExpected("'}'") end

			table.insert(node.fields, self:ParseCDeclaration("field"))
		end

		node:SetToken("}", self:ExpectToken("}"))
		-- the attributes after } are of the struct, like the ones before its name
		node.postfix_attributes = self:ParseCAttributes()
		node.pack = self.pack_stack[#self.pack_stack] or false
	elseif not node:GetToken("identifier") then
		self:ErrorExpected("a name or '{'")
	end

	return self:EndNode(node)
end

function META:ParseCEnum()--[[#: CEnum]]
	local node = self:StartNode("expression_enum")
	node:SetToken("enum", self:ParseToken())
	node.attributes = self:ParseCAttributes()

	if self:IsTokenType("letter") and not is_keyword(self:GetToken():GetValueString()) then
		node:SetToken("identifier", self:ParseToken())
	end

	if self:IsToken("{") then
		node:SetToken("{", self:ParseToken())
		node.fields = {}

		for _ = self:GetPosition(), self:GetLength() do
			-- a trailing comma is allowed, an empty enum is not
			if self:IsToken("}") and node.fields[1] then break end

			local field = self:StartNode("expression_enum_field")
			field:SetToken("identifier", self:ExpectTokenType("letter"))

			if self:IsToken("=") then
				field:SetToken("=", self:ParseToken())
				field.expression = self:ParseCExpression(0)
			end

			table.insert(node.fields, self:EndNode(field))

			if not self:IsToken(",") then break end

			field:SetToken(",", self:ParseToken())
		end

		node:SetToken("}", self:ExpectToken("}"))
	elseif not node:GetToken("identifier") then
		self:ErrorExpected("a name or '{'")
	end

	return self:EndNode(node)
end

do
	-- the priority of each binary operator, the higher the tighter it binds
	local binary_priority = {
		["||"] = 1,
		["&&"] = 2,
		["|"] = 3,
		["^"] = 4,
		["&"] = 5,
		["=="] = 6,
		["!="] = 6,
		["<"] = 7,
		[">"] = 7,
		["<="] = 7,
		[">="] = 7,
		["<<"] = 8,
		[">>"] = 8,
		["+"] = 9,
		["-"] = 9,
		["*"] = 10,
		["/"] = 10,
		["%"] = 10,
	}
	local prefix_operators = {
		["+"] = true,
		["-"] = true,
		["~"] = true,
		["!"] = true,
		["*"] = true,
		["&"] = true,
	}

	-- reads the binary operators that bind at least as tight as priority, ?: is read at priority 0
	-- the comma operator is only read where ParseCCommaExpression is
	function META:ParseCExpression(priority--[[#: number]])--[[#: CExpression]]
		local node = self:ParseCUnaryExpression()

		for _ = self:GetPosition(), self:GetLength() do
			local tk = self:GetToken()

			if tk.type ~= "symbol" then break end

			local value = tk:GetValueString()

			if value == "?" then
				if priority > 0 then break end

				local ternary = self:StartNode("expression_c_ternary", node)
				ternary.condition = node
				ternary:SetToken("?", self:ParseToken())
				ternary.then_expr = self:ParseCCommaExpression()
				ternary:SetToken(":", self:ExpectToken(":"))
				ternary.else_expr = self:ParseCExpression(0)
				node = self:EndNode(ternary)
			else
				local p = binary_priority[value]

				if not p or p < priority then break end

				local binary = self:StartNode("expression_c_binary", node)
				binary.left = node
				binary:SetToken("operator", self:ParseToken())
				binary.right = self:ParseCExpression(p + 1)
				node = self:EndNode(binary)
			end
		end

		return node
	end

	function META:ParseCCommaExpression()--[[#: CExpression]]
		local node = self:ParseCExpression(0)

		for _ = self:GetPosition(), self:GetLength() do
			if not self:IsToken(",") then break end

			local binary = self:StartNode("expression_c_binary", node)
			binary.left = node
			binary:SetToken("operator", self:ParseToken())
			binary.right = self:ParseCExpression(0)
			node = self:EndNode(binary)
		end

		return node
	end

	function META:ParseCUnaryExpression()--[[#: CExpression]]
		local tk = self:GetToken()
		local node--[[#: CExpression]]

		if tk.type == "number" or (tk.type == "letter" and tk:GetValueString():find("^%d")) then
			-- 10u is read as a letter
			node = self:StartNode("expression_c_value")
			node:SetToken("value", self:ParseToken())
			node = self:EndNode(node)
		elseif tk.type == "string" then
			node = self:StartNode("expression_c_value")

			if tk:GetValueString():sub(1, 1) == "'" then
				node:SetToken("value", self:ParseToken())
			else
				-- C joins the strings that follow each other: "foo" "bar"
				node.strings = {}

				for _ = self:GetPosition(), self:GetLength() do
					if
						not self:IsTokenType("string") or
						self:GetToken():GetValueString():sub(1, 1) ~= "\""
					then
						break
					end

					table.insert(node.strings, self:ParseToken())
				end
			end

			node = self:EndNode(node)
		elseif tk.type == "letter" then
			local word = tk:GetValueString()

			if sizeof_words[word] then
				node = self:StartNode("expression_c_sizeof")
				node:SetToken("sizeof", self:ParseToken())

				if self:IsToken("(") and self:IsCTypeStart(1) then
					node:SetToken("(", self:ParseToken())
					node.type_name = self:ParseCDeclaration("type_name")
					node:SetToken(")", self:ExpectToken(")"))
				else
					node.expression = self:ParseCUnaryExpression()
				end

				node = self:EndNode(node)
			elseif is_keyword(word) then
				self:Error("unexpected " .. word .. " in the expression")
			else
				node = self:StartNode("expression_c_value")
				node:SetToken("value", self:ParseToken())
				node = self:EndNode(node)
			end
		elseif tk.sub_type == "$" then
			node = self:ParseDollarSign()
		elseif tk.sub_type == "(" then
			if self:IsCTypeStart(1) then
				-- (int)3, a cast does not change the value
				node = self:StartNode("expression_c_cast")
				node:SetToken("(", self:ParseToken())
				node.type_name = self:ParseCDeclaration("type_name")
				node:SetToken(")", self:ExpectToken(")"))
				node.expression = self:ParseCUnaryExpression()
			else
				node = self:StartNode("expression_c_paren")
				node:SetToken("(", self:ParseToken())
				node.expression = self:ParseCCommaExpression()
				node:SetToken(")", self:ExpectToken(")"))
			end

			node = self:EndNode(node)
		elseif tk.type == "symbol" and prefix_operators[tk:GetValueString()] then
			node = self:StartNode("expression_c_prefix")
			node:SetToken("operator", self:ParseToken())
			node.right = self:ParseCUnaryExpression()
			node = self:EndNode(node)
		else
			self:ErrorExpected("an expression")
		end

		for _ = self:GetPosition(), self:GetLength() do
			if self:IsToken("[") then
				local index = self:StartNode("expression_c_index", node)
				index.left = node
				index:SetToken("[", self:ParseToken())
				index.expression = self:ParseCCommaExpression()
				index:SetToken("]", self:ExpectToken("]"))
				node = self:EndNode(index)
			elseif self:IsToken(".") or self:IsToken("->") then
				local member = self:StartNode("expression_c_member", node)
				member.left = node
				member:SetToken("operator", self:ParseToken())
				member:SetToken("identifier", self:ExpectTokenType("letter"))
				node = self:EndNode(member)
			else
				break
			end
		end

		return node
	end
end

return META
