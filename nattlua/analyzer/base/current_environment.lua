--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

local META = require("nattlua.analyzer.meta")
local current_environment = {}

do
	local push, get, get_offset, pop = META:SetupContextValue("analyzer_environment")

	function current_environment.GetCurrentAnalyzerEnvironment(self--[[#: Analyzer]])--[[#: "runtime" | "typesystem"]]
		return get(self) or "runtime"
	end

	function current_environment.PushAnalyzerEnvironment(self--[[#: Analyzer]], env--[[#: "typesystem" | "runtime"]])
		push(self, env)
	end

	function current_environment.PopAnalyzerEnvironment(self--[[#: Analyzer]])
		pop(self)
	end

	function current_environment.IsTypesystem(self--[[#: Analyzer]])
		return current_environment.GetCurrentAnalyzerEnvironment(self) == "typesystem"
	end

	function current_environment.IsRuntime(self--[[#: Analyzer]])
		return current_environment.GetCurrentAnalyzerEnvironment(self) == "runtime"
	end
end

return current_environment
