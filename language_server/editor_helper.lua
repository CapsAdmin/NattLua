--DONT_ANALYZE
--[[HOTRELOAD
	run_test("test/tests/editor_helper.lua")
	--os.execute("luajit nattlua.lua build fast && luajit nattlua.lua install")
]]
local pairs = _G.pairs
local ipairs = _G.ipairs
local type = _G.type
local table = _G.table
local setmetatable = _G.setmetatable
local pcall = _G.pcall
local debug = _G.debug
local assert = _G.assert
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local Compiler = require("nattlua.compiler").New
local Project = require("language_server.project").New
local analyzer_context = require("nattlua.analyzer.context")
local formating = require("nattlua.other.formating")
local error_messages = require("nattlua.error_messages")
local Union = require("nattlua.types.union").Union
local Table = require("nattlua.types.table").Table
local runtime_syntax = require("nattlua.syntax.runtime")
local table_print = require("nattlua.other.table_print").print
local typesystem_syntax = require("nattlua.syntax.typesystem")
local callstack = require("nattlua.other.callstack")
local bit = require("nattlua.other.bit")
local class = require("nattlua.other.class")
local fs = require("nattlua.other.fs")
local Code = require("nattlua.code").New
local Lexer = require("nattlua.lexer.lexer").New
local Emitter = require("nattlua.emitter.emitter").New
local node_results = require("nattlua.analyzer.base.node_results")
local parameter_inference = require("nattlua.analyzer.parameter_inference")
local BuildBaseEnvironment = require("nattlua.base_environment").BuildBaseEnvironment
local LString = require("nattlua.types.string").LString
local Number = require("nattlua.types.number").Number
local metatypes = require("nattlua.definitions.lua.ffi.metatypes")
local runtime_env, typesystem_env, base_node_to_type = BuildBaseEnvironment()

