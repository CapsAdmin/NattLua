--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]

--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

local Table = require("nattlua.types.table").Table
local META = require("nattlua.analyzer.meta")
local environment = {}

META:AddInitializer(function(self)
	self.default_environment = {
		runtime = Table(),
		typesystem = Table(),
	}
	self.environments = {runtime = {}, typesystem = {}}
	self.environments_head = {runtime = {}, typesystem = {}}
	self.environment_nodes = {}
end)

do -- environment
	do
		function environment.SetEnvironmentOverride(
			self--[[#: Analyzer]],
			node--[[#: Node]],
			obj--[[#: TypeObject]],
			env--[[#: "runtime" | "typesystem"]]
		)--[[#: nil]]
			node.environments_override = node.environments_override or {}
			node.environments_override[env] = obj
		end

		function environment.GetGlobalEnvironmentOverride(self--[[#: Analyzer]], node--[[#: Node]], env--[[#: "runtime" | "typesystem"]])--[[#: TypeObject | nil]]
			if node.environments_override then return node.environments_override[env] end
		end
	end

	do
		function environment.SetDefaultEnvironment(
			self--[[#: Analyzer]],
			obj--[[#: TypeObject]],
			env--[[#: "runtime" | "typesystem"]]
		)--[[#: nil]]
			self.default_environment[env] = obj
		end

		function environment.GetDefaultEnvironment(self--[[#: Analyzer]], env--[[#: "runtime" | "typesystem"]])--[[#: TypeObject]]
			return self.default_environment[env]
		end
	end

	do
		local push_runtime, get_runtime, get_offset_runtime, pop_runtime = META:SetupContextValue("global_environment_runtime")
		local push_typesystem, get_typesystem, get_offset_typesystem, pop_typesystem = META:SetupContextValue("global_environment_typesystem")
		local push_nodes, get_nodes, get_offset_nodes, pop_nodes = META:SetupContextValue("global_environment_nodes")

		function environment.PushGlobalEnvironment(
			self--[[#: Analyzer]],
			node--[[#: Node]],
			obj--[[#: TypeObject]],
			env--[[#: "runtime" | "typesystem"]]
		)--[[#: nil]]
			node.environments = node.environments or {}
			node.environments[env] = obj

			if env == "runtime" then
				push_runtime(self, obj)
			else
				push_typesystem(self, obj)
			end

			push_nodes(self, node)
		end

		function environment.PopGlobalEnvironment(self--[[#: Analyzer]], env--[[#: "runtime" | "typesystem"]])--[[#: nil]]
			if env == "runtime" then pop_runtime(self) else pop_typesystem(self) end

			pop_nodes(self)
		end

		function environment.GetGlobalEnvironment(self--[[#: Analyzer]], env--[[#: "runtime" | "typesystem"]])--[[#: TypeObject]]
			local g

			if env == "runtime" then g = get_runtime(self) else g = get_typesystem(self) end

			g = g or environment.GetDefaultEnvironment(self, env)
			local node = get_nodes(self)

			if node and node.environments_override and node.environments_override[env] then
				g = node.environments_override[env]
			end

			return g
		end
	end
end

return environment
