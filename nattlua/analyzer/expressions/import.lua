--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
local analysis = require("nattlua.analyzer.base.analysis")
local LString = require("nattlua.types.string").LString
local Any = require("nattlua.types.any").Any
local Nil = require("nattlua.types.symbol").Nil

local function analyze_import_value(self--[[#: Analyzer]], node--[[#: Node]], root--[[#: Node | false | nil]])
	if root then
		return analysis.AnalyzeRootStatement(self, root)
	elseif node.data then
		return LString(node.data)
	elseif root == false then
		-- what was not followed by the parser can be anything
		return Any()
	end

	return Nil()
end

return {
	AnalyzeImport = function(self--[[#: Analyzer]], node--[[#: Node]], cache--[[#: any]])
		-- ugly way of dealing with recursive import
		local root = node.RootStatement

		if root and root.Type ~= "statement_root" then root = root.RootStatement end

		if cache then
			if cache:sub(1, 2) == "./" then cache = cache:sub(3) end

			self.parsed_paths[cache] = true

			if self.loaded_modules[cache] then return self.loaded_modules[cache] end

			-- a file that is required is the same module as when it is imported
			local required = self.required_by_path[cache]

			if required then
				self.loaded_modules[cache] = required
				return required
			end

			self.loaded_modules[cache] = Nil()
			local result = analyze_import_value(self, node, root)
			;(self.loaded_modules--[[# as Map<|string, any|>]])[cache] = result
			return result
		else
			return analyze_import_value(self, node, root)
		end

		return Nil()
	end,
}
