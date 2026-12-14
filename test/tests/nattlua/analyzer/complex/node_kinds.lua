local error_handling = require("nattlua.analyzer.base.error_handling")
local nl = require("nattlua")

-- the kinds of nodes of the parser, which the analyzer and emitter tell apart by their Type. What node.lua itself
-- reports is not what these are about
local function check(code)
	local compiler = nl.Compiler(code, "node_kinds")
	compiler:Analyze()
	assert(compiler.analyzer, "the code did not parse")
	assert(type(compiler.AnalyzedResult) ~= "string", compiler.AnalyzedResult)

	for _, diagnostic in ipairs(error_handling.GetDiagnostics(compiler.analyzer)) do
		if diagnostic.code == compiler.Code then error(diagnostic.msg, 2) end
	end
end

test("a field that is one of the kinds of nodes is narrowed by its Type", function()
	check[[
		local type { Node } = import("~/nattlua/parser/node.lua")
		local type { Token, VirtualToken } = import("~/nattlua/lexer/token.lua")

		local function f(call_node: Node | nil)
			if not call_node or call_node.Type ~= "expression_postfix_call" then return end

			if call_node.left.Type == "expression_binary_operator" then
				attest.equal(call_node.left.Type, "expression_binary_operator")
				attest.equal(call_node.left.value, _ as Token | VirtualToken)
			end
		end
	]]
end)

test("a list of nodes is given to a function that takes one", function()
	check[[
		local type { Node } = import("~/nattlua/parser/node.lua")

		local function clear(statements: List<|Node|>) end

		local function f(stmt: Node)
			if stmt.Type == "statement_do" or stmt.Type == "statement_while" then
				clear(stmt.statements)
			end
		end
	]]
end)
