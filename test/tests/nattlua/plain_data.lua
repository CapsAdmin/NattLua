-- a parsed and analyzed tree is plain data: nodes, tokens, lists, strings, numbers and booleans, so it can be stored
-- and loaded. What the analyzer and the parser know of it is kept by them (see node_results.lua, Node:GetCode)
local nl = require("nattlua")
local Node = require("nattlua.parser.node")
local Token = require("nattlua.lexer.token")

local function check_tree(root)
	local seen = {}

	local function check(value, path)
		local t = type(value)

		if t == "string" or t == "number" or t == "boolean" then return end

		assert(t == "table", path .. " is a " .. t)

		if seen[value] then return end

		seen[value] = true
		local meta = getmetatable(value)
		assert(
			meta == nil or meta == Node or meta == Token,
			path .. " is an object that is not a node or a token: " .. tostring(value)
		)

		if meta == Token and value.whitespace then
			-- what is read of the whitespace text when it is asked for
			check(value.whitespace, path .. ".whitespace")
		end

		for k, v in pairs(value) do
			assert(type(k) == "string" or type(k) == "number", path .. " has a key that is a " .. type(k))

			if k == "parent" then
				assert(v == false or getmetatable(v) == Node, path .. ".parent is not a node")
			else
				check(v, path .. "." .. tostring(k))
			end
		end
	end

	check(root, "root")
end

test("an analyzed tree is plain data", function()
	for _, path in ipairs({
		"nattlua/other/tablex.lua",
		"nattlua/lexer/token.lua",
	}) do
		local compiler = nl.File(path)
		assert(compiler:Parse())
		compiler:Analyze()
		check_tree(compiler.SyntaxTree)
	end
end)

test("a tree with analyzer code, types and lsx is plain data", function()
	local compiler = nl.Compiler(
		[[
			local type T = {a = number, b = string}
			analyzer function double(x: number) return x * 2 end
			local function f(t: T): T
				§ local x = 1
				return t
			end
			local x = f({a = 1, b = ""})
			local e = <div class="x">{x.a}</div>
		]],
		"plain_data"
	)
	assert(compiler:Parse())
	compiler:Analyze()
	check_tree(compiler.SyntaxTree)
end)
