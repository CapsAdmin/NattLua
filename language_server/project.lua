-- all of a project analyzed once from its entry points, and then only the files that are edited, with the modules of the rest
-- as they are. This is what the self-check of a project says, without what imports what being different for each file
local class = require("nattlua.other.class")
local environment = require("nattlua.analyzer.base.environment")
local redefinition = require("nattlua.analyzer.redefinition")
local Analyzer = require("nattlua.analyzer.analyzer").New
local Compiler = require("nattlua.compiler").New
local LString = require("nattlua.types.string").LString
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Compiler } = import("~/nattlua/compiler.lua")]]
--[[#local type { Code } = import("~/nattlua/code.lua")]]
--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]
--[[#local type { RootNode } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--[[#local type { TTable } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { Redefined } = import("~/nattlua/analyzer/redefinition.lua")]]
local META = class.CreateTemplate("project")
-- a configuration is what the project config gives, so which fields it has is not known here
--[[#local type Config = {[string] = any}]]
--[[#local type ParsedFile = {Tokens = List<|Token|>, Code = Code, SyntaxTree = RootNode}]]
--[[#type META.@SelfArgument = {
	Config = Config,
	Analyzer = Analyzer,
	Runtime = false | TTable,
	Typesystem = false | TTable,
	-- what the files were parsed to, by their roots until it is known which were analyzed, as a file that is both required and
	-- imported is parsed for each
	Roots = Map<|RootNode, ParsedFile|>,
	Parsed = Map<|string, ParsedFile|>,
	-- what the files were the first time they were analyzed, which is what the others have of them
	Defined = Map<|string, Redefined|>,
	-- the paths of the files that each file imports
	Imports = Map<|string, Map<|string, boolean|>|>,
	-- the ones that analyzed the files again last, by the paths, and the one that is at it
	Latest = Map<|string, Analyzer|>,
	Unfinished = false | Analyzer,
	-- how much memory there is with nothing to collect in it, which is known once it was collected
	HeapSize = number,
	-- the same from before any file was analyzed again
	FirstHeapSize = false | number,
}]]

function META.New(config--[[#: Config]])
	return META.NewObject(
		{
			Config = config,
			Analyzer = Analyzer(config.analyzer),
			Runtime = false--[[# as false | TTable]],
			Typesystem = false--[[# as false | TTable]],
			Roots = {}--[[# as Map<|RootNode, ParsedFile|>]],
			Parsed = {}--[[# as Map<|string, ParsedFile|>]],
			Defined = {}--[[# as Map<|string, Redefined|>]],
			Imports = {}--[[# as Map<|string, Map<|string, boolean|>|>]],
			Latest = {}--[[# as Map<|string, Analyzer|>]],
			Unfinished = false--[[# as false | Analyzer]],
			HeapSize = math.huge--[[# as number]],
			FirstHeapSize = false--[[# as false | number]],
		},
		true
	)
end

-- whether what is imported, or required when it has a name, is a module of the project
function META:IsImportKnown(path--[[#: string]], name--[[#: string | nil]])--[[#: boolean]]
	local modules = self.Analyzer.loaded_modules

	if modules[path] then return true end

	if name then return modules[name] ~= nil end

	return self.Analyzer.required_by_path[path] ~= nil
end

function META:Analyze(
	entry_points--[[#: List<|string|>]],
	read--[[#: function=(string)>(string)]],
	on_compiler--[[#: function=(Compiler)>(nil)]]
)--[[#: boolean, string | nil]]
	local config = self.Config
	config.parser.on_parsed_file = function(path--[[#: string]], parsed--[[#: ParsedFile]])
		self.Roots[parsed.SyntaxTree] = parsed
	end
	config.parser.is_import_known = function(path--[[#: string]], name--[[#: string | nil]])
		return self:IsImportKnown(path, name)
	end

	for _, path in ipairs(entry_points) do
		self.Analyzer.parsed_paths[path] = true

		if not self.Analyzer.required_by_path[path] then
			config.file_path = path
			local compiler = Compiler(read(path), path, config)

			if self.Runtime and self.Typesystem then
				compiler:SetEnvironments(self.Runtime, self.Typesystem)
			end

			on_compiler(compiler)
			local ok, err = compiler:Parse()

			if ok then ok, err = compiler:Analyze(self.Analyzer) end

			if not ok then return false, tostring(err) end

			local tree = assert(compiler.SyntaxTree)
			self.Roots[tree] = {Tokens = assert(compiler.Tokens), Code = compiler.Code, SyntaxTree = tree}
			self.Runtime = environment.GetDefaultEnvironment(self.Analyzer, "runtime")
			self.Typesystem = environment.GetDefaultEnvironment(self.Analyzer, "typesystem")
			self:SetImports(tree)
		end
	end

	for tree, parsed in pairs(self.Roots) do
		if self.Analyzer.module_scopes[tree] then
			local path = tree:GetCode():GetName()
			self.Parsed[path] = parsed
			self.Defined[path] = redefinition.Remember(
				self.Analyzer,
				tree,
				self.Analyzer.required_by_path[path] or self.Analyzer.loaded_modules[path]
			)
		end
	end

	self.Roots = {}
	return true
end

-- the tree that the parser was started for has what all of the files that it followed import
function META:SetImports(tree--[[#: RootNode]])--[[#: nil]]
	self.Imports[tree:GetCode():GetName()] = nil

	for _, node in ipairs(tree.imports or {}) do
		local from = node:GetCode():GetName()
		self.Imports[from] = self.Imports[from] or {}

		if node.path then self.Imports[from][node.path] = true end
	end
end

-- the analyzer of one file, which has the modules of the project
function META:NewAnalyzer(path--[[#: string]], config--[[#: Config]])--[[#: Analyzer]]
	-- an analysis that was not gone on with, and the one that this one is in place of
	if self.Unfinished then redefinition.Release(self.Unfinished) end

	if self.Latest[path] then redefinition.Release(self.Latest[path]) end

	local analyzer = Analyzer(config)
	analyzer.left_behind = {
		calls = {},
		written = setmetatable({}, {__mode = "k"})--[[# as Map<|TTable | TUpvalue, true|>]],
	}
	self.Unfinished = analyzer

	for name, module in pairs(self.Analyzer.loaded_modules) do
		analyzer.loaded_modules[name] = module
	end

	for module_path, module in pairs(self.Analyzer.required_by_path) do
		analyzer.required_by_path[module_path] = module
	end

	analyzer.redefined = self.Defined[path] or false
	return analyzer
end

-- what the file gives is what the others get of it from now on. A table is the one from before, which was given what the new one
-- is, and anything else is another one
function META:Redefine(path--[[#: string]], analyzer--[[#: Analyzer]], tree--[[#: RootNode]])--[[#: nil]]
	self:SetImports(tree)
	self.Latest[path] = analyzer
	self.Unfinished = false
	local defined = self.Defined[path]
	local result = analyzer.analyzed_root_statements[tree]
	local before, after = defined and defined.module, result and result:GetFirstValue()

	if not before or not after or before.Type == "table" and after.Type == "table" then
		return
	end

	for _, modules in ipairs{self.Analyzer.loaded_modules, self.Analyzer.required_by_path} do
		for name, module in pairs(modules) do
			if module:GetFirstValue() == before then modules[name] = after end
		end
	end

	local package_table = assert(self.Runtime):Get(LString("package"))
	local loaded = package_table and package_table.Type == "table" and package_table:Get(LString("loaded"))

	if loaded and loaded.Type == "table" then
		for _, kv in ipairs(loaded:GetData()) do
			if kv.val:GetFirstValue() == before then kv.val = after end
		end
	end

	defined.module = after
end

return META
