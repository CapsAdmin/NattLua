-- the types require this, so it can not require the analyzer or import from meta.lua, which imports the types
--[[#local type State = {environment_stack = List<|"runtime" | "typesystem"|>}]]
local table_insert = _G.table.insert
local table_remove = _G.table.remove
local current_environment = {}

function current_environment.GetCurrentAnalyzerEnvironment(self--[[#: State]])--[[#: "runtime" | "typesystem"]]
	return self.environment_stack[#self.environment_stack] or "runtime"
end

function current_environment.PushAnalyzerEnvironment(self--[[#: State]], env--[[#: "typesystem" | "runtime"]])
	table_insert(self.environment_stack, env)
end

function current_environment.PopAnalyzerEnvironment(self--[[#: State]])
	table_remove(self.environment_stack)
end

function current_environment.IsTypesystem(self--[[#: State]])
	return current_environment.GetCurrentAnalyzerEnvironment(self) == "typesystem"
end

function current_environment.IsRuntime(self--[[#: State]])
	return current_environment.GetCurrentAnalyzerEnvironment(self) == "runtime"
end

return current_environment
