--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

--[[#local type { Node, Nodes, BlockFunctionNode } = import("~/nattlua/parser/node.lua")]]

-- the lua code of analyzer functions and of §-statements, which is compiled the first time it is analyzed
local assert = _G.assert
local error_handling = require("nattlua.analyzer.base.error_handling")
local Emitter = require("nattlua.emitter.emitter").New
local setmetatable = _G.setmetatable
local loadstring = _G.loadstring
local analyzer_code = {}
local needed = {
	{key = "bit", path = "nattlua.other.bit"},
	{key = "nl", path = "nattlua.init"},
	{key = "types", path = "nattlua.types.types"},
	{key = "shared", path = "nattlua.types.shared"},
	{key = "context", path = "nattlua.analyzer.context"},
	{
		key = "error_messages",
		path = "nattlua.error_messages",
	},
}
local locals = ""

for _, mod in ipairs(needed) do
	if _G.BUNDLE then
		locals = locals .. "local " .. mod.key .. "=IMPORTS[\"" .. mod.path .. "\"](\"" .. mod.path .. "\");"
	else
		locals = locals .. "local " .. mod.key .. "=require(\"" .. mod.path .. "\");"
	end
end

local globals = {
	"loadstring",
	"dofile",
	"gcinfo",
	"collectgarbage",
	"newproxy",
	"print",
	"_VERSION",
	"coroutine",
	"debug",
	"package",
	"os",
	"bit",
	"_G",
	"module",
	"require",
	"assert",
	"string",
	"arg",
	"jit",
	"math",
	"table",
	"io",
	"type",
	"next",
	"pairs",
	"ipairs",
	"getmetatable",
	"setmetatable",
	"getfenv",
	"setfenv",
	"rawget",
	"rawset",
	"rawequal",
	"unpack",
	"select",
	"tonumber",
	"tostring",
	"error",
	"pcall",
	"xpcall",
	"loadfile",
	"load",
}

for _, key in ipairs(globals) do
	locals = locals .. "local " .. tostring(key) .. "=_G." .. key .. ";"
end

-- the modules of the analyzer that the code of an analyzer function can call, as locals when it mentions them
local analyzer_modules = {
	{key = "analysis", path = "nattlua.analyzer.base.analysis"},
	{key = "analyzer_state", path = "nattlua.analyzer.base.analyzer_state"},
	{key = "call_operator", path = "nattlua.analyzer.operators.call"},
	{key = "call_stack", path = "nattlua.analyzer.call_stack"},
	{key = "control_flow", path = "nattlua.analyzer.control_flow"},
	{key = "current_environment", path = "nattlua.analyzer.base.current_environment"},
	{key = "environment", path = "nattlua.analyzer.base.environment"},
	{key = "error_handling", path = "nattlua.analyzer.base.error_handling"},
	{key = "index_operator", path = "nattlua.analyzer.operators.index"},
	{key = "lua_functions", path = "nattlua.analyzer.base.lua_functions"},
	{key = "mutator_helpers", path = "nattlua.analyzer.mutator_helpers"},
	{key = "newindex_operator", path = "nattlua.analyzer.operators.newindex"},
	{key = "scopes", path = "nattlua.analyzer.base.scopes"},
	{key = "type_values", path = "nattlua.analyzer.type_values"},
	{key = "variables", path = "nattlua.analyzer.base.variables"},
}
local runtime_injection = {
	[[local analyzer = assert(context:GetCurrentAnalyzer(), "no analyzer in context")]],
	[[local env = lua_functions.GetScopeHelper(analyzer, assert(analyzer.function_scope, "no function scope in context"))]],
}
runtime_injection = table.concat(runtime_injection, ";") .. ";"

-- the code of a debug statement that did not compile is replaced by this, which throws when it is called
local function invalid_function()
	(error--[[# as any]])("invalid function")
end

local function compile(self--[[#: Analyzer]], code--[[#: string]], node--[[#: Node]])--[[#: Function | nil]]
	local start, stop = code:find("__REPLACE_ME__", nil, true)

	if start and stop then
		local before_function = code:sub(1, start - 1)
		local after_function = code:sub(stop + 1, #code)
		code = before_function .. runtime_injection .. after_function
	else
		code = runtime_injection .. code
	end

	code = locals .. code

	for _, mod in ipairs(analyzer_modules) do
		if mod.key == "lua_functions" or code:find("%f[%w_]" .. mod.key .. "%f[^%w_]") then
			if _G.BUNDLE then
				code = "local " .. mod.key .. "=IMPORTS[\"" .. mod.path .. "\"](\"" .. mod.path .. "\");" .. code
			else
				code = "local " .. mod.key .. "=require(\"" .. mod.path .. "\");" .. code
			end
		end
	end
	-- append newlines so that potential runtime line errors are correct
	local line = node:GetCode():SubPosToLineChar(node.code_start, node.code_stop).line_start
	code = ("\n"):rep(line - 1) .. code

	local name = node:GetCode():GetName()

	if name:sub(1, 1) ~= "@" and name:sub(1, 1) ~= "=" then name = "@" .. name end

	local func, err = loadstring(code, name .. ":" .. line)

	if not func then
		error_handling.Error(self, "error compiling debug code: " .. tostring(err), node)
		return nil
	end

	return func
end

do
	-- nodes are shared by analyzers (the ones of the base environment), so what they compile to is too
	local compiled = setmetatable({}--[[# as Map<|Node, Function | false|>]], {__mode = "k"})

	-- what an analyzer function or a §-statement compiles to. A §-statement that does not compile is false, it is
	-- reported and not run, an analyzer function that does not compile throws when it is called
	function analyzer_code.GetFunction(self--[[#: Analyzer]], node--[[#: BlockFunctionNode | Nodes["statement_analyzer_debug_code"] ]])--[[#: Function | false]]
		local func = compiled[node]

		if func ~= nil then return func end

		if node.Type == "statement_analyzer_debug_code" then
			func = compile(self, node.lua_code.value:GetValueString():sub(3), node) or false
		else
			local em = Emitter({type_annotations = false})
			em:EmitFunctionBody(node, true)
			em:EmitToken(assert(node:GetToken("end")))
			local make = compile(self, "return function " .. em:Concat(), node)
			func = make and make() or invalid_function
		end

		compiled[node] = func
		return func
	end
end

return analyzer_code
