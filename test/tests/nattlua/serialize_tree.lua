local nl = require("nattlua")
local Node = require("nattlua.parser.node")
local serialize_tree = require("nattlua.parser.serialize_tree")

local function read_back(root)
	return serialize_tree.Decode(serialize_tree.Encode(root), root:GetCode())
end

-- the trees have the same fields and metatables, share the same tables and have the same code
local function same(a, b)
	local seen = {}

	local function check(a, b, path)
		if type(a) ~= "table" then
			assert(a == b, path .. ": " .. tostring(a) .. " ~= " .. tostring(b))
			return
		end

		assert(type(b) == "table", path .. " is not a table")

		if seen[a] then
			assert(seen[a] == b, path .. " is shared differently")
			return
		end

		seen[a] = b
		assert(getmetatable(a) == getmetatable(b), path .. " has another metatable")

		if getmetatable(a) == Node then
			local code_a, code_b = a:GetOwnCode(), b:GetOwnCode()
			assert((code_a == nil) == (code_b == nil), path .. " has code in only one tree")

			if code_a then
				equal(code_a:GetName(), code_b:GetName())
				equal(code_a:GetString(), code_b:GetString())
			end
		end

		for k, v in pairs(a) do
			check(v, b[k], path .. "." .. tostring(k))
		end

		for k in pairs(b) do
			assert(a[k] ~= nil, path .. "." .. tostring(k) .. " is only in the read tree")
		end
	end

	check(a, b, "root")
end

local function emit_both(compiler, loaded, config)
	local emitted = compiler:Emit(config)
	compiler.SyntaxTree = loaded
	return emitted, compiler:Emit(config)
end

test("a file and the files it imports are the same after they are read back", function()
	local compiler = nl.File("nattlua/analyzer/narrowing.lua")
	assert(compiler:Parse())
	local loaded = read_back(compiler.SyntaxTree)
	same(compiler.SyntaxTree, loaded)
	equal(emit_both(compiler, loaded))
end)

test("comments and type comments are kept", function()
	local compiler = nl.Compiler(
		[==[
			-- a comment
			local x--[[#: number]] = 1 --[=[ another ]=]
			--[[#local type T = string]]
			return x
		]==],
		"comments"
	)
	assert(compiler:Parse())
	local loaded = read_back(compiler.SyntaxTree)
	same(compiler.SyntaxTree, loaded)
	local emitted, emitted_loaded = emit_both(compiler, loaded, {comment_type_annotations = true})
	equal(emitted, emitted_loaded)
	assert(emitted_loaded:find("-- a comment", nil, true))
	assert(emitted_loaded:find("another", nil, true))
end)

test("nodes of translated teal code keep the code they were parsed from", function()
	local compiler = nl.Compiler(
		[[
			local record Point
				x: number
				y: number
			end
			local function len(p: Point): number
				return p.x + p.y
			end
		]],
		"teal",
		{parser = {teal = true}}
	)
	assert(compiler:Parse())
	local loaded = read_back(compiler.SyntaxTree)
	same(compiler.SyntaxTree, loaded)
	equal(emit_both(compiler, loaded, {type_annotations = true}))
end)

test("a tree that is read back can be analyzed", function()
	local code = [[
		local type T = {a = number, b = string}
		analyzer function double(x: number) return x:GetData() * 2 end
		local function f(t: T): T
			return t
		end
		local x = f({a = 1, b = ""})
		attest.equal(x.a, _ as number)
		attest.equal(double(4), 8)
		§ assert(analyzer)
	]]
	local parsed = nl.Compiler(code, "analyze")
	assert(parsed:Parse())
	local compiler = nl.Compiler(code, "analyze")
	compiler.SyntaxTree = read_back(parsed.SyntaxTree)
	assert(compiler:Analyze())
end)

test("a node that had no tokens gets tokens of its own", function()
	local compiler = nl.Compiler("local a, b = 1, 2\nreturn a", "tokens")
	assert(compiler:Parse())
	local loaded = read_back(compiler.SyntaxTree)
	-- values have no tokens of their own, the tokens of the value are on it
	local first, second = loaded.statements[1].left[2], loaded.statements[2].expressions[1]
	equal(next(first.tokens), nil)
	equal(next(second.tokens), nil)
	local token = loaded.statements[1]:GetToken("local")
	first:SetToken("test", token)
	equal(first:GetToken("test"), token)
	equal(second:GetToken("test"), nil)
end)

test("whitespace is read from the text of a token that is read back", function()
	local compiler = nl.Compiler("local x = 1 -- one\n--[[ two ]] return x", "whitespace")
	assert(compiler:Parse())
	local loaded = read_back(compiler.SyntaxTree)
	local token = loaded.statements[2]:GetToken("return")
	local types = {}

	for _, whitespace in ipairs(token:GetWhitespace()) do
		types[#types + 1] = whitespace.type
	end

	equal(table.concat(types, " "), "space line_comment space multiline_comment space")
end)
