local nl = require("nattlua")
local Code = require("nattlua.code").New
local path_util = require("nattlua.other.path")

local function parse(code)
	return assert(assert(nl.Compiler(code)):Parse())
end

local function check(code, eq)
	local c = parse(code)
	local new_code = assert(c:Emit())
	equal(new_code, eq or code, 2)
	return new_code
end

test("empty code", function()
	check("")
end)

test("empty return statement", function()
	check("return true")
end)

test("do statement", function()
	check("do end")
	check("do do end end")
end)

test("while statement", function()
	check("while 1 do end")
end)

test("repeat until statement", function()
	check("repeat until 1")
end)

test("numeric for loop", function()
	check("for i = 1, 1 do end")
	check("for i = 1, 1, 1 do end")
end)

test("generic for loop", function()
	check("for k,v in a do end")
	check("for a,b,c,d,e,f,g in a do end")
	check("for a,b,c,d,e,f,g in a,b,c,d,e,f,g do end")
end)

test("function statements", function()
	check("function test() end")
	check("local function test() end")
	check("function foo.bar() end")
	check("function foo.bar.baz() end")
	check("function foo:bar() end")
	check("local test = function() end")
end)

test("call expressions", function()
	check("a()")
	check("a.b()")
	check("a.b.c()")
	check("a.b:c()")
	check("(function(b) return 1 end)(2)")
	check("foo.a.b.c[5](1)[2](3)")
	check("foo(1)'1'{1}[[1]][1]\"1\"")
	check("a=(foo.bar)()")
	check("lol({...})")
end)

