--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local Table = require("nattlua.types.table").Table
local Nil = require("nattlua.types.symbol").Nil
local LStringNoMeta = require("nattlua.types.string").LStringNoMeta
local Any = require("nattlua.types.any").Any
local LuaTypeFunction = require("nattlua.types.function").LuaTypeFunction
local VarArg = require("nattlua.types.tuple").VarArg
local Analyzer = require("nattlua.analyzer.analyzer").New
local assert = _G.assert
local ipairs = _G.ipairs
local io_open = _G.io.open
local math_huge = _G.math.huge
local ROOT_PATH = _G.ROOT_PATH--[[# as string | nil]]

if not (_G.IMPORTS--[[# as any]]) then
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
local cached_runtime = nil--[[# as any]]
local cached_typesystem = nil--[[# as any]]
local cached_node_map = nil--[[# as any]]

-- The environments are seeded before the string metatable exists, so these keys are
-- created without one. They are given the string metatable when the environment is complete.
local function new_bootstrap_key(keys, name--[[#: string]])
	local key = LStringNoMeta(name)
	keys[#keys + 1] = key
	return key
end

local function seed_bundle_bootstrap_globals(env--[[#: any]], keys--[[#: any]])
	local package_value = Table()
	package_value:Set(new_bootstrap_key(keys, "loaded"), Table())
	package_value:Set(new_bootstrap_key(keys, "preload"), Table())
	package_value:Set(new_bootstrap_key(keys, "config"), Any())
	package_value:Set(new_bootstrap_key(keys, "path"), Any())
	package_value:Set(new_bootstrap_key(keys, "cpath"), Any())
	package_value:Set(new_bootstrap_key(keys, "searchers"), Any())
	package_value:Set(new_bootstrap_key(keys, "loaders"), Any())
	package_value:Set(new_bootstrap_key(keys, "searchpath"), Any())
	local import_value = Table()
	import_value:Set(new_bootstrap_key(keys, "loaded"), Table())
	-- if imports are not followed, import("path") is just a call that returns something unknown
	local import_meta = Table()
	import_meta:Set(
		new_bootstrap_key(keys, "__call"),
		LuaTypeFunction(function()
			return Any()
		end, {Any(), VarArg(Any())}, {Any()})
	)
	import_value:SetMetaTable(import_meta)
	env:Set(new_bootstrap_key(keys, "package"), package_value)
	env:Set(new_bootstrap_key(keys, "import"), import_value)
	env:Set(new_bootstrap_key(keys, "require"), Any())
	env:Set(new_bootstrap_key(keys, "getmetatable"), Any())
	env:Set(new_bootstrap_key(keys, "setmetatable"), Any())
	env:Set(new_bootstrap_key(keys, "rawget"), Any())
	env:Set(new_bootstrap_key(keys, "type"), Any())
end

return {
	BuildBaseEnvironment = function(root_node--[[#: Node | nil]], parent_analyzer--[[#: Analyzer | nil]])
		if DISABLE then return Table(), Table(), {} end

		if REUSE and cached_runtime and cached_typesystem then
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
		typesystem_env.string_metatable = Table()
		local bootstrap_keys = {}
		seed_bundle_bootstrap_globals(runtime_env, bootstrap_keys)
		seed_bundle_bootstrap_globals(typesystem_env, bootstrap_keys)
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
				local key = new_bootstrap_key(bootstrap_keys, globals[i])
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

		typesystem_env.string_metatable:Set(
			new_bootstrap_key(bootstrap_keys, "__index"),
			(assert(typesystem_env:Get(LStringNoMeta("string")), "failed to find string table"))
		)

		for _, key in ipairs(bootstrap_keys) do
			key:SetMetaTable(typesystem_env.string_metatable)
		end

		if REUSE then
			cached_runtime = runtime_env
			cached_typesystem = typesystem_env
			cached_node_map = analyzer_state.GetTypeToNodeMap(base_analyzer)
		end

		return runtime_env, typesystem_env, analyzer_state.GetTypeToNodeMap(base_analyzer)
	end,
}
