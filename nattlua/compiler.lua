--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Compiler } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
--[[#local type { Code } = import("~/nattlua/code.lua")]]
--[[#local type { TTable } = import("~/nattlua/types/table.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
local io = _G.io
local error = _G.error
local xpcall = _G.xpcall
local tostring = _G.tostring
local ipairs = _G.ipairs
local table = _G.table
local assert = _G.assert
local scopes = require("nattlua.analyzer.base.scopes")
local error_handling = require("nattlua.analyzer.base.error_handling")
local analysis = require("nattlua.analyzer.base.analysis")
local redefinition = require("nattlua.analyzer.redefinition")
local environment = require("nattlua.analyzer.base.environment")
local lua_functions = require("nattlua.analyzer.base.lua_functions")
local call_stack = require("nattlua.analyzer.call_stack")
local formating = require("nattlua.other.formating")
local stack_trace = require("nattlua.other.stack_trace")
local debug = _G.debug
local BuildBaseEnvironment = require("nattlua.base_environment").BuildBaseEnvironment
local setmetatable = _G.setmetatable
local Code = require("nattlua.code").New
local class = require("nattlua.other.class")
local Lexer = require("nattlua.lexer.lexer").New
local Parser = require("nattlua.parser.parser").New
local Analyzer = require("nattlua.analyzer.analyzer").New
local context = require("nattlua.analyzer.context")
local Emitter = require("nattlua.emitter.emitter").New
local loadstring = require("nattlua.other.loadstring")
local stringx = require("nattlua.other.string")
local callstack = require("nattlua.other.callstack")
local META = class.CreateTemplate("compiler")
local NATTLUA_MARKDOWN_OUTPUT = _G.NATTLUA_MARKDOWN_OUTPUT--[[# as boolean | nil]]
--[[#local type CompilerConfig = Partial<|
	{
		file_path = string | nil,
		file_name = string | nil,
		root_directory = string | nil,
		error_only = boolean | nil,
		lexer = Partial<|import("~/nattlua/lexer/config.nlua")|>,
		parser = Partial<|import("~/nattlua/parser/config.nlua")|>,
		analyzer = Partial<|import("~/nattlua/analyzer/config.nlua")|>,
		emitter = Partial<|import("~/nattlua/emitter/config.nlua")|>,
	}
|>]]
--[[#type META.@SelfArgument = {
	Code = Code,
	ParentSourceLine = string | nil,
	ParentSourceName = string | nil,
	is_base_environment = boolean,
	Config = CompilerConfig | false,
	Tokens = false | List<|Token|>,
	SyntaxTree = false | Nodes["statement_root"],
	default_environment = false | {runtime = TTable, typesystem = TTable},
	analyzer = false | Analyzer,
	-- what the file returns, or what went wrong when the analysis crashed
	AnalyzedResult = false | TypeObject | string,
	debug = boolean,
	errors = List<|string|>,
	-- what follows the first syntax error is mostly caused by it
	reported_syntax_error = boolean,
	-- what is wrong with the code is told to this, which is replaced to do something else with it than to print it
	OnDiagnostic = function=(
		self,
		Code | nil,
		string,
		"warning" | "error" | "fatal",
		number,
		number,
		Node | nil,
		number | nil,
		...any
	)>(),
}]]
--[[#type Compiler = META.@SelfArgument]]
--[[#type META.Compiler = Compiler]]

function META:GetCode()
	return self.Code
end

function META:__tostring()
	local str = ""

	if self.ParentSourceName and self.ParentSourceLine then
		str = str .. "[" .. self.ParentSourceName .. ":" .. self.ParentSourceLine .. "] "
	end

	local lua_code = self.Code:GetString()
	local line = lua_code:match("(.-)\n")

	if line then str = str .. line .. "..." else str = str .. lua_code end

	return str
end

function META:OnDiagnostic(
	code--[[#: Code | nil]],
	msg--[[#: string]],
	severity--[[#: "warning" | "error" | "fatal"]],
	start--[[#: number]],
	stop--[[#: number]],
	node--[[#: Node | nil]],
	level--[[#: number | nil]],
	...--[[#: ...any]]
)
	local t = #self.errors + 1
	msg = stringx.replace(msg, " because ", "\nbecause ")
	msg = formating.FormatMessage(msg, ...)
	local messages = {}

	if self.analyzer then
		local stack = call_stack.GetCallStack(self.analyzer)

		for i = #stack, 1, -1 do
			local v = stack[i]

			if i > 1 then
				local node = v.call_node or v.obj:GetFunctionBodyNode()

				if node then
					local info = node:GetCode():SubPosToLineChar(node:GetStartStop())
					local path = node:GetCode():GetName()

					if path:sub(1, 1) == "@" then path = path:sub(2) end

					table.insert(messages, path .. ":" .. info.line_start .. ":" .. info.character_start)
				else
					for k, v in pairs(v.obj) do

					-- print(k, v)
					end
				end
			end
		end

		-- a function that nothing calls is analyzed with what its parameters are declared as, which is what
		-- an error in it is about
		local uncalled = self.analyzer.uncalled_functions[#self.analyzer.uncalled_functions]

		if uncalled then
			local info = uncalled:GetCode():SubPosToLineChar(uncalled:GetStartStop())
			local path = uncalled:GetCode():GetName()

			if path:sub(1, 1) == "@" then path = path:sub(2) end

			table.insert(
				messages,
				"in a function that is not called (" .. path .. ":" .. info.line_start .. "), so its arguments are what its parameters are declared as"
			)
		end
	end

	local title = severity--[[# as string]]

	if
		level and
		self.Config and
		self.Config.analyzer and
		self.Config.analyzer.show_severity
	then
		title = severity .. "(" .. level .. ")"
	end

	table.insert(messages, msg)
	local str_code = "unknown code"
	local path = "unknown path"

	if code then
		str_code = code:GetString()
		path = code:GetName()
	end

	msg = formating.BuildSourceCodePointMessage2(
			str_code,
			start,
			stop,
			{
				path = path,
				messages = messages,
				surrounding_line_count = 1,
				title = title,
				severity = severity,
				level = level,
			}
		) .. "\n"

	if not (_G.TEST--[[# as boolean | nil]]) then
		if (self.Config and self.Config.error_only) or (_G.NATTLUA_ERROR_ONLY--[[# as boolean | nil]]) then
			if severity ~= "error" and severity ~= "fatal" then return end
		end

		io.write(msg)
		io.flush()
	end

	if
		severity == "fatal" or
		(
			_G.TEST and
			severity == "error" and
			not _G.TEST_DISABLE_ERROR_PRINT
		)
		or
		self.debug
	then
		table.insert(self.errors, msg)
	end
end

-- what was thrown is returned as it is when there is nothing to add to it, so it is not always a string
local traceback = function(self--[[#: META.@SelfArgument]], msg--[[#: any]])--[[#: any]]
	if self.debug or (_G.TEST--[[# as boolean | nil]]) or NATTLUA_MARKDOWN_OUTPUT then
		local ret = {
			xpcall(function()
				msg = msg or "no error"
				local s = tostring(msg) .. "\n" .. callstack.traceback(nil, 2)

				if self.analyzer then s = s .. lua_functions.DebugStateToString(self.analyzer) end

				return s
			end, function(msg--[[#: any]])
				return callstack.traceback(tostring(msg), 2)
			end),
		}

		if not ret[1] then return "error in error handling: " .. tostring(ret[2]) end

		return table.unpack(ret, 2)
	end

	return msg
end

-- the syntax errors after the first are mostly caused by it, so only the first is reported
function META:OnSyntaxError(code--[[#: Code]], msg--[[#: string]], start--[[#: number]], stop--[[#: number]], ...--[[#: ...any]])--[[#: nil]]
	if self.reported_syntax_error then return end

	self.reported_syntax_error = true
	self:OnDiagnostic(code, msg, "fatal", start, stop, nil, nil, ...)
end

function META:Lex()
	local config = self.Config
	local lexer = Lexer(self.Code, config and config.lexer or nil)
	lexer.OnError = function(_, code--[[#: Code]], msg--[[#: string]], start--[[#: number]], stop--[[#: number]], ...--[[#: ...any]])
		self:OnSyntaxError(code, msg, start, stop, ...)
	end
	local ok, tokens = xpcall(function()--[[#: List<|Token|>]]
		return lexer:GetTokens()
	end, function(msg--[[#: any]])
		return traceback(self, msg)
	end)

	if not ok then return nil, tokens end

	self.Tokens = tokens
	return self
end

function META:Parse()
	if not self.Tokens then
		local ok, err = self:Lex()

		if not ok then return ok, err end
	end

	local config = self.Config
	local parser = Parser(assert(self.Tokens), self.Code, config and config.parser or nil)
	parser.OnError = function(_, code--[[#: Code]], msg--[[#: string]], start--[[#: number]], stop--[[#: number]], ...--[[#: ...any]])
		self:OnSyntaxError(code, msg, start, stop, ...)
	end
	parser.OnPreCreateNode = function(_, node--[[#: Node]])
		self:OnPreCreateNode(node)
	end
	local ok, res = xpcall(function()
		return parser:ParseRootNode()
	end, function(msg--[[#: any]])
		return traceback(self, msg)
	end)

	if not ok then return nil, res end

	if self.errors[1] then return nil, table.concat(self.errors, "\n") end

	self.SyntaxTree = res
	return self
end

function META:SetEnvironments(runtime--[[#: TTable]], typesystem--[[#: TTable]])
	self.default_environment = {runtime = runtime, typesystem = typesystem}
end

function META:Analyze(analyzer--[[#: Analyzer | nil]], ...--[[#: ...any]])
	if not self.SyntaxTree then
		local ok, err = self:Parse()

		if not ok then
			assert(err)
			return ok, err
		end
	end

	local syntax_tree = assert(self.SyntaxTree)
	analyzer = analyzer or Analyzer(self.Config and self.Config.analyzer or nil)
	analyzer.compiler = self
	self.analyzer = analyzer
	analyzer.OnDiagnostic = function(_, code--[[#: Code | nil]], msg--[[#: string]], severity--[[#: "warning" | "error" | "fatal"]], start--[[#: number]], stop--[[#: number]], node--[[#: Node | nil]], level--[[#: number | nil]])
		self:OnDiagnostic(code, msg, severity, start, stop, node, level)
	end

	if self.default_environment then
		environment.SetDefaultEnvironment(analyzer, self.default_environment["runtime"], "runtime")
		environment.SetDefaultEnvironment(analyzer, self.default_environment["typesystem"], "typesystem")
	else
		local runtime_env, typesystem_env = BuildBaseEnvironment(syntax_tree, analyzer)
		environment.SetDefaultEnvironment(analyzer, runtime_env, "runtime")
		environment.SetDefaultEnvironment(analyzer, typesystem_env, "typesystem")
	end

	local args = {...}
	local depth = context:GetAnalyzerDepth()
	local ok, res = xpcall(function()
		local res = analysis.AnalyzeRootStatement(analyzer, syntax_tree, table.unpack(args))

		if analyzer.redefined then
			redefinition.Apply(analyzer, analyzer.redefined, redefinition.Remember(analyzer, syntax_tree))
		end

		analysis.AnalyzeUnreachableCode(analyzer)

		if self.Config and self.Config.analyzer and self.Config.analyzer.remove_unused then
			error_handling.ReportUnusedUpvalues(analyzer, scopes.GetScope(analyzer))
		end

		return res
	end, function(msg--[[#: any]])
		return traceback(self, msg) .. "\n" .. callstack.traceback(nil, 2)
	end)
	self.AnalyzedResult = res

	if not ok then
		context:PopToAnalyzerDepth(depth)
		return nil, res
	end

	if self.errors[1] then return nil, table.concat(self.errors, "\n") end

	return self
end

function META:Emit(cfg--[[#: CompilerConfig.emitter | nil]])
	if not self.SyntaxTree then
		local ok, err = self:Parse()

		if not ok then return ok, err end
	end

	local emitter = Emitter(cfg or self.Config and self.Config.emitter or {}, self.analyzer)
	return emitter:BuildCode(assert(self.SyntaxTree))
end

function META:OnPreCreateNode(node--[[#: Node]]) end

-- one config is often given for many files, so the file of each is set on a copy of it
local function copy_config(config--[[#: CompilerConfig]])--[[#: CompilerConfig]]
	local copy = {}--[[# as {[string] = any}]]

	for k, v in pairs(config) do
		copy[k] = v
	end

	for _, name in ipairs({"lexer", "emitter", "parser", "analyzer"}--[[# as List<|"lexer" | "emitter" | "parser" | "analyzer"|>]]) do
		local section = {}--[[# as {[string] = any}]]

		for k, v in pairs(config[name] or {}) do
			section[k] = v
		end

		-- the config of the parts of the compiler have the files of the compiler config
		section.file_path = section.file_path or config.file_path
		section.file_name = section.file_name or config.file_name
		section.root_directory = section.root_directory or config.root_directory
		copy[name] = section
	end

	return copy--[[# as CompilerConfig]]
end

function META.New(
	lua_code--[[#: string]],
	name--[[#: string | nil]],
	config--[[#: CompilerConfig | nil]],
	level--[[#: number | nil]]
)
	local path, line, parent_name = callstack.get_path_line(level or 2)
	path = path or "unknown name"
	line = line or "unknown line"
	name = name or path .. ":" .. line

	config = config and copy_config(config)

	return META.NewObject(
		{
			Code = Code(lua_code or "", name),
			ParentSourceLine = line,
			ParentSourceName = parent_name,
			Config = config or false,
			Tokens = false,
			SyntaxTree = false,
			default_environment = false,
			analyzer = false--[[# as false | Analyzer]],
			AnalyzedResult = false,
			debug = false,
			is_base_environment = false--[[# as boolean]],
			errors = {},
			reported_syntax_error = false--[[# as boolean]],
			OnDiagnostic = META.OnDiagnostic,
		},
		true
	)
end

function META.FromFile(path--[[#: string]], config--[[#: CompilerConfig | nil]])
	config = copy_config(config or {})
	config.file_path = config.file_path or path
	local file_name = config.file_name or "@" .. path
	config.file_name = file_name
	local f, err = io.open(path, "rb")

	if not f then return nil, err end

	local code = f:read("*a")
	f:close()

	if not code then return nil, path .. " empty file" end

	return META.New(code, file_name, config)
end

function META.Load(code--[[#: string]], name--[[#: string]], config--[[#: CompilerConfig | nil]])
	config = copy_config(config or {})
	local file_name = config.file_name or name
	config.file_name = file_name
	local obj = META.New(code, file_name, config)
	local code, err = obj:Emit()

	if not code then return nil, err end

	return loadstring(code, config.file_name)
end

function META.LoadFile(path--[[#: string]], config--[[#: CompilerConfig | nil]])
	local obj, err = META.FromFile(path, config)

	if not obj then return nil, err end

	local code, err = obj:Emit()

	if not code then return nil, err end

	return loadstring(code--[[# as string]], obj.Config and obj.Config.file_name or nil)
end

return META
