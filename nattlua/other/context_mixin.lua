--ANALYZE
local table_insert = _G.table.insert
local table_new = require("nattlua.other.tablex").new
return function(META--[[#: ref any]])
	--[[#type META.@SelfArgument.context_values = Map<|string, {i = number, [number] = any}|>]]
	--[[#type META.@SelfArgument.context_ref = Map<|string, number|>]]

	META:AddInitializer(function(self--[[#: ref any]])
		self.context_values = {}--[[# as META.@SelfArgument.context_values]]
		self.context_ref = {}--[[# as META.@SelfArgument.context_ref]]
	end)

	do
		local NIL = {}

		function META:PushContextValue(key--[[#: string]], value--[[#: any]])
			if value == nil then value = NIL end

			self.context_values[key] = self.context_values[key] or {i = 0}
			self.context_values[key].i = self.context_values[key].i + 1
			self.context_values[key][self.context_values[key].i] = value
		end

		function META:GetContextValue(key--[[#: string]])
			local val = self.context_values[key] and
				self.context_values[key][self.context_values[key].i]

			if val == NIL then val = nil end

			return val
		end

		function META:GetContextValueOffset(key--[[#: string]], offset--[[#: number]])
			local val = self.context_values[key] and
				self.context_values[key][self.context_values[key].i - (
					offset or
					1
				) + 1]

			if val == NIL then val = nil end

			return val
		end

		function META.SetupContextValue(META--[[#: ref any]], name--[[#: ref string]])
			local key = "context_value_" .. name
			local key_i = key .. "_i"
			--[[#type META.@SelfArgument[key] = List<|any|>]]
			--[[#type META.@SelfArgument[key_i] = number]]

			META:AddInitializer(function(self--[[#: ref any]])
				self[key] = table_new(100, 0)--[[# as META.@SelfArgument[key] ]]
				self[key_i] = 0--[[# as META.@SelfArgument[key_i] ]]
			end)

			local function push(self--[[#: ref any]], value--[[#: any]])--[[#: nil]]
				self[key_i] = self[key_i] + 1
				self[key][self[key_i]] = value
			end

			-- what is pushed is whatever the one that uses the stack wants, and nothing if nothing was
			local function get(self--[[#: ref any]])--[[#: any]]
				local val = self[key][self[key_i]]
				return val
			end

			local function get_offset(self--[[#: ref any]], offset--[[#: number | nil]])--[[#: any]]
				local val = self[key][self[key_i] - (offset or 1) + 1]
				return val
			end

			local function pop(self--[[#: ref any]])--[[#: nil]]
				self[key][self[key_i]] = nil
				self[key_i] = self[key_i] - 1
			end

			local function get_stack(self--[[#: ref any]])--[[#: any]]
				return self[key]
			end

			return push, get, get_offset, pop, get_stack
		end

		function META:PopContextValue(key--[[#: string]])
			local values = assert(self.context_values[key], "popped a context value that was not pushed")
			values[values.i] = nil
			values.i = values.i - 1
		end

		function META:GetContextStack(key--[[#: string]])
			return self.context_values[key]
		end
	end

	do
		function META:PushContextRef(key--[[#: string]])
			self.context_ref[key] = (self.context_ref[key] or 0) + 1
		end

		function META:GetContextRef(key--[[#: string]])
			return self.context_ref[key] and self.context_ref[key] ~= 0
		end

		function META:PopContextRef(key--[[#: string]])
			self.context_ref[key] = (self.context_ref[key] or 0) - 1
		end

		function META.SetupContextRef(META--[[#: ref any]], name--[[#: ref string]])
			local key = "context_ref_" .. name
			--[[#type META.@SelfArgument[key] = number]]

			META:AddInitializer(function(self--[[#: ref any]])
				self[key] = 0--[[# as META.@SelfArgument[key] ]]
			end)

			local function push(self--[[#: ref any]])--[[#: nil]]
				self[key] = self[key] + 1
			end

			local function get(self--[[#: ref any]])--[[#: boolean]]
				return self[key] > 0
			end

			local function pop(self--[[#: ref any]])--[[#: nil]]
				self[key] = self[key] - 1
			end

			return push, get, pop
		end
	end
end
