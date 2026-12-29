--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
local analysis = require("nattlua.analyzer.base.analysis")
local error_handling = require("nattlua.analyzer.base.error_handling")
local variables = require("nattlua.analyzer.base.variables")
local Any = require("nattlua.types.any").Any
local LString = require("nattlua.types.string").LString
local Nil = require("nattlua.types.symbol").Nil
local True = require("nattlua.types.symbol").True
local Table = require("nattlua.types.table").Table

local function is_nil(obj--[[#: TypeObject | nil | false]])
	return obj and obj.Type == "symbol" and obj:IsNil()
end

local function get_package_loaded(self--[[#: Analyzer]])
	local package_value = variables.GetLocalOrGlobalValue(self, LString("package"))

	if not package_value then return end

	package_value = error_handling.GetFirstValue(self, package_value)

	if not package_value or package_value.Type ~= "table" then return end

	local loaded_key = LString("loaded")
	local loaded = self:IndexOperator(package_value, loaded_key)

	if not loaded or loaded.Type ~= "table" then
		loaded = Table()
		self:NewIndexOperator(package_value, loaded_key, loaded)
	end

	return loaded
end

return {
	AnalyzeRequire = function(self--[[#: Analyzer]], node--[[#: Node]], cache--[[#: string | false]])
		local root = node.RootStatement

		if root and root.Type ~= "statement_root" then root = root.RootStatement end

		if not cache then
			-- what was not followed by the parser can be anything
			if not root then return Any() end

			return error_handling.GetFirstValue(self, analysis.AnalyzeRootStatement(self, root))
		end

		self.parsed_paths[cache] = true
		local package_loaded = get_package_loaded(self)
		local cache_key = LString(cache)

		if package_loaded then
			local keyval = package_loaded:FindKeyValExact(cache_key)
			local cached = keyval and keyval.val

			if cached and not is_nil(cached) then
				self.loaded_modules[cache] = self.loaded_modules[cache] or cached
				return self.loaded_modules[cache]
			end
		end

		if self.loaded_modules[cache] then return self.loaded_modules[cache] end

		if self.loading_modules[cache] then return self.loading_modules[cache] end

		-- a file that is imported is the same module as when it is required, but two names for a file
		-- are two modules like in lua, so what is required is not looked up by the path here
		local path_key = node.path and node.path:gsub("^%./", "")
		local result = path_key and self.loaded_modules[path_key]

		if not result then
			if root then
				self.loading_modules[cache] = Nil()
				result = error_handling.GetFirstValue(self, analysis.AnalyzeRootStatement(self, root))

				if is_nil(result) then result = True() end
			else
				result = Any()
			end
		end

		if path_key then
			self.required_by_path[path_key] = self.required_by_path[path_key] or result
		end

		if package_loaded then
			self:NewIndexOperator(package_loaded, cache_key, result, true)
		end

		self.loaded_modules[cache] = result
		self.loading_modules[cache] = nil
		return self.loaded_modules[cache]
	end,
}
