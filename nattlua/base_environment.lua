--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TTable } = import("~/nattlua/types/table.lua")]]
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local Table = require("nattlua.types.table").Table
local Nil = require("nattlua.types.symbol").Nil
local LString = require("nattlua.types.string").LString
local Any = require("nattlua.types.any").Any
local LuaTypeFunction = require("nattlua.types.function").LuaTypeFunction
local VarArg = require("nattlua.types.tuple").VarArg
local Analyzer = require("nattlua.analyzer.analyzer").New
local assert = _G.assert
local ipairs = _G.ipairs
local io_open = _G.io.open
local math_huge = _G.math.huge
local ROOT_PATH = _G.ROOT_PATH--[[# as string | nil]]

if not (_G.IMPORTS--[[# as nil | Map<|string, function=()>(any)|>]]) then
	_G.IMPORTS = setmetatable(
		{},
		{
			__index = function(self--[[#: any]], key--[[#: string]])
				return function()
					return _G["req" .. "uire"](key)
				end
			end,
		}
	)
end

local function import_data(path--[[#: string]])
	if ROOT_PATH then path = ROOT_PATH .. path end

	local f, err = io_open(path, "rb")

	if not f then return nil, err end

	local code = f:read("*all")
	f:close()

	if not code then return nil, path .. " empty file" end

	return code
end

local function load_definitions(root_node--[[#: Node | nil]], parent_config--[[#: {[string] = any} | nil]])
	local path = "nattlua/definitions/index.nlua"
	-- the config of the parent with the file of the definitions, which is a table of what each part
	-- of the compiler wants
	local config = {}--[[# as {[string] = any}]]

	if parent_config then
		for k, v in pairs(parent_config) do
			config[k] = v
		end
	end

	config.file_path = path
	config.file_name = config.file_name or "@" .. path
	config.root_directory = ROOT_PATH
	config.working_directory = ""
	config.emitter = config.emitter or {}
	config.emitter.comment_type_annotations = false
	config.parser = config.parser or {}
	config.parser.root_statement_override = root_node
	-- import_data will be transformed on build and the local function will not be used
	-- we cannot use the upvalue path here either since this happens at parse time
	local code = import_data("nattlua/definitions/index.nlua")
	local Compiler = require("nattlua.compiler").New
	return Compiler(code, config.file_name, config)
end

local DISABLE = _G.DISABLE_BASE_ENV--[[# as boolean | nil]]
local REUSE = _G.REUSE_BASE_ENV--[[# as boolean | nil]]
local cached_runtime = nil--[[# as nil | TTable]]
local cached_typesystem = nil--[[# as nil | TTable]]
local cached_node_map = nil--[[# as nil | Map<|any, any|>]]

local function seed_bundle_bootstrap_globals(env--[[#: TTable]])
	local package_value = Table()
	package_value:Set(LString("loaded"), Table())
	package_value:Set(LString("preload"), Table())
	package_value:Set(LString("config"), Any())
	package_value:Set(LString("path"), Any())
	package_value:Set(LString("cpath"), Any())
	package_value:Set(LString("searchers"), Any())
	package_value:Set(LString("loaders"), Any())
	package_value:Set(LString("searchpath"), Any())
	local import_value = Table()
	import_value:Set(LString("loaded"), Table())
	-- if imports are not followed, import("path") is just a call that returns something unknown
	local import_meta = Table()
	import_meta:Set(
		LString("__call"),
		LuaTypeFunction(function()
			return Any()
		end, {Any(), VarArg(Any())}, {Any()})
	)
	import_value:SetMetaTable(import_meta)
	env:Set(LString("package"), package_value)
	env:Set(LString("import"), import_value)
	env:Set(LString("require"), Any())
	env:Set(LString("getmetatable"), Any())
	env:Set(LString("setmetatable"), Any())
	env:Set(LString("rawget"), Any())
	env:Set(LString("type"), Any())
end

return {
	BuildBaseEnvironment = function(root_node--[[#: Node | nil]], parent_analyzer--[[#: Analyzer | nil]])
		if DISABLE then return Table(), Table(), {} end

		if REUSE and cached_runtime and cached_typesystem and cached_node_map then
			return cached_runtime, cached_typesystem, cached_node_map
		end

		local compiler = load_definitions(root_node, parent_analyzer and parent_analyzer.config)
		-- for debugging
		compiler.is_base_environment = true
		assert(compiler:Lex())
		assert(compiler:Parse())
		local runtime_env = Table()
		runtime_env:SetMutationLimit(math_huge)
		local typesystem_env = Table()
		local string_metatable = Table()
		typesystem_env.string_metatable = string_metatable
		seed_bundle_bootstrap_globals(runtime_env)
		seed_bundle_bootstrap_globals(typesystem_env)
		compiler:SetEnvironments(runtime_env, typesystem_env)
		-- Use parent analyzer's config if it exists or just use a fresh analyzer
		local analyzer

		if parent_analyzer then
			analyzer = require("nattlua.analyzer.analyzer").New(parent_analyzer.config)
			analyzer.type_to_node = parent_analyzer.type_to_node
			analyzer.embedded_code = parent_analyzer.embedded_code
		-- Ensure we're using a common statement count if we want to track it
		-- but for base environment it might be noisy. Let's at least record parsed paths.
		end

		assert(compiler:Analyze(analyzer))
		local base_analyzer = compiler.analyzer--[[# as Analyzer]]

		do
			local globals = {
				"require",
				"getmetatable",
				"setmetatable",
				"rawget",
				"type",
			}

			for i = 1, #globals do
				local key = LString(globals[i])
				local val = typesystem_env:Get(key)

				if val then runtime_env:Set(key, val) end
			end
		end

		if parent_analyzer then
			for path, _ in pairs(base_analyzer.parsed_paths) do
				parent_analyzer.parsed_paths[path] = true
			end

			parent_analyzer.statement_count = (parent_analyzer.statement_count or 0) + (base_analyzer.statement_count or 0)
		end

		string_metatable:Set(
			LString("__index"),
			(assert(typesystem_env:Get(LString("string")), "failed to find string table"))
		)

		if REUSE then
			cached_runtime = runtime_env
			cached_typesystem = typesystem_env
			cached_node_map = analyzer_state.GetTypeToNodeMap(base_analyzer)
		end

		return runtime_env, typesystem_env, analyzer_state.GetTypeToNodeMap(base_analyzer)
	end,
}
