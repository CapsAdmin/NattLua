--ANALYZE
local formating = require("nattlua.other.formating")
local class = require("nattlua.other.class")
local META = class.CreateTemplate("token")
local reverse_escape_string = require("nattlua.other.reverse_escape_string")
local Code = require("nattlua.code").New
local setmetatable = _G.setmetatable
local ipairs = _G.ipairs
local tostring = _G.tostring
local assert = _G.assert

--[[#type META.@Name = "Token"]]
--[[#type META.TokenWhitespaceType = "line_comment" | "multiline_comment" | "comment_escape" | "space"]]
-- fake is the type of tokens that the language server makes for the parts of a string it shows as code
--[[#type META.TokenType = "analyzer_debug_code" | "parser_debug_code" | "letter" | "string" | "number" | "symbol" | "end_of_file" | "shebang" | "unknown" | "fake" | META.TokenWhitespaceType]]
--[[#local type Token = deferred]]
--[[#local type { Node } = import("~/nattlua/analyzer/forward.lua")]]
-- what the parser and the analyzer tell of a token later, and what the ffi definitions' c parser tells of it
--[[#local type TokenFields = {
	type = META.TokenType,
	sub_type = false | string,
	start = number,
	stop = number,
	string_value = nil | string,
	whitespace = nil | List<|Token|>,
	parent = nil | false | Node,
	c_keyword = nil | true,
	unexpanded_form = nil | Token,
}]]
-- a token that is read by a lexer, with the whitespace and comments before it as they are written
--[[#type META.ReadToken = TokenFields & {
	@Name = "Token",
	@MetaTable = META,
	value = string,
	whitespace_text = nil | string,
}]]
-- a token that is made with its value, like the ones the parser adds
--[[#type META.VirtualToken = TokenFields & {
	@Name = "VirtualToken",
	@MetaTable = META,
	value = string,
	whitespace_text = nil | string,
}]]
--[[#type META.@SelfArgument = META.ReadToken | META.VirtualToken]]
--[[#type Token = META.@SelfArgument]]
--[[#type META.Token = Token]]

function META:GetRoot()
	if self.parent then return self.parent:GetRoot() end

	return self
end

function META:Copy()--[[#: META.@SelfArgument]]
	local copy = META.New(self.type, self.value, self.start, self.stop, self.whitespace_text)
	copy.sub_type = self.sub_type
	copy.string_value = self.string_value
	copy.parent = self.parent
	copy.unexpanded_form = self.unexpanded_form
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
	return self.whitespace_text ~= nil
end

-- the whitespace is the text before the token, which is read into tokens when they are asked for
function META:GetWhitespace()--[[#: List<|META.@SelfArgument|>]]
	if self.whitespace then return self.whitespace end

	local text = self.whitespace_text

	if not text then error("no whitespace") end

	local offset = self.start - #text - 1
	local whitespace = {}
	self.whitespace = whitespace

	-- most is only spaces, which the lexer reads as one token (see ReadSpace)
	if not text:find("[^\1- ]") then
		whitespace[1] = META.NewVirtualToken("space", text, offset + 1, offset + #text)
		return whitespace
	end

	-- the lexer requires this file, so it is not required at the top
	local Lexer = require("nattlua.lexer.lexer").New
	local i = 1
	local lexer = Lexer(Code(text, "whitespace"))
	-- a ]] that is not in a comment is where a type comment ends, --[[# as T]], which the lexer is told is open
	lexer.comment_escape = text:find("]=]", 1, true) and "]=]" or "]]"

	while true do
		local type, is_whitespace, start, stop = lexer:ReadSimple()

		if not is_whitespace then break end

		whitespace[i] = META.NewVirtualToken(type, text:sub(start, stop), offset + start, offset + stop)
		i = i + 1

		if stop >= #text then break end
	end

	return whitespace
end

function META:GetLength()
	return self.stop - self.start + 1
end

function META:GetByte(offset--[[#: number]])
	return self.value:byte(offset + 1) or 0
end

function META:ValueEquals(str--[[#: string]])
	return self.value == str
end

function META:ReplaceValue(new_str--[[#: string]])
	self.value = new_str
end

function META:GetValueString()--[[#: string]]
	return self.value
end

function META.New(
	type--[[#: META.TokenType]],
	value--[[#: string]],
	start--[[#: number]],
	stop--[[#: number]],
	whitespace_text--[[#: nil | string]]
)--[[#: META.ReadToken]]
	return META.NewObject{
		type = type,
		sub_type = false,
		value = value,
		start = start,
		stop = stop,
		whitespace_text = whitespace_text,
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
