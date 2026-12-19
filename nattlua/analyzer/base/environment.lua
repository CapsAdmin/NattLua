--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]

--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

--[[#local type { TTable } = import("~/nattlua/types/kinds.lua")]]

local table_insert = _G.table.insert
local table_remove = _G.table.remove
local environment = {}

function environment.SetEnvironmentOverride(
	self--[[#: Analyzer]],
	node--[[#: Node]],
	obj--[[#: TTable]],
	env--[[#: "runtime" | "typesystem"]]
)--[[#: nil]]
	local overrides = self.environment_overrides[node]

	if not overrides then
		overrides = {}
		self.environment_overrides[node] = overrides
	end

	overrides[env] = obj
end

function environment.GetGlobalEnvironmentOverride(self--[[#: Analyzer]], node--[[#: Node]], env--[[#: "runtime" | "typesystem"]])--[[#: TypeObject | nil]]
	local overrides = self.environment_overrides[node]

	if overrides then return overrides[env] end
end

function environment.SetDefaultEnvironment(self--[[#: Analyzer]], obj--[[#: TTable]], env--[[#: "runtime" | "typesystem"]])--[[#: nil]]
	self.default_environment[env] = obj
end

function environment.GetDefaultEnvironment(self--[[#: Analyzer]], env--[[#: "runtime" | "typesystem"]])--[[#: TTable]]
	return self.default_environment[env]
end

function environment.PushGlobalEnvironment(
	self--[[#: Analyzer]],
	node--[[#: Node]],
	obj--[[#: TTable]],
	env--[[#: "runtime" | "typesystem"]]
)--[[#: nil]]
	table_insert(self.global_environments[env], obj)
	table_insert(self.global_environment_nodes, node)
end

function environment.PopGlobalEnvironment(self--[[#: Analyzer]], env--[[#: "runtime" | "typesystem"]])--[[#: nil]]
	table_remove(self.global_environments[env])
	table_remove(self.global_environment_nodes)
end

function environment.GetGlobalEnvironment(self--[[#: Analyzer]], env--[[#: "runtime" | "typesystem"]])--[[#: TypeObject]]
	local stack = self.global_environments[env]
	local g = stack[#stack] or environment.GetDefaultEnvironment(self, env)
	local node = self.global_environment_nodes[#self.global_environment_nodes]

	local overrides = node and self.environment_overrides[node]

	if overrides and overrides[env] then g = overrides[env] end

	return g
end

return environment