test("require cache key uses module name", function()
	local old_resolve_require = path_util.ResolveRequire
	path_util.ResolveRequire = function(str)
		if str == "alias.one" or str == "alias.two" then
			return "test/tests/nattlua/analyzer/file_importing/require_cache/alias_shared.lua"
		end

		return old_resolve_require(str)
	end
	local ok, err = pcall(function()
		local compiler = assert(
			nl.Compiler(
				[[local a = require("alias.one")
local b = require("alias.two")]],
				nil,
				{
					parser = {
						emit_environment = false,
					},
					emitter = {
						force_parenthesis = true,
						string_quote = "\"",
					},
				}
			)
		)
		assert(compiler:Lex())
		local syntax_tree = assert(compiler:Parse()).SyntaxTree
		assert(syntax_tree.imports)
		equal(#syntax_tree.imports, 2)
		equal(syntax_tree.imports[1].key, "alias.one")
		equal(syntax_tree.imports[2].key, "alias.two")
		assert(syntax_tree.imports[1].require_expression)
		assert(syntax_tree.imports[2].require_expression)
		assert(not syntax_tree.imports[1].import_expression)
		assert(not syntax_tree.imports[2].import_expression)
		assert(syntax_tree.imports[1].RootStatement ~= syntax_tree.imports[2].RootStatement)
	end)
	path_util.ResolveRequire = old_resolve_require
	assert(ok, err)
end)

test("the libraries of luajit are not followed", function()
	local old_resolve_require = path_util.ResolveRequire
	path_util.ResolveRequire = function(str)
		if str == "jit.vmdef" or str == "other.module" then
			return "test/tests/nattlua/analyzer/file_importing/require_cache/alias_shared.lua"
		end

		return old_resolve_require(str)
	end
	local ok, err = pcall(function()
		local compiler = assert(
			nl.Compiler(
				[[local a = require("jit.vmdef")
local b = require("other.module")]],
				nil,
				{parser = {emit_environment = false}}
			)
		)
		assert(compiler:Lex())
		local syntax_tree = assert(compiler:Parse()).SyntaxTree
		equal(#syntax_tree.imports, 1)
		equal(syntax_tree.imports[1].key, "other.module")
	end)
	path_util.ResolveRequire = old_resolve_require
	assert(ok, err)
end)

test("import cache key can use import string", function()
	local old_resolve = path_util.Resolve
	path_util.Resolve = function(path, root_directory, working_directory, file_path)
		if path == "alias.one" or path == "alias.two" then
			return "test/tests/nattlua/analyzer/file_importing/require_cache/alias_shared.lua"
		end

		return old_resolve(path, root_directory, working_directory, file_path)
	end
	local ok, err = pcall(function()
		do
			local compiler = assert(
				nl.Compiler(
					[[local a = import("alias.one")
local b = import("alias.two")]],
					nil,
					{
						parser = {
							emit_environment = false,
						},
					}
				)
			)
			assert(compiler:Lex())
			local syntax_tree = assert(compiler:Parse()).SyntaxTree
			assert(syntax_tree.imports)
			equal(#syntax_tree.imports, 2)
			equal(
				syntax_tree.imports[1].key,
				"test/tests/nattlua/analyzer/file_importing/require_cache/alias_shared.lua"
			)
			equal(
				syntax_tree.imports[2].key,
				"test/tests/nattlua/analyzer/file_importing/require_cache/alias_shared.lua"
			)
			assert(syntax_tree.imports[1].RootStatement == syntax_tree.imports[2].RootStatement)
			assert(syntax_tree.imports[1].import_expression)
			assert(not syntax_tree.imports[1].require_expression)
		end

		do
			local compiler = assert(
				nl.Compiler(
					[[local a = import("alias.one")
local b = import("alias.two")]],
					nil,
					{
						parser = {
							emit_environment = false,
							cache_imports_like_require = true,
						},
					}
				)
			)
			assert(compiler:Lex())
			local syntax_tree = assert(compiler:Parse()).SyntaxTree
			assert(syntax_tree.imports)
			equal(#syntax_tree.imports, 2)
			equal(syntax_tree.imports[1].key, "alias.one")
			equal(syntax_tree.imports[2].key, "alias.two")
			assert(syntax_tree.imports[1].RootStatement ~= syntax_tree.imports[2].RootStatement)
			assert(syntax_tree.imports[1].import_expression)
			assert(not syntax_tree.imports[1].require_expression)
		end
	end)
	path_util.Resolve = old_resolve
	assert(ok, err)
end)

test("if statements", function()
	check("if 1 then end")
	check("if 1 then else end")
	check("if 1 then elseif 2 then else end")
	check("if 1 then elseif 2 then elseif 3 then else end")
end)

test("local declarations", function()
	check("local a")
	check("local a = 1")
	check("local a = 1,2,3")
	check("local a,b,c = 1,2,3")
	check("local a,c = 1,2,3")
	check("local <const> c = 1")
end)

test("global declarations", function()
	check("a = 1")
	check("a = 1,2,3")
	check("a,b,c = 1,2,3")
	check("a,c = 1,2,3")
end)

test("object assignments", function()
	check("a[b] = a")
	check("(a)[b] = a")
	check("foo.bar.baz[b] = a")
	check("foo.bar.baz = a")
	check("foo.bar.baz = a")
end)

test("optional semicolons", function()
	check("local a = 1;")
	check("local a = 1;local a = 1")
	check("local a = 1;;;")
	check("local <const> c = 1")
	check("local ref = 1")
	check(";;foo 'testing syntax';;")
	check("#testse tseokt osektokseotk\nprint('ok')")
	check("do ;;; end\n; do ; a = 3; assert(a == 3) end;\n;")
end)

test("parenthesis", function()
	check("local a = (1)+(1)")
	check("local a = +1")
	check("local a = +1 + +1")
	check("local a = (1)+(((((1)))))")
	check("local a = 1 --[[a]];")
	check("local a = 1 --[=[a]=] + (1);")
	check("local a = (--[[1]](--[[2]](--[[3]](--[[4]]4))))")
	check("local a = 1 --[=[a]=] + (((1)));")
	check("a = (--[[a]]((-a)))")
end)

test("// binary operator", function()
	pending(function()
		check("// lol\nprint(3 // (5 // 2))", "// lol\nprint(3/idiv/ (5/idiv/ 2)) ")
		check("local yes = 10\n// woo", "local yes = 10\n// woo")
		check("local yes = 10 // woo", "local yes = 10/idiv/ woo ")
	end)
end)

test("types", function()
	check(
		"syntax.SymbolCharacters --[[#: {[number] = string} ]]= {}",
		"syntax.SymbolCharacters = {}"
	)
	check("a: number = (lol as function=()>(number))()", "a = (lol)()")
	check("function foo(a: number): number end", "function foo(a) end")
	check("function foo:bar(a: number): number end", "function foo:bar(a) end")
	check("function foo.bar(a: number): number end", "function foo.bar(a) end")
	--	check("function foo<||> end", "--[[#function foo<||> end]]")
	check("local function foo<||> end", "--[[#local function foo<||> end]]")
	check("local analyzer function foo() end", "--[[#local analyzer function foo() end]]")
	check("local type a = | 1 | 2", "--[[#local type a = 1 | 2]]")
	check("local type a = |", "--[[#local type a = |]]")
	check("local type a = (|)", "--[[#local type a = (|)]]")
	check("local type a = | 1", "--[[#local type a = 1]]")
end)

test("a type in a comment ends where the comment does", function()
	local c = parse("local x = y--[[# as number | nil]] or 1\nlocal z = y--[[# as string]] == \"a\"")
	equal(c:Emit({type_annotations = false}), "local x = y or 1\nlocal z = y == \"a\"")
end)

test("a generic function in a table is code", function()
	local c = parse("function M.id<|T: any|>(x: T): T return x end")
	equal(c:Emit({type_annotations = false, omit_invalid_code = true}), "function M.id(x) return x end")
end)

test("type comments", function()
	local tree = parse("function foo(str: string, idx: number, msg: string) end").SyntaxTree
	local func = tree.statements[1]
	assert(func.identifiers[1].type_expression)
	assert(func.identifiers[2].type_expression)
	assert(func.identifiers[3].type_expression)
	local tree = parse("function foo(str--[[#: string]], idx--[[#: number]], msg--[[#: string]]) end").SyntaxTree
	local func = tree.statements[1]
	assert(func.identifiers[1].type_expression)
	assert(func.identifiers[2].type_expression)
	assert(func.identifiers[3].type_expression)
end)

test("operator precedence", function()
	local function expand(node, tbl)
		if
			node.Type == "expression_prefix_operator" or
			node.Type == "expression_postfix_operator"
		then
			table.insert(tbl, node.value:GetValueString())
			table.insert(tbl, "(")
			expand(node.right or node.left, tbl)
			table.insert(tbl, ")")
			return tbl
		elseif node.Type:sub(1, #"expression_postfix") == "expression_postfix" then
			table.insert(tbl, node.Type:sub(#"expression_postfix" + 2))
		elseif node.Type ~= "expression_binary_operator" then
			table.insert(tbl, node:Render())
		else
			table.insert(tbl, node.value:GetValueString())
		end

		if node.left then
			table.insert(tbl, "(")
			expand(node.left, tbl)
		end

		if node.right then
			table.insert(tbl, ", ")
			expand(node.right, tbl)
			table.insert(tbl, ")")
		end

		if node.Type:sub(1, #"expression_postfix") == "expression_postfix" then
			local str = {""}

			for _, exp in ipairs(node.expressions or {node.expression}) do
				table.insert(str, exp:Render())
			end

			table.insert(tbl, table.concat(str, ", "))
			table.insert(tbl, ")")
		end

		return tbl
	end

	local function dump_precedence(expr)
		local list = expand(expr, {})
		local a = table.concat(list)
		return a
	end

	local function check(compiler, expect)
		-- turn the expression into a statement to make the code valid
		compiler.Code = Code("a = " .. compiler.Code:GetString(), compiler.Code:GetName())
		local ast = assert(compiler:Parse()).SyntaxTree
		local expr = ast:FindNodesByType("statement_assignment")[1].right[1]
		local res = dump_precedence(expr)

		if expect ~= res then
			io.write("EXPECT: " .. expect, "\n")
			io.write("GOT   : " .. res, "\n")
		end
	end

	check(nl.Compiler("-2 ^ 2"), "^(-(2), 2)")
	check(nl.Compiler("pcall(require, \"ffi\")"), "call(pcall, require, \"ffi\")")
	check(nl.Compiler("1 / #a"), "/(1, #(a))")
	check(
		nl.Compiler("jit.status and jit.status()"),
		"and(.(jit, status), call(.(jit, status)))"
	)
	check(nl.Compiler("a.b.c.d.e.f()"), "call(.(.(.(.(.(a, b), c), d), e), f))")
	check(nl.Compiler("(foo.bar())"), "call(.(foo, bar))")
	check(
		nl.Compiler[[-1^21+2+a(1,2,3)()[1]""++ ÆØÅ]],
		[[+(+(^(-(1), 21), 2), ÆØÅ(++(call(expression_index(call(call(a, 1, 2, 3)), 1), ""))))]]
	)
	check(nl.Compiler[[#{} - 2]], [[-(#({}), 2)]])
	check(
		nl.Compiler[[a or true and false or 4 or 5 and 5]],
		[[or(or(or(a, and(true, false)), 4), and(5, 5))]]
	)
end)

test("parser errors", function()
	local function check(tbl)
		for i, v in ipairs(tbl) do
			_G.TEST = true
			local ok, err = nl.load(v[1])
			_G.TEST = false

			if ok then
				io.write(tostring(ok), tostring(v[1]), "\n")
				error("expected error, but code compiled", 2)
			end

			if not err:find(v[2]) then
				io.write(err, "\n")
				io.write("~=", "\n")
				io.write(v[2], "\n")
				error("error does not match")
			end
		end
	end

	check{
		{"local a = ", "expected an expression but got the end of the file"},
		{"local a = {[1]}", "expected.-=.-}"},
		-- the fields of b are put in a table, not in a field of it
		{"local a = {x = ...b}", "expected.-,"},
		{"local type T = {[] = number}", "expected a type but got.-%]"},
		{"local type T = {[number] = }", "expected a type but got.-}"},
		{"local type T = {a = }", "expected a type but got.-}"},
		{"local type T = - }", "expected a type but got.-}"},
		{"local type T = number | }", "expected a type but got.-}"},
		{"local type T = number |", "expected a type but got the end of the file"},
		{"local type T = (, number)", "expected a type but got.-,"},
		{"local a = 1, ", "expected an expression but got the end of the file"},
		{"a,b", "expected an assignment or a call after"},
		{"local foo[123] = true", "expected an expression but got.-%["},
		{
			"/clcret retprio inq tv5 howaw tv4aw exoaw",
			"expected an expression but got.-/",
		},
		{"foo( “Hello World” )", "expected.-%).-but got.-World”"},
		{
			"foo = {bar = until}, faz = true}",
			"expected an expression but got.-until",
		},
		{"foo = {1, 2 3}", "expected.-,.-;.-}.-but got.-3"},
		{"if foo = 5 then end", "expected.-then"},
		{"if foo == 5 end", "expected.-then.-but got.-end"},
		{"if 0xWRONG then end", "malformed hex number, got W"},
		{"if true then", "expected.-elseif.-else.-end.-but got the end of the file"},
		{"a = [[wa", "expected multiline string.-%]%].-reached end of code"},
		{"a = [=[wa", "expected multiline string.-%]=%].-reached end of code"},
		{"a = [=wa", "expected multiline string.-%[=%[.-got.-%[=w"},
		{"a = [=[wa]=", "expected multiline string.-%]=%].-reached end of code"},
		{"0xBEEFp+L", "malformed pow expected number, got L"},
		{"foo(())", "expected an expression but got.+%)"},
		{"analyzer function ) end", "expected.-but got.-%)"},
		{"a = {", "expected an expression but got the end of the file"},
		{"a = 0b1LOL01", "malformed binary number, got L"},
		{"a = 'aaaa", "expected single quote.-reached end of file"},
		{"a = 'aaaa \ndawd=1", "expected single quote"},
		{"foo = !", "expected an expression but got the end of the file"},
		{"foo = then", "expected an expression but got.-then"},
		{"--[[aaaa", "expected multiline comment.-reached end of code"},
		{"--[[aaaa\na=1", "expected multiline comment.-reached end of code"},
		{"::1::", "expected a name but got.-1"},
		{"::", "expected a name but got the end of the file"},
		{"!!!!!!!!!!!", "expected.-but got the end of the file"},
		{"do do end", "expected.-end.-but got the end of the file"},
		{"local a = 1 === 1", "expected an expression but got.-=="},
		{"\n\n\nif $test then end", "expected an expression but got.-%$"},
		{"local x = <Text>foo</Text>", "expected a string but got.-foo"},
		{"local x = <Text>1</Text>", "expected a string but got.-1"},
	}
end)

test("a syntax error says what was expected and what was found, and is reported once", function()
	local formating = require("nattlua.other.formating")

	local function syntax_errors(code)
		local compiler = nl.Compiler(code, "test", nil, 3)
		local found = {}
		compiler.OnDiagnostic = function(self, _, msg, severity, start, stop, node, level, ...)
			local pos = self.Code:SubPosToLineChar(start, stop)
			table.insert(
				found,
				{
					msg = formating.FormatMessage(msg, ...),
					text = code:sub(start, stop),
					line = pos.line_start,
					column = pos.character_start,
				}
			)
		end
		_G.TEST = true
		compiler:Parse()
		_G.TEST = false
		return found
	end

	local function only(code)
		local found = syntax_errors(code)
		equal(#found, 1, 2)
		return found[1]
	end

	local q = formating.QuoteToken
	-- the end of the file is not a token that can be quoted
	local d = only("local x = ")
	equal(d.msg, "expected an expression but got the end of the file")

	-- a short function without what it gives
	for _, code in ipairs{"local f = x ->", "local f = |x| ->", "local f = || ->"} do
		equal(only(code).msg, "expected an expression but got the end of the file")
	end

	equal(only("local x = <+ />").msg, "expected a tag name but got " .. q("+"))

	local d = only("x = = 1")
	equal(d.msg, "expected an expression but got " .. q("="))
	equal(d.text, "=")
	equal(d.column, 5)

	local d = only("if true then")
	equal(d.msg, "expected " .. formating.QuoteTokens({"elseif", "else", "end"}) .. " but got the end of the file")

	local d = only("local function f(a b) end")
	equal(d.msg, "expected " .. q(")") .. " but got " .. q("b"))
	equal(d.text, "(a b")

	local d = only("local function() end")
	equal(d.msg, "expected a name but got " .. q("("))
	equal(d.text, "(")

	local d = only("local t = {1, 2 3}")
	equal(d.msg, "expected " .. formating.QuoteTokens({",", ";", "}"}) .. " but got " .. q("3"))
	equal(d.text, "3")

	-- what is found is after the expression, so the message says which expression
	local d = only("x.1 = 2")
	equal(d.msg, "expected an assignment or a call after " .. q("x") .. " but got " .. q(".1"))

	-- a syntax error that causes more of them is reported once, the first
	local found = syntax_errors("local t = {a = }\nlocal x = (1\nfoo(")
	equal(#found, 1)
	equal(found[1].msg, "expected an expression but got " .. q("}"))
	equal(found[1].line, 1)
end)

-- what lua does not accept is not accepted by the parser either, it would only fail later
local function parse_fails(code, pattern)
	-- only lexed and parsed, as the code that is made from it is compiled by lua, which says no to some of it
	_G.TEST = true
	local compiler = nl.Compiler(code, "test", nil, 3)
	compiler:Lex()
	local ok, err = compiler:Parse()
	_G.TEST = false

	if ok then error("expected an error for: " .. code, 3) end

	err = tostring(err):gsub("\27%[[0-9;]*m", "")

	if not err:find(pattern) then
		error("the error for: " .. code .. "\ndoes not match: " .. pattern .. "\n" .. err, 3)
	end
end

local function parse_succeeds(code)
	_G.TEST = true
	local compiler = nl.Compiler(code, "test", nil, 3)
	compiler:Lex()
	local ok, err = compiler:Parse()
	_G.TEST = false

	if not ok then error("expected no error for: " .. code .. "\n" .. tostring(err), 3) end
end

test("a local needs a name", function()
	parse_fails("local 1 = 2", "expected a name but got.-1")
	parse_fails("local \"a\" = 2", "expected a name but got")
	parse_fails("local = 2", "expected a name but got.-=")
end)

test("a return is the last statement of a block", function()
	parse_fails("return return", "last statement of a block")
	parse_fails("return 1 print(2)", "last statement of a block")
	parse_fails("do return end return 1 print(2)", "last statement of a block")
	parse_succeeds("return")
	parse_succeeds("return 1")
	parse_succeeds("return 1;")
	parse_succeeds("if x then return end print(1)")
	parse_succeeds("do return end print(1)")
	parse_succeeds("local function f() return 1 end return f")
end)

test("a break is inside of a loop", function()
	parse_fails("break", "not inside a loop")
	parse_fails("if x then break end", "not inside a loop")
	parse_fails("do break end", "not inside a loop")
	parse_fails("while true do local function f() break end end", "not inside a loop")
	parse_fails("for i = 1, 2 do local f = function() break end end", "not inside a loop")
	parse_succeeds("while true do break end")
	parse_succeeds("repeat break until true")
	parse_succeeds("for i = 1, 2 do break end")
	parse_succeeds("for k, v in pairs({}) do if k then break end end")
	parse_succeeds("while true do do break end end")
	parse_succeeds("while true do local function f() while true do break end end end")
end)

test("a goto goes to a label that is visible", function()
	parse_fails("goto nope", "no visible label.-nope")
	parse_fails("do ::a:: end goto a", "no visible label.-a")
	parse_fails("goto a do ::a:: end", "no visible label.-a")
	parse_fails("::a:: local function f() goto a end", "no visible label.-a")
	parse_succeeds("goto a ::a::")
	parse_succeeds("::a:: goto a")
	parse_succeeds("do goto a end ::a::")
	parse_succeeds("while true do goto continue ::continue:: end")
	parse_succeeds("for i = 1, 2 do for j = 1, 2 do goto next end ::next:: end")
	parse_succeeds("local function f() goto a ::a:: end")
	parse_succeeds("do ::a:: end ::a::")
	parse_succeeds("::a:: do ::a:: goto a end")
	parse_fails("::a:: ::a::", "label.-a.-already in this block")
	-- it is not a name in LuaJIT
	parse_fails("local goto = 1", "expected a name")
	parse_fails("return t.goto", "goto")
	parse_fails("return {goto = 1}", "goto")
end)

test("a goto can not jump over a local that the code after the label can see", function()
	parse_fails("goto a local x = 1 ::a:: print(x)", "jumps over the local.-x")
	parse_fails("do goto a end local x = 1 ::a:: print(x)", "jumps over the local.-x")
	parse_fails("goto a local function f() end ::a:: f()", "jumps over the local.-f")
	parse_fails("repeat goto a local x = 1 ::a:: until x", "jumps over the local.-x")
	-- nothing after the label can see it
	parse_succeeds("goto a local x = 1 ::a::")
	parse_succeeds("goto a local x = 1 ::a:: ::b::")
	parse_succeeds("do goto a local x = 1 ::a:: end print(1)")
	parse_succeeds("goto a do local x = 1 end ::a:: print(1)")
	parse_succeeds("local x = 1 goto a ::a:: print(x)")
	parse_succeeds("::a:: local x = 1 goto a")
	-- a type is not there at runtime
	parse_succeeds("goto a local type x = 1 ::a:: print(1)")
end)

test("a string has escapes that exist", function()
	parse_fails("local s = \"a\\qb\"", "invalid escape sequence")
	parse_fails("local s = 'a\\qb'", "invalid escape sequence")
	parse_fails("local s = \"\\xZZ\"", "invalid escape sequence")
	parse_fails("local s = \"\\256\"", "invalid escape sequence")
	parse_succeeds("local s = \"\\a\\b\\f\\n\\r\\t\\v\\\\\\\"\\'\"")
	parse_succeeds("local s = \"\\65\\066\\0\\255\"")
	parse_succeeds("local s = \"\\x41\\xfF\"")
	parse_succeeds("local s = \"a\\z   b\"")
	parse_succeeds("local s = \"a\\\nb\"")
	parse_succeeds("local s = [[a\\qb]]")
end)

test("a keyword is not a name", function()
	parse_fails("local end = 1", "expected a name but got.-end")
	parse_fails("local if = 1", "expected a name but got.-if")
	parse_fails("local nil = 1", "expected a name but got.-nil")
	parse_fails("local function f(end) end", "expected a name but got.-end")
	parse_fails("local function end() end", "expected a name but got.-end")
	parse_fails("function end() end", "expected a name but got.-end")
	parse_fails("function a.end() end", "expected a name but got.-end")
	parse_fails("function a:end() end", "expected a name but got.-end")
	parse_fails("function () end", "expected a name but got.-%(")
	parse_fails("analyzer function () end", "expected a name but got.-%(")
	parse_fails("local t = {end = 1}", "expected.-but got.-end")
	parse_fails("local x = a.end", "expected a name but got.-end")
	parse_fails("a.end = 1", "expected a name but got.-end")
	parse_fails("a:end()", "expected a name but got.-end")
	parse_fails("for end = 1, 2 do end", "expected a name but got.-end")
	parse_fails("for k, in in pairs(t) do end", "expected a name but got.-in")
	parse_fails("goto end", "expected a name but got.-end")
	parse_fails("::end::", "expected a name but got.-end")
	-- these are keywords of the language, but they can be names
	parse_succeeds("local type, import, ref, continue, const, literal = 1, 2, 3, 4, 5, 6")
	parse_succeeds("local t = {import = 1, ref = 2, continue = 3} return t.import, t.ref, t.continue")
	parse_succeeds("local function ref(literal, const) return const end")
	parse_succeeds("local x <const> = 1")
end)

test("the words that are keywords of nattlua only are names where nothing is declared", function()
	-- const is a name when no name that is declared follows it
	parse_succeeds("const = 1")
	parse_succeeds("local x = 1 const = x * 50 return const")
	parse_succeeds("const x = 1")
	-- ref is a name when the next word is a keyword like the local of the next statement, or nothing
	parse_succeeds("local ref\nlocal x = 1")
	parse_succeeds("local ref")
	parse_succeeds("local literal\nlocal x = 1")
	parse_succeeds("local ref x = 1")
	parse_succeeds("local function f(ref a: number) return a end")
end)

test("a numeric for has a start and a limit", function()
	parse_fails("for i = 1 do end", "expected.-,.-but got.-do")
	parse_fails("for i = 1, do end", "expected an expression but got.-do")
	parse_succeeds("for i = 1, 2 do end")
	parse_succeeds("for i = 1, 2, 3 do end")
	parse_succeeds("for i = 10, 1, -1 do end")
end)

parse[[
    £ assert(parser:GetParentNodeOffset(1).Type == "statement_root")
    £ assert(parser:GetParentNodeOffset(1).Type == "statement_root")
    
    do
        £ assert(parser:GetParentNodeOffset(1).Type == "statement_do")
        £ assert(parser:GetParentNodeOffset(2).Type == "statement_root")
        
        local function test()
            £ assert(parser:GetParentNodeOffset(1).Type == "statement_local_function")
			£ parser.config.on_parsed_node = function(_, node) if node.Type == "expression_value" and node.value:ValueEquals("1337") then parser.value = node end end
            local x = 1337
			£ parser.config.on_parsed_node = nil
            £ assert(parser.value.Type == "expression_value")
            £ assert(parser.value.parent.Type == "statement_local_assignment")
            £ assert(parser.value.parent.parent.Type == "statement_local_function")
        end
    end

    £ assert(parser:GetParentNodeOffset(1).Type == "statement_root")
    £ assert(parser:GetParentNodeOffset(1).Type == "statement_root")
]]

do
	parse[==[
        --[[#£ _G.LOL=true]]
        £assert(_G.LOL)
        --[=[#£ _G.LOL=nil]=]
    ]==]
	assert(_G.LOL == nil)
end

parse[[
local function foo(a: ref number, b: ref function=(ref number)>(ref string, ref number)): ref string
	return tostring(a)
end

function META:ParseMultipleValues(
	reader: ref function=(Parser, ...: ref ...any)>(ref (nil | Node)),
	a: ref any,
	b: ref any,
	c: ref any
)
end
]]
parse[=[

	--[[#type integer = number]]
	for i, obj in ipairs(arguments) do
		args[i] = obj:GetData()[ys[i]]
	end
	
]=]
local p = parse[=[

local x = <View style={styles.container} foo={1} bar={"aa"}/>

local x = <View>
	"hello world"
</View>

local x = <View>
	"hello world 12314 aowdk oawkd }"
</View>

local x = <View>
	<View>
		[[hello world 
		
		12314 aowdk oawkd]]
	</View>
	
</View>

local x = <View>
	<MaterialIcons style={styles.delete} name="delete" size={18} color='#fff'/>
	
</View>

local x = <Text>
	{props.index}
</Text>

local x = <View style={styles.container}>
	<View style={styles.indexContainer}>
		<Text style={styles.index}>
			{props.index}		
		</Text>
			
	</View>
	
</View>

local x = <View style={styles.container}>
	<Text1 style={styles.index}>
		{props.index}	
	</Text1>
	"lol" <Text2 style={styles.index}>
		{props.index}	
	</Text2>
</View>

local x = <View style={styles.container}>
	<View style={styles.indexContainer}>
		<Text style={styles.index}>
			{props.index}		
		</Text>
			
	</View>
	<View style={styles.taskContainer}>
		<Text style={styles.task}>
			{props.task}		
		</Text>
		<TouchableOpacity onPress={function()
			props.deleteTask()
		end}>
			<MaterialIcons style={styles.delete} name="delete" size={18} color='#fff'/>
					
		</TouchableOpacity>
			
	</View>
	
</View>
]=]
p:Emit()

test("the range of an index expression includes the indexed value", function()
	local function range_of_value(code)
		local root = parse(code).SyntaxTree
		local value = root.statements[1].right[1]
		local start, stop = value:GetStartStop()
		return code:sub(start, stop)
	end

	equal(range_of_value("local x = foo.bar"), "foo.bar")
	equal(range_of_value("local x = foo.bar.faz"), "foo.bar.faz")
	equal(range_of_value("local x = foo:bar()"), "foo:bar()")
	equal(range_of_value("local x = foo[1]"), "foo[1]")
	equal(range_of_value("local x = foo.bar(1)"), "foo.bar(1)")
	equal(range_of_value("local x = foo?.bar"), "foo?.bar")
	equal(range_of_value("local x = foo?.[1]"), "foo?.[1]")
end)

test("the file that was parsed can be told about when what is parsed is not a file", function()
	local parsed = {}
	local compiler = assert(
		nl.Compiler(
			"local x = 1",
			"test",
			{
				parser = {
					emit_environment = true,
					skip_import = false,
					on_parsed_file = function(path, result)
						table.insert(parsed, result)
					end,
				},
			}
		)
	)
	assert(compiler:Lex())
	assert(compiler:Parse())
	assert(#parsed > 0)
end)

test("a short function can have a block as its body", function()
	local function parse_statements(code)
		local compiler = assert(nl.Compiler(code, "test", {parser = {emit_environment = false}}))
		assert(compiler:Lex())
		return assert(compiler:Parse()).SyntaxTree
	end

	local root = parse_statements("local f = || -> do\n\treturn 1\nend")
	local short = root.statements[1].right[1]
	equal(short.Type, "expression_short_function")
	equal(short.body_type, "block")
	equal(#short.statements, 1)
	equal(short.statements[1].Type, "statement_return")
	local with_parameters = parse_statements("local g = |a| -> do\n\treturn a\nend")
	local short = with_parameters.statements[1].right[1]
	equal(short.body_type, "block")
	equal(#short.statements, 1)
end)

test("the left of a postfix expression has it as its parent", function()
	local root = parse("local x = a.b:c()[1] ~= 1").SyntaxTree
	local compare = root.statements[1].right[1]
	local index = compare.left
	equal(index.Type, "expression_postfix_expression_index")
	local call = index.left
	equal(call.parent, index)
	local method = call.left
	equal(method.parent, call)
	local field = method.left
	equal(field.parent, method)
	equal(field.left.parent, field)
end)

test("a require in an analyzer function is run by the analyzer and not parsed as an import", function()
	local parsed = {}
	local compiler = assert(
		nl.Compiler(
			[[
				local analyzer function require_in_body(x: any)
					local _ = require("nattlua.analyzer.operators.binary")
					return x
				end
				attest.equal(require_in_body(1), 1)
			]],
			"test",
			{
				parser = {
					skip_import = false,
					on_parsed_file = function(path)
						table.insert(parsed, path)
					end,
				},
			}
		)
	)
	assert(compiler:Analyze())
	equal(#parsed, 0)
end)