-- A module that is required is analyzed once and kept in package.loaded of the base environment, which every
-- document shares, so what a document requires is not analyzed again by the next one. That is not so when a
-- file it comes from changes: the files that were analyzed as modules are kept here to be taken away then
local cached_module_names = {}--[[# as Map<|string, boolean|>]]
local cached_module_paths = {}--[[# as Map<|string, boolean|>]]

-- taking away the modules that were analyzed is also taking away the ones that required them, which is why
-- it is all of them and not the ones that are known to come from the file
local function forget_modules_of(path--[[#: string]])
	local from_path = false--[[# as boolean]]

	for module_path in pairs(cached_module_paths) do
		-- the path a module was required with is relative to where it was found
		if path == module_path or path:sub(-#module_path - 1) == "/" .. module_path then
			from_path = true

			break
		end
	end

	if not from_path then return end

	local package_table = runtime_env:Get(LString("package"))
	local loaded = assert(package_table and package_table:Get(LString("loaded")))
	assert(loaded.Type == "table")

	for name in pairs(cached_module_names) do
		loaded:Delete(LString(name))
	end

	cached_module_names = {}
	cached_module_paths = {}
end
local path_util = require("nattlua.other.path")
local positions = require("language_server.positions")
local token_info = require("language_server.token_info")
local Token = require("nattlua.lexer.token")
--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]
--[[#local type { Code } = import("~/nattlua/code.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TTable, TString } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--[[#local type { LexicalScope } = import("~/nattlua/analyzer/base/lexical_scope.lua")]]
--[[#local type { Inference } = import("~/nattlua/analyzer/parameter_inference.lua")]]
--[[#local type { Compiler } = import("~/nattlua/compiler.lua")]]
--[[#local type Project = import("~/language_server/project.lua").@SelfArgument]]
--[[#local type EmitterConfig = import("~/nattlua/emitter/config.nlua")]]
--[[#local type { Node, Nodes, RootNode, CallNode } = import("~/nattlua/parser/node.lua")]]
local META = class.CreateTemplate("editor_helper")
local SLOW_RECOMPILE_SECONDS = 0.5
local MANY_RELEASED_FILES = 20
-- when more files than this are changed on the disk, like by a checkout, the project is analyzed again and not each of them
local MANY_CHANGED_FILES = 20
local jit = _G.jit--[[# as jit | nil]]
-- a configuration is what the project config gives, so which fields it has is not known here
--[[#type AnyTable = {[string] = any}]]
--[[#type Diagnostic = {severity = string, code = Code | nil, start = number, stop = number, message = string, trace = string | nil, unreachable = boolean | nil}]]
-- what Code:SubPosToLineChar gives
--[[#type LineRange = {line_start = number, line_stop = number, character_start = number, character_stop = number}]]
--[[#type META.Diagnostic = Diagnostic]]
--[[#type META.LineRange = LineRange]]
--[[#type Diagnostics = Map<|string, List<|Diagnostic|>|>]]
--[[#type Position = {line = number, character = number}]]
--[[#type LspRange = {start = Position, ["end"] = Position}]]
--[[#type Symbol = {name = string, kind = string, range = LspRange, selectionRange = LspRange, children = List<|self|>, searchable = boolean | nil}]]
-- what a file gives, see flatten_symbols
--[[#type FileSymbol = {name = string, kind = string, container = string | nil, range = LspRange}]]
--[[#type KeyValue = {val = string, obj = TypeObject | TUpvalue | "keyword"}]]
-- a node of the syntax tree, or one that is made to point at a file that is not code, which has the same methods
--[[#type SourceNode = {GetCode = function=(self)>(Code), GetStartStop = function=(self)>(number, number), GetSourcePath = function=(self)>(string)}]]
-- edits is what was changed in the text of the file since it was compiled to this
--[[#type FileData = {code = Code, tokens = List<|Token|>, compiler = Compiler, analyzed_by = Compiler | false, parsed = boolean, analyzed = boolean, analysis_skipped = boolean | nil, edits = List<|positions.Edit|>}]]
-- what a file of the project was the last time it was analyzed, what was said of it, and whether what it imports is not what it was
-- since
--[[#type ProjectFile = {data = FileData, diagnostics = List<|Diagnostic|>, outdated = boolean}]]
-- what the compiler keeps outside of its objects while it works, see TakeCompilerState
--[[#type META.CompilerState = {
	analyzers = List<|Analyzer|>,
	quiet = boolean,
	type_string_limit = false | number,
	type_string_budget = number,
	type_string_calls = boolean,
	dont_hoist_import = number | nil,
}]]
--[[#local type TypeKey = TypeObject | TUpvalue | {name = string}]]
--[[#type META.@SelfArgument = {
	TempFiles = Map<|string, string|>,
	LoadedFiles = Map<|string, FileData|>,
	-- the documents that are not what they were compiled as, by which of all of the changes made them so
	DirtyFiles = Map<|string, number|>,
	ChangeCount = number,
	-- how long the last compile of a file took, and the files whose last compile was abandoned
	CompileSeconds = Map<|string, number|>,
	Abandoned = Map<|string, boolean|>,
	DirtySince = Map<|string, number|>,
	OpenFiles = Map<|string, boolean|>,
	-- the version that the editor gave the text of an open document, which diagnostics are published for
	FileVersions = Map<|string, number|>,
	VisibleFiles = Map<|string, boolean|>,
	PublishedDiagnostics = Map<|string, boolean|>,
	PublishedSyntaxErrors = Map<|string, boolean|>,
	-- the files that a file imported when it was last read, by the path of the file
	ImportsOf = Map<|string, Map<|string, boolean|>|>,
	UseVisibleFilesForOpen = boolean,
	-- whether what was let go of is so much that it is not left to the collector
	HasGarbage = boolean,
	InteractiveRefreshDelay = number,
	-- the language server sets what it wants done while a long task is running, and the time it uses
	OnYield = false | function=(self)>(nil),
	-- the file that is compiled and when it was started, which what is slow is told of while it goes on
	Compiling = false | {path = string | nil, started = number, change = number | nil},
	Now = nil | function=(self)>(number),
	debug = boolean,
	-- a project that says what it is analyzed from (lsp.project in its config) is analyzed once, and then only what is edited
	Project = false | Project,
	ProjectState = "none" | "wanted" | "running" | "ready" | "failed",
	ProjectFiles = Map<|string, ProjectFile|>,
	-- the files of the project that nobody sees and that are not what they were analyzed as: 0 for one that was changed, and
	-- otherwise how many imports it is away from the one that was, or math.huge when it is only to be made sure of
	ProjectQueue = Map<|string, number|>,
	-- the language server says that the project is analyzed, which takes a minute
	OnProjectState = function=(self, string, number)>(nil),
	-- what the language server does with what the helper finds, it sets them
	OnDiagnostics = function=(self, string, List<|Diagnostic|>, number | nil)>(nil),
	OnClearDiagnostics = function=(self, string, number | nil)>(nil),
	-- what the language server does when a compile has gone on for a while, when it is over, and when all of the files
	-- of the workspace were looked at for symbols
	OnCompileProgress = function=(self, string | nil, number)>(nil),
	OnCompileEnd = function=(self, string | nil, number, string | nil)>(nil),
	OnSymbolIndex = function=(self, number, number)>(nil),
	-- which node made a type or a variable, or a global by its key (analyzer_state.GetGlobalKey), it is made of the nodes of the base environment and what is analyzed
	node_to_type = Map<|TypeKey, Node | Token|>,
	-- the text of the strings that were analyzed as C or Lua code, which are highlighted as that
	embedded_code = Map<|string, "c" | "lua"|>,
	workspace_config = nil | AnyTable,
	-- what the files of the workspace give, by the path of the file, as it was when the text or the file was as it is
	SymbolIndex = Map<|string, {stamp = string, symbols = List<|FileSymbol|>}|>,
	-- the files that are to be looked at for symbols when nothing else is asked, and where in them it is
	SymbolQueue = false | List<|string|>,
	SymbolQueueIndex = number,
	SymbolQueueListed = boolean,
	-- when the files were first looked at, and how many were read, which is what is told when they have all been
	SymbolQueueStarted = number,
	SymbolFilesParsed = number,
	-- whether the files are looked at when nothing else is asked, which they are from when they are started
	SymbolIndexEnabled = boolean,
}]]
META:GetSet("WorkingDirectory", "./")
local format_emitter_defaults = {
	pretty_print = true,
	string_quote = "\"",
	no_semicolon = true,
	comment_type_annotations = true,
	type_annotations = "explicit",
	force_parenthesis = true,
	omit_parentheses_for_single_table_call = true,
	trailing_newline = true,
}

local function apply_format_emitter_defaults(emitter_config--[[#: AnyTable]])
	for k, v in pairs(format_emitter_defaults) do
		if emitter_config[k] == nil then emitter_config[k] = v end
	end
end

-- where the server runs, which is not the workspace of the editor: the code that comes with the server, like
-- the definitions of what is built in, is where it runs
local function server_directory()--[[#: string]]
	return fs.get_current_directory()
end

function META:GetServerDirectory()--[[#: string]]
	return server_directory()
end

function META:SetWorkingDirectory(dir--[[#: string]])
	self.WorkingDirectory = dir
end

META:GetSet("ConfigFunction", function()
	return
end--[[# as function=(string | nil)>(AnyTable | nil)]])

function META:GetProjectConfig(what--[[#: string]], path--[[#: string | nil]])--[[#: AnyTable | nil]]
	local get_config = self.ConfigFunction
	local config = get_config(path)

	if config then
		local entry = config[what]

		if not entry and config.commands then entry = config.commands[what] end

		local sub_config

		if type(entry) == "function" then
			sub_config = entry()
		elseif type(entry) == "table" then
			if type(entry.cb) == "function" then
				sub_config = entry.cb()
			else
				sub_config = entry
			end
		end

		if sub_config then
			if sub_config.ignorefiles == nil and config.ignorefiles ~= nil then
				sub_config.ignorefiles = config.ignorefiles
			end

			sub_config.root_directory = config.config_dir
			return sub_config
		end
	end
end

local function copy_base_node_to_type()
	local node_to_type = {}

	for k, v in pairs(base_node_to_type) do
		node_to_type[k] = v
	end

	return node_to_type
end

-- The analyzer writes to what it is given of the base environment (where a value was last assigned, the
-- scope a definition was last called from), and that keeps the documents that it was written by alive. A new
-- environment is the way to let go of all of it
function META:ResetBaseEnvironment()--[[#: nil]]
	-- only loaded when a document used ffi, and not required here as the definitions are not typed
	local cparser = package.loaded["nattlua.definitions.lua.ffi.main"]--[[# as nil | {forget_declarations = function=()>(nil)}]]

	if cparser then cparser.forget_declarations() end

	runtime_env, typesystem_env, base_node_to_type = BuildBaseEnvironment()
	cached_module_names = {}
	cached_module_paths = {}
	self.node_to_type = copy_base_node_to_type()
	self.embedded_code = {}
end

function META.New()
	return META.NewObject(
		{
			TempFiles = {}--[[# as Map<|string, string|>]],
			LoadedFiles = {}--[[# as Map<|string, FileData|>]],
			DirtyFiles = {}--[[# as Map<|string, number|>]],
			ChangeCount = 0--[[# as number]],
			CompileSeconds = {}--[[# as Map<|string, number|>]],
			Abandoned = {}--[[# as Map<|string, boolean|>]],
			DirtySince = {}--[[# as Map<|string, number|>]],
			OpenFiles = {}--[[# as Map<|string, boolean|>]],
			FileVersions = {}--[[# as Map<|string, number|>]],
			SymbolIndex = {}--[[# as Map<|string, {stamp = string, symbols = List<|FileSymbol|>}|>]],
			SymbolQueue = false--[[# as false | List<|string|>]],
			SymbolQueueIndex = 1--[[# as number]],
			SymbolQueueListed = false--[[# as boolean]],
			SymbolQueueStarted = 0--[[# as number]],
			SymbolFilesParsed = 0--[[# as number]],
			SymbolIndexEnabled = false--[[# as boolean]],
			VisibleFiles = {}--[[# as Map<|string, boolean|>]],
			PublishedDiagnostics = {}--[[# as Map<|string, boolean|>]],
			PublishedSyntaxErrors = {}--[[# as Map<|string, boolean|>]],
			ImportsOf = {}--[[# as Map<|string, Map<|string, boolean|>|>]],
			UseVisibleFilesForOpen = false--[[# as boolean]],
			HasGarbage = false--[[# as boolean]],
			InteractiveRefreshDelay = 0.25--[[# as number]],
			OnYield = false--[[# as false | function=(META.@SelfArgument)>(nil)]],
			Compiling = false--[[# as false | {path = string | nil, started = number, change = number | nil}]],
			debug = false--[[# as boolean]],
			Project = false--[[# as false | Project]],
			ProjectState = "none"--[[# as "none" | "wanted" | "running" | "ready" | "failed"]],
			ProjectFiles = {}--[[# as Map<|string, ProjectFile|>]],
			ProjectQueue = {}--[[# as Map<|string, number|>]],
			node_to_type = copy_base_node_to_type(),
			embedded_code = {}--[[# as Map<|string, "c" | "lua"|>]],
		},
		true
	)
end

-- where a variable is declared. A parameter is a variable of the signature of the function, and of every
-- time the function is analyzed for a call, which are different variables of the same parameter
local function declaration_of(upvalue--[[#: TUpvalue | nil]])--[[#: Node | Token | nil]]
	if not upvalue then return nil end

	local parameter = upvalue:GetParameterNode()

	if parameter then return parameter end

	local identifier = upvalue:GetIdentifier()

	-- a node, or the token of the name of a local function
	return identifier or nil
end

function META:NodeToType(obj--[[#: TypeKey]])--[[#: Node | nil]]
	local node = self.node_to_type[obj]

	-- a name that is a token is not one
	if node and not node.is_token then return node end

	return nil
end

function META:GetCompilerConfig(path--[[#: string | nil]])--[[#: AnyTable]]
	local project_config = self.ConfigFunction(path) or {}
	local cfg = self:GetProjectConfig("get-compiler-config", path) or {}
	cfg.lexer = cfg.lexer or {}
	cfg.emitter = cfg.emitter or {}
	cfg.analyzer = cfg.analyzer or {}
	cfg.lsp = cfg.lsp or {}
	cfg.parser = cfg.parser or {}
	cfg.root_directory = cfg.root_directory or project_config.config_dir or self:GetWorkingDirectory()

	if
		cfg.root_directory and
		cfg.root_directory ~= "" and
		cfg.root_directory:sub(-1) ~= "/"
	then
		cfg.root_directory = cfg.root_directory .. "/"
	end

	cfg.parser.root_directory = cfg.parser.root_directory or cfg.root_directory
	cfg.analyzer.root_directory = cfg.analyzer.root_directory or cfg.root_directory

	if self.workspace_config then
		if self.workspace_config.removeUnusedOnSave then
			cfg.emitter.remove_unused = true
			cfg.analyzer.remove_unused = true
		end
	end

	if cfg.emitter.type_annotations == nil then
		cfg.emitter.type_annotations = true
	end

	if cfg.analyzer.should_crawl_untyped_functions == nil then
		cfg.analyzer.should_crawl_untyped_functions = true
	end

	-- every file is its own entry point, so what it imports is analyzed again after each of its edits. Stopping
	-- gives what was found so far, where waiting for a big import graph is a person waiting for the editor
	if cfg.analyzer.max_time_seconds == nil then cfg.analyzer.max_time_seconds = 10 end

	-- A project that is not typed can require most of itself from any file, which is gigabytes of syntax trees
	-- and types. What is over these is not looked at, and the editor gets an answer
	cfg.lsp.max_import_bytes = cfg.lsp.max_import_bytes or 4 * 1024 * 1024
	cfg.lsp.max_imported_file_bytes = cfg.lsp.max_imported_file_bytes or 1024 * 1024
	cfg.lsp.max_memory_mb = cfg.lsp.max_memory_mb or 3072
	cfg.analyzer.max_memory_mb = cfg.analyzer.max_memory_mb or cfg.lsp.max_memory_mb

	-- the functions of what a file imports are analyzed when the file is analyzed itself, and only when they are
	-- called from the file here. Crawling all of them is most of the time spent on an edit, and it is what
	-- analyzing from an entry point is for
	if cfg.analyzer.crawl_imported_functions == nil and not cfg.lsp.entry_point then
		cfg.analyzer.crawl_imported_functions = false
	end

	local function wrap_check_timeout(stage_cfg--[[#: AnyTable]])
		if stage_cfg.__nattlua_lsp_check_timeout_wrapped then return end

		local previous = stage_cfg.check_timeout
		stage_cfg.check_timeout = function(stage--[[#: any]], ...--[[#: ...any]])
			if previous then previous(stage, ...) end

			-- the text of a type is made with the type marked, which it would stay when this is not gone on with
			if stage and stage.SuppressDiagnostics then return end

			self:Yield()
		end
		stage_cfg.__nattlua_lsp_check_timeout_wrapped = true
	end

	wrap_check_timeout(cfg.lexer)
	wrap_check_timeout(cfg.parser)
	wrap_check_timeout(cfg.analyzer)
	return cfg
end

function META:IsLightLspMode(path--[[#: string | nil]])--[[#: boolean]]
	local cfg = self:GetCompilerConfig(path)
	return cfg.lsp and (cfg.lsp.analyze == false or cfg.lsp.parse_only) or false
end

function META:DebugLog(str--[[#: string]])--[[#: nil]]
	if self.debug then print(coroutine.running(), str) end
end

function META:Yield()--[[#: nil]]
	local compiling = self.Compiling

	if compiling then self:OnCompileProgress(compiling.path, self:GetTime() - compiling.started) end

	if self.OnYield then self:OnYield() end
end

function META:OnCompileProgress(path--[[#: string | nil]], elapsed--[[#: number]]) end

function META:OnCompileEnd(path--[[#: string | nil]], elapsed--[[#: number]], reason--[[#: string | nil]]) end

function META:GetTime()--[[#: number]]
	if self.Now then return self:Now() end

	return os.clock()
end

do
	function META:IsLoaded(path--[[#: string]])--[[#: boolean]]
		path = path_util.Normalize(path)
		return self.LoadedFiles[path] ~= nil
	end

	-- the analyzer that analyzed the file last, what the types it made are shown with (a cdata is named by a type
	-- function of its own, which is called by an analyzer)
	function META:GetAnalyzerOf(path--[[#: string]])--[[#: Analyzer | nil]]
		local file_data = self.LoadedFiles[path_util.Normalize(path)]
		return file_data and file_data.analyzed_by and file_data.analyzed_by.analyzer or nil
	end

	function META:IsDirty(path--[[#: string]])--[[#: boolean]]
		path = path_util.Normalize(path)
		return self.DirtyFiles[path] ~= nil
	end

	function META:MarkDirty(path--[[#: string]])--[[#: nil]]
		path = path_util.Normalize(path)
		self.ChangeCount = self.ChangeCount + 1
		self.DirtyFiles[path] = self.ChangeCount
		self.DirtySince[path] = self:GetTime()
	end

	-- to be looked at as soon as nothing else is done, as nobody is typing in it
	function META:MarkDue(path--[[#: string]])--[[#: nil]]
		self:MarkDirty(path)
		self.DirtySince[path_util.Normalize(path)] = -math.huge
	end

	function META:ClearDirty(path--[[#: string]])--[[#: nil]]
		path = path_util.Normalize(path)
		self.DirtyFiles[path] = nil
		self.DirtySince[path] = nil
	end

	function META:ShouldDeferInteractiveRefresh(path--[[#: string]])--[[#: boolean]]
		path = path_util.Normalize(path)

		if not self:IsDirty(path) then return false end

		local dirty_since = self.DirtySince[path]

		if not dirty_since then return false end

		return self:GetTime() - dirty_since < (self.InteractiveRefreshDelay or 0)
	end

	-- whether a document that was changed is looked at without being asked for, which it is when it is one that
-- the person sees
function META:IsRefreshedWhenIdle(path--[[#: string]])--[[#: boolean]]
	if not self.OpenFiles[path] then return false end

	if self.UseVisibleFilesForOpen and not self.VisibleFiles[path] then return false end

	return true
end

-- the seconds until the first of the documents that were changed is to be looked at, nil if there is no
-- such document. The documents are looked at when the person has stopped typing
function META:GetNextRefreshDelay()--[[#: number | nil]]
	local soonest--[[#: number | nil]]

	for path in pairs(self.DirtyFiles) do
		if self:IsRefreshedWhenIdle(path) and self.DirtySince[path] then
			local left = math.max(self.DirtySince[path] + (self.InteractiveRefreshDelay or 0) - self:GetTime(), 0)

			if not soonest or left < soonest then soonest = left end
		end
	end

	return soonest
end

-- looks at the documents that were changed for as long as they were not asked for, which says what is wrong
-- with them. Returns true if there was one
function META:RefreshDirtyFiles()--[[#: boolean]]
	local due = {}--[[# as List<|string|>]]

	for path in pairs(self.DirtyFiles) do
		local since = self.DirtySince[path]

		if
			since and
			self:IsRefreshedWhenIdle(path) and
			self:GetTime() - since >= (self.InteractiveRefreshDelay or 0)
		then
			table.insert(due, path)
		end
	end

	for _, path in ipairs(due) do
		self:Yield()

		-- a document that is only read is not analyzed
		if self:IsLightLspMode(path) then
			self:EnsureParsed(path)
		elseif self:IsProjectPending(path) and self:IsAnalyzed(path) then
			-- it is analyzed with the project soon, until then only what can not be read is said
			self:Recompile(path, nil, nil, nil, "syntax")
		else
			self:EnsureAnalyzed(path)
		end
	end

	return due[1] ~= nil
end

do
	-- a project is analyzed when its config says what it is analyzed from. What was analyzed of it before is let go of, as there
	-- is not room for two
	function META:RequestProject()--[[#: nil]]
		local cfg = self:GetCompilerConfig(self.WorkingDirectory .. "/nlconfig.lua")

		if not cfg.lsp.project then return end

		if self.Project then
			for path in pairs(self.ProjectFiles) do
				self.LoadedFiles[path] = nil
				self.ImportsOf[path] = nil
			end

			self.Project = false
			self.ProjectFiles = {}
			self:ResetBaseEnvironment()

			for path in pairs(self.OpenFiles) do
				self:MarkDue(path)
			end
		end

		self.ProjectQueue = {}
		self.ProjectState = "wanted"
	end

	-- whether the file is told what is wrong with it when the project it is in is analyzed
	function META:IsProjectPending(path--[[#: string]])--[[#: boolean]]
		return (
				self.ProjectState == "wanted" or
				self.ProjectState == "running"
			)
			and
			self:GetCompilerConfig(path).lsp.project ~= nil
	end

	-- takes a minute for a big project, the language server does it in between of everything else
	function META:AnalyzeProject()--[[#: nil]]
		self.ProjectState = "running"
		local started = self:GetTime()
		self:OnProjectState("running", 0)
		local config_path = self.WorkingDirectory .. "/nlconfig.lua"
		local cfg = self:GetCompilerConfig(config_path)
		local project_config = self.ConfigFunction(config_path) or {}

		-- the limits of a file are not the ones of all of them
		for k, v in pairs((project_config.entry_point_config or {}).analyzer or {}) do
			cfg.analyzer[k] = v
		end

		cfg.analyzer.crawl_imported_functions = nil
		local diagnostics = {}--[[# as Diagnostics]]
		local texts = {}--[[# as Map<|string, string|>]]

		local function read(path--[[#: string]])--[[#: string]]
			texts[path] = texts[path] or
				self.OpenFiles[path] and
				self:GetFileContent(path) or
				assert(fs.read(path))
			return texts[path]
		end

		cfg.parser.pre_read_file = function(_, path--[[#: string]])
			return read(path)
		end
		cfg.analyzer.pre_read_file = cfg.parser.pre_read_file
		local entry_points = {}--[[# as List<|string|>]]

		for i, path in ipairs(cfg.lsp.project--[[# as List<|string|>]]) do
			entry_points[i] = path_util.Join(cfg.root_directory, path)
		end

		local project = Project(cfg)
		local ok, err = project:Analyze(entry_points, read, function(compiler--[[#: Compiler]])
			self:CollectDiagnostics(compiler, diagnostics)
		end)

		if ok then
			self:UseProject(project, diagnostics)
		else
			self.ProjectState = "failed"
			self:DebugLog("the project was not analyzed: " .. tostring(err))
		end

		-- what is wrong with them was not said while it was analyzed
		for path in pairs(self.OpenFiles) do
			self:MarkDue(path)
		end

		self:OnProjectState(self.ProjectState, self:GetTime() - started)
	end

	function META:UseProject(project--[[#: Project]], diagnostics--[[#: Diagnostics]])--[[#: nil]]
		self.Project = project
		self.ProjectState = "ready"
		runtime_env = assert(project.Runtime)
		typesystem_env = assert(project.Typesystem)
		cached_module_names = {}
		cached_module_paths = {}
		-- what is analyzed again makes new types each time, and the ones from before are let go of
		self.node_to_type = setmetatable(
			{},
			{__mode = "k", __index = analyzer_state.GetTypeToNodeMap(project.Analyzer)}
		)--[[# as Map<|TypeKey, Node | Token|>]]

		for text, language in pairs(analyzer_state.GetEmbeddedCodeMap(project.Analyzer)) do
			self.embedded_code[text] = language
		end

		for path in pairs(self.LoadedFiles) do
			if not self.OpenFiles[path] then self.LoadedFiles[path] = nil end
		end

		for path in pairs(project.Defined) do
			self:Yield()
			local parsed = assert(project.Parsed[path])
			local compiler = Compiler(parsed.Code:GetString(), path, project.Config)
			compiler.Code = parsed.Code
			compiler.Tokens = parsed.Tokens
			compiler.SyntaxTree = parsed.SyntaxTree
			compiler.analyzer = project.Analyzer
			local data = {
				code = parsed.Code,
				tokens = parsed.Tokens,
				compiler = compiler,
				analyzed_by = compiler,
				parsed = true,
				analyzed = true,
				edits = {},
			}
			self.ProjectFiles[path] = {data = data, diagnostics = diagnostics[path] or {}, outdated = false}
			self:LoadFile(path, data)
			self.ImportsOf[path] = project.Imports[path] or {}
			self:TellUnopenedFile(path, diagnostics[path] or {})
		end

		for path in pairs(self.PublishedDiagnostics) do
			if not project.Defined[path] then self:TellUnopenedFile(path, {}) end
		end

		if jit then jit.flush() end

		self.HasGarbage = true
	end

	local function get_errors(diagnostics--[[#: List<|Diagnostic|>]])--[[#: List<|Diagnostic|>]]
		local errors = {}--[[# as List<|Diagnostic|>]]

		for _, diagnostic in ipairs(diagnostics) do
			if diagnostic.severity == "error" or diagnostic.severity == "fatal" then
				table.insert(errors, diagnostic)
			end
		end

		return errors
	end

	-- what is wrong with a file that is not open is only told when it is an error, the rest is told when it is opened
	function META:TellUnopenedFile(path--[[#: string]], diagnostics--[[#: List<|Diagnostic|>]])--[[#: nil]]
		if self.OpenFiles[path] then return end

		local errors = get_errors(diagnostics)

		if errors[1] then
			self.PublishedDiagnostics[path] = true
			self:OnDiagnostics(path, errors)
		elseif self.PublishedDiagnostics[path] then
			self.PublishedDiagnostics[path] = nil
			self:OnClearDiagnostics(path)
		end
	end

	-- what the file is when it is not looked at: what the project made of it, if it is a part of one
	function META:RestoreFile(path--[[#: string]])--[[#: nil]]
		local file = self.ProjectFiles[path]
		self.LoadedFiles[path] = nil
		self.ImportsOf[path] = nil

		if file and self.Project then
			self:LoadFile(path, file.data)
			self.ImportsOf[path] = self.Project.Imports[path] or {}
		end
	end

	-- a file that is not open has the text that is on the disk
	function META:QueueProjectFile(path--[[#: string]])--[[#: nil]]
		if self.ProjectState == "none" or self.ProjectState == "failed" then return end

		local file = self.ProjectFiles[path]

		if self.ProjectState == "ready" then
			if not file or file.data.code:GetString() == fs.read(path) then return end

			file.outdated = true
		end

		self.ProjectQueue[path] = 0
		local count = 0

		for _, distance in pairs(self.ProjectQueue) do
			if distance == 0 then count = count + 1 end
		end

		if count > MANY_CHANGED_FILES and self.ProjectState == "ready" then
			self:RequestProject()
		end
	end

	-- a document that the person sees is looked at first
	function META:HasProjectWork()--[[#: boolean]]
		return self.ProjectState == "ready" and
			next(self.ProjectQueue) ~= nil and
			self:GetNextRefreshDelay() == nil
	end

	-- one of the files that nobody sees. The nearest to what was changed is the first, and of these the one that imports the
	-- fewest that are still to be looked at. An error in a file that is not open can be there only because what it imports was not
	-- analyzed again yet, so the file is looked at once more after all of the others before it is told
	function META:RefreshProjectFile()--[[#: nil]]
		local path--[[#: string | nil]]
		local nearest, fewest = math.huge--[[# as number]], math.huge--[[# as number]]

		for candidate, distance in pairs(self.ProjectQueue) do
			if distance <= nearest then
				local waiting = 0

				for imported in pairs(self.ImportsOf[candidate] or {}) do
					if self.ProjectQueue[imported] then waiting = waiting + 1 end
				end

				if distance < nearest or waiting < fewest then
					path, nearest, fewest = candidate, distance, waiting
				end
			end
		end

		if not path then return end

		local file = self.ProjectFiles[path]

		if self.OpenFiles[path] then
			if file and file.outdated then self:Recompile(path) end
		elseif file and fs.read(path) then
			local diagnostics = {}--[[# as Diagnostics]]
			self:Recompile(path, nil, diagnostics)
			local said = diagnostics[path] or {}

			if nearest < math.huge and get_errors(said)[1] then
				assert(self.ProjectFiles[path]).outdated = true
				self.ProjectQueue[path] = math.huge
				return
			end

			self:TellUnopenedFile(path, said)
		end

		self.ProjectQueue[path] = nil
	end

	-- The analysis of the project is put aside when something else is done. What the compiler keeps outside of its objects is then
	-- not what the other one starts with
	function META:TakeCompilerState()--[[#: META.CompilerState]]
		local state = {
			analyzers = analyzer_context:TakeAnalyzers(),
			quiet = error_messages.quiet,
			type_string_limit = error_messages.type_string_limit,
			type_string_budget = error_messages.type_string_budget,
			type_string_calls = error_messages.type_string_calls,
			dont_hoist_import = _G.dont_hoist_import--[[# as number | nil]],
		}
		self:ResetCompilerState()
		return state
	end

	function META:GiveCompilerState(state--[[#: META.CompilerState]])--[[#: nil]]
		analyzer_context:GiveAnalyzers(state.analyzers)
		error_messages.quiet = state.quiet
		error_messages.type_string_limit = state.type_string_limit
		error_messages.type_string_budget = state.type_string_budget
		error_messages.type_string_calls = state.type_string_calls
		_G.dont_hoist_import = state.dont_hoist_import
	end

	function META:ResetCompilerState()--[[#: nil]]
		error_messages.quiet = false
		error_messages.type_string_limit = false
		error_messages.type_string_calls = true
		_G.dont_hoist_import = nil
	end
end

function META:GetFile(path--[[#: string]])--[[#: FileData]]
		path = path_util.Normalize(path)

		-- a document that is open and is not seen is not loaded
		if not self.LoadedFiles[path] and self.OpenFiles[path] then self:EnsureParsed(path) end

		if not self.LoadedFiles[path] then
			self:DebugLog("[ " .. path .. " ] is not loaded")
			self:DebugLog("=== these are loaded ===")

			for k, v in pairs(self.LoadedFiles) do
				self:DebugLog("[ " .. k .. " ] is loaded")
			end

			self:DebugLog("===")
			error(path .. " not loaded", 2)
		end

		return self.LoadedFiles[path]
	end

	function META:IsParsed(path--[[#: string]])--[[#: boolean]]
		path = path_util.Normalize(path)
		local data = self.LoadedFiles[path]
		return data ~= nil and data.parsed == true
	end

	function META:IsAnalyzed(path--[[#: string]])--[[#: boolean]]
		path = path_util.Normalize(path)
		local data = self.LoadedFiles[path]
		return data ~= nil and data.analyzed == true
	end

	-- what is loaded of the file is what compiling it (and not a file that imports it) made of the text it has,
	-- as far as it is compiled when it is shown
	function META:IsCompiledAsItself(path--[[#: string]])--[[#: boolean]]
		path = path_util.Normalize(path)
		local data = self.LoadedFiles[path]

		if not data or self:IsDirty(path) then return false end

		if not (data.analyzed or data.analysis_skipped) then return false end

		return data.compiler ~= nil and data.compiler.Code == data.code
	end

	-- an imported file has the compiler that parsed it, and is analyzed by the compiler of the file that imports it,
	-- whose analyzer has the types of its nodes
	function META:LoadFile(path--[[#: string]], data--[[#: FileData]])--[[#: nil]]
		local text = data.code:GetString()
		local current = self.TempFiles[path]
		-- the text can be changed while it is compiled
		data.edits = current and current ~= text and {positions.Diff(text, current)} or {}
		self.LoadedFiles[path] = data
	end

	-- a place in the text of the editor, in the text that the file was compiled from. The line and the column in bytes
	-- are from 0, and it is not exact when it is in what was written since
	function META:ToCompiledPlace(path--[[#: string]], line--[[#: number]], column--[[#: number]])--[[#: number, number, boolean]]
		local data = self.LoadedFiles[path_util.Normalize(path)]

		if not data or not data.edits[1] then return line, column, true end

		local offset = positions.ToOffset(self:GetCurrentContent(path)--[[# as string]], line, column)
		local before, exact = positions.BeforeEdits(data.edits, offset)
		line, column = positions.FromOffset(data.code:GetString(), before)
		return line, column, exact
	end

	-- the other way around, for a range of what was compiled whose end is after the last byte of it
	function META:ToCurrentRange(
		path--[[#: string]],
		range--[[#: LspRange]]
	)--[[#: LspRange, boolean]]
		local data = self.LoadedFiles[path_util.Normalize(path)]

		if not data or not data.edits[1] then return range, true end

		local compiled, current = data.code:GetString(), self:GetCurrentContent(path)--[[# as string]]
		local start, start_exact = positions.AfterEdits(
			data.edits,
			positions.ToOffset(compiled, range.start.line, range.start.character)
		)
		-- the last byte is what is followed, as what is written right after it is not a part of it
		local stop, stop_exact = positions.AfterEdits(
			data.edits,
			positions.ToOffset(compiled, range["end"].line, range["end"].character) - 1
		)
		local start_line, start_column = positions.FromOffset(current, start)
		local stop_line, stop_column = positions.FromOffset(current, math.max(stop + 1, start))
		return {
			start = {line = start_line, character = start_column},
			["end"] = {line = stop_line, character = stop_column},
		},
		start_exact and
		stop_exact
	end

	function META:MarkAnalyzed(path--[[#: string]])--[[#: nil]]
		path = path_util.Normalize(path)
		local data = self.LoadedFiles[path]

		if data then data.analyzed = true end
	end

	function META:UnloadFile(path--[[#: string]])--[[#: nil]]
		self:RestoreFile(path_util.Normalize(path))
	end
end

do
	function META:SetFileContent(path--[[#: string]], code--[[#: string | nil]])--[[#: nil]]
		path = path_util.Normalize(path)
		self.TempFiles[path] = code
	end

	function META:GetFileContent(path--[[#: string]])--[[#: string]]
		path = path_util.Normalize(path)

		local content = self.TempFiles[path]

		if not content then
			self:DebugLog("[ " .. path .. " ] content is not loaded")
			self:DebugLog("=== these are loaded ===")

			for k, v in pairs(self.TempFiles) do
				self:DebugLog("[ " .. k .. " ] content is loaded")
			end

			self:DebugLog("===")
			error(path .. " is not loaded", 2)
		end

		return content
	end

	function META:GetCurrentContent(path--[[#: string]])--[[#: string | nil]]
		path = path_util.Normalize(path)

		if self.TempFiles[path] ~= nil then return self.TempFiles[path] end

		return fs.read(path)
	end
end

local function normalize_path(path--[[#: string | nil]])--[[#: string | nil]]
	if not path then return nil end

	if path:sub(1, 1) == "@" then path = path:sub(2) end

	return path_util.Normalize(path)
end

-- a required file is found relative to the working directory, and a document that is open is not, which would be
-- two files with two texts
local function absolute_path(self--[[#: META.@SelfArgument]], path--[[#: string]])--[[#: string]]
	path = normalize_path(path) --[[# as string]]

	if path:sub(1, 1) ~= "/" then
		path = normalize_path(self.WorkingDirectory .. "/" .. path) --[[# as string]]
	end

	return path
end

local function has_force_analyze_directive(content--[[#: string | nil]])--[[#: string | nil | false]]
	return content and
		(
			content:match("^%s*%-%-%s*ANALYZE") or
			content:match("^%#%!.-%s*%-%-%s*ANALYZE")
		)
end

function META:SetVisibleFiles(paths--[[#: List<|string|> | nil]])--[[#: List<|string|>]]
	local next_visible = {}
	local newly_visible = {}

	for _, path in ipairs(paths or {}) do
		path = normalize_path(path)

		if path then
			next_visible[path] = true

			if not self.VisibleFiles[path] then table.insert(newly_visible, path) end
		end
	end

	local hidden = {}--[[# as List<|string|>]]

	for path in pairs(self.VisibleFiles) do
		if not next_visible[path] then table.insert(hidden, path) end
	end

	self.VisibleFiles = next_visible
	self.UseVisibleFilesForOpen = true

	for _, path in ipairs(hidden) do
		self:EvictFile(path)
	end

	return newly_visible
end

-- A document that is not seen is not looked at, and what it was compiled to is the document and all of the
-- files that it imports, hundreds of megabytes for each document that was seen in a session. It is compiled
-- again when it is seen, which it is for every document that is seen
function META:EvictFile(path--[[#: string]])--[[#: nil]]
	if not self.OpenFiles[path] then return end

	if not self.LoadedFiles[path] and not self.ImportsOf[path] then return end

	self:RestoreFile(path)

	if self:ReleaseUnusedFiles() >= MANY_RELEASED_FILES then self.HasGarbage = true end
end

function META:IsVisibleFile(path--[[#: string | nil]])--[[#: boolean]]
	path = normalize_path(path)
	return path ~= nil and self.VisibleFiles[path] or false
end

function META:ShouldRecompileOnOpen(path--[[#: string]])--[[#: boolean]]
	if not self.UseVisibleFilesForOpen then return true end

	return self:IsVisibleFile(path)
end

-- these are before what uses them, as what a function sees of the class is what was defined before it
function META:GetEnvironment()
	return runtime_env, typesystem_env
end

-- what a document declares as a global, or as a type, is declared in an environment of its own, as it would be
-- in the one of every document analyzed after it, and be kept when the declaration is taken away. The entries are
-- the ones of the base environment, so what a library table is given is still shared (string.x = 1)
function META:NewEnvironment()
	local runtime = runtime_env:ShallowCopy()
	local typesystem = typesystem_env:ShallowCopy()
	-- the types of strings find their methods in this, and it is not one of the entries
	typesystem.string_metatable = typesystem_env.string_metatable
	return runtime, typesystem
end

do
	-- what the editor sends as the config can be anything that json can have
	local function same(a--[[#: any]], b--[[#: any]])--[[#: boolean]]
		if type(a) ~= "table" or type(b) ~= "table" then return a == b end

		for k, v in pairs(a) do
			if not same(v, b[k]) then return false end
		end

		for k in pairs(b) do
			if a[k] == nil then return false end
		end

		return true
	end

	-- what is set in the editor changes what is said of the files that are open, which are looked at again
	-- when it is not what it was, as the editor says it also when nothing changed
	function META:SetWorkspaceConfig(config--[[#: AnyTable]])--[[#: nil]]
		local changed = not same(self.workspace_config, config)
		self.workspace_config = config

		if changed then
			for open_path in pairs(self.OpenFiles) do
				self:MarkDirty(open_path)
			end
		end
	end
end

function META:SetFileVersion(path--[[#: string]], version--[[#: number | nil]])--[[#: nil]]
	self.FileVersions[normalize_path(path) --[[# as string]]] = version
end

-- version is the one of the text that was analyzed, if the editor told it
function META:OnDiagnostics(name--[[#: string]], data--[[#: List<|Diagnostic|>]], version--[[#: number | nil]]) end

function META:OnProjectState(state--[[#: string]], seconds--[[#: number]]) end

function META:OnClearDiagnostics(name--[[#: string]], version--[[#: number | nil]]) end

-- The traces that LuaJIT compiled keep the objects that they were compiled with, and what was compiled
-- before is kept by them, with all of the files that it imported, until they are flushed. That is as much as
-- what is used when there are many files that are imported
function META:Recompile(
	path--[[#: string | nil]],
	lol--[[#: boolean | nil]],
	diagnostics--[[#: Diagnostics | nil]],
	on_save_path--[[#: string | nil]],
	target_state--[[#: string | nil]]
)--[[#: boolean, string | nil]]
	if path then path = normalize_path(path) end

	local started = self:GetTime()
	-- a compile can start another one, which is part of the first
	local outermost = not self.Compiling

	if outermost then
		self.Compiling = {path = path, started = started, change = path and self.DirtyFiles[path]}
		self:OnCompileProgress(path, 0)
	end

	local ok, reason = self:CompileFile(path, lol, diagnostics, on_save_path, target_state)

	if outermost then
		self.Compiling = false

		if path then
			self.CompileSeconds[path] = self:GetTime() - started
			self.Abandoned[path] = nil
		end

		self:OnCompileEnd(path, self:GetTime() - started, reason)
	end

	self:ReleaseUnusedFiles()

	if self.Project then
		-- going through all of the project takes seconds, for the little that a file is of it
		if collectgarbage("count") > self.Project.HeapSize * 1.25 then
			if jit then jit.flush() end

			self.HasGarbage = true
		end
	elseif self:GetTime() - started > SLOW_RECOMPILE_SECONDS then
		if jit then jit.flush() end

		-- what was compiled before is not used now, and it is as much as what is used: the collector would
		-- wait for the memory to be twice what it was, and it would be so after the next compile too
		self.HasGarbage = true
	end

	return ok, reason
end

-- collects a big heap a little at a time, as it takes seconds in which nothing would be answered. It is not gone on with
-- when there is a document to look at, unless it is done to have room for that
function META:CollectGarbage(for_compile--[[#: boolean | nil]])--[[#: nil]]
	self.HasGarbage = false

	-- what became garbage after the collector went by it is only found the next time around
	for _ = 1, 2 do
		while not collectgarbage("step", 4000) do
			self:Yield()

			if not for_compile and self:GetNextRefreshDelay() == 0 then
				self.HasGarbage = true

				return
			end
		end
	end

	local project = self.Project

	if not project then return end

	local size = collectgarbage("count")
	local first_size = project.FirstHeapSize or size
	project.HeapSize = size
	project.FirstHeapSize = first_size
	local limit = self:GetCompilerConfig(self.WorkingDirectory .. "/nlconfig.lua").lsp.max_memory_mb * 1024 * 2 / 3

	-- some of what a file was before stays with what others have of it, so each time that files are analyzed again there is
	-- more. It is gone when all of the project is, which is of no use when it is the project that is big
	if size > limit and size > first_size * 1.5 then self:RequestProject() end
end

-- whether what is compiled now is not what is wanted anymore, as the text was changed since. When this was so for the
-- last compile of it too it is let go on, as somebody who never stops typing would never be told anything. What is
-- compiled for a request is of no use then
function META:IsCompileOutdated(for_request--[[#: boolean]])--[[#: boolean]]
	local compiling = self.Compiling

	if not compiling or not compiling.path then return false end

	if for_request then return self.DirtyFiles[compiling.path] ~= compiling.change end

	if not self:IsRefreshedWhenIdle(compiling.path) then
		-- nobody waits for a file of the project that is not seen, and another document that is not seen is not looked at
		return not self.ProjectQueue[compiling.path] or self:GetNextRefreshDelay() ~= nil
	end

	return self.DirtyFiles[compiling.path] ~= compiling.change and not self.Abandoned[compiling.path]
end

-- what is compiled now is not gone on with. What the documents were compiled to before is what they still are
function META:AbandonCompile()--[[#: nil]]
	local compiling = self.Compiling

	if not compiling then return end

	self.Compiling = false

	if compiling.path then self.Abandoned[compiling.path] = true end

	self:ResetCompilerState()
	self:OnCompileEnd(compiling.path, self:GetTime() - compiling.started, "abandoned")
end

function META:CollectDiagnostics(compiler--[[#: Compiler]], diagnostics--[[#: Diagnostics]])--[[#: nil]]
	function compiler.OnDiagnostic(
		_--[[#: Compiler]],
		code--[[#: Code | nil]],
		msg--[[#: string]],
		severity--[[#: "warning" | "error" | "fatal"]],
		start--[[#: number]],
		stop--[[#: number]],
		node--[[#: Node | nil]],
		level--[[#: number | nil]],
		...--[[#: ...any]]
	)
		code = code or compiler.Code
		local name = code:GetName()
		local str_msg = formating.FormatMessage(msg, ...)

		if severity == "fatal" then self:DebugLog("[ " .. name .. " ] " .. str_msg) end

		diagnostics[name] = diagnostics[name] or {}
		table.insert(
			diagnostics[name],
			{
				severity = severity,
				code = code,
				start = start,
				stop = stop,
				message = str_msg,
				trace = callstack.traceback(),
			}
		)
	end
end

local get_interface

do
	-- where the body of a function is that says what it takes and returns, as what calls it only knows that of it
	local function get_unseen_body(node--[[#: Node]])--[[#: number | nil, number | nil]]
		if
			node.Type == "statement_function" or
			node.Type == "statement_local_function" or
			node.Type == "expression_function"
		then
			local first = node.statements[1]

			if not first or not node.return_types or node.identifiers_typesystem then
				return nil, nil
			end

			for _, identifier in ipairs(node.identifiers) do
				if not identifier.type_expression then return nil, nil end
			end

			return first:GetStartStop(), node:GetToken("end").start
		end

		return nil, nil
	end

	-- the code of a file without comments and without what is in the functions that say what they take and return, which is what
	-- the files that import it can see. What such a function does to its arguments or that it throws can be seen too, which is
	-- not known here
	function get_interface(data--[[#: FileData]])--[[#: string]]
		local out = {}--[[# as List<|string|>]]
		local body_start, body_stop = 0, 0

		for _, token in ipairs(data.tokens) do
			if token.start < body_start or token.start >= body_stop then
				table.insert(out, token:GetValueString())

				if token.sub_type == "function" and token.parent then
					local start, stop = get_unseen_body(token.parent)
					body_start, body_stop = start or 0, stop or 0
				elseif token.sub_type == "ref" then
					-- a function that takes a reference is analyzed for each call
					body_stop = 0
				end
			end
		end

		return table.concat(out, " ")
	end
end

function META:CompileFile(
	path--[[#: string | nil]],
	lol--[[#: boolean | nil]],
	diagnostics--[[#: Diagnostics | nil]],
	on_save_path--[[#: string | nil]],
	target_state--[[#: string | nil]]
)--[[#: boolean, string | nil]]
	if path then path = normalize_path(path) end

	on_save_path = on_save_path or path

	if on_save_path then on_save_path = normalize_path(on_save_path) end

	local cfg = self:GetCompilerConfig(path)

	-- a project has its own limit, which is for all of its files
	local has_project = self.ProjectState ~= "none" and self.ProjectState ~= "failed"

	-- what the other documents were compiled to is kept for them, which is let go of when there is no room for it
	-- and this one. They are compiled again when they are looked at
	if path and not has_project and self.HasGarbage and collectgarbage("count") > cfg.lsp.max_memory_mb * 1024 / 2 then
		self:CollectGarbage(true)
	end

	if
		path and
		not has_project and
		collectgarbage("count") > cfg.lsp.max_memory_mb * 1024 / 2
	then
		for open_path in pairs(self.OpenFiles) do
			if open_path ~= path then self:EvictFile(open_path) end
		end

		-- what this one was compiled to is what is answered with until it is compiled, if there is room for both
		if collectgarbage("count") > cfg.lsp.max_memory_mb * 1024 * 3 / 4 then
			self.LoadedFiles[path] = nil
			self.ImportsOf[path] = nil
		end

		self:ReleaseUnusedFiles()
		self:ResetBaseEnvironment()

		-- traces keep the objects they were compiled with
		if jit then jit.flush() end

		self:CollectGarbage(true)
	end

	diagnostics = diagnostics or {}
	-- the editor can change the text while this yields, and the document is then still to be looked at
	local change = path and self.DirtyFiles[path]
	local light_lsp_mode = cfg.lsp and (cfg.lsp.analyze == false or cfg.lsp.parse_only)
	local syntax_only = target_state == "syntax"

	if not path and light_lsp_mode then return true end

	local project = path and cfg.lsp.project and self.Project
	local pending = path ~= nil and self:IsProjectPending(path)

	if project and not target_state and not cfg.analyzer.remove_unused then
		local file = self.ProjectFiles[path]

		-- it is what it was when it was analyzed
		if
			file and
			not file.outdated and
			file.data.code:GetString() == self:GetCurrentContent(path)
		then
			self:RestoreFile(path)
			diagnostics[path] = {}

			for i, diagnostic in ipairs(file.diagnostics) do
				diagnostics[path][i] = diagnostic
			end

			self:PublishDiagnostics(path, diagnostics, cfg, false)

			if self.DirtyFiles[path] == change then self:ClearDirty(path) end

			return true
		end
	end

	if not path and not lol and not light_lsp_mode then
		if type(cfg.lsp.entry_point) == "table" then
			if self.debug then print("recompiling entry points") end

			local ok = true
			local reasons = {}--[[# as List<|string|>]]

			for _, path in ipairs(cfg.lsp.entry_point) do
				local new_path = path_util.Resolve(path, cfg.parser.root_directory, cfg.parser.working_directory)

				if self.debug then
					print(path, "->", new_path)
					table_print(cfg)
				end

				local b, reason = self:Recompile(new_path, true, diagnostics, on_save_path)

				if not b then
					ok = false

					if reason then table.insert(reasons, reason) end
				end
			end

			return ok, table.concat(reasons, "\n")
		elseif type(cfg.lsp.entry_point) == "string" then
			local path = path_util.Resolve(cfg.lsp.entry_point, cfg.parser.root_directory, cfg.parser.working_directory)

			if self.debug then
				print("recompiling entry point: " .. path)
				print(cfg.lsp.entry_point, "->", path)
				table_print(cfg)
			end

			local ok, reason = self:Recompile(path, true, diagnostics, on_save_path)
			return ok, reason
		end
	end

	local entry_point = path or cfg.lsp.entry_point

	-- what is imported can be relative to the file
	cfg.file_path = entry_point

	if project then
		cfg.parser.is_import_known = function(path--[[#: string]], name--[[#: string | nil]])
			return project:IsImportKnown(path, name)
		end
	end

	if not entry_point then return false, "no entry point" end

	if light_lsp_mode then
		entry_point = path or entry_point
		cfg.parser.import_validation_only = cfg.parser.import_validation_only ~= false
	end

	if syntax_only then
		entry_point = path or entry_point
		cfg.parser.skip_import = true
		cfg.parser.import_validation_only = false
	end

	cfg.parser.pre_read_file = function(_, path--[[#: string]])
		local absolute = absolute_path(self, path)

		if self.TempFiles[absolute] then return self:GetFileContent(absolute) end

		return fs.read(path_util.Normalize(path))
	end
	cfg.analyzer.pre_read_file = cfg.parser.pre_read_file
	cfg.analyzer.on_read_file = function(_, path--[[#: string]], content--[[#: string]])
		path = absolute_path(self, path)

		if not self.TempFiles[path] then self:SetFileContent(path, content) end
	end
	-- the tokens of the files that are imported, by their path, which the root node of a file does not have
	local imported_tokens = {}--[[# as Map<|string, List<|Token|>|>]]
	cfg.parser.on_parsed_file = function(path--[[#: string]], compiler--[[#: Compiler]])
		local tokens = assert(compiler.Tokens)
		imported_tokens[absolute_path(self, path)] = tokens
	end
	cfg.parser.inline_require = not light_lsp_mode and not syntax_only
	self:DebugLog("[ " .. entry_point .. " ] compiling")
	local import_budget = {
		max_bytes = cfg.lsp.max_import_bytes,
		max_file_bytes = cfg.lsp.max_imported_file_bytes,
		max_memory_mb = cfg.lsp.max_memory_mb,
		bytes = 0,
		-- the parsers that share it count these
		skipped = 0--[[# as number]],
	}
	cfg.parser.import_budget = import_budget
	local compiler

	if path == entry_point or entry_point == on_save_path then
		local content = self.TempFiles[entry_point] or fs.read(entry_point)
		compiler = Compiler(content or "", entry_point, cfg)
	else
		compiler = Compiler([[return import("]] .. entry_point .. [[")]], entry_point, cfg)
	end

	compiler:SetEnvironments(self:NewEnvironment())
	self:CollectDiagnostics(compiler, diagnostics)
	local ok, err = compiler:Parse()

	if ok then
		-- what the files are compiled to, which they are not until it is done as what they were before is what is
		-- answered with until then
		local loaded = {}--[[# as Map<|string, FileData|>]]
		local imports = {}--[[# as Map<|string, boolean|>]]

		local function load(path--[[#: string]], code--[[#: Code]], tokens--[[#: List<|Token|>]])
			if not self.TempFiles[path] then self:SetFileContent(path, code:GetString()) end

			loaded[path] = {
				code = code,
				tokens = tokens,
				compiler = compiler,
				analyzed_by = false,
				parsed = true,
				analyzed = false,
				edits = {},
			}
		end

		local function use_loaded()
			for loaded_path, data in pairs(loaded) do
				-- an open document that is analyzed as itself has more to say than what imports it
				if
					loaded_path == path or
					not self.OpenFiles[loaded_path] or
					not self:IsAnalyzed(loaded_path)
				then
					self:LoadFile(loaded_path, data)
				end
			end

			if path then self.ImportsOf[path] = imports end
		end

		local tree = assert(compiler.SyntaxTree)
		local tokens = assert(compiler.Tokens)

		if tree.imports then
			for _, root_node in ipairs(tree.imports) do
				self:Yield()

				-- what the project has is not read again
				if project and root_node.path then imports[root_node.path] = true end

				local root = root_node:GetImportedRoot()

				-- if root is false it failed to import and will be reported shortly after
				if root then
					local imported_path = absolute_path(self, root:GetCode():GetName())

					imports[imported_path] = true
					load(imported_path, root:GetCode(), assert(imported_tokens[imported_path]))
					diagnostics[imported_path] = diagnostics[imported_path] or {}
				end
			end
		end

		-- Always load the main file itself
		if path then
			load(path, compiler.Code, tokens)
			diagnostics[path] = diagnostics[path] or {}

			if import_budget.skipped > 0 then
				table.insert(
					diagnostics[path],
					{
						severity = "warning",
						code = compiler.Code,
						start = 1,
						stop = 1,
						message = import_budget.skipped .. " imports were not followed and are any, as what is imported is over the limit (lsp.max_import_bytes, lsp.max_imported_file_bytes and lsp.max_memory_mb in nlconfig.lua)",
					}
				)
			end
		end

		local should_analyze = false
		local lsp_analyze = not (cfg.lsp and (cfg.lsp.analyze == false or cfg.lsp.parse_only))
		local force_analyze = false

		if path then
			local content = self.TempFiles[path] or fs.read(path)
			force_analyze = has_force_analyze_directive(content)

			if force_analyze then
				should_analyze = true
			elseif not lsp_analyze then
				should_analyze = false
			else
				local ignored--[[#: boolean]] = false
				local project_cfg = self:GetProjectConfig("get-compiler-config", path)

				if project_cfg and project_cfg.ignorefiles then
					for _, pattern in ipairs(project_cfg.ignorefiles) do
						if path:find(pattern) then
							if path:find("test_focus%.nlua") then
								self:DebugLog("not ignoring test_focus.nlua")
							else
								ignored = true

								break
							end
						end
					end
				end

				if not ignored then
					if path:find("%.n?lua$") then should_analyze = true end
				end
			end
		elseif lsp_analyze and cfg.lsp.entry_point then
			should_analyze = true
		end

		if target_state == "parsed" or syntax_only then should_analyze = false end

		-- the file is not one that is analyzed, which is not so for a file that was only asked to be parsed
		if path and not should_analyze and not target_state then
			assert(loaded[path]).analysis_skipped = true
		end

		-- a document that was never analyzed has its names and blocks to show while it is
		local has_analysis = should_analyze and path and self:IsAnalyzed(path)

		-- what the document was analyzed as is shown until it is analyzed with the project
		if not has_analysis and not (pending and syntax_only and self:IsAnalyzed(path)) then
			use_loaded()
		end

		if should_analyze then
			local restore_import_roots
			local restore_should_crawl_untyped_functions

			if
				force_analyze and
				not lsp_analyze and
				tree.imports
			then
				local imports = {}--[[# as List<|{node = CallNode, root = RootNode | CallNode | false}|>]]

				for _, import_node in ipairs(tree.imports) do
					imports[#imports + 1] = {node = import_node, root = import_node.RootStatement}
					import_node.RootStatement = false
				end

				restore_import_roots = function()
					for _, data in ipairs(imports) do
						data.node.RootStatement = data.root
					end
				end
			end

			if force_analyze and not lsp_analyze and cfg.analyzer then
				local previous = cfg.analyzer.should_crawl_untyped_functions
				cfg.analyzer.should_crawl_untyped_functions = false
				restore_should_crawl_untyped_functions = function()
					cfg.analyzer.should_crawl_untyped_functions = previous
				end
			end

			-- what is analyzed without the project can be told to be wrong for the order in which it is analyzed
			if pending then self:CollectDiagnostics(compiler, {}) end

			local ok, err = compiler:Analyze(project and project:NewAnalyzer(path, assert(assert(compiler.Config).analyzer)) or nil)

			if restore_import_roots then restore_import_roots() end

			if restore_should_crawl_untyped_functions then
				restore_should_crawl_untyped_functions()
			end

			local name = compiler:GetCode():GetName()

			if not ok and not pending then
				diagnostics[name] = diagnostics[name] or {}
				local node = cfg.analyzer and
					cfg.analyzer.GetCurrentExpression and
					(
						analyzer_state.GetCurrentExpression(cfg.analyzer) or
						analyzer_state.GetCurrentStatement(cfg.analyzer)
					)
				local start, stop = 1, compiler:GetCode():GetByteSize()

				if node then start, stop = node:GetStartStop() end

				table.insert(
					diagnostics[name],
					{
						severity = "fatal",
						code = compiler:GetCode(),
						start = start,
						stop = stop,
						message = err,
					}
				)
			end

			local analyzer = assert(compiler.analyzer)

			for _, data in pairs(loaded) do
				data.analyzed_by = compiler
			end

			if has_analysis then use_loaded() end

			if project and ok and compiler.Code:GetName() == path then
				project:Redefine(path, analyzer, tree)

				local before = self.ProjectFiles[path]

				if before then
					local said = {}--[[# as List<|Diagnostic|>]]

					for i, diagnostic in ipairs(assert(diagnostics[path])) do
						said[i] = diagnostic
					end

					self.ProjectFiles[path] = {data = assert(loaded[path]), diagnostics = said, outdated = false}

					if before.data.code:GetString() ~= compiler.Code:GetString() then
						self:MarkImportersDirty(path, get_interface(before.data) == get_interface(assert(loaded[path])))
					end
				end
			end

			for typ, node in pairs(analyzer_state.GetTypeToNodeMap(analyzer)) do
				self.node_to_type[typ] = node
			end

			for text, language in pairs(analyzer_state.GetEmbeddedCodeMap(analyzer)) do
				self.embedded_code[text] = language
			end

			self:MarkAnalyzed(name)

			for module_path in pairs(analyzer.required_by_path) do
				if not project or not project.Analyzer.required_by_path[module_path] then
					cached_module_paths[module_path] = true
				end
			end

			for module_name in pairs(analyzer.loaded_modules) do
				if not project or not project.Analyzer.loaded_modules[module_name] then
					cached_module_names[module_name] = true
				end
			end

			-- what is imported was only analyzed as far as it is called, the rest is up to the analysis of the file itself
			if tree.imports and cfg.analyzer.crawl_imported_functions ~= false then
				for _, root_node in ipairs(tree.imports) do
					self:Yield()
					local root = root_node:GetImportedRoot()

					if root then self:MarkAnalyzed(root:GetCode():GetName()) end
				end
			end

			if
				on_save_path and
				cfg and
				(
					cfg.analyzer.remove_unused or
					(
						cfg.emitter and
						cfg.emitter.remove_unused
					)
				)
			then
				self:DebugLog("checking roots for on_save_path: " .. tostring(on_save_path))
				local roots = {}--[[# as List<|RootNode|>]]

				self:DebugLog("compiler.Code:GetName() = " .. tostring(compiler.Code:GetName()))

				if normalize_path(compiler.Code:GetName()) == normalize_path(on_save_path) then
					self:DebugLog("found compiler.SyntaxTree match")
					table.insert(roots, tree)
				end

				if tree.imports then
					for _, root_node in ipairs(tree.imports) do
						local root = root_node:GetImportedRoot()

						if root and normalize_path(root:GetCode():GetName()) == normalize_path(on_save_path) then
							self:DebugLog("found import match: " .. tostring(root:GetCode():GetName()))
							table.insert(roots, root)
						end
					end
				end

				for _, root in ipairs(roots) do
					local root_code = root:GetCode()
					self:DebugLog("REMOVING UNUSED IN: " .. tostring(root_code:GetName()))
					local ok, new_code = pcall(function()
						local cfg_copy = {}--[[# as EmitterConfig]]

						for k, v in pairs(cfg.emitter) do
							cfg_copy[k] = v
						end

						if cfg_copy.trailing_newline == nil then cfg_copy.trailing_newline = true end

						cfg_copy.remove_unused = true
						cfg_copy.skip_import = true
						cfg_copy.comment_type_annotations = on_save_path:sub(-#".lua") == ".lua"
						local emitter = Emitter(cfg_copy, compiler.analyzer)
						return emitter:BuildCode(root)
					end)

					if not ok then
						self:DebugLog("[ " .. entry_point .. " ] emitter failed: " .. new_code)
					elseif new_code ~= root_code:GetString() then
						-- a root is only removed from when its code is of the file that is saved, see above
						fs.write(on_save_path, new_code)
						self:SetFileContent(on_save_path, new_code)
					end
				end
			end
		else
			self:DebugLog("[ " .. entry_point .. " ] skipped analysis")
		end
	end

	self:PublishDiagnostics(path, diagnostics, cfg, target_state == "parsed" or syntax_only or pending, on_save_path, entry_point)

	if path and self.DirtyFiles[path] == change then self:ClearDirty(path) end

	return true
end

-- text_only is whether the text was only read, or what the analysis said is not to be told
function META:PublishDiagnostics(
	path--[[#: string | nil]],
	diagnostics--[[#: Diagnostics]],
	cfg--[[#: AnyTable]],
	text_only--[[#: boolean]],
	on_save_path--[[#: string | nil]],
	entry_point--[[#: string | nil]]
)--[[#: nil]]
	-- Add diagnostics for unreachable code (dimmed with Unnecessary tag)
	local file_data = path and self:IsLoaded(path) and self:GetFile(path)

	local analyzer = file_data and self:GetAnalyzerOf(path)

	if not text_only and file_data and analyzer and file_data.compiler.SyntaxTree then
		local code_obj = file_data.code
		local diag_name = code_obj and code_obj:GetName()

		-- the code of a loaded file is always there, so there is always a name
		do
			local function collect_unreachable(node--[[#: Node]])
				for _, child in ipairs(node:GetNodes()) do
					if node_results.GetUnreachable(analyzer, child) == true then
						local start, stop = child:GetStartStop()
						diagnostics[diag_name] = diagnostics[diag_name] or {}
						table.insert(
							diagnostics[diag_name],
							{
								severity = "hint",
								code = code_obj,
								start = start,
								stop = stop,
								message = "unreachable code",
								unreachable = true,
							}
						)
					end

					collect_unreachable(child)
				end
			end

			collect_unreachable(file_data.compiler.SyntaxTree)
		end
	end

	local next_published = {}
	local normalized_path = normalize_path(path)
	local normalized_entry_point = normalize_path(entry_point)
	local normalized_on_save_path = normalize_path(on_save_path)

	local function should_publish(name--[[#: string]])
		name = normalize_path(name) --[[# as string]]
		return self.OpenFiles[name] or
			-- see TellUnopenedFile
			not self.Project and
			(
				(
				normalized_path and
				name == normalized_path
			)
			or
			(
				normalized_entry_point and
				name == normalized_entry_point
			)
			or
			(
				normalized_on_save_path and
				name == normalized_on_save_path
			))
	end

	for name, data in pairs(diagnostics) do
		self:Yield()
		local key = normalize_path(name) --[[# as string]]

		if
			cfg.analyzer.crawl_imported_functions == false and
			normalized_path and
			key ~= normalized_path
		then
			-- not all of what is imported is analyzed, so what is said of it is left to the analysis of the file itself
			next_published[key] = self.PublishedDiagnostics[key]
		elseif should_publish(name) then
			if
				text_only and
				#data == 0 and
				not self.PublishedSyntaxErrors[key]
			then
				-- the text was only read and not analyzed, so there is nothing to say about what the
				-- analysis said before, which is not to be taken back by it
				next_published[key] = self.PublishedDiagnostics[key]
			else
				next_published[key] = true
				local has_syntax_error = false

				for _, diagnostic in ipairs(data) do
					if diagnostic.severity == "fatal" then has_syntax_error = true end
				end

				self.PublishedSyntaxErrors[key] = has_syntax_error or nil

				if #data > 0 then
					self:OnDiagnostics(name, data, self.FileVersions[key])
				else
					self:OnClearDiagnostics(name, self.FileVersions[key])
				end
			end
		end
	end

	for name in pairs(self.PublishedDiagnostics) do
		self:Yield()

		if not next_published[name] and not self.OpenFiles[name] then
			if self.Project then
				next_published[name] = true
			else
				self:OnClearDiagnostics(name)
			end
		end
	end

	for name in pairs(self.OpenFiles) do
		if not next_published[name] and diagnostics[name] and #diagnostics[name] == 0 then
			next_published[name] = true
		end
	end

	self.PublishedDiagnostics = next_published
end

function META:Initialize()--[[#: nil]]
	local ok, reason = self:Recompile()

	if not ok and reason ~= "no entry point" then
		if not (_G.TEST--[[# as boolean | nil]]) then
			print(":Recompile() failed: " .. tostring(reason))
		end
	end

	self:RequestProject()
end

function META:Format(code--[[#: string]], path--[[#: string]], extra_emitter_config--[[#: EmitterConfig | nil]])--[[#: string | nil]]
	path = path_util.Normalize(path)
	local config = self:GetCompilerConfig(path)
	local project_config = self.ConfigFunction(path)

	-- same source of emitter settings as `nattlua fmt` (config.emitter in nlconfig.lua)
	if project_config and type(project_config.emitter) == "table" then
		for k, v in pairs(project_config.emitter) do
			if config.emitter[k] == nil then config.emitter[k] = v end
		end
	end

	apply_format_emitter_defaults(config.emitter)
	config.parser = {skip_import = true}
	config.emitter.comment_type_annotations = path:sub(-#".lua") == ".lua"
	config.emitter.transpile_extensions = path:sub(-#".lua") == ".lua"
	config.emitter.skip_import = true
	-- remove_unused should only be triggered by explicit request (e.g. code action),
	-- not by the workspace-level removeUnusedOnSave setting (that goes through the Recompile save path)
	local do_remove_unused = extra_emitter_config and extra_emitter_config.remove_unused
	config.emitter.remove_unused = do_remove_unused or false
	config.analyzer.remove_unused = do_remove_unused or false
	local file_data = self:IsLoaded(path) and self:GetFile(path)
	local loaded_parser_cfg = file_data and
		file_data.compiler and
		file_data.compiler.Config and
		file_data.compiler.Config.parser or
		{}
	-- a tree of text that could not be read has what was made of it to go on, which is not something to write out
	local can_reuse_loaded_tree = file_data and
		file_data.compiler and
		file_data.code:GetString() == code and
		loaded_parser_cfg.skip_import == config.parser.skip_import and
		not self.PublishedSyntaxErrors[normalize_path(path) --[[# as string]]]

	if can_reuse_loaded_tree and file_data then
		local cfg_copy = {}--[[# as EmitterConfig]]

		for k, v in pairs(config.emitter) do
			cfg_copy[k] = v
		end

		if extra_emitter_config then
			for k, v in pairs(extra_emitter_config) do
				cfg_copy[k] = v
			end
		end

		if do_remove_unused then file_data.compiler:Analyze() end

		local emitter = Emitter(cfg_copy, file_data.compiler.analyzer)
		return emitter:BuildCode(assert(file_data.compiler.SyntaxTree))
	end

	local compiler = Compiler(code, "@" .. path, config)

	if do_remove_unused then compiler:Analyze() end

	local code, err = compiler:Emit()
	return code
end

function META:OpenFile(path--[[#: string]], code--[[#: string]], should_recompile--[[#: boolean | nil]])--[[#: nil]]
	path = path_util.Normalize(path)

	if code ~= fs.read(path) then forget_modules_of(path) end

	self.OpenFiles[path] = true
	self:SetFileContent(path, code)

	-- it can be compiled already, by what imports it
	if self.LoadedFiles[path] then self:LoadFile(path, self.LoadedFiles[path]) end

	if should_recompile == nil then
		should_recompile = self:ShouldRecompileOnOpen(path)
	end

	if should_recompile and not self:IsLightLspMode(path) then
		assert(self:Recompile(path))
	end
end

function META:CloseFile(path--[[#: string]])--[[#: nil]]
	path = path_util.Normalize(path)
	self.FileVersions[path] = nil
	forget_modules_of(path)
	self.OpenFiles[path] = nil
	self.PublishedDiagnostics[path] = nil
	self.PublishedSyntaxErrors[path] = nil
	self:ClearDirty(path)
	self:SetFileContent(path, nil)
	self:UnloadFile(path)
	self:QueueProjectFile(path)

	-- the collector waits for the memory to be twice what it was, and what was released is as much as is used
	if self:ReleaseUnusedFiles() >= MANY_RELEASED_FILES then self.HasGarbage = true end

	self:OnClearDiagnostics(path)
	local file = self.ProjectFiles[path]

	if file and not self.ProjectQueue[path] then
		self:TellUnopenedFile(path, file.diagnostics)
	end
end

-- A file that is loaded keeps the compiler that it was loaded with, and that keeps the files that it imported,
-- which for a file that imports many files is hundreds of megabytes. The files that are kept are the open
-- ones, the ones that were compiled, and what those import. What a file that was closed imported, and what
-- a file imported before it was changed, is not kept, as nothing is looking at it
function META:ReleaseUnusedFiles()--[[#: number]]
	local needed = {}--[[# as Map<|string, boolean|>]]

	for open_path in pairs(self.OpenFiles) do
		needed[open_path] = true
	end

	for root, imports in pairs(self.ImportsOf) do
		needed[root] = true

		for imported in pairs(imports) do
			needed[imported] = true
		end
	end

	local released = 0

	for loaded_path in pairs(self.LoadedFiles) do
		if not needed[loaded_path] and not self.ProjectFiles[loaded_path] then
			self.LoadedFiles[loaded_path] = nil
			released = released + 1
		end
	end

	return released
end

-- the files that import the file, or import a file that imports it, are not what they were when the file is not, so they are to
-- be looked at again. When they can not see what was changed (is_unseen) the ones that nobody sees wait until they are opened
function META:MarkImportersDirty(path--[[#: string]], is_unseen--[[#: boolean | nil]])--[[#: nil]]
	local changed = {[path] = true}--[[# as Map<|string, boolean|>]]
	local distance = 0
	local found--[[#: List<|string|>]]

	repeat
		found = {}
		distance = distance + 1

		for importer, imports in pairs(self.ImportsOf) do
			if not changed[importer] then
				for imported in pairs(imports) do
					if changed[imported] then
						table.insert(found, importer)

						break
					end
				end
			end
		end

		for _, importer in ipairs(found) do
			changed[importer] = true

			if self.OpenFiles[importer] then self:MarkDirty(importer) end

			if self.ProjectFiles[importer] then
				self.ProjectFiles[importer].outdated = true

				if not is_unseen and not self:IsRefreshedWhenIdle(importer) then
					self.ProjectQueue[importer] = math.min(self.ProjectQueue[importer] or distance, distance)
				end
			end
		end
	until not found[1]
end

function META:UpdateFile(path--[[#: string]], code--[[#: string]])--[[#: nil]]
	path = path_util.Normalize(path)
	forget_modules_of(path)
	local data = self.LoadedFiles[path]

	if data then
		table.insert(data.edits, positions.Diff(self:GetCurrentContent(path) or "", code))
	end

	self:SetFileContent(path, code)
	self:MarkDirty(path)

	-- what imports a file of the project is analyzed with what the file was analyzed to, so it is looked at after that
	if not self.ProjectFiles[path] then self:MarkImportersDirty(path) end
end

-- a file that was changed, created or deleted by something other than the editor. What an open document says is
-- what is looked at, as the editor has the text of it and tells when it is changed
function META:ChangedOnDisk(path--[[#: string]], created_or_deleted--[[#: boolean]])--[[#: nil]]
	path = absolute_path(self, path)	self.SymbolIndex[path] = nil
	-- the config is read from disk, also when it is open in the editor
	local is_config = path:match("[^/]*$") == "nlconfig.lua"

	if self.OpenFiles[path] and not is_config then return end

	if not self.OpenFiles[path] then
		-- the text that was read of it when it was imported
		self:SetFileContent(path, nil)
		forget_modules_of(path)

		if not self.ProjectFiles[path] then self:MarkImportersDirty(path) end

		self:QueueProjectFile(path)
	end

	if is_config then self:RequestProject() end

	-- the files that are looked at for symbols are not the ones that there are
	if created_or_deleted and self.SymbolIndexEnabled then self:StartSymbolIndex() end

	-- a file that is new may be what an import did not find, and a file that is gone is not one that is loaded
	if created_or_deleted or is_config then
		if not self.OpenFiles[path] then
			self:UnloadFile(path)
		end

		for open_path in pairs(self.OpenFiles) do
			self:MarkDirty(open_path)
		end
	end
end

function META:SaveFile(path--[[#: string]])--[[#: nil]]
	path = path_util.Normalize(path)
	local cfg = self:GetCompilerConfig(path)
	local content = self.TempFiles[path] or fs.read(path) or ""
	local needs_full_save_refresh = has_force_analyze_directive(content) or
		(
			cfg.analyzer and
			cfg.analyzer.remove_unused
		)
		or
		(
			cfg.emitter and
			cfg.emitter.remove_unused
		)

	if not needs_full_save_refresh then
		-- what is on the disk is what the editor has, unless something else wrote it
		local saved = fs.read(path)

		if saved and saved ~= content then self:UpdateFile(path, saved) end

		return
	end

	self:SetFileContent(path, nil)
	assert(self:Recompile(path, nil, nil, path))
end

function META:EnsureLoaded(path--[[#: string]])--[[#: boolean]]
	return self:EnsureAnalyzed(path)
end

function META:EnsureParsed(path--[[#: string]])--[[#: boolean]]
	path = path_util.Normalize(path)

	if self:IsParsed(path) and not self:IsDirty(path) then return true end

	local ok, err = self:Recompile(path, nil, nil, nil, "parsed")

	if not ok then
		self:DebugLog("[ " .. path .. " ] EnsureParsed failed: " .. tostring(err))
		return false
	end

	return self:IsParsed(path)
end

-- what a person waits for is answered with what the document was the last time it was analyzed, when analyzing it again
-- is slow or something is being analyzed. What nobody asked for (passive) does not make it analyzed while it is typed in
function META:EnsureAnswerable(path--[[#: string]], passive--[[#: boolean | nil]])--[[#: boolean]]
	path = path_util.Normalize(path)

	if self:IsAnalyzed(path) then
		if
			self.Compiling or
			(self.CompileSeconds[path] or 0) > SLOW_RECOMPILE_SECONDS or
			passive and
			self:ShouldDeferInteractiveRefresh(path)
		then
			return true
		end
	end

	return self:EnsureAnalyzed(path)
end

-- the same for what is made of the syntax tree
function META:EnsureReadable(path--[[#: string]])--[[#: boolean]]
	path = path_util.Normalize(path)

	if self:IsAnalyzed(path) then return self:EnsureAnswerable(path, true) end

	if self:IsParsed(path) and (self.Compiling or self:ShouldDeferInteractiveRefresh(path)) then
		return true
	end

	return self:EnsureParsed(path)
end

function META:EnsureAnalyzed(path--[[#: string]])--[[#: boolean]]
	path = path_util.Normalize(path)

	if self:IsDirty(path) then
		local ok, err = self:Recompile(path)

		if not ok then
			self:DebugLog("[ " .. path .. " ] EnsureAnalyzed failed: " .. tostring(err))
			return false
		end
	end

	if self:IsAnalyzed(path) then return true end

	if self:IsLightLspMode(path) then
		return self:IsParsed(path) or self:EnsureParsed(path)
	end

	-- A file that is not analyzed is not one that is made analyzed by compiling it again, which is all of the
	-- files that it imports parsed once more, for every request that is made of it
	local data = self.LoadedFiles[path]

	if data and data.analysis_skipped and not self:IsDirty(path) then return false end

	local ok, err = self:Recompile(path)

	if not ok then
		self:DebugLog("[ " .. path .. " ] EnsureAnalyzed failed: " .. tostring(err))
		return false
	end

	return self:IsAnalyzed(path)
end

function META:GetAllTokens(path--[[#: string]])--[[#: List<|Token|>]]
	local data = self:GetFile(path)
	return data.tokens
end

function META:FindToken(path--[[#: string]], line--[[#: number]], char--[[#: number]])--[[#: Token | nil, FileData | nil]]
	line = line + 1
	char = char + 1
	local data = self:GetFile(path)
	local sub_pos = data.code:LineCharToSubPos(line, char)

	for i, token in ipairs(data.tokens) do
		if sub_pos >= token.start and sub_pos <= token.stop then
			return token, data
		end
	end

	-- Fallback to nearby token (e.g. if cursor is on whitespace)
	for i = 1, 5 do
		local offset = i

		for _, dir in ipairs({-1, 1}) do
			local p = sub_pos + offset * dir

			for _, token in ipairs(data.tokens) do
				if p >= token.start and p <= token.stop then return token, data end
			end
		end
	end
end

function META:FindTokensFromRange(
	path--[[#: string]],
	line_start--[[#: number]],
	char_start--[[#: number]],
	line_stop--[[#: number]],
	char_stop--[[#: number]]
)--[[#: List<|Token|>]]
	line_start = line_start + 1
	char_start = char_start + 1
	line_stop = line_stop + 1
	char_stop = char_stop + 1
	local data = self:GetFile(path)
	local sub_pos_start = data.code:LineCharToSubPos(line_start, char_start)
	local sub_pos_stop = data.code:LineCharToSubPos(line_stop, char_stop)
	local found = {}

	for _, token in ipairs(data.tokens) do
		if token.start >= sub_pos_start and token.stop <= sub_pos_stop then
			table.insert(found, token)
		end
	end

	return found
end

do
	local function find_parent(token--[[#: Token]], typ--[[#: string | function=(Node)>(boolean)]])--[[#: Node | nil]]
		local node = token.parent

		if not node then return nil end

		while node.parent do
			if type(typ) == "function" then
				if typ(node) then return node end
			else
				if node.Type == typ then return node end
			end

			node = node.parent
		end

		return nil
	end

	local function find_nodes(tokens--[[#: List<|Token|>]], type--[[#: string | function=(Node)>(boolean)]])--[[#: List<|Node|>]]
		local nodes = {}
		local done = {}

		for _, token in ipairs(tokens) do
			local node = find_parent(token, type)

			if node and not done[node] then
				table.insert(nodes, node)
				done[node] = true
			end
		end

		return nodes
	end

	function META:GetInlayHints(
		path--[[#: string]],
		start_line--[[#: number]],
		start_character--[[#: number]],
		stop_line--[[#: number]],
		stop_character--[[#: number]]
	)--[[#: List<|{label = string, start = number, stop = number}|>]]
		local tokens = self:FindTokensFromRange(path, start_line, start_character, stop_line, stop_character)
		local analyzer = self:GetAnalyzerOf(path)
		local hints = {}
		local assignments = find_nodes(tokens, "statement_local_assignment")--[[# as List<|Nodes["statement_local_assignment"] | Nodes["statement_assignment"]|>]]

		for _, assingment in ipairs(find_nodes(tokens, "statement_assignment")--[[# as List<|Nodes["statement_assignment"]|>]]) do
			table.insert(assignments, assingment)
		end

		for _, assignment in ipairs(assignments) do
			if assignment.environment == "runtime" then
				for i, left in ipairs(assignment.left) do
					local right = assignment.right and assignment.right[i]

					if not left:GetToken(":") and right then
						local types = analyzer and node_results.GetAssociatedTypes(analyzer, left)

						if
							types and
							#types > 0 and
							(
								right.Type ~= "expression_value" or
								-- the type of 1 or true is what is written there
								right.value.type == "letter" and
								not token_info.IsKeyword(right.value)
							)
						then
							local label

							do
								local filtered = {}

								for _, t in ipairs(types) do
									if t.Type == "upvalue" then
										table.insert(filtered, t:GetValue())
									else
										table.insert(filtered, t)
									end
								end

								if #filtered == 1 then
									label = error_messages.TypeToString(filtered[1], 20)
								elseif #filtered > 1 then
									label = error_messages.TypeToString(Union(filtered), 20)
								else
									label = ""
								end

								if label:sub(-1) == "|" then label = label:sub(1, -2) end
							end

							if #label > 0 then
								local start, stop = left:GetStartStop()
								table.insert(
									hints,
									{
										label = label,
										start = start,
										stop = stop,
									}
								)
							end
						end
					end
				end
			end
		end

		return hints
	end

	function META:GetScopes(path--[[#: string]])--[[#: List<|{scope = LexicalScope, statement = Node}|>]]
		local analyzer = self:GetAnalyzerOf(path)

		if not analyzer then return {} end

		local tokens = self:GetAllTokens(path)
		local statements = find_nodes(tokens, function(node--[[#: Node]])
			return node_results.GetStatementScopes(analyzer, node) ~= nil
		end)
		local scopes = {}

		for _, statement in ipairs(statements) do
			for i, scope in ipairs(assert(node_results.GetStatementScopes(analyzer, statement))) do
				table.insert(scopes, {scope = scope, statement = statement})
			end
		end

		return scopes
	end
end

-- the untyped parameters of the functions of the document and what they can be typed as, see parameter_inference.lua
function META:InferParameterTypes(path--[[#: string]])--[[#: List<|Inference|>]]
	if not self:EnsureAnalyzed(path) then return {} end

	local analyzer = self:GetAnalyzerOf(path)
	local data = self:GetFile(path)

	if not analyzer or not data.tokens[1] then return {} end

	local root = (data.tokens[1]--[[# as Token]]).parent

	-- the root of the document, a document that is imported is under the node that imports it
	while root and not root:GetOwnCode() do
		root = root.parent
	end

	if not root then return {} end

	return parameter_inference.New(analyzer):InferFile(root)
end

function META:GetCode(path--[[#: string]])--[[#: Code]]
	local data = self:GetFile(path)
	return data.code
end

local function create_source_node(path--[[#: string]], content--[[#: string]], start--[[#: number]], stop--[[#: number]])--[[#: SourceNode]]
	local code = Code(content, path)
	return {
		GetCode = function()
			return code
		end,
		GetStartStop = function()
			return start, stop
		end,
		GetSourcePath = function()
			return path
		end,
	}
end

local function find_builtin_definition_node(token--[[#: Token | nil]])--[[#: SourceNode | nil]]
	if not token then return nil end

	local root_name = token:GetValueString()
	local member_name
	local value_node = token.parent
	local expression = value_node and value_node.parent

	if
		expression and
		expression.Type == "expression_binary_operator" and
		expression.value and
		expression.value.value == "." and
		expression.right == value_node and
		expression.left.Type == "expression_value"
	then
		root_name = expression.left.value:GetValueString()
		member_name = token:GetValueString()
	end

	if not root_name or not root_name:match("^[%a_][%w_]*$") then return nil end

	local file_candidates = {
		"nattlua/definitions/lua/" .. root_name .. ".nlua",
		"nattlua/definitions/lua/globals.nlua",
		"nattlua/definitions/utility.nlua",
	}
	local search_specs = {}

	if member_name then
		local qualified_name = root_name .. "." .. member_name
		table.insert(
			search_specs,
			{anchor = "analyzer function " .. qualified_name, symbol = member_name}
		)
		table.insert(search_specs, {anchor = "function " .. qualified_name, symbol = member_name})
		table.insert(
			search_specs,
			{anchor = "type Modules[\"" .. qualified_name .. "\"]", symbol = qualified_name}
		)
		table.insert(
			search_specs,
			{anchor = "type Modules['" .. qualified_name .. "']", symbol = qualified_name}
		)
	else
		table.insert(search_specs, {anchor = "type " .. root_name .. " =", symbol = root_name})
		table.insert(search_specs, {anchor = "local " .. root_name .. " =", symbol = root_name})
		table.insert(search_specs, {anchor = "function " .. root_name, symbol = root_name})
	end

	for _, relative_path in ipairs(file_candidates) do
		local content = fs.read(relative_path)
		-- the definitions are where the server runs, which is not the workspace of the editor
		local builtin_path = relative_path

		if content and builtin_path:sub(1, 1) ~= "/" then
			builtin_path = server_directory() .. "/" .. builtin_path
		end

		if content then
			for _, spec in ipairs(search_specs) do
				local anchor_start = content:find(spec.anchor, 1, true)

				if anchor_start then
					local symbol_start = content:find(spec.symbol, anchor_start, true)

					if symbol_start then
						return create_source_node(
							builtin_path,
							content,
							symbol_start,
							symbol_start + #spec.symbol - 1
						)
					end
				end
			end
		end
	end

	return nil
end

local function maybe_remap_bundled_builtin_definition(node--[[#: Node | nil]], token--[[#: Token | nil]])--[[#: Node | SourceNode | nil]]
	local source_path = node and node.GetSourcePath and node:GetSourcePath()

	if source_path and source_path:find("nattlua/definitions/index.nlua", 1, true) then
		return find_builtin_definition_node(token) or node
	end

	if not node then return find_builtin_definition_node(token) end

	return node
end

-- a word that is the name of a field: after a . or a :, the key in a table that is made, or the name of a
-- function that is a field
-- the node that has the types of the tables that the token names a field of, and the name of the field, when it
-- does. It is the name after . or :, the name of a field of a table, and a string that is all of a key: t["name"],
-- {["name"] = 1}. A string that is written with brackets is not renamed, as what is inside is not all of it
local function field_of(token--[[#: Token]])--[[#: Node | nil, string | nil]]
	local node = token.parent
	local parent = node and node.parent

	if not parent then return end

	if token.type == "letter" then
		if
			parent.Type == "expression_binary_operator" and
			parent.right == node and
			parent.value and
			(
				parent.value.value == "." or
				parent.value.value == ":"
			)
		then
			return parent.left, token:GetValueString()
		end

		if node.Type == "sub_statement_table_key_value" and node:GetToken("identifier") == token then
			return parent, token:GetValueString()
		end
	elseif token.type == "string" then
		local quote = token:GetValueString():sub(1, 1)

		if quote ~= "\"" and quote ~= "'" then return end

		if parent.Type == "expression_postfix_expression_index" and parent.expression == node then
			return parent.left, token:GetStringValue()
		end

		if
			parent.Type == "sub_statement_table_expression_value" and
			parent.key_expression == node
		then
			return parent.parent or nil, token:GetStringValue()
		end
	end
end

local function is_field_name(token--[[#: Token]])--[[#: boolean]]
	return field_of(token) ~= nil
end

-- the part of a token that is the name, which is what is inside the quotes of a string
local function field_name_range(token--[[#: Token]])--[[#: number, number]]
	if token.type == "string" then return token.start + 1, token.stop - 1 end

	return token.start, token.stop
end

-- the places that name the same field as the token does. A field is the field of the table that has it, so it
-- is the same one where the same table is meant: a table that was copied by the analysis (to a variable with a type,
-- to a call), seen through the type that it is given or the parameter that is given it, is the same table, and
-- so is the type of it. A field that a table gets from its metatable is the field of the table that has it.
-- A field that is read through a union of tables is one with the fields of all of them, as it is not the field
-- of only one when it is renamed. Returns the tokens and the path of the file each is in
do
	-- what a table is known by, see table_key
	--[[#local type TableKey = string | TTable]]

	local function find(parents--[[#: Map<|TableKey, TableKey|>]], key--[[#: TableKey]])--[[#: TableKey]]
		local parent = parents[key]

		if parent == nil or parent == key then
			parents[key] = key
			return key
		end

		local root = find(parents, parent)
		parents[key] = root
		return root
	end

	local function unite(parents--[[#: Map<|TableKey, TableKey|>]], a--[[#: TableKey]], b--[[#: TableKey]])
		local root_a = find(parents, a)
		local root_b = find(parents, b)

		if root_a ~= root_b then parents[root_a] = root_b end
	end

	-- where the table is made is what it is known by, as it is the same place in the analyses of the same file
	local function table_key(self--[[#: META.@SelfArgument]], tbl--[[#: TTable]])--[[#: TableKey]]
		local origin = tbl:GetOrigin()
		local node = self:NodeToType(origin)

		if node and node.GetStartStop and node.GetSourcePath then
			return (node:GetSourcePath() or "") .. ":" .. node:GetStartStop()
		end

		return origin
	end

	-- the table that has the field: the table, or what its metatable gives it when it does not have it
	local function owner_of(tbl--[[#: TTable]], name--[[#: TString]], depth--[[#: number]])--[[#: TTable]]
		if depth > 8 or tbl:HasKey(name) then return tbl end

		local meta = tbl:GetMetaTable()

		if not meta or meta.Type ~= "table" then return tbl end

		local index = meta:Get(LString("__index"))

		if not index or index.Type ~= "table" or index == tbl then return tbl end

		return owner_of(index, name, depth + 1)
	end

	local function collect_tables(obj--[[#: TypeObject | TUpvalue]], out--[[#: List<|TTable|>]])
		if obj.Type == "table" then
			table.insert(out, obj)
		elseif obj.Type == "union" then
			for _, member in ipairs(obj:GetData()) do
				collect_tables(member, out)
			end
		elseif obj.Type == "tuple" and obj:HasOneValue() then
			collect_tables(assert(obj:GetFirstValue()), out)
		end
	end

	-- the tables that a field is the field of, where it is named
	local function tables_of(analyzer--[[#: Analyzer | nil]], token--[[#: Token]])--[[#: List<|TTable|>]]
		local tables = {}--[[# as List<|TTable|>]]
		local holder = field_of(token)

		if holder and analyzer then
			for _, obj in ipairs(node_results.GetAssociatedTypes(analyzer, holder)) do
				collect_tables(obj, tables)
			end
		end

		return tables
	end

	-- the places that name the field, from the token that names it, or from the tables that it is a field of
	local function find_fields(
		self--[[#: META.@SelfArgument]],
		name--[[#: string]],
		seed_token--[[#: Token | nil]],
		seed_tables--[[#: List<|TTable|> | nil]]
	)--[[#: List<|{token = Token, path = string}|>, List<|TTable|>]]
		local name_key = LString(name)
		local parents = {}--[[# as Map<|TableKey, TableKey|>]]
		local seen = {}--[[# as Map<|TTable, true|>]]
		local registered = {}--[[# as List<|TTable|>]]

		-- a table and everything that is the same table as it is the one
		local function register(tbl--[[#: TTable]], depth--[[#: number]])--[[#: TableKey]]
			local key = table_key(self, tbl)
			find(parents, key)

			if seen[tbl] or depth > 6 then return key end

			seen[tbl] = true
			table.insert(registered, tbl)

			for _, related in ipairs{tbl.Contract, tbl.ViewOf, tbl.LensOf, tbl.Origin} do
				if related and related.Type == "table" then
					unite(parents, key, register(related, depth + 1))
				end
			end

			for _, given in ipairs(tbl.GivenAs or {}) do
				local members = {}--[[# as List<|TTable|>]]
				collect_tables(given, members)

				for _, member in ipairs(members) do
					unite(parents, key, register(member, depth + 1))
				end
			end

			-- a value of a class has the fields that the methods of the class give to self
			local meta = tbl:GetMetaTable()

			if meta and meta.Type == "table" then
				local index = meta:Get(LString("__index"))

				if index and index.Type == "table" and index ~= tbl then
					unite(parents, key, register(index, depth + 1))
				end
			end

			return key
		end

		local candidates = {}--[[# as List<|{token = Token, path = string, owners = List<|TableKey|>, tables = List<|TTable|>}|>]]

		for path, data in pairs(self.LoadedFiles) do
			local analyzer = self:GetAnalyzerOf(path)

			for _, other in ipairs(data.tokens) do
				if (other.type == "letter" or other.type == "string") and select(2, field_of(other)) == name then
					local owners = {}
					local tables = {}

					for _, tbl in ipairs(tables_of(analyzer, other)) do
						local owner = owner_of(tbl, name_key, 0)
						table.insert(owners, register(owner, 0))
						table.insert(tables, owner)
					end

					table.insert(candidates, {token = other, path = path, owners = owners, tables = tables})
				end
			end
		end

		-- the tokens that name a field of a table that the field of the token is the field of, and then the ones
		-- of the tables that these are fields of through a union
		local reached = {}
		local found = {}--[[# as List<|{token = Token, path = string}|>]]
		local owner_tables = {}--[[# as List<|TTable|>]]
		local owner_seen = {}
		local included = {}

		local function reach(owners--[[#: List<|TableKey|>]], tables--[[#: List<|TTable|>]])
			for _, owner in ipairs(owners) do
				reached[find(parents, owner)] = true
			end

			for _, tbl in ipairs(tables) do
				if not owner_seen[tbl] then
					owner_seen[tbl] = true
					table.insert(owner_tables, tbl)
				end
			end
		end

		if seed_tables then
			local owners = {}

			for _, tbl in ipairs(seed_tables) do
				table.insert(owners, register(tbl, 0))
			end

			reach(owners, seed_tables)
		end

		for _, candidate in ipairs(candidates) do
			if seed_token and candidate.token == seed_token then
				included[candidate] = true
				table.insert(found, candidate)
				reach(candidate.owners, candidate.tables)
			end
		end

		local again = true

		while again do
			again = false

			for _, candidate in ipairs(candidates) do
				if not included[candidate] then
					for _, owner in ipairs(candidate.owners) do
						if reached[find(parents, owner)] then
							included[candidate] = true
							table.insert(found, candidate)
							again = true
							reach(candidate.owners, candidate.tables)

							break
						end
					end
				end
			end
		end

		-- the tables that are the tables that the field is of, or the same as them
		local members = {}--[[# as List<|TTable|>]]

		for _, tbl in ipairs(registered) do
			if reached[find(parents, table_key(self, tbl))] then table.insert(members, tbl) end
		end

		return found, members
	end

	function META:GetFieldNames(token--[[#: Token]])--[[#: List<|{token = Token, path = string}|>]]
		local _, name = field_of(token)
		return (find_fields(self, assert(name, "the token does not name a field"), token, nil))
	end

	-- where the text of a token is written is the same where the token is in another analysis of the same file
	local function token_id(token--[[#: Token]])--[[#: string]]
		local code = token.parent and token.parent:GetCode()
		return (code and code:GetName() or "?") .. ":" .. token.start
	end

	local function part_text(part--[[#: Token | string]])--[[#: string]]
		if type(part) == "string" then return part end

		return part:GetStringValue()
	end

	local function parts_of(provenance--[[#: Token | List<|Token | string|>]])--[[#: List<|Token | string|>]]
		if provenance.is_token then return {provenance} end

		return provenance
	end

	-- a string that is written as a part of the text of a name, "Get" .. name, is of the code that makes the name,
	-- and it is one for all of what it makes. A string that is given to the code is the name of one
	local function is_given(token--[[#: Token]])--[[#: boolean]]
		local parent = token.parent and token.parent.parent

		return not (
			parent and
			parent.Type == "expression_binary_operator" and
			parent.value and
			parent.value.value == ".."
		)
	end

	local function key_named(tbl--[[#: TTable]], name--[[#: string]])--[[#: TString | nil]]
		for _, keyval in ipairs(tbl:GetData()) do
			local key = keyval.key

			if key.Type == "string" and key:GetData() == name then return key end
		end
	end

	-- the names that are made of the same string as the field, and the tokens that name them: a field that is made
	-- with a string that is written in the code is renamed by the string, as are the other names made with it
	-- (META:GetSet("Name") makes the field Name, and SetName and GetName). newName is what the field is renamed
	-- to, which is what the string is when it is not told which of the strings that it is made of is the one.
	-- Returns the edits {token, path, from, to} that these are, and what could not be followed, and the string
	function META:GetGeneratedNames(token--[[#: Token]], new_name--[[#: string | nil]])--[[#: List<|{token = Token, path = string, from = string, to = string | nil}|>, List<|string|>, Token | nil]]
		local _, field_name = field_of(token)
		local name = assert(field_name, "the token does not name a field")
		local edits = {}--[[# as List<|{token = Token, path = string, from = string, to = string | nil}|>]]
		local notes = {}--[[# as List<|string|>]]
		local names, tables = find_fields(self, name, token, nil)
		local key

		for _, tbl in ipairs(tables) do
			local candidate = key_named(tbl, name)

			if candidate and candidate.Provenance then
				key = candidate

				break
			end
		end

		if not key then return edits, notes end

		local parts = parts_of(assert(key.Provenance))
		local literal, new_literal

		if #parts == 1 and type(parts[1]) ~= "string" then
			local part = assert(parts[1])

			if not is_given(part) then return edits, notes end

			literal = part
			new_literal = new_name
		elseif new_name then
			-- the name is made of strings, and only one of them is what changes when the name does
			local common = 0

			while common < #name and common < #new_name and name:byte(common + 1) == new_name:byte(common + 1) do
				common = common + 1
			end

			local suffix = 0

			while
				suffix < #name - common and
				suffix < #new_name - common and
				name:byte(#name - suffix) == new_name:byte(#new_name - suffix)
			do
				suffix = suffix + 1
			end

			local from_index, to_index = common + 1, #name - suffix
			local offset = 0

			for _, part in ipairs(parts) do
				local text = part_text(part)
				local first, last = offset + 1, offset + #text

				if
					from_index <= to_index and
					from_index >= first and
					to_index <= last and
					type(part) ~= "string" and
					is_given(part)
				then
					literal = part
					new_literal = text:sub(1, from_index - first) .. new_name:sub(common + 1, #new_name - suffix) .. text:sub(to_index - offset + 1)

					break
				end

				offset = offset + #text
			end

			if not literal then
				table.insert(
					notes,
					name .. " is made of more than one string, and what it is renamed to is not in only one of them, so only the names that are written were renamed"
				)

				return edits, notes
			end
		else
			for i = #parts, 1, -1 do
				if type(parts[i]) ~= "string" and is_given(parts[i]) then
					literal = parts[i]

					break
				end
			end
		end

		if not literal then return edits, notes end

		local literal_path = absolute_path(self, (assert(literal.parent):GetCode():GetName():gsub("^@", "")))

		if not self.LoadedFiles[literal_path] or literal:GetValueString():sub(1, 1):find("[\"']") == nil then
			table.insert(notes, name .. " is made of a string that is not written where it can be renamed")

			return edits, notes, literal
		end

		local written = {}

		for _, entry in ipairs(names) do
			written[token_id(entry.token)] = true
		end

		if not written[token_id(literal)] then
			table.insert(edits, {token = literal, path = literal_path, from = literal:GetStringValue(), to = new_literal})
		end

		-- the names that are made with the same string
		local literal_id = token_id(literal)
		local affected = {}
		local order = {}

		for _, tbl in ipairs(tables) do
			for _, keyval in ipairs(tbl:GetData()) do
				local other = keyval.key

				if other.Type == "string" and other.Provenance and other:GetData() then
					local other_parts = parts_of(other.Provenance)

					for _, part in ipairs(other_parts) do
						if type(part) ~= "string" and token_id(part) == literal_id then
							local text = assert(other:GetData())

							if not affected[text] then
								local replaced = {}

								for _, other_part in ipairs(other_parts) do
									replaced[#replaced + 1] = (
											type(other_part) ~= "string" and
											token_id(other_part) == literal_id
										)
										and
										(new_literal or "")
										or
										part_text(other_part)
								end

								affected[text] = table.concat(replaced)
								table.insert(order, text)
							end

							break
						end
					end
				end
			end
		end

		for _, text in ipairs(order) do
			if text ~= name then
				for _, entry in ipairs((find_fields(self, text, nil, tables))) do
					table.insert(
						edits,
						{token = entry.token, path = entry.path, from = text, to = new_literal and affected[text] or nil}
					)
				end
			end
		end

		return edits, notes, literal
	end
end

do
	local runtime_syntax = require("nattlua.syntax.runtime")

	-- what a rename is of: the token that is the name, and the range in it that is the name (what is inside the
	-- quotes of a string that is a key), or why there is no name to rename. The caret is in the name or at the end of it
	function META:GetRenameTarget(path--[[#: string]], line--[[#: number]], character--[[#: number]])--[[#: {token = Token, start = number, stop = number, name = string} | nil, string | nil]]
		local token, data = self:FindToken(path, line, character)

		if not token then return nil, "there is no name here to rename" end

		local position = (data--[[# as FileData]]).code:LineCharToSubPos(line + 1, character + 1)

		local function names(candidate--[[#: Token | nil]])--[[#: boolean]]
			return candidate ~= nil and
				(
					candidate.type == "letter" or
					candidate.type == "string"
				)
				and
				position >= candidate.start and
				position <= candidate.stop + 1
		end

		if not names(token) then
			-- a token is found near the caret when it is on something else, and it is only a name that touches it
			token = character > 0 and self:FindToken(path, line, character - 1) or nil

			if not names(token) then return nil, "there is no name here to rename" end
		end

		token = token--[[# as Token]]
		local holder, field_name = field_of(token)
		local name

		if holder then
			name = assert(field_name)
		elseif token.type == "letter" then
			name = token:GetValueString()

			if
				token_info.IsKeyword(token) or
				token_info.IsKeywordValue(token) or
				runtime_syntax.Keywords[name] or
				runtime_syntax.KeywordValues[name]
			then
				return nil, name .. " is a keyword and can't be renamed"
			end

			if name == "self" then return nil, "self is the table a method is called on and can't be renamed" end
		else
			return nil, "there is no name here to rename"
		end

		-- what the language declares is not in the code that is looked at, where a rename would change what is used
		local code = assert(token.parent):GetCode()
		local from = code:SubPosToLineChar(token.start, token.start)
		local definition = self:GetDefinition(path, from.line_start - 1, from.character_start - 1)
		local source = definition and definition.GetSourcePath and definition:GetSourcePath() or ""

		if source:find("nattlua/definitions/", 1, true) then
			return nil, name .. " is defined by the language and can't be renamed"
		end

		if not holder and not token_info.FindUpvalue(self:GetAnalyzerOf(path), token) then
			return nil, name .. " is not a variable or a field that is declared"
		end

		local start, stop = token.start, token.stop

		if holder then start, stop = field_name_range(token) end

		return {token = token, start = start, stop = stop, name = name}
	end

	-- why the name is not one that a name can be renamed to, nil if it is. A field that is written as a name
	-- somewhere is a name, and one that is only written as a string can be any text without quotes
	function META:GetInvalidRenameName(target--[[#: {token = Token, start = number, stop = number, name = string}]], new_name--[[#: string]])--[[#: string | nil]]
		local needs_name = target.token.type == "letter"

		if not needs_name and field_of(target.token) then
			for _, entry in ipairs(self:GetFieldNames(target.token)) do
				if entry.token.type == "letter" then needs_name = true end
			end
		end

		if needs_name then
			if not new_name:find("^[%a_][%w_]*$") then return new_name .. " is not a valid name" end

			if runtime_syntax.Keywords[new_name] or runtime_syntax.KeywordValues[new_name] then
				return new_name .. " is a keyword"
			end
		elseif new_name == "" or new_name:find("[\"'\\\n]") then
			return "a key can't be empty or have quotes, backslashes or new lines"
		end
	end
end

-- group is what the edit is of: "references" for the places that name the field, "generated" for the strings and the
-- names that the name of the field is made of, which are not as certain. Also returns what could not be followed
function META:GetRenameInstructions(path--[[#: string]], line--[[#: number]], character--[[#: number]], newName--[[#: string]])--[[#: List<|{start = number, stop = number, from = string | false, to = string, path = string | nil, group = string | nil}|> | nil, List<|string|> | nil]]
	local token, data = self:FindToken(path, line, character)

	if not token then return end

	local str = token:GetValueString()
	local is_field = is_field_name(token)
	local analyzer = self:GetAnalyzerOf(path)
	local upvalue = not is_field and token_info.FindUpvalue(analyzer, token)
	local edits = {}

	if is_field then
		local names = self:GetFieldNames(token)
		local _, field_name = field_of(token)
		field_name = assert(field_name)

		for _, name in ipairs(names) do
			local start, stop = field_name_range(name.token)
			table.insert(
				edits,
				{
					start = start,
					stop = stop,
					from = field_name,
					to = newName,
					path = name.path,
					group = "references",
				}
			)
		end

		local generated, notes = self:GetGeneratedNames(token, newName)

		for _, entry in ipairs(generated) do
			if entry.to then
				local start, stop = field_name_range(entry.token)
				table.insert(
					edits,
					{start = start, stop = stop, from = entry.from, to = entry.to, path = entry.path, group = "generated"}
				)
			end
		end

		if edits[1] then return edits, notes end
	end

	if not upvalue then
		table.insert(
			edits,
			{
				start = token.start,
				stop = token.stop,
				from = token.value,
				to = newName,
			}
		)
		return edits
	end

	-- the variable is the one that is declared in the same place, a variable of the same name that is declared in
	-- another place is another variable. Only a variable that is not told where it is declared is the same
	-- by its name
	local declaration = declaration_of(upvalue)

	for i, v in ipairs((data--[[# as FileData]]).tokens) do
		local u = token_info.FindUpvalue(analyzer, v)

		if u and v.type == "letter" and v:GetValueString() == str then
			local other_declaration = declaration_of(u)

			if
				u == upvalue or
				(
					declaration and
					other_declaration == declaration
				)
				or
				(
					not declaration and
					not other_declaration and
					u:GetKey() == upvalue:GetKey()
				)
			then
				table.insert(
					edits,
					{
						start = v.start,
						stop = v.stop,
						from = str,
						to = newName,
					}
				)
			end
		end
	end

	return edits
end

function META:GetDefinition(path--[[#: string]], line--[[#: number]], character--[[#: number]])--[[#: Node | SourceNode | nil]]
	local token = self:FindToken(path, line, character)

	if not token then return end

	local function return_definition(node--[[#: Node | nil]])--[[#: Node | SourceNode | nil]]
		local mapped = maybe_remap_bundled_builtin_definition(node, token)

		if mapped and mapped.GetStartStop then return mapped end

		return nil
	end

	-- a field is declared where it is said what it is: in the type of the table, or in the table when it is made, or
	-- where it is first written
	if is_field_name(token) then
		local best
		local best_rank = math.huge

		for _, name in ipairs(self:GetFieldNames(token)) do
			local node = assert(name.token.parent)
			local rank = 3

			if node.Type == "sub_statement_table_key_value" then
				rank = node.parent and node.parent.Type == "expression_type_table" and 0 or 1
			elseif node.parent and node.parent.Type == "sub_statement_table_expression_value" then
				local tbl = node.parent.parent
				rank = tbl and tbl.Type == "expression_type_table" and 0 or 1
			else
				local statement = node.parent and node.parent.parent

				if statement and statement.Type == "statement_function" then
					rank = 2
				elseif statement and statement.Type == "statement_assignment" then
					for _, left in ipairs(statement.left) do
						if left == node.parent then rank = 2 end
					end
				end
			end

			if
				not best or
				rank < best_rank or
				(
					rank == best_rank and
					name.path == best.path and
					name.token.start < best.token.start
				)
			then
				best = name
				best_rank = rank
			end
		end

		-- a field that is only read in the code that is looked at is declared elsewhere, like in what is built in
		if best and best_rank < 3 then
			local code = assert(best.token.parent):GetCode()
			return create_source_node(code:GetName(), code:GetString(), best.token.start, best.token.stop)
		end

		-- a name that is made of strings is where the string of it is written
		local _, _, literal = self:GetGeneratedNames(token, nil)

		if literal then
			local code = assert(literal.parent):GetCode()
			return create_source_node(code:GetName(), code:GetString(), literal.start, literal.stop)
		end
	end

	-- a variable is made where it is declared, which is told by the variable and not by the type that
	-- it has, as the type of many variables is the same
	if token.type == "letter" then
		local upvalue = token_info.FindUpvalue(self:GetAnalyzerOf(path), token)
		local declaration = declaration_of(upvalue)

		if declaration then
			-- the name of a parameter is not its type
			local name = declaration.Type == "expression_value" and declaration.value

			if name and name.start and declaration.type_expression then
				return create_source_node(declaration:GetCode():GetName(), declaration:GetCode():GetString(), name.start, name.stop)
			end

			if declaration.is_token then
				local code = assert(declaration.parent):GetCode()
				return create_source_node(code:GetName(), code:GetString(), declaration.start, declaration.stop)
			end

			return declaration
		end

		-- a global is declared where it is first given a value
		local name = not upvalue and token:GetValueString()
		local node = name and
			(
				self:NodeToType(analyzer_state.GetGlobalKey("runtime", name)) or
				self:NodeToType(analyzer_state.GetGlobalKey("typesystem", name))
			)

		if node then return return_definition(node) end
	end

	local all_types = token_info.FindType(self:GetAnalyzerOf(path), token)

	if not all_types[1] then return return_definition(nil) end

	local types = {}

	for _, t in ipairs(all_types) do
		if t.Type == "union" then
			for _, v in ipairs(t:GetData()) do
				table.insert(types, v)
			end
		else
			table.insert(types, t)
		end
	end

	for _, typ in ipairs(types) do
		do
			local node = self:NodeToType(typ)

			if node and node.GetStartStop then return return_definition(node) end
		end

		if typ.Type == "upvalue" then
			local node = self:NodeToType(typ)

			if node and node.GetStartStop then return return_definition(node) end

			typ = typ:GetValue()

			if typ.Type == "union" then
				for _, v in ipairs(typ:GetData()) do
					table.insert(types, v)
				end

				goto next_type
			end

			local node = self:NodeToType(typ)

			if node and node.GetStartStop then return return_definition(node) end
		end

		if typ.Type == "function" then
			local node = typ:GetFunctionBodyNode()

			if node and node.GetStartStop then return return_definition(node) end
		end


		::next_type::
	end

	return return_definition(nil)
end

function META:GetSignatureHelp(path--[[#: string]], line--[[#: number]], character--[[#: number]])--[[#: {signatures = List<|{label = string, parameters = List<|{label = string}|>}|>, activeSignature = number, activeParameter = number} | nil]]
	local token, data = self:FindToken(path, line, character)

	if not token then return end

	local function find_call_node(node--[[#: Node | false | nil]])--[[#: Nodes["expression_postfix_call"] | nil]]
		while node do
			if node.Type == "expression_postfix_call" then return node end

			node = node.parent
		end
	end

	local call_node = find_call_node(token.parent)

	if not call_node then return end

	local analyzer = self:GetAnalyzerOf(path)

	if not analyzer then return end

	local types = node_results.GetAssociatedTypes(analyzer, call_node.left)
	local func_type

	for _, t in ipairs(types) do
		if t.Type == "function" then
			func_type = t

			break
		end
	end

	if not func_type then return end

	local signatures = {}
	local active_param = 0

	-- Calculate active parameter based on comma counts or current args
	if call_node.expressions then
		for i, arg in ipairs(call_node.expressions) do
			local start, stop = arg:GetStartStop()

			if start and stop then
				local sub_pos = (data--[[# as FileData]]).code:LineCharToSubPos(line + 1, character + 1)

				if sub_pos > stop then active_param = i end
			end
		end
	end

	local func_name = call_node.left:Render()
	local input = func_type:GetInputSignature()
	local params = {}
	local label = func_name .. "("

	if input then
		for i, param in ipairs(input:GetData()) do
			local param_name = "arg" .. i
			local param_label = error_messages.TypeToString(param, 300)
			table.insert(params, {label = param_label})
			label = label .. param_label .. (i < #input:GetData() and ", " or "")
		end
	end

	label = label .. ")"
	table.insert(signatures, {
		label = label,
		parameters = params,
	})
	return {
		signatures = signatures,
		activeSignature = 0,
		activeParameter = active_param,
	}
end

function META:GetHighlightRanges(path--[[#: string]])--[[#: List<|{start = number, stop = number, backgroundColor = string}|> | nil]]
	-- find the .coverage file
	local directory = path_util.GetDirectory(path)
	local name = path_util.GetFileName(path)
	local coverage_file = path_util.Join(directory, name .. ".coverage")

	if not fs.is_file(coverage_file) then return end

	-- the coverage file is made by the tests, if it can't be read the highlighting can't be done
	local data = assert(loadstring(assert(fs.read(coverage_file))))()
	local max_count = 1

	for _, item in ipairs(data) do
		max_count = math.max(max_count, item[3] or 1)
	end

	local ranges = {}

	for _, item in ipairs(data) do
		local count = item[3]

		if count > 0 then
			local normalized = count / max_count
			local r = math.floor(normalized * 255)
			local g = math.floor((1 - normalized) * 255)
			local b = 0
			local color = string.format("#%02x%02x%02x1A", r, g, b)
			table.insert(
				ranges,
				{
					start = item[1],
					stop = item[2],
					backgroundColor = color,
				}
			)
		end
	end

	return ranges
end

function META:GetUpvalueHighlightRanges(path--[[#: string]], line--[[#: number]], character--[[#: number]])--[[#: List<|LineRange|> | nil]]
	local token, data = self:FindToken(path, line, character)

	if not token then return end

	-- a name that is a field is not the variable that the statement it is in is of, local t = {foo = 1}
	local is_field = is_field_name(token)
	local analyzer = self:GetAnalyzerOf(path)
	local upvalue = not is_field and token_info.FindUpvalue(analyzer, token)
	local ranges = {}

	-- a field is in the places in this file that name the same field
	if is_field then
		for _, name in ipairs(self:GetFieldNames(token)) do
			if normalize_path(name.path) == normalize_path(path) then
				table.insert(ranges, self:GetCode(path):SubPosToLineChar(name.token.start, name.token.stop))
			end
		end

		return ranges
	end

	if not upvalue then return end

	local declaration = declaration_of(upvalue)

	for i, v in ipairs((data--[[# as FileData]]).tokens) do
		-- the words of the name, and not the other words that are in the declaration of it
		if v.type == "letter" and v:GetValueString() == token:GetValueString() then
			local u = token_info.FindUpvalue(analyzer, v)

			if u == upvalue or (declaration and u and declaration_of(u) == declaration) then
				local start, stop = v.start, v.stop
				table.insert(ranges, self:GetCode(path):SubPosToLineChar(start, stop))
			end
		end
	end

	return ranges
end

function META:GetHover(path--[[#: string]], line--[[#: number]], character--[[#: number]])--[[#: {obj = TypeObject | TUpvalue | nil, scope = LexicalScope | nil, found_parents = List<|Node|>, token = Token} | nil]]
	local token = self:FindToken(path, line, character)

	if not token then return end

	local types, found_parents, scope = token_info.FindType(self:GetAnalyzerOf(path), token)
	local obj

	if #types > 0 then
		local filtered = {}--[[# as List<|TypeObject|>]]

		for _, t in ipairs(types) do
			if t.Type ~= "upvalue" then table.insert(filtered, t) end
		end

		if #filtered == 1 then
			obj = filtered[1]
		elseif #filtered > 1 then
			obj = Union(filtered)
		else
			obj = types[1]
		end
	end

	return {
		obj = obj,
		scope = scope,
		found_parents = found_parents,
		token = token,
	}
end

do
	local runtime_syntax = require("nattlua.syntax.runtime")
	local LString = require("nattlua.types.string").LString

	local function tostring_key(obj--[[#: TypeObject]])--[[#: string]]
		if obj.Type == "string" and obj:IsLiteral() then return obj:GetData() end

		return error_messages.TypeToString(obj, 100)
	end

	local function tostring_val(obj--[[#: TypeObject]])--[[#: string]]
		if obj.Type == "table" then return "table" end

		return error_messages.TypeToString(obj, 100, true)
	end

	local function get_key_values(self--[[#: META.@SelfArgument]], obj--[[#: TypeObject | TUpvalue | nil]], scope--[[#: LexicalScope | nil]], runtime--[[#: boolean]])--[[#: Map<|string, KeyValue|> | nil]]
		if not obj or obj.Type == "any" then
			local r, t = self:GetEnvironment()
			local tbl = {}

			for key, data in pairs(get_key_values(self, r, scope, runtime) or {}) do
				tbl[key] = data
			end

			for key, data in pairs(get_key_values(self, t, scope, runtime) or {}) do
				tbl[key] = data
			end

			for keyword in pairs(runtime_syntax.Keywords) do
				tbl[keyword] = {val = keyword, obj = "keyword"}
			end

			for keyword in pairs(runtime_syntax.NonStandardKeywords) do
				tbl[keyword] = {val = keyword, obj = "keyword"}
			end

			if scope then
				for key, upvalue in pairs(scope:GetAllVisibleUpvalues()) do
					tbl[key] = {val = key, obj = upvalue}
				end
			end

			for _, typ in ipairs{"string", "number", "any", "true", "nil", "false"} do
				tbl[typ] = {val = typ, obj = "keyword"}
			end

			return tbl
		end

		if obj.Type == "table" then
			local out = {}
			local override = obj:GetTypeOverride()

			-- what the keys of a cdata are, are the fields of its struct (what a pointer points to) and what the
			-- metatable that ffi.metatype gave it has, the rest of the table is how the analyzer models it
			if override and override.Type == "string" and override:GetData() == "cdata" then
				local T = obj:Get(LString("T"))

				if not T or T.Type ~= "table" then return out end

				local element = T:Get(Number())
				local struct = element and element.Type == "table" and element or T

				for _, kv in ipairs(struct:GetData()) do
					if kv.key.Type == "string" then
						out[tostring_key(kv.key)] = {val = tostring_val(kv.val), obj = kv.val}
					end
				end

				local _, meta = metatypes.Get(T)
				local index = meta and meta:Get(LString("__index"))

				if index and index.Type == "table" then
					for _, kv in ipairs(index:GetData()) do
						out[tostring_key(kv.key)] = {val = tostring_val(kv.val), obj = kv.val}
					end
				end

				return out
			end

			for _, kv in ipairs(obj:GetData()) do
				local key = tostring_key(kv.key)
				local val = tostring_val(kv.val)
				out[key] = {val = val, obj = kv.val}
			end

			local contract = obj:GetContract()

			if contract and contract.Type == "table" and contract ~= obj then
				for _, kv in ipairs(contract:GetData()) do
					local key = tostring_key(kv.key)
					local val = tostring_val(kv.val)
					out[key] = {val = val, obj = kv.val}
				end
			end

			local meta = obj:GetMetaTable()

			if meta and meta.Type == "table" then
				local t = meta:Get(LString("__index"))

				if t and t.Type == "table" and t ~= obj then
					for _, kv in ipairs(t:GetData()) do
						local key = tostring_key(kv.key)
						local val = tostring_val(kv.val)
						out[key] = {val = val, obj = kv.val}
					end
				end
			end

			return out
		elseif obj.Type == "string" then
			-- the methods of a string are the ones of the environment, this is not in an analysis that has them
			return get_key_values(self, assert(assert(typesystem_env.string_metatable):Get(LString("__index"))), scope, runtime)
		elseif obj.Type == "tuple" then
			if runtime then
				return get_key_values(self, obj:GetFirstValue() or nil, scope, runtime)
			end
		elseif obj.Type == "union" then
			local out = {}

			for _, obj in ipairs(obj:GetData()) do
				for key, data in pairs(get_key_values(self, obj, scope, runtime) or {}) do
					out[key] = data
				end
			end

			return out
		end

		return nil
	end

	-- What can be written at the place in the text. After a . or a : it is the keys of what is before it, and
	-- anywhere else it is what can be named there. The text has what is being written, which is not always
	-- something that can be read, so what is known is what the last text that could be read says. Returns the
	-- keys and which of the two it is
	function META:GetKeyValuesForCompletion(path--[[#: string]], line--[[#: number]], character--[[#: number]])--[[#: Map<|string, KeyValue|> | nil, {context = "name" | "member", prefix = string}]]
		local text = self:GetCurrentContent(path) or ""
		local before = positions.Line(text, line):sub(1, character)
		local prefix = before:match("[%w_]*$") or ""
		local rest = before:sub(1, #before - #prefix)
		-- a . after a word or a closing bracket, and not the .. of a concatenation or the ... of the rest
		local separator = nil--[[# as nil | "." | ":"]]

		if rest:find("[%w_%)%]\"']%.$") then
			separator = "."
		elseif rest:find("[%w_%)%]\"']:$") then
			separator = ":"
		end

		if not separator then
			-- anywhere else it is what is named in the scope of the place
			local data = self:GetHover(path, self:ToCompiledPlace(path, line, math.max(character - #prefix - 1, 0)))

			if not data then return get_key_values(self, nil, nil, false), {context = "name", prefix = prefix} end

			return get_key_values(self, nil, data.scope, false), {context = "name", prefix = prefix}
		end

		-- the end of what the keys are of, which is the character before the separator
		local object_character = #rest - 2

		if object_character < 0 then return nil, {context = "member", prefix = prefix} end

		local data = self:GetHover(path, self:ToCompiledPlace(path, line, object_character))

		-- the word before the separator is the word that the type is of, and not some other that is there
		-- in the text that was last read
		local word = rest:sub(1, #rest - 1):match("([%w_]+)$")

		local obj = nil
		local scope = nil

		if data and not (word and data.token:GetValueString() ~= word) then
			obj = data.obj
			scope = data.scope
		end

		if not obj or obj.Type == "any" then
			-- the text that was read does not have it where it is now, it is what is being written. What it
			-- is, is what the words before the separator name, in the scope that was there before it
			local chain = rest:sub(1, #rest - 1):match("([%w_%.:]+)$")
			obj, scope = self:ResolveNameChain(path, line, object_character + 1 - #(chain or ""), chain)
		end

		if not obj or obj.Type == "any" then return nil, {context = "member", prefix = prefix} end

		return get_key_values(self, obj, scope, true), {context = "member", prefix = prefix}
	end

	-- What a chain of names like a.b.c is, by the variable a in the scope that the last text that could be read
	-- had at the place of the chain, and the keys b and c of it
	function META:ResolveNameChain(path--[[#: string]], line--[[#: number]], column--[[#: number]], chain--[[#: string | nil]])--[[#: TypeObject | nil, LexicalScope | nil]]
		if not chain or not self:IsLoaded(path) then return nil, nil end

		local names = {}--[[# as List<|string|>]]

		for name in chain:gmatch("[%w_]+") do
			table.insert(names, name)
		end

		if not names[1] then return nil, nil end

		local data = self:GetFile(path)
		local compiled_line, compiled_column = self:ToCompiledPlace(path, line, column)
		local offset = positions.ToOffset(data.code:GetString(), compiled_line, compiled_column)
		-- the last token that is before it, that has a scope
		local scope
		local analyzer = self:GetAnalyzerOf(path)

		for i = #data.tokens, 1, -1 do
			local token = data.tokens[i]

			if token.stop < offset then
				local _, _, found = token_info.FindType(analyzer, token)

				if found then
					scope = found

					break
				end
			end
		end

		if not scope then return nil, nil end

		local upvalue = scope:GetAllVisibleUpvalues()[names[1]]

		if not upvalue then return nil, nil end

		-- the value is not used by this, which would count as a use of it
		local obj = upvalue.mutator:Resolve(scope, upvalue) or upvalue:GetValue()

		for i = 2, #names do
			local candidates = obj.Type == "union" and obj:GetData() or {obj}
			local found

			for _, candidate in ipairs(candidates) do
				if candidate.Type == "table" then
					local value = candidate:Get(LString(names[i]))

					if value then
						found = value

						break
					end
				end
			end

			if not found then return nil, nil end

			obj = found
		end

		return obj, scope
	end
end

-- tokens when it is a variable, and the nodes of what made the type when it is not
-- the start and the end of the name where a variable is declared
local function declaration_name_range(declaration--[[#: Node | Token | nil]])--[[#: number | nil, number | nil]]
	if not declaration then return nil, nil end

	-- a token is a declaration of a function, the identifier of a variable is a node that has its token
	if declaration.is_token then return declaration.start, declaration.stop end

	if declaration.Type == "expression_value" then
		return declaration.value.start, declaration.value.stop
	end

	return declaration:GetStartStop()
end

-- include_declaration is whether the place where the variable is declared is one of the references, which it
-- is unless it is false
function META:GetReferences(
	path--[[#: string]],
	line--[[#: number]],
	character--[[#: number]],
	include_declaration--[[#: boolean | nil]]
)--[[#: List<|Node | Token|>]]
	local token, data = self:FindToken(path, line, character)

	if not token then return {} end

	-- a name that is a field is not the variable that the statement it is in is of, local t = {foo = 1}
	local is_field = is_field_name(token)
	local upvalue = not is_field and token_info.FindUpvalue(self:GetAnalyzerOf(path), token)

	if upvalue then
		local references = {}--[[# as List<|Token|>]]
		local declaration = declaration_of(upvalue)
		local declaration_start, declaration_stop

		if include_declaration == false then
			declaration_start, declaration_stop = declaration_name_range(declaration)
		end

		for path, data in pairs(self.LoadedFiles) do
			local data_analyzer = self:GetAnalyzerOf(path)

			for _, v in ipairs(data.tokens) do
				if v.type == "letter" and v:GetValueString() == token:GetValueString() then
					local other = token_info.FindUpvalue(data_analyzer, v)

					if
						other == upvalue or
						(
							declaration and
							declaration_of(other) == declaration
						)
					then
						if not (declaration_start and v.start == declaration_start and v.stop == declaration_stop) then
							table.insert(references, v)
						end
					end
				end
			end
		end

		if #references > 0 then return references end
	end

	-- a global is the names that are not a variable or a field, in every file
	if not upvalue and not is_field and token.type == "letter" and not token_info.IsKeyword(token) then
		local references = {}--[[# as List<|Token|>]]
		local name = token:GetValueString()
		local declaration = include_declaration == false and
			self:NodeToType(analyzer_state.GetGlobalKey("runtime", name))
		local declared = declaration and declaration.Type == "expression_value" and declaration.value

		for path, data in pairs(self.LoadedFiles) do
			local data_analyzer = self:GetAnalyzerOf(path)

			for _, v in ipairs(data.tokens) do
				if
					v.type == "letter" and
					v:GetValueString() == name and
					not is_field_name(v) and
					not token_info.FindUpvalue(data_analyzer, v)
					and
					v ~= declared
				then
					table.insert(references, v)
				end
			end
		end

		if #references > 0 then return references end
	end

	if is_field then
		local references = {}--[[# as List<|Token|>]]

		for _, name in ipairs(self:GetFieldNames(token)) do
			table.insert(references, name.token)
		end

		for _, entry in ipairs((self:GetGeneratedNames(token, nil))) do
			table.insert(references, entry.token)
		end

		if #references > 0 then return references end
	end

	-- Fallback for non-upvalue (could be a type from node_to_type mapping)
	local types = token_info.FindType(self:GetAnalyzerOf(path), token)
	local nodes = {}

	for _, obj in ipairs(types) do
		local node
		if obj.Type == "upvalue" then
			node = self:NodeToType(obj)
		elseif obj.Type == "function" and obj:GetFunctionBodyNode() then
			node = obj:GetFunctionBodyNode()
		elseif self:NodeToType(obj) then
			node = self:NodeToType(obj)
		end

		if node then table.insert(nodes, node) end
	end

	return nodes
end

do
	local function build_nodes(self--[[#: META.@SelfArgument]], code--[[#: Code]], node--[[#: Node]])--[[#: List<|Symbol|>]]
		local symbols = {}

		local function normalize_symbol_name(name--[[#: string | nil]])--[[#: string | nil]]
			if name == nil then return nil end

			name = tostring(name)
			name = name:match("^%s*(.-)%s*$") or name

			if name == "" then return nil end

			return name
		end

		-- the name is what is selected of a symbol that is a statement, the range is all of the statement. The
		-- characters of both are in bytes
		local function add_symbol(
			name--[[#: string | nil]],
			kind--[[#: string]],
			n--[[#: Node]],
			parent_symbols--[[#: List<|Symbol|> | nil]],
			name_start--[[#: number | nil]],
			name_stop--[[#: number | nil]]
		)--[[#: Symbol | nil]]
			name = normalize_symbol_name(name)

			if not name then return end

			local start, stop = n:GetStartStop()

			if not start then return end

			local function range_of(start--[[#: number]], stop--[[#: number]])
				local range_data = code:SubPosToLineChar(start, stop)
				return {
					start = {line = range_data.line_start - 1, character = range_data.character_start - 1},
					["end"] = {line = range_data.line_stop - 1, character = range_data.character_stop},
				}
			end

			local selection_start, selection_stop = start, stop

			-- only if it is in the statement
			if name_start and name_stop and name_start >= start and name_stop <= stop then
				selection_start, selection_stop = name_start, name_stop
			end

			local symbol = {
				name = name,
				kind = kind,
				range = range_of(start, stop),
				selectionRange = range_of(selection_start, selection_stop),
				children = {},
			}
			table.insert(parent_symbols or symbols, symbol)
			return symbol
		end

		local not_expressions = {
			parent = true,
			tokens = true,
			imports = true,
			RootStatement = true,
		}

		-- the functions that are written in the expressions of a statement, as return function(META) or {Call = function()
		-- end}, in the order they are written. What is in a statement that is a block is walked as the statement is. A node
		-- that the analysis made a field of is not what is in the statement, which is only what has the statement as its parent
		-- every field of a node is looked at, whatever it is
		local function functions_in(value--[[#: any]], out--[[#: List<|Node|>]], depth--[[#: number]])
			if depth > 12 then return end

			local function consider(child--[[#: any]])
				if child.parent ~= value then return end

				if child.Type == "expression_function" then
					table.insert(out, child)
				elseif child.Type:sub(1, 10) ~= "statement_" then
					functions_in(child, out, depth + 1)
				end
			end

			for key, child in pairs(value) do
				if not not_expressions[key] and type(child) == "table" and not child.is_token then
					if child.Type then
						consider(child)
					else
						for _, item in ipairs(child) do
							if type(item) == "table" and item.Type then consider(item) end
						end
					end
				end
			end
		end

		-- whether what is in the function is the functions of a table: function META:Foo() end
		local function defines_functions(func--[[#: Node]])--[[#: boolean]]
			for _, statement in ipairs(func:GetNodes()) do
				if statement.Type == "statement_function" then return true end

				if statement.Type == "statement_do" and defines_functions(statement) then return true end
			end

			return false
		end

		-- only_functions is for what is in a function that is not a symbol of its own: the locals of it are for it, and the
		-- functions that it gives to tables are what the file has
		local function walk(n--[[#: Node]], current_symbols--[[#: List<|Symbol|>]], only_functions--[[#: boolean | nil]])--[[#: nil]]
			if not n.GetNodes then return end

			for _, child in ipairs(n:GetNodes()) do
				local symbol

				if child.Type == "statement_local_function" and not only_functions then
					local identifier = child:GetToken("identifier")
					symbol = add_symbol(
						identifier:GetValueString(),
						"Function",
						child,
						current_symbols,
						identifier.start,
						identifier.stop
					)
				elseif child.Type == "statement_function" and child.expression then
					local expression = child.expression
					local ok, rendered = pcall(expression.Render, expression)
					local is_method = expression.Type == "expression_binary_operator" and
						expression.value and
						expression.value.value == ":"
					-- the name of a function that is a field of a table is all of it, a.b:c, and not what is of the last operator
					local name_start, name_stop = expression:GetStartStop()

					if expression.Type == "expression_binary_operator" then
						local leftmost = expression--[[# as Node]]

						while leftmost.Type == "expression_binary_operator" do
							leftmost = leftmost.left
						end

						name_start = leftmost:GetStartStop()
						local _, stop = expression.right:GetStartStop()
						name_stop = stop
					end

					symbol = add_symbol(
						ok and rendered or nil,
						is_method and "Method" or "Function",
						child,
						current_symbols,
						name_start,
						name_stop
					)
				elseif
					not only_functions and
					(
						child.Type == "statement_local_assignment" or
						child.Type == "statement_assignment"
					)
				then
					if child.left then
						for index, expr in ipairs(child.left) do
							-- the name of what is made, which is not its type or what is written of it when text can not
							-- be read
							local name = expr.Type == "expression_value" and expr.value and expr.value:GetValueString()

							if not name then
								local ok, rendered = pcall(expr.Render, expr)
								name = ok and rendered or nil
							end

							symbol = add_symbol(name, "Variable", child, current_symbols, expr:GetStartStop())

							-- what is looked for in all of the files is what the file gives, and not the locals that it has for
							-- itself, local fs = require("fs"), unless they are tables, functions or types, which are what it is made of
							if symbol then
								local value = child.right and child.right[index]
								symbol.searchable = child.Type ~= "statement_local_assignment" or
									child.environment == "typesystem" or
									(
										type(value) == "table" and
										(
											value.Type == "expression_table" or
											value.Type == "expression_function" or
											value.Type == "expression_type_table"
										)
									)
							end
						end
					end
				elseif child.Type == "statement_local_type_function" and not only_functions then
					local identifier = child:GetToken("identifier")
					symbol = add_symbol(
						identifier:GetValueString(),
						"Function",
						child,
						current_symbols,
						identifier.start,
						identifier.stop
					)
				end

				if child:HasNodes() then
					-- what a function that is a symbol has in it is the children of it, which are all of what is in it
					walk(
						child,
						symbol and symbol.children or current_symbols,
						not symbol and only_functions or nil
					)
				end

				local anonymous = {}
				functions_in(child, anonymous, 0)

				table.sort(anonymous, function(a, b) return (a:GetStartStop()) < (b:GetStartStop()) end)

				for _, func in ipairs(anonymous) do
					local list = symbol and symbol.children or current_symbols
					local holder = func.parent
					local key = holder and holder.Type == "sub_statement_table_key_value" and holder:GetToken("identifier")

					if key and not defines_functions(func) then
						-- a function that is the value of a field of a table is the function of that name, and all of what is in it is its
						local named = add_symbol(key:GetValueString(), "Function", holder, list, key.start, key.stop)
						walk(func, named and named.children or list, named == nil)
					else
						-- one that makes functions of tables is not one itself: function(META) function META:Foo() end end
						walk(func, list, true)
					end
				end
			end
		end

		walk(node, symbols)
		return symbols
	end

	local SYMBOL_FILE_LIMIT = 1024 * 1024
	local MAX_WORKSPACE_SYMBOLS = 500

	-- what a file gives: what is not inside a function, and not the locals that are for the file itself
	local function flatten_symbols(symbols--[[#: List<|Symbol|>]], container--[[#: string | nil]], out--[[#: List<|FileSymbol|>]], text--[[#: string]])
		for _, symbol in ipairs(symbols) do
			if symbol.searchable ~= false then
				table.insert(
					out,
					{
						name = symbol.name,
						kind = symbol.kind,
						container = container,
						range = positions.RangeToUnits(text, symbol.selectionRange),
					}
				)
			end

			if symbol.kind ~= "Function" and symbol.kind ~= "Method" then
				flatten_symbols(symbol.children, symbol.name, out, text)
			end
		end
	end

	-- how well the name is what is looked for, which is lower the better. The letters of the query in the same order
	-- are all that is needed for the last
	local function match_score(name--[[#: string]], query--[[#: string]])--[[#: number | nil]]
		if query == "" then return 4 end

		local lower = name:lower()

		if lower == query then return 0 end

		if lower:sub(1, #query) == query then return 1 end

		if lower:find(query, 1, true) then return 2 end

		local at = 1

		for i = 1, #query do
			local found = lower:find(query:sub(i, i), at, true)

			if not found then return nil end

			at = found + 1
		end

		return 3
	end

	-- the files of the workspace that have code, and the ones that are open
	function META:GetWorkspaceFiles()--[[#: List<|string|>]]
		local root = self:GetWorkingDirectory()
		local files = {}--[[# as List<|string|>]]
		local seen = {}--[[# as Map<|string, boolean|>]]
		-- the files that the project says are not part of it, which is told in the config and not only in what is for the compiler
		local config = self.ConfigFunction(root .. "/x.lua") or {}
		local project = self:GetProjectConfig("get-compiler-config", root .. "/x.lua")
		local ignore = (project and project.ignorefiles) or config.ignorefiles or {}

		local function wanted(file--[[#: string]])--[[#: boolean]]
			if not (file:find("%.lua$") or file:find("%.nlua$")) then return false end

			-- the patterns of the config are of paths from the directory of the project
			local relative = "./" .. file:sub(#root + 2)

			for _, pattern in ipairs(ignore) do
				if file:find(pattern) or relative:find(pattern) then return false end
			end

			return true
		end

		if root ~= "" and fs.is_directory(root) then
			local found = fs.get_files_recursive(
				root:gsub("/*$", "") .. "/",
				function(directory--[[#: string]])--[[#: boolean]]
					local name = assert(directory:match("[^/]*$"))
					return name:sub(1, 1) ~= "." and name ~= "node_modules"
				end
			)

			for _, path in ipairs(found or {}) do
				local file = normalize_path(path)

				if file and wanted(file) and not seen[file] then
					seen[file] = true
					table.insert(files, file)
				end
			end
		end

		for open_path in pairs(self.OpenFiles) do
			if not seen[open_path] then
				seen[open_path] = true
				table.insert(files, open_path)
			end
		end

		table.sort(files)
		return files
	end

	-- what a file gives, which is looked for again when the text of it is not what it was looked for in, or the file is not
	-- what it was on disk
	local function update_symbols(self--[[#: META.@SelfArgument]], file--[[#: string]])--[[#: {stamp = string, symbols = List<|FileSymbol|>} | nil]]
		local text = self.TempFiles[file]
		local stamp

		if text then
			stamp = text
		else
			local attributes = fs.get_attributes(file)

			if attributes and attributes.size <= SYMBOL_FILE_LIMIT then
				stamp = "file:" .. tostring(attributes.last_modified) .. ":" .. tostring(attributes.size)
			end
		end

		local entry = self.SymbolIndex[file]

		if stamp and (not entry or entry.stamp ~= stamp) then
			self:Yield()
			text = text or fs.read(file)
			local symbols = {}--[[# as List<|FileSymbol|>]]

			if text then
				self.SymbolFilesParsed = self.SymbolFilesParsed + 1
				local compiler = Compiler(text, "@" .. file, {parser = {skip_import = true}})
				-- what is wrong with a file that is not looked at is not told, which is written where the server prints, but it
				-- is a file that can not be read
				local unreadable = false
				compiler.OnDiagnostic = function() unreadable = true end

				-- a file that can not be read is left as it was, which is what is wanted of one that is being typed in
				if compiler:Lex() and compiler:Parse() and not unreadable then
					flatten_symbols(build_nodes(self, compiler.Code, assert(compiler.SyntaxTree)), nil, symbols, text)
				elseif entry then
					symbols = entry.symbols
				end
			end

			entry = {stamp = stamp, symbols = symbols}
			self.SymbolIndex[file] = entry
		end

		return entry
	end

	-- Looks at the files of the workspace for what they give, when nothing is asked, so that what is asked for is there
	-- already. It is a little at a time, as what is asked for waits for it. The files are looked at from when it is
	-- started, which it is again when files are made or taken away
	function META:StartSymbolIndex()
		self.SymbolIndexEnabled = true
		-- which files there are is looked at in the first of the steps, and not when it is started
		self.SymbolQueue = {}
		self.SymbolQueueListed = false
		self.SymbolQueueIndex = 1
		self.SymbolQueueStarted = self:GetTime()
	end

	function META:HasSymbolWork()--[[#: boolean]]
		return self.SymbolQueue ~= false
	end

	-- what is told when all of the files have been looked at
	function META:OnSymbolIndex(files--[[#: number]], seconds--[[#: number]]) end

	-- Looks at files for as long as the time is, and at least one. Returns true if there are more
	function META:IndexWorkspaceStep(seconds--[[#: number]])--[[#: boolean]]
		local queue = self.SymbolQueue

		if not queue then return false end

		if not self.SymbolQueueListed then
			self.SymbolQueue = self:GetWorkspaceFiles()
			self.SymbolQueueListed = true

			return true
		end

		local started = self:GetTime()

		while self.SymbolQueueIndex <= #queue do
			update_symbols(self, assert(queue[self.SymbolQueueIndex]))
			self.SymbolQueueIndex = self.SymbolQueueIndex + 1

			if self:GetTime() - started >= seconds then break end
		end

		if self.SymbolQueueIndex <= #queue then return true end

		-- what is not in the workspace any more is forgotten
		local in_workspace = {}--[[# as Map<|string, boolean|>]]

		for _, file in ipairs(queue) do
			in_workspace[file] = true
		end

		for file in pairs(self.SymbolIndex) do
			if not in_workspace[file] then self.SymbolIndex[file] = nil end
		end

		self.SymbolQueue = false
		self:OnSymbolIndex(#queue, self:GetTime() - self.SymbolQueueStarted)
		return false
	end

	-- what the files of the workspace give, of the text that the editor has of the ones that are open and of what is
	-- on disk of the others. A file is only looked at again when what it was looked at for is not what it is
	function META:GetWorkspaceSymbols(query--[[#: string]])--[[#: List<|{name = string, kind = string, container = string | nil, path = string, range = LspRange}|>]]
		local files = self:GetWorkspaceFiles()
		local in_workspace = {}--[[# as Map<|string, boolean|>]]
		local results = {}--[[# as List<|{name = string, kind = string, container = string | nil, path = string, range = LspRange, score = number, order = number}|>]]
		query = query:lower()

		for _, file in ipairs(files) do
			in_workspace[file] = true
			local entry = update_symbols(self, file)

			if entry then
				for _, symbol in ipairs(entry.symbols) do
					-- the name of a field or a method is what is after the table that it is of, M:Method
					local score = match_score(symbol.name, query)
					local tail = match_score(assert(symbol.name:match("[^%.:]*$")), query)

					if tail and (not score or tail < score) then score = tail end

					if score then
						table.insert(
							results,
							{
								name = symbol.name,
								kind = symbol.kind,
								container = symbol.container,
								path = file,
								range = symbol.range,
								score = score,
								order = #results,
							}
						)
					end
				end
			end
		end

		-- what is not in the workspace any more is forgotten, and all of the files have been looked at
		for file in pairs(self.SymbolIndex) do
			if not in_workspace[file] then self.SymbolIndex[file] = nil end
		end

		self.SymbolQueue = false
		table.sort(results, function(a, b)
			if a.score ~= b.score then return a.score < b.score end

			-- what is looked for is the shorter name when more are like it, and nothing is looked for in the order of the files
			if query == "" then return a.order < b.order end

			if #a.name ~= #b.name then return #a.name < #b.name end

			if a.name ~= b.name then return a.name < b.name end

			return a.path < b.path
		end)

		while #results > MAX_WORKSPACE_SYMBOLS do
			table.remove(results)
		end

		return results
	end

	-- what can be folded in a file: the blocks and the tables that are over more than one line, which fold from the line
	-- that opens them to the line before the one that closes them, and comments that are over more than one line, or are
	-- more than one line in a row. The lines are 0 based, as the protocol has them
	function META:GetFoldingRanges(path--[[#: string]])--[[#: List<|{startLine = number, endLine = number, kind = string | nil}|>]]
		local data = self:GetFile(path)

		if not data or not data.tokens or #data.tokens == 0 then return {} end

		local code = data.code
		local by_start = {}--[[# as Map<|number, {stop = number, kind = string | nil}|>]]

		-- the lines of a range that starts on the same line as another one is the one of the larger of them
		local function add(first--[[#: number]], last--[[#: number]], kind--[[#: string | nil]])
			if last <= first then return end

			local existing = by_start[first]

			if not existing or existing.stop < last then by_start[first] = {stop = last, kind = kind} end
		end

		local function line_of(position--[[#: number]])--[[#: number]]
			return code:SubPosToLineChar(position, position).line_start
		end

		local function block(opener--[[#: Token | nil]], closer--[[#: Token | nil]])
			if opener and closer then add(line_of(opener.stop), line_of(closer.start) - 1, nil) end
		end

		local root = (data.tokens[1]--[[# as Token]]).parent

		while root and root.parent do
			root = root.parent
		end

		local seen = {}
		local not_nodes = {
			parent = true,
			tokens = true,
			imports = true,
			RootStatement = true,
		}

		-- every field of a node is looked at, whatever it is
		local function visit(value--[[#: any]], depth--[[#: number]])
			if type(value) ~= "table" or seen[value] or depth > 3 then return end

			if value.Type then
				-- a table that is not a node, or the root of another file that is imported
				if not value.code_start then return end

				local own = value:GetOwnCode()

				if own and own ~= code then return end

				seen[value] = true
				if value.Type == "statement_if" then
					local heads = value:GetToken("if/else/elseif")
					local thens = value:GetToken("then")

					if heads then
						local then_index = 0

						for i, head in ipairs(heads) do
							local opener = head

							if head:GetValueString() ~= "else" then
								then_index = then_index + 1
								opener = thens[then_index]
							end

							block(opener, heads[i + 1] or value:GetToken("end"))
						end
					end
				elseif value:GetToken("arguments)") and value:GetToken("end") then
					block(value:GetToken("arguments)"), value:GetToken("end"))
				elseif value:GetToken("do") and value:GetToken("end") then
					block(value:GetToken("do"), value:GetToken("end"))
				elseif value:GetToken("repeat") and value:GetToken("until") then
					block(value:GetToken("repeat"), value:GetToken("until"))
				end

				if value:GetToken("{") and value:GetToken("}") then block(value:GetToken("{"), value:GetToken("}")) end

				for key, child in pairs(value) do
					if not not_nodes[key] then visit(child, 0) end
				end
			elseif not value.is_token then
				seen[value] = true

				for _, item in ipairs(value) do
					visit(item, depth + 1)
				end
			end
		end

		visit(root, 0)
		-- the comments that are not code are in the whitespace in front of the tokens
		local comment_first, comment_last
		local annotation_open

		local function flush_comment()
			if comment_first and comment_last then add(comment_first, comment_last, "comment") end

			comment_first, comment_last = nil, nil
		end

		for _, token in ipairs(data.tokens) do
			if token:HasWhitespace() then
				local slice = token.whitespace_text

				if slice and (slice:find("--", 1, true) or (annotation_open and slice:find("]", 1, true))) then
					for _, space in ipairs(token:GetWhitespace()) do
						if space.type == "line_comment" then
							local line = line_of(space.start)

							if comment_last and line == comment_last + 1 then
								comment_last = line
							else
								flush_comment()
								comment_first, comment_last = line, line
							end
						elseif space.type == "multiline_comment" then
							flush_comment()
							add(line_of(space.start), line_of(space.stop), "comment")
						elseif space.type == "comment_escape" then
							-- --[[# is where code that is in a comment starts, and ]] is where it ends
							local text = space:GetValueString()

							if text:sub(1, 2) == "--" then
								annotation_open = line_of(space.start)
							elseif annotation_open then
								add(annotation_open, line_of(space.start) - 1, nil)
								annotation_open = nil
							end
						end
					end
				end
			end
		end

		flush_comment()
		local ranges = {}

		for first, range in pairs(by_start) do
			table.insert(ranges, {startLine = first - 1, endLine = range.stop - 1, kind = range.kind})
		end

		table.sort(ranges, function(a, b) return a.startLine < b.startLine end)
		return ranges
	end

	function META:GetSymbolTree(path--[[#: string]])--[[#: List<|Symbol|>]]
		local data = self:GetFile(path)

		if not data or not data.tokens or #data.tokens == 0 then return {} end

		local root_node = (data.tokens[1]--[[# as Token]]).parent

		while root_node and root_node.parent do
			root_node = root_node.parent
		end

		if not root_node then return {} end

		return build_nodes(self, self:GetCode(path), root_node)
	end
end

do
	local tokenTypeMap = {}--[[# as Map<|string, number|>]]
	local tokenModifiersMap = {}--[[# as Map<|string, number|>]]

	for i, v in ipairs(token_info.SemanticTokenTypes) do
		tokenTypeMap[v] = i - 1
	end

	for i, v in ipairs(token_info.SemanticTokenModifiers) do
		tokenModifiersMap[v] = i - 1
	end

	local types = {
		keyword = "keyword",
		comment = "comment",
		operator = "keyword",
		type = "type",
		symbol = "enumMember",
		number = "number",
		string = "string",
		variable = "variable",
		any = "regexp",
		table = "class",
		func = "function",
	}

	local function get_semantic_type(analyzer--[[#: Analyzer | nil]], token--[[#: Token]])--[[#: string | nil, List<|string|> | nil]]
		if token.type == "fake" then return "string" end

		if token.type == "end_of_file" or token.type == "space" then return end

		if token.type == "multiline_comment" or token.type == "line_comment" then
			return types.comment
		end

		if token_info.IsKeywordValue(token) then return types.symbol end

		if token_info.IsKeyword(token) then return types.keyword end

		if token_info.IsUnreachable(analyzer, token) then return types.any, {"deprecated"} end

		if token_info.IsOperator(token) then return types.operator end

		if token_info.IsString(analyzer, token) then
			return types.string
		elseif token_info.IsNumber(analyzer, token) then
			return types.number
		elseif token_info.IsTable(analyzer, token) then
			return types.table
		elseif token_info.IsFunction(analyzer, token) then
			return types.func
		elseif token_info.IsSymbol(analyzer, token) then
			return types.symbol
		elseif token_info.IsOtherType(analyzer, token) then
			return types.type
		end

		if token_info.IsAny(analyzer, token) then return types.any end

		return types.variable
	end

	local function is_probably_lua(str--[[#: string]])--[[#: boolean]]
		local possible_statements = {
			"^%s*local%s",
			"^%s*return%s",
			"^%s*while%s",
			"^%s*repeat%s",
			"^%s*function%s",
			"^%s*do%s",
			"^%s*if%s",
			"^%s*for%s",
			"^%s*[a-zA-Z_][a-zA-Z0-9_]*%s*=%s*",
		}

		for _, word in ipairs(possible_statements) do
			if str:find(word) then return true end
		end

		return false
	end

	function META:GetSemanticTokens(path--[[#: string]])--[[#: List<|number|>]]
		if not self:IsLoaded(path) then return {} end

		local data = self:GetFile(path)
		local analyzer = self:GetAnalyzerOf(path)
		local code_text = data.code:GetString()
		local integers = {}--[[# as List<|number|>]]
		local last_y = 0
		local last_x = 0

		local function is_lua(str--[[#: string]])--[[#: boolean]]
			if str:find("return%s", nil) then return true end

			if str:find("local%s", nil) then return true end

			if str:find("%s=%s", nil) then return true end

			if str:find(";", nil, true) then return true end

			return false
		end

		local stringx = require("nattlua.other.string")

		local function process_token(token--[[#: Token]])--[[#: nil]]
			local type, modifiers = get_semantic_type(analyzer, token)

			if not type then return end

			local type_id = tokenTypeMap[type]
			assert(type_id, "invalid type " .. type)
			local pos_data = data.code:SubPosToLineChar(token.start, token.stop)
			local modifier_result = 0

			if modifiers then
				for _, mod in ipairs(modifiers) do
					local modifier_id = tokenModifiersMap[mod]
					assert(modifier_id, "invalid modifier " .. mod)
					modifier_result = bit.bor(modifier_result, bit.lshift(1, modifier_id))
				end
			end

			local lines = stringx.split(token:GetValueString(), "\n")
			local line_start = pos_data.line_start - 1
			local line_stop = pos_data.line_stop - 1
			-- the editor counts characters in utf-16 units, the code is in bytes
			local char_start = positions.ByteToUnit(code_text, line_start, pos_data.character_start - 1)
			local char_stop = positions.ByteToUnit(code_text, line_stop, pos_data.character_stop - 1)
			--
			local start_line = table.remove(lines, 1)
			local middle_lines

			if #lines > 1 then middle_lines = lines end

			if start_line then
				local len = positions.Units(start_line)
				local y = line_start - last_y
				local x = char_start - last_x

				if y ~= 0 then x = char_start end

				if x >= 0 and y >= 0 then
					table.insert(integers, y)
					table.insert(integers, x)
					table.insert(integers, len)
					table.insert(integers, type_id)
					table.insert(integers, modifier_result)
					last_y = line_start
					last_x = char_start
				end
			end

			if middle_lines then
				for i, line in ipairs(middle_lines) do
					local len = positions.Units(line)
					local y = line_start - last_y + i
					local x = 0

					if x >= 0 and y >= 0 then
						table.insert(integers, y)
						table.insert(integers, x)
						table.insert(integers, len)
						table.insert(integers, type_id)
						table.insert(integers, modifier_result)
						last_y = last_y + 1
						last_x = 0
					end
				end
			end
		end

		for i, token in ipairs(data.tokens) do
			if token:HasWhitespace() then
				for _, token in ipairs(token:GetWhitespace()) do
					process_token(token)
				end
			end

			-- the first tokens of a file have nothing before them
			local prev = data.tokens[i - 1]
			local prev2 = data.tokens[i - 2]
			local prev_sub_type = prev and prev.sub_type
			local prev2_sub_type = prev2 and prev2.sub_type
			local types = token_info.FindType(analyzer, token)
			local first_type = types[1]
			local embedded = first_type and
				first_type.Type == "string" and
				first_type:GetData() and
				self.embedded_code[first_type:GetData()]

			if
				token.type == "string" and
				(
					(
						prev_sub_type == "loadstring" or
						prev2_sub_type == "loadstring"
					)
					or
					(
						prev_sub_type == "cdef" or
						prev2_sub_type == "cdef"
					)
					or
					embedded or
					is_lua(token:GetValueString())
				)
			then
				local str, start = token:DecomposeString()
				-- it is a string token, so it has these
				assert(str and start, "a string token that can't be decomposed")
				local tokens
				local offset = token.start + #start - 1

				if embedded == "c" then
					tokens = Lexer(Code(str, "temp.c")):GetTokens()
				elseif embedded == "lua" or is_probably_lua(str) then
					local compiler = Compiler(str, "temp")
					compiler.OnDiagnostic = function() end
					local ok, err = compiler:Lex()

					if ok then tokens = compiler.Tokens end
				end

				if tokens then
					process_token(Token.NewVirtualToken("fake", start, token.start, token.start + #start))

					for i, t in ipairs(tokens) do
						local t2 = Token.NewVirtualToken(t.type, t:GetValueString(), t.start + offset, t.stop + offset)

						if t:HasWhitespace() then
							for _, ws in ipairs(t:GetWhitespace()) do
								process_token(
									Token.NewVirtualToken(ws.type, ws:GetValueString(), ws.start + offset, ws.stop + offset)
								)
							end
						end

						process_token(t2)
					end

					process_token(Token.NewVirtualToken("fake", start, token.stop, token.stop + #start))
				else
					process_token(token)
				end
			else
				process_token(token)
			end
		end

		return integers
	end
end

return META
