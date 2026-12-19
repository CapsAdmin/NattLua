--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
--[[#local type { Code } = import<|"~/nattlua/code.lua"|>]]
-- a tree is plain data (see test/tests/nattlua/plain_data.lua), which is written as a list of tables where a table
-- that is referred to is written as its index, so parents and tokens that are in more than one list are kept
local buffer = require("string.buffer")
local Node = require("nattlua.parser.node")
local Token = require("nattlua.lexer.token")
local Code = require("nattlua.code").New
local ipairs = _G.ipairs
local pairs = _G.pairs
local type = _G.type
local getmetatable = _G.getmetatable
local setmetatable = _G.setmetatable
local serialize_tree = {}
local VERSION = 1
-- the tokens of a node that has none are one table, which SetToken replaces
local empty_tokens = Node.New("expression_value", "runtime", 0, 0, false).tokens
-- names of fields and kinds that are written as a number
local dict = {
	"Type",
	"tokens",
	"environment",
	"code_start",
	"code_stop",
	"parent",
	"type",
	"sub_type",
	"value",
	"start",
	"stop",
	"whitespace_text",
	"whitespace",
	"statements",
	"expressions",
	"left",
	"right",
	"identifiers",
	"runtime",
	"typesystem",
	"letter",
	"symbol",
	"number",
	"string",
	"space",
}

for _, kind in ipairs(Node.GetKinds()) do
	dict[#dict + 1] = kind
end

-- the metatables are written as an index too, and are set when the tables are read
local options = {dict = dict, metatable = {Node, Token}}

function serialize_tree.Encode(root--[[#: Node]])--[[#: string]]
	local ids = {[root] = 1}
	local queue = {root}
	local count = 1
	local i = 1

	while i <= count do
		for _, v in pairs(queue[i]) do
			if type(v) == "table" and v ~= empty_tokens and not ids[v] then
				count = count + 1
				ids[v] = count
				queue[count] = v
			end
		end

		i = i + 1
	end

	local root_code = root:GetCode()
	local codes = {}
	local copies = {}

	for i = 1, count do
		local tbl = queue[i]
		local meta = getmetatable(tbl)

		if meta == Node then
			local code = tbl:GetOwnCode()

			if code and code ~= root_code then
				codes[#codes + 1] = {i, code:GetName(), code:GetString()}
			end
		end

		local copy = setmetatable({}, meta)

		for k, v in pairs(tbl) do
			if v == empty_tokens then
				copy[k] = true
			elseif type(v) == "table" then
				-- a reference is written as the negated index, there are no negative numbers in a tree
				copy[k] = -ids[v]
			else
				if type(v) == "number" and v < 0 then error("negative number in a tree: " .. tostring(k)) end

				copy[k] = v
			end
		end

		copies[i] = copy
	end

	return buffer.new(options):encode({VERSION, copies, codes}):tostring()
end

-- the code of the root is given, as the cache is of it
function serialize_tree.Decode(str--[[#: string]], code--[[#: Code]])--[[#: Node]]
	local data = buffer.new(options):set(str):decode()

	if data[1] ~= VERSION then error("tree was written by another version") end

	-- the decoded tables are the tables of the tree, which are made with room for the fields they have
	local tables = data[2]

	for i = 1, #tables do
		local tbl = tables[i]

		for k, v in pairs(tbl) do
			if v == true and k == "tokens" then
				tbl[k] = empty_tokens
			elseif type(v) == "number" and v < 0 then
				tbl[k] = tables[-v]
			end
		end
	end

	local root = tables[1]
	root:SetCode(code)

	for _, v in ipairs(data[3]) do
		tables[v[1]]:SetCode(Code(v[3], v[2]))
	end

	return root
end

return serialize_tree
