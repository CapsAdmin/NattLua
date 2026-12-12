--ANALYZE
local formating = require("nattlua.other.formating")
local class = require("nattlua.other.class")
local META = class.CreateTemplate("token")
local reverse_escape_string = require("nattlua.other.reverse_escape_string")
local setmetatable = _G.setmetatable
local ipairs = _G.ipairs
local tostring = _G.tostring
local assert = _G.assert

--[[#local type { Code } = import<|"~/nattlua/code.lua"|>]]

--[[#type META.@Name = "Token"]]
--[[#type META.TokenWhitespaceType = "line_comment" | "multiline_comment" | "comment_escape" | "space"]]
-- fake is the type of tokens that the language server makes for the parts of a string it shows as code
--[[#type META.TokenType = "analyzer_debug_code" | "parser_debug_code" | "letter" | "string" | "number" | "symbol" | "end_of_file" | "shebang" | "unknown" | "fake" | META.TokenWhitespaceType]]
--[[#local type Token = deferred]]
-- what a token reads of the lexer it is from. The lexer imports the token, which can't import it back
--[[#local type TokenLexer = {
	Code = Code,
	SetPosition = function=(self, number)>(),
	IsString = function=(self, string)>(boolean),
	ReadSimple = function=(self)>(META.TokenType, boolean, number, number, string | nil),
}]]
-- what the parser and the analyzer tell of a token later, and what the ffi definitions' c parser tells of it
--[[#local type TokenFields = {
	type = META.TokenType,
	sub_type = false | string,
	start = number,
	stop = number,
	string_value = nil | string,
	whitespace = nil | List<|Token|>,
	-- the node, which can't be imported as it imports the token
	parent = nil | any,
	inferred_types = nil | List<|any|>,
	c_keyword = nil | true,
	unexpanded_form = nil | Token,
}]]
-- a token that is read by a lexer, which its value is read from when it is asked for
--[[#type META.ReadToken = TokenFields & {
	@Name = "Token",
	@MetaTable = META,
	value = false | string,
	lexer = TokenLexer,
	whitespace_start = nil | number,
}]]
-- a token that is made with its value, like the ones the parser adds
--[[#type META.VirtualToken = TokenFields & {
	@Name = "VirtualToken",
	@MetaTable = META,
	value = string,
	lexer = nil,
	whitespace_start = nil,
}]]
--[[#type META.@SelfArgument = META.ReadToken | META.VirtualToken]]
--[[#type Token = META.@SelfArgument]]
--[[#type META.Token = Token]]

function META:GetRoot()
	if self.parent then return self.parent:GetRoot() end

	return self
end

function META:Copy()--[[#: META.@SelfArgument]]
	local copy

	if self.lexer then
		copy = META.New(self.type, self.lexer, self.start, self.stop, self.whitespace_start)
		copy.value = self.value
	else
		copy = META.NewVirtualToken(self.type, self.value, self.start, self.stop)
	end

	copy.sub_type = self.sub_type
	copy.string_value = self.string_value
	copy.parent = self.parent
	copy.unexpanded_form = self.unexpanded_form
	local inferred_types = self.inferred_types

	if inferred_types then
		copy.inferred_types = {}

		for i, v in ipairs(inferred_types) do
			copy.inferred_types[i] = v
		end
	end

	local whitespace = self.whitespace

	if whitespace then
		copy.whitespace = {}

		for i, v in ipairs(whitespace) do
			copy.whitespace[i] = v:Copy()
		end
	end

	return copy
end

function META:__tostring()
	return "[token - " .. self.type .. " - " .. formating.QuoteToken(self:GetValueString()) .. "]"
end

function META:AssociateType(obj)
	self.inferred_types = self.inferred_types or {}
	self.inferred_types[#self.inferred_types + 1] = obj
end

function META:GetAssociatedTypes()
	self.inferred_types = self.inferred_types or {}
	return self.inferred_types
end

function META:GetLastAssociatedType()
	self.inferred_types = self.inferred_types or {}
	return self.inferred_types[#self.inferred_types]
end

function META:GetStringValue()
	if self.string_value then return self.string_value end

	if self.type == "string" then
		local value = self:GetValueString()

		if value:sub(1, 1) == [["]] or value:sub(1, 1) == [[']] then
			self.string_value = reverse_escape_string(value:sub(2, #value - 1))
			return self.string_value
		elseif value:sub(1, 1) == "[" then
			local start = value:find("[", 2, true)

			if not start then error("start not found") end

			self.string_value = value:sub(start + 1, -start - 1)
			return self.string_value
		end
	end
end

do
	function META:DecomposeString()--[[#: string | nil, string | nil, string | nil]]
		if self.type ~= "string" then return end

		local str = self:GetValueString()
		local start = ""
		local stop = ""
		local t = str:sub(1, 1)

		if t == "\"" then
			start = t
			stop = t
		elseif t == "'" then
			start = t
			stop = t
		elseif t == "[" then
			start = assert(str:match("^%[[=]*%["))
			stop = start:gsub("%[", "]")
		else
			error("what? " .. str)
		end

		return str:sub(#start + 1, -#stop - 1), start, stop
	end
end

META.is_token = true

function META:HasWhitespace()--[[#: boolean]]
	return self.whitespace_start ~= nil
end

function META:GetWhitespace()--[[#: List<|META.@SelfArgument|>]]
	if self.whitespace then return self.whitespace end

	if self.whitespace_start then
		local start = self.whitespace_start
		self.whitespace = {}
		local i = 1
		self.lexer:SetPosition(start)

		if self.lexer:IsString("]]") then
			self.whitespace[i] = META.NewVirtualToken("comment_escape", "]]", start, start + 2)
			i = i + 1
			start = start + 2
		elseif self.lexer:IsString("]=]") then
			self.whitespace[i] = META.NewVirtualToken("comment_escape", "]=]", start, start + 3)
			i = i + 1
			start = start + 3
		end

		self.lexer:SetPosition(start)

		while true do
			local type, is_whitespace, start, stop = self.lexer:ReadSimple()

			if not is_whitespace then break end

			self.whitespace[i] = META.NewVirtualToken(type, self.lexer.Code:GetStringSlice(start, stop), start, stop)
			i = i + 1

			if stop >= self.start then break end
		end

		return self.whitespace
	end

	error("no whitespace")
end

function META:GetLength()
	return self.stop - self.start + 1
end

function META:GetByte(offset--[[#: number]])
	if self.value then return self.value:byte(offset + 1) or 0 end

	return self.lexer.Code:GetByte(self.start + offset)
end

function META:ValueEquals(str--[[#: string]])
	if self.value then return self.value == str end

	if self.sub_type then return self.sub_type == str end

	return self.lexer.Code:IsStringSlice2(self.start, self.stop, str)
end

function META:ReplaceValue(new_str--[[#: string]])
	self.value = new_str
end

function META:GetValueString()--[[#: string]]
	self.value = self.value or self.lexer.Code:GetStringSlice(self.start, self.stop)
	return self.value
end

function META.New(
	type--[[#: META.TokenType]],
	lexer--[[#: TokenLexer]],
	start--[[#: number]],
	stop--[[#: number]],
	whitespace_start--[[#: nil | number]]
)--[[#: META.ReadToken]]
	return META.NewObject{
		type = type,
		lexer = lexer,
		sub_type = false,
		value = false,
		start = start,
		stop = stop,
		whitespace_start = whitespace_start,
	}
end

function META.NewVirtualToken(
	type--[[#: META.TokenType]],
	value--[[#: string]],
	start--[[#: number]],
	stop--[[#: number]]
)--[[#: META.VirtualToken]]
	return META.NewObject{
		type = type,
		sub_type = value,
		value = value,
		start = start,
		stop = stop,
	}
end

return META
